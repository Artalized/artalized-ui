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
import '../endpoints/endpoint_probe.dart';
import '../server_app.dart';
import 'dev_json_discovery.dart';

/// Asks whether a server answers at [url].
typedef ServerReachabilityCheck = Future<bool> Function(String url);

/// Reachability over the unauthenticated discovery document (`GET /api`), the
/// same surface the endpoint switcher rows use.
ServerReachabilityCheck probeReachability(EndpointProbe probe) =>
    (url) async => (await probe.probe(url)).reachable;

/// Resolves the server endpoint like [resolveServerEndpoint], but skips a
/// source whose address refuses a connection (REQ-UI-108 AC-012), so a
/// leftover `dev.json` cannot shadow a running registered service.
///
/// Candidates in order: explicit [override], workspace [devJson], the
/// [registered] service record's candidates, the [pinned] configured address
/// (AC-013). The record yields its pinned `endpoint_port` first and its own
/// `port` second, so a pinned server that died without withdrawing its
/// endpoint falls through to the registered service's live port.
/// The first candidate that answers wins and the ones passed over are listed
/// in the result's `skipped`. When none answers the result is the first
/// non-null candidate (so the real address and its source stay visible), and
/// without any candidate the built-in default.
Future<ResolvedServerEndpoint> resolveServerEndpointChain({
  String? override,
  ResolvedServerEndpoint? devJson,
  List<ResolvedServerEndpoint> registered = const <ResolvedServerEndpoint>[],
  ResolvedServerEndpoint? pinned,
  required ServerReachabilityCheck isReachable,
}) async {
  final candidates = <ResolvedServerEndpoint>[
    if (override != null && override.isNotEmpty)
      ResolvedServerEndpoint(url: override, source: kExplicitOverrideSource),
    ?devJson,
    ...registered,
    ?pinned,
  ];
  // Checked together so one unroutable address cannot delay a later answer.
  final answers = await Future.wait(
    candidates.map((candidate) => isReachable(candidate.url)),
  );
  final winner = answers.indexOf(true);
  if (winner < 0) {
    return candidates.isEmpty
        ? resolveServerEndpoint()
        : candidates.first.withSkipped(const <SkippedSource>[]);
  }
  final skipped = <SkippedSource>[
    for (var index = 0; index < winner; index++)
      SkippedSource(source: candidates[index].source, reason: 'did not answer'),
  ];
  return candidates[winner].withSkipped(skipped);
}
