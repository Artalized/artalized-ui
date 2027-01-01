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
import 'package:artalized_ui/src/screens/monitor/inspector_interactions_tab.dart';
import 'package:artalized_ui/src/screens/monitor/tokens/token_swatch.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// REQ-PIPELINE-090 AC-006 widget tests for the inspector Interactions tab,
// driven by the demo service's wire-shaped fixtures.

class _BareService implements PipelineMonitorApiService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pump(
  WidgetTester tester,
  String nodeId, {
  PipelineMonitorApiService? service,
}) async {
  tester.view.physicalSize = const Size(1000, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final demo = DemoPipelineMonitorApiService();
  addTearDown(demo.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: InspectorInteractionsTab(
          service: service ?? demo,
          runId: 'demo-run-12345678',
          nodeId: nodeId,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('only agent nodes gain the Interactions tab', () {
    DagNode node(DagNodeKind kind) =>
        DagNode(id: 'n', label: 'N', kind: kind, state: DagNodeState.completed);

    expect(MonitorInspector.tabNamesFor(node(DagNodeKind.agent)), [
      ...MonitorInspector.tabNames,
      'Interactions',
    ]);
    expect(
      MonitorInspector.tabNamesFor(node(DagNodeKind.script)),
      MonitorInspector.tabNames,
    );
  });

  testWidgets('timeline lists turns in order, human prompt vs tool by name', (
    tester,
  ) async {
    await _pump(tester, 'narrate');

    expect(find.byKey(InspectorInteractionsTab.timelineKey), findsOneWidget);
    for (final index in [0, 1, 2]) {
      expect(
        find.byKey(InspectorInteractionsTab.turnKey(index)),
        findsOneWidget,
      );
    }
    expect(find.byKey(InspectorInteractionsTab.turnKey(3)), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(InspectorInteractionsTab.turnKey(0)),
        matching: find.text('Node prompt'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(InspectorInteractionsTab.turnKey(1)),
        matching: find.text('Read'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(InspectorInteractionsTab.turnKey(2)),
        matching: find.text('write_output'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(InspectorInteractionsTab.turnKey(0)),
        matching: find.byIcon(Icons.person),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(InspectorInteractionsTab.turnKey(1)),
        matching: find.byIcon(Icons.build_outlined),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a HITL reply turn is labelled as a human reply', (tester) async {
    await _pump(tester, 'concierge');
    expect(find.text('Human reply'), findsWidgets);
  });

  testWidgets(
    'bar colours, legend and detail swatches use the node model hue',
    (tester) async {
      await _pump(tester, 'narrate');

      final barColors = tester
          .widgetList<ColoredBox>(
            find.descendant(
              of: find.byKey(InspectorInteractionsTab.timelineKey),
              matching: find.byType(ColoredBox),
            ),
          )
          .map((box) => box.color)
          .toSet();
      Set<Color> swatches(Key within) => tester
          .widgetList<TokenSwatch>(
            find.descendant(
              of: find.byKey(within),
              matching: find.byType(TokenSwatch),
            ),
          )
          .map((s) => s.color)
          .toSet();

      final legend = swatches(InspectorInteractionsTab.legendKey);
      expect(legend, hasLength(4));
      expect(legend, containsAll(barColors));
      expect(swatches(InspectorInteractionsTab.detailTableKey), legend);
      expect(find.text('human prompt'), findsOneWidget);
      expect(find.text('tool round trip'), findsOneWidget);
    },
  );

  testWidgets('a node with no recorded turns says so', (tester) async {
    await _pump(tester, 'unknown-node');
    expect(find.byKey(InspectorInteractionsTab.emptyKey), findsOneWidget);
  });

  testWidgets('a service without the capability shows an unavailable message', (
    tester,
  ) async {
    await _pump(tester, 'narrate', service: _BareService());
    expect(find.byKey(InspectorInteractionsTab.unavailableKey), findsOneWidget);
  });
}
