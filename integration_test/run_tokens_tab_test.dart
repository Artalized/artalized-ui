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


// REQ-PIPELINE-090 AC-003..AC-005 / AC-008: the Tokens tab driven through its
// rendered affordances against the real WebSocket client and the
// `runs.usage` payload captured from the real server (cold start, miss and hit
// over two models) -- the fixture is never hand-built.

import 'dart:convert';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/screens/monitor/tokens/token_chart.dart';
import 'package:artalized_ui/src/screens/monitor/tokens/token_data_table.dart';
import 'package:artalized_ui/src/screens/monitor/tokens/token_swatch.dart';
import 'package:artalized_ui/src/screens/monitor/tokens/tokens_pane.dart';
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

  Future<void> pumpPane(WidgetTester tester, List<String> exported) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TokensPane(
          service: service,
          runId: 'run-seed-1',
          exportSink: (name, json) async => exported.add(json),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('chart marks the captured miss and cold start; legend matches',
      (tester) async {
    await pumpPane(tester, []);

    expect(find.byKey(TokenChart.chartKey), findsOneWidget);
    expect(find.byKey(TokenChart.barKey(2)), findsOneWidget);
    expect(find.byKey(MissLabel.chartKey), findsOneWidget);
    expect(find.byKey(ColdLabel.chartKey), findsOneWidget);
    final chartColors = tester
        .widgetList<ColoredBox>(find.descendant(
          of: find.byKey(TokenChart.chartKey),
          matching: find.byType(ColoredBox),
        ))
        .map((box) => box.color)
        .toSet();
    final legendColors = tester
        .widgetList<TokenSwatch>(find.descendant(
          of: find.byKey(TokenLegend.legendKey),
          matching: find.byType(TokenSwatch),
        ))
        .map((swatch) => swatch.color)
        .toSet();
    expect(legendColors, containsAll(chartColors));
  });

  testWidgets('filter, sort and Data toggle drive the captured ledger',
      (tester) async {
    await pumpPane(tester, []);

    await tester.tap(find.byKey(TokensPane.modelFilterKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('claude-haiku-5').last);
    await tester.pumpAndSettle();
    expect(find.byKey(TokenChart.barKey(1)), findsOneWidget);
    expect(find.byKey(TokenChart.barKey(2)), findsNothing);

    await tester.tap(find.text('Data'));
    await tester.pumpAndSettle();
    expect(find.byKey(TokenDataTable.tableKey), findsOneWidget);
    expect(find.text('review'), findsOneWidget);
    expect(find.text('plan'), findsNothing);
  });

  testWidgets('Export JSON saves the filtered captured message, token-only',
      (tester) async {
    final exported = <String>[];
    await pumpPane(tester, exported);

    await tester.tap(find.byKey(TokensPane.nodeFilterKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('review').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(TokensPane.exportKey));
    await tester.pumpAndSettle();

    final message = jsonDecode(exported.single) as Map<String, dynamic>;
    final captured = runUsageWireFixture['invocations'] as List;
    expect(message['type'], 'run_usage');
    expect(message['invocations'], [captured[1]]);
    expect(exported.single, isNot(contains('cost')));
  });
}
