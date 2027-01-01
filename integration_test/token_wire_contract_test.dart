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

// REQ-PIPELINE-090 AC-008: the REAL WebSocketPipelineMonitorApiService against
// a MockServer replaying the payloads captured from the real server, so the
// model parsers and the outgoing request shape are checked against the wire
// rather than a hand-built object.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/mock_server.dart';
import 'helpers/token_wire_fixtures.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late MockServer server;
  late WebSocketPipelineMonitorApiService service;
  late List<Map<String, dynamic>> received;

  setUp(() async {
    server = await MockServer.start();
    received = [];
    serveTokenWireFixtures(server, received: received);
    final auth = AuthController(FakeAuthClient(), sessionStore: null);
    await auth.login();
    service = WebSocketPipelineMonitorApiService(
      serverConfig: ServerConfig(initialUrl: server.url),
      authController: auth,
    );
    await service.initialize('proj-1', 'pipe-1');
  });

  tearDown(() async {
    service.dispose();
    await server.stop();
  });

  testWidgets('runs.usage parses the captured ledger and sends project + run',
      (tester) async {
    final ledger = await service.getRunUsageLedger('run-seed-1');

    final request = received.firstWhere((m) => m['type'] == 'runs.usage');
    expect(request['run_id'], 'run-seed-1');
    expect(request['project_id'], 'proj-1');
    expect(ledger.invocations.map((i) => i.nodeId), ['plan', 'review', 'polish']);
    expect(
      ledger.invocations.map((i) => i.cacheStatus),
      [CacheStatus.coldStartExpected, CacheStatus.miss, CacheStatus.hit],
    );
    expect(ledger.invocations.first.cacheWriteTokens, 9000);
    expect(ledger.toJson(), runUsageWireFixture);
  });

  testWidgets('runs.interactions parses the captured turns and sends node id',
      (tester) async {
    final interactions = await service.getNodeInteractions('run-seed-1', 'plan');

    final request = received.firstWhere((m) => m['type'] == 'runs.interactions');
    expect(request['node_id'], 'plan');
    expect(request.containsKey('attempt'), isFalse);
    expect(interactions.attempt, 1);
    expect(interactions.turns.map((t) => t.kind),
        [TurnKind.humanPrompt, TurnKind.toolRoundTrip]);
    expect(interactions.turns[1].toolLabel, 'read_file');
  });
}
