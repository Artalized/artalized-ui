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
import 'dart:io';

import 'mock_server.dart';

// REQ-PIPELINE-090 AC-008: the `runs.usage` / `runs.interactions` replies the
// real server sends, captured verbatim from its own handlers by
// `server/tests/test_api.py::test_ui_token_fixtures_match_real_wire_shape`
// (which fails if these files drift from the wire; regenerate with
// `REGENERATE_UI_FIXTURES=1`). Never hand-edit them: a fixture that disagrees
// with the real server is the false-green this helper exists to prevent.
Map<String, dynamic> loadTokenWireFixture(String fileName) {
  final file = File('integration_test/fixtures/$fileName');
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

Map<String, dynamic> get runUsageWireFixture =>
    loadTokenWireFixture('run_usage_wire.json');

Map<String, dynamic> get runInteractionsWireFixture =>
    loadTokenWireFixture('run_interactions_wire.json');

// Serves the auth + project-subscription handshake `initialize()` performs,
// then answers the two token messages with the captured fixtures. Each
// received frame is appended to [received] so a test can assert what the real
// client serialized. [usageOverride] / [interactionsOverride] swap in a
// variant of the captured payload for a scenario test.
void serveTokenWireFixtures(
  MockServer server, {
  List<Map<String, dynamic>>? received,
  Map<String, dynamic>? usageOverride,
  Map<String, dynamic>? interactionsOverride,
}) {
  server.respondTo('/health', (_) => const MockResponse(body: '{"status":"ok"}'));
  server.respondToWebSocket('/', (session) async {
    await session.receiveJson();
    session.sendJson({'type': 'auth_ok'});
    final sub = await session.receiveJson();
    session.sendJson({
      'type': 'runs_subscribed',
      'scope': sub['scope'],
      'scope_id': sub['scope_id'],
    });
    while (true) {
      final Map<String, dynamic> msg;
      try {
        msg = await session.receiveJson();
      } catch (_) {
        break;
      }
      received?.add(msg);
      switch (msg['type']) {
        case 'runs.usage':
          session.sendJson(usageOverride ?? runUsageWireFixture);
        case 'runs.interactions':
          session.sendJson(interactionsOverride ?? runInteractionsWireFixture);
      }
    }
  });
}
