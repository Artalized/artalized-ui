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

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/screens/monitor/tokens/tokens_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// REQ-PIPELINE-090 bug-001 / bug-002: the inspector's tab set depends on the
// selected node (agent nodes carry Interactions), and its State outlives node
// re-selection. Switching between agent and non-agent nodes must rebuild the
// TabController cleanly -- no "multiple tickers" assertion, no cascading
// null-check or overflow errors from a disposed controller. bug-003: those
// overflowing inspector errors painted over the bottom panel and hid the
// Tokens tab's stat-tile headers, so the Tokens pane is mounted below the
// inspector at the default bottom-panel body height and its headers checked.
void main() {
  const agent = DagNode(
    id: 'narrate',
    label: 'Narrate',
    kind: DagNodeKind.agent,
    state: DagNodeState.completed,
  );
  const script = DagNode(
    id: 'prepare',
    label: 'Prepare',
    kind: DagNodeKind.script,
    state: DagNodeState.completed,
  );

  testWidgets('switching agent and non-agent nodes rebuilds the tab set '
      'without errors', (tester) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = DemoPipelineMonitorApiService();
    addTearDown(service.dispose);
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    addTearDown(controller.dispose);

    Future<void> select(DagNode node) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: MonitorInspector(
                    controller: controller,
                    service: service,
                    node: node,
                    runId: 'demo-run-12345678',
                  ),
                ),
                SizedBox(
                  height: 180,
                  child: TokensPane(
                    service: service,
                    runId: 'demo-run-12345678',
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final interactionsTab = find.byKey(
      MonitorInspector.tabKey(MonitorInspector.interactionsTabName),
    );

    await select(script);
    expect(interactionsTab, findsNothing);

    await select(agent);
    expect(tester.takeException(), isNull);
    expect(interactionsTab, findsOneWidget);

    await tester.tap(interactionsTab);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await select(script);
    expect(tester.takeException(), isNull);
    expect(interactionsTab, findsNothing);
    expect(
      find.byKey(MonitorInspector.tabViewKey('Output')),
      findsOneWidget,
    );

    await select(agent);
    expect(tester.takeException(), isNull);
    expect(interactionsTab, findsOneWidget);

    final pane = tester.getRect(find.byType(TokensPane));
    for (final label in ['RUN TOKENS', 'CACHE HIT RATE', 'BY MODEL']) {
      final rect = tester.getRect(find.text(label));
      expect(rect.top, greaterThanOrEqualTo(pane.top), reason: label);
      expect(find.text(label).hitTestable(), findsOneWidget, reason: label);
    }
  });
}
