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

import 'package:flutter/foundation.dart';

import '../discovery/dev_json_discovery.dart';
import 'endpoint_address_parser.dart';
import 'endpoint_list_store.dart';
import 'endpoint_probe.dart';
import 'server_endpoint.dart';

/// Outcome of a list mutation; on rejection the list is unchanged.
class EndpointEditResult {
  const EndpointEditResult.ok([this.endpoint]) : message = null;
  const EndpointEditResult.rejected(String this.message) : endpoint = null;

  final ServerEndpoint? endpoint;
  final String? message;

  bool get isOk => message == null;
}

class EndpointListController extends ChangeNotifier {
  EndpointListController({
    required EndpointListStore store,
    required EndpointProbe probe,
  }) : _store = store,
       _probe = probe;

  final EndpointListStore _store;
  final EndpointProbe _probe;

  List<ServerEndpoint> _endpoints = <ServerEndpoint>[];
  String? _activeId;
  final Map<String, EndpointProbeResult> _probeResults =
      <String, EndpointProbeResult>{};

  List<ServerEndpoint> get endpoints => List.unmodifiable(_endpoints);
  Map<String, EndpointProbeResult> get probeResults =>
      Map.unmodifiable(_probeResults);

  ServerEndpoint? get active {
    for (final endpoint in _endpoints) {
      if (endpoint.id == _activeId) {
        return endpoint;
      }
    }
    return null;
  }

  /// Null (not yet probed) allows actions; a failed probe or an incompatible
  /// API major disables them.
  bool get activeAllowsRunActions {
    final current = active;
    final result = current == null ? null : _probeResults[current.id];
    return result == null || result.compatible;
  }

  /// The endpoint created from the migration seed by the last [bootstrap];
  /// null when a saved list already existed.
  ServerEndpoint? get seededEndpoint => _seededEndpoint;
  ServerEndpoint? _seededEndpoint;

  /// [seedEndpoints] (demo/tests) replaces the single migration seed when no
  /// saved list exists; the first entry becomes active.
  ///
  /// [discoveredSeed] marks a migration seed that came from discovery: it
  /// becomes the managed live-local entry instead of an ordinary one.
  Future<void> bootstrap({
    required String migrationSeedUrl,
    List<ServerEndpoint>? seedEndpoints,
    ResolvedServerEndpoint? discoveredSeed,
  }) async {
    final snapshot = await _store.load();
    _seededEndpoint = null;
    if (snapshot == null || snapshot.endpoints.isEmpty) {
      final seeds = seedEndpoints != null && seedEndpoints.isNotEmpty
          ? seedEndpoints
          : <ServerEndpoint>[
              discoveredSeed != null && discoveredSeed.isDiscovered
                  ? _managedEndpoint(discoveredSeed, _managedId(const []))
                  : ServerEndpoint.create(
                      url: migrationSeedUrl,
                      name: _defaultName(migrationSeedUrl),
                      colorValue: kEndpointPalette.first,
                    ),
            ];
      _endpoints = List<ServerEndpoint>.of(seeds);
      _activeId = seeds.first.id;
      _seededEndpoint = seeds.first;
      await _persist();
    } else {
      _endpoints = List<ServerEndpoint>.of(snapshot.endpoints);
      final known = _endpoints.any((e) => e.id == snapshot.activeId);
      _activeId = known ? snapshot.activeId : _endpoints.first.id;
    }
    notifyListeners();
  }

  Future<EndpointEditResult> add({
    required String url,
    String? name,
    int? colorValue,
    bool insecureAcknowledged = false,
  }) async {
    final parsed = EndpointAddressParser.parseUrl(url);
    if (parsed is! ParsedEndpointAddress) {
      return EndpointEditResult.rejected(
        (parsed as RejectedEndpointAddress).message,
      );
    }
    final uri = Uri.parse(parsed.url);
    final problem = _urlProblem(parsed.url, uri, insecureAcknowledged, null);
    if (problem != null) {
      return EndpointEditResult.rejected(problem);
    }
    final label = (name ?? '').trim();
    final endpoint = ServerEndpoint.create(
      url: parsed.url,
      name: label.isEmpty ? EndpointAddressParser.defaultNameFor(uri) : label,
      colorValue:
          colorValue ??
          kEndpointPalette[_endpoints.length % kEndpointPalette.length],
      insecureAcknowledged: insecureAcknowledged,
    );
    _endpoints = <ServerEndpoint>[..._endpoints, endpoint];
    await _persist();
    notifyListeners();
    return EndpointEditResult.ok(endpoint);
  }

  Future<EndpointEditResult> rename(String id, String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      return const EndpointEditResult.rejected('Name must not be empty.');
    }
    return _replace(id, (e) => e.copyWith(name: trimmed));
  }

  Future<EndpointEditResult> recolour(String id, int colorValue) =>
      _replace(id, (e) => e.copyWith(colorValue: colorValue));

  Future<EndpointEditResult> updateUrl(
    String id,
    String url, {
    bool insecureAcknowledged = false,
  }) async {
    final parsed = EndpointAddressParser.parseUrl(url);
    if (parsed is! ParsedEndpointAddress) {
      return EndpointEditResult.rejected(
        (parsed as RejectedEndpointAddress).message,
      );
    }
    final problem = _urlProblem(
      parsed.url,
      Uri.parse(parsed.url),
      insecureAcknowledged,
      id,
    );
    if (problem != null) {
      return EndpointEditResult.rejected(problem);
    }
    final result = await _replace(
      id,
      (e) => e.copyWith(
        url: parsed.url,
        insecureAcknowledged: insecureAcknowledged,
        // A hand-edited address is the user's: discovery stops rewriting it.
        detachDiscovery: true,
      ),
    );
    if (result.isOk) {
      _probeResults.remove(id);
    }
    return result;
  }

  /// Keeps the managed live-local entry in step with [discovered]: creates
  /// it, rewrites its address and source label in place, or removes it when
  /// discovery yields nothing. Entries the user owns are never touched, and a
  /// discovered address a user entry already holds adds no second row.
  Future<void> reconcileDiscovered(ResolvedServerEndpoint? discovered) async {
    final managedIndex = _endpoints.indexWhere((e) => e.isManaged);
    final target = discovered != null && discovered.isDiscovered
        ? _normalizedUrl(discovered.url)
        : null;
    final userHoldsTarget =
        target != null &&
        _endpoints.any((e) => !e.isManaged && e.url == target);
    final changed = target == null || userHoldsTarget
        ? _dropManaged(managedIndex)
        : _upsertManaged(managedIndex, discovered!, target);
    if (changed) {
      await _persist();
      notifyListeners();
    }
  }

  bool _dropManaged(int managedIndex) {
    // The list is never left empty: a sole managed entry stays as it is.
    if (managedIndex < 0 || _endpoints.length == 1) {
      return false;
    }
    final dropped = _endpoints[managedIndex];
    _endpoints = List<ServerEndpoint>.of(_endpoints)..removeAt(managedIndex);
    _probeResults.remove(dropped.id);
    if (_activeId == dropped.id) {
      _activeId = _endpoints.first.id;
    }
    return true;
  }

  bool _upsertManaged(
    int managedIndex,
    ResolvedServerEndpoint discovered,
    String target,
  ) {
    if (managedIndex < 0) {
      _endpoints = <ServerEndpoint>[
        ..._endpoints,
        _managedEndpoint(discovered, _managedId(_endpoints)),
      ];
      return true;
    }
    final current = _endpoints[managedIndex];
    if (current.url == target && current.discoverySource == discovered.source) {
      return false;
    }
    _endpoints = List<ServerEndpoint>.of(_endpoints)
      ..[managedIndex] = current.copyWith(
        url: target,
        discoverySource: discovered.source,
      );
    if (current.url != target) {
      _probeResults.remove(current.id);
    }
    return true;
  }

  ServerEndpoint _managedEndpoint(
    ResolvedServerEndpoint discovered,
    String id,
  ) {
    final url = _normalizedUrl(discovered.url);
    return ServerEndpoint(
      id: id,
      url: url,
      name: _defaultName(url),
      colorValue: kEndpointPalette[_endpoints.length % kEndpointPalette.length],
      discoverySource: discovered.source,
    );
  }

  /// The fixed managed id, or a numbered one when a detached entry (an
  /// edited former managed entry) still owns it.
  String _managedId(List<ServerEndpoint> existing) {
    var id = kManagedEndpointId;
    var suffix = 1;
    while (existing.any((e) => e.id == id)) {
      suffix++;
      id = '$kManagedEndpointId-$suffix';
    }
    return id;
  }

  String _normalizedUrl(String url) {
    final parsed = EndpointAddressParser.parseUrl(url);
    return parsed is ParsedEndpointAddress ? parsed.url : url;
  }

  Future<EndpointEditResult> remove(String id) async {
    if (!_endpoints.any((e) => e.id == id)) {
      return const EndpointEditResult.rejected('Unknown endpoint.');
    }
    if (_endpoints.length == 1) {
      return const EndpointEditResult.rejected(
        'The last saved endpoint cannot be removed.',
      );
    }
    _endpoints = _endpoints.where((e) => e.id != id).toList();
    _probeResults.remove(id);
    if (_activeId == id) {
      _activeId = _endpoints.first.id;
    }
    await _persist();
    notifyListeners();
    return const EndpointEditResult.ok();
  }

  Future<EndpointEditResult> select(String id) async {
    if (!_endpoints.any((e) => e.id == id)) {
      return const EndpointEditResult.rejected('Unknown endpoint.');
    }
    if (_activeId != id) {
      _activeId = id;
      await _persist();
      notifyListeners();
    }
    return const EndpointEditResult.ok();
  }

  Future<void> probe(String id) async {
    final match = _endpoints.where((e) => e.id == id);
    if (match.isEmpty) {
      return;
    }
    final result = await _probe.probe(match.first.url);
    if (!_disposed) {
      _recordProbeResult(id, match.first.url, result);
    }
  }

  /// Probes the active endpoint again when its last probe got no answer. Call
  /// this once the app is connected to it: a server that was slow or down for a
  /// moment would otherwise keep its run actions blocked.
  Future<void> reprobeUnreachableActive() async {
    final current = active;
    final result = current == null ? null : _probeResults[current.id];
    if (current != null && result != null && !result.reachable) {
      await probe(current.id);
    }
  }

  void _recordProbeResult(String id, String url, EndpointProbeResult result) {
    if (_endpoints.any((e) => e.id == id && e.url == url)) {
      _probeResults[id] = result;
      notifyListeners();
    }
  }

  /// A probe that outlives the controller (a slow or unroutable address) must
  /// not notify a disposed listener.
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> probeAll() =>
      Future.wait(_endpoints.map((e) => probe(e.id)).toList());

  String _defaultName(String url) {
    final uri = Uri.tryParse(url);
    return uri == null || uri.host.isEmpty
        ? url
        : EndpointAddressParser.defaultNameFor(uri);
  }

  String? _urlProblem(
    String url,
    Uri uri,
    bool insecureAcknowledged,
    String? ignoreId,
  ) {
    String? problem;
    if (_endpoints.any((e) => e.id != ignoreId && e.url == url)) {
      problem = 'This server is already saved.';
    } else if (EndpointAddressParser.isInsecureRemote(uri) &&
        !insecureAcknowledged) {
      problem = 'Plain http to a remote host requires acknowledgement.';
    }
    return problem;
  }

  Future<EndpointEditResult> _replace(
    String id,
    ServerEndpoint Function(ServerEndpoint) change,
  ) async {
    final index = _endpoints.indexWhere((e) => e.id == id);
    if (index < 0) {
      return const EndpointEditResult.rejected('Unknown endpoint.');
    }
    final updated = change(_endpoints[index]);
    _endpoints = List<ServerEndpoint>.of(_endpoints)..[index] = updated;
    await _persist();
    notifyListeners();
    return EndpointEditResult.ok(updated);
  }

  Future<void> _persist() => _store.save(
    EndpointListSnapshot(activeId: _activeId, endpoints: _endpoints),
  );
}
