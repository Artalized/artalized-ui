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


// REQ-PIPELINE-090 AC-006 / AC-008: the inspector Interactions tab driven
// against the real WebSocket client and the `runs.interactions` /
// `runs.usage` payloads captured from the real server.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/screens/monitor/inspector_interactions_tab.dart';
import 'package:artalized_ui/src/screens/monitor/tokens/token_swatch.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/mock_server.dart';
import 'helpers/token_wire_fixtures.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late MockServer server;
  late WebSocketPipelineMonitorApiService service;

  setUp(() async {
    server = await MockServer.start();
    serveTokenWireFixtures(server);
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

  testWidgets('captured turns render as a timeline plus a swatched detail table',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: InspectorInteractionsTab(
          service: service,
          runId: 'run-seed-1',
          nodeId: 'plan',
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(InspectorInteractionsTab.turnKey(0)), findsOneWidget);
    expect(find.byKey(InspectorInteractionsTab.turnKey(1)), findsOneWidget);
    expect(find.descendant(
      of: find.byKey(InspectorInteractionsTab.turnKey(0)),
      matching: find.text('Node prompt'),
    ), findsOneWidget);
    expect(find.descendant(
      of: find.byKey(InspectorInteractionsTab.turnKey(1)),
      matching: find.text('read_file'),
    ), findsOneWidget);

    Set<Color> swatches(Key within) => tester
        .widgetList<TokenSwatch>(find.descendant(
          of: find.byKey(within),
          matching: find.byType(TokenSwatch),
        ))
        .map((s) => s.color)
        .toSet();
    final legend = swatches(InspectorInteractionsTab.legendKey);
    expect(swatches(InspectorInteractionsTab.detailTableKey), legend);
    expect(legend, hasLength(4));
  });

  testWidgets('only agent nodes get an Interactions tab', (tester) async {
    expect(
      MonitorInspector.tabNamesFor(const DagNode(
        id: 'plan',
        label: 'Plan',
        kind: DagNodeKind.agent,
        state: DagNodeState.completed,
      )),
      contains(MonitorInspector.interactionsTabName),
    );
    expect(
      MonitorInspector.tabNamesFor(const DagNode(
        id: 'build',
        label: 'Build',
        kind: DagNodeKind.script,
        state: DagNodeState.completed,
      )),
      isNot(contains(MonitorInspector.interactionsTabName)),
    );
  });
}
