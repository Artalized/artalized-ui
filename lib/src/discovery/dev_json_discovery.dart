// Copyright 2026 Dennis Logghe
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import 'dart:convert';

import '../endpoints/endpoint_address_parser.dart';
import 'dev_json_discovery_web.dart'
    if (dart.library.io) 'dev_json_discovery_io.dart';

/// Source labels of the two resolutions that are not discovery.
const String kExplicitOverrideSource = 'explicit override';
const String kBuiltInDefaultSource = 'built-in default';

/// A resolution source passed over because its address did not answer.
class SkippedSource {
  const SkippedSource({required this.source, required this.reason});

  final String source;
  final String reason;
}

/// A server endpoint the client resolved, with the workspace behind it and
/// where the resolution came from (REQ-PLATFORM-072).
class ResolvedServerEndpoint {
  const ResolvedServerEndpoint({
    required this.url,
    required this.source,
    this.workspacePath,
    this.skipped = const <SkippedSource>[],
  });

  /// `http://127.0.0.1:<port>`.
  final String url;

  /// Human-readable origin: an explicit override, a `dev.json` path, the
  /// registered-service record, or the built-in default.
  final String source;

  /// The workspace the server serves, when the source names one.
  final String? workspacePath;

  /// Sources tried before this one that did not answer, in chain order.
  final List<SkippedSource> skipped;

  /// This endpoint with [skipped] recorded.
  ResolvedServerEndpoint withSkipped(List<SkippedSource> skipped) =>
      ResolvedServerEndpoint(
        url: url,
        source: source,
        workspacePath: workspacePath,
        skipped: skipped,
      );

  /// True when the address came from discovery rather than an explicit
  /// override or the built-in default.
  bool get isDiscovered =>
      source != kExplicitOverrideSource && source != kBuiltInDefaultSource;

  /// One line stating what was resolved and where it came from.
  String describe() {
    final base =
        'Resolved server $url for workspace ${workspacePath ?? 'none resolved'} '
        '(source: $source)';
    if (skipped.isEmpty) {
      return base;
    }
    final passedOver = skipped
        .map((entry) => 'skipped ${entry.source} (${entry.reason})')
        .join(', ');
    return '$base; $passedOver';
  }
}

/// Discovers the Artalized server URL from the closest `.artalized/dev.json`
/// found by walking up from [startingDirectoryPath] (or `Directory.current`
/// when omitted) toward the filesystem root.
///
/// Returns `'http://127.0.0.1:<port>'` when a valid config is found, or
/// `null` when no config exists. On web builds, always returns `null`.
Future<String?> discoverServerUrl({String? startingDirectoryPath}) async =>
    (await discoverDevJsonEndpoint(
      startingDirectoryPath: startingDirectoryPath,
    ))?.url;

/// Like [discoverServerUrl], but also names the workspace directory holding
/// the `dev.json` and the file path it came from.
Future<ResolvedServerEndpoint?> discoverDevJsonEndpoint({
  String? startingDirectoryPath,
}) => platformDiscoverDevJson(startingDirectoryPath: startingDirectoryPath);

/// Reads the registered service's published record
/// (`~/.artalized/registered-service.json`), which a client outside any
/// workspace uses to find a workspace-pinned service.
///
/// Returns the record's resolution candidates in order (see
/// [parseRegisteredServiceCandidates]); [recordPath] overrides the default
/// per-user location.
Future<List<ResolvedServerEndpoint>> discoverRegisteredServiceEndpoints({
  String? recordPath,
}) => platformDiscoverRegisteredService(recordPath: recordPath);

/// Source label of the address pinned in the user's `config.toml`.
const String kPinnedServerSource = 'config.toml [server] url';

/// Reads the address pinned as `[server] url` in `~/.artalized/config.toml`,
/// republished by the server or CLI that owns that file as the string field
/// `configured_server_url` of the registered-service record (REQ-UI-108
/// AC-013). The client parses no TOML and writes no file.
Future<ResolvedServerEndpoint?> discoverPinnedServerEndpoint() =>
    platformDiscoverPinnedServer();

/// Parses the pinned address out of the registered-service record's text.
///
/// Returns `null` for a missing, non-string, malformed or non-http(s) value;
/// it never affects the registered-port result of
/// [parseRegisteredServiceRecord].
ResolvedServerEndpoint? parsePinnedServerRecord(String text) {
  try {
    final decoded = jsonDecode(text);
    final value = decoded is Map<String, dynamic>
        ? decoded['configured_server_url']
        : null;
    final parsed = value is String
        ? EndpointAddressParser.parseUrl(value)
        : null;
    return parsed is ParsedEndpointAddress
        ? ResolvedServerEndpoint(url: parsed.url, source: kPinnedServerSource)
        : null;
  } catch (_) {
    return null;
  }
}

/// Default source label of a registered-service record.
const String kRegisteredServiceSource =
    'registered service (~/.artalized/registered-service.json)';

/// Parses the registered-service record's text into its resolution
/// candidates, in order.
///
/// A pinned service publishes its real port as `endpoint_port`, which comes
/// first. The record's own `port` (the registered service) follows when it
/// differs, so a pin whose server died without withdrawing it falls through
/// to the live port when the chain probes both. The fallback candidate names
/// no workspace: `pinned_workspace` belongs to the pinned server. Returns an
/// empty list for anything unusable.
List<ResolvedServerEndpoint> parseRegisteredServiceCandidates(
  String text, {
  String source = kRegisteredServiceSource,
}) {
  try {
    final decoded = jsonDecode(text);
    if (decoded is! Map<String, dynamic>) {
      return const <ResolvedServerEndpoint>[];
    }
    final pinnedPort = _validPort(decoded['endpoint_port']);
    final recordPort = _validPort(decoded['port']);
    final pinnedWorkspace = decoded['pinned_workspace'];
    return <ResolvedServerEndpoint>[
      if (pinnedPort != null)
        ResolvedServerEndpoint(
          url: 'http://127.0.0.1:$pinnedPort',
          source: '$source (endpoint_port)',
          workspacePath: pinnedWorkspace is String && pinnedWorkspace.isNotEmpty
              ? pinnedWorkspace
              : null,
        ),
      if (recordPort != null && recordPort != pinnedPort)
        ResolvedServerEndpoint(
          url: 'http://127.0.0.1:$recordPort',
          source: pinnedPort == null ? source : '$source (port)',
        ),
    ];
  } catch (_) {
    return const <ResolvedServerEndpoint>[];
  }
}

/// Parses the registered-service record's text into its first candidate.
///
/// A pinned service publishes its real port as `endpoint_port`, which wins
/// over `port`. Returns `null` for anything unusable. Pure and non-probing:
/// the reachability-aware fallback to `port` is
/// [parseRegisteredServiceCandidates] under `resolveServerEndpointChain`.
ResolvedServerEndpoint? parseRegisteredServiceRecord(
  String text, {
  String source = kRegisteredServiceSource,
}) {
  final candidates = parseRegisteredServiceCandidates(text, source: source);
  return candidates.isEmpty ? null : candidates.first;
}

int? _validPort(Object? value) =>
    value is int && value >= 1 && value <= 65535 ? value : null;
