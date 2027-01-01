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
// REQ-UI-131: the run monitor draws groups and folded skipped nodes, on the
// canvas and in the list.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/grouped_run_monitor.dart';

// 11 nodes ran in a row; two branches of 30 and 19 nodes were skipped.
final _mostlySkipped = DagSnapshot(
  runId: 'run-1',
  nodes: [
    for (var i = 0; i < 11; i++) groupedNode('ran_$i', DagNodeState.completed),
    for (var i = 0; i < 30; i++) groupedNode('left_$i', DagNodeState.skipped),
    for (var i = 0; i < 19; i++) groupedNode('right_$i', DagNodeState.skipped),
  ],
  edges: [
    for (var i = 1; i < 11; i++)
      DagEdge(source: 'ran_${i - 1}', target: 'ran_$i'),
    const DagEdge(source: 'ran_2', target: 'left_0'),
    for (var i = 1; i < 30; i++)
      DagEdge(source: 'left_${i - 1}', target: 'left_$i'),
    const DagEdge(source: 'left_29', target: 'ran_3'),
    for (var i = 0; i < 19; i++)
      DagEdge(source: i == 0 ? 'ran_6' : 'right_0', target: 'right_$i'),
  ],
);

final _cards = find.byType(DagNodeWidget);
final _markers = find.byWidgetPredicate(
  (widget) => '${widget.key}'.contains('dag-skipped-'),
);

Finder _card(String nodeId) => find.byKey(DagNodeWidget.nodeKey(nodeId));
Finder _group(String name) => find.byKey(DagGroupWidget.groupKey(name));
Finder _within(Finder parent, String text) =>
    find.descendant(of: parent, matching: find.textContaining(text));

void main() {
  testWidgets('the default view draws the 11 nodes that ran and counts the 49 '
      'skipped ones; one control restores all 60 for the session', (
    tester,
  ) async {
    final flags = FeatureFlags();
    await pumpRunMonitor(tester, _mostlySkipped, flags: flags);

    expect(_cards, findsNWidgets(11));
    expect(_markers, findsNWidgets(2));
    final counts = [
      for (final marker in [
        find.byKey(DagSkippedMarkerWidget.markerKey('left_0')),
        find.byKey(DagSkippedMarkerWidget.markerKey('right_0')),
      ])
        int.parse(
          RegExp(r'\d+')
              .firstMatch(
                tester.widget<Text>(_within(marker, 'skipped')).data!,
              )!
              .group(0)!,
        ),
    ];
    expect(counts, [30, 19]);
    expect(
      _within(find.byKey(ShowSkippedControl.controlKey), '49'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(ShowSkippedControl.controlKey));
    await tester.pumpAndSettle();
    expect(_cards, findsNWidgets(60));
    expect(_markers, findsNothing);

    await tester.pumpWidget(const SizedBox());
    await pumpRunMonitor(tester, _mostlySkipped, flags: flags);
    expect(_cards, findsNWidgets(60));

    await tester.tap(find.byKey(ShowSkippedControl.controlKey));
    await tester.pumpAndSettle();
    expect(_cards, findsNWidgets(11));
  });

  testWidgets('a run without skipped nodes has no show-skipped control', (
    tester,
  ) async {
    await pumpRunMonitor(
      tester,
      DagSnapshot(
        runId: 'run-1',
        nodes: [groupedNode('only', DagNodeState.idle)],
        edges: const [],
      ),
    );

    expect(_card('only'), findsOneWidget);
    expect(find.byKey(ShowSkippedControl.controlKey), findsNothing);
  });

  for (final useCanvas in [true, false]) {
    group(useCanvas ? 'on the canvas' : 'in the list', () {
      FeatureFlags flags() => FeatureFlags()..useCanvasRenderer = useCanvas;

      testWidgets('a group is one node until it is opened, and starts open '
          'when it holds activity', (tester) async {
        final (_, service) = await pumpRunMonitor(
          tester,
          groupedRun,
          flags: flags(),
        );

        expect(_within(_group('setup'), 'setup'), findsOneWidget);
        expect(_within(_group('setup'), '2 succeeded'), findsOneWidget);
        expect(_within(_group('setup'), 'Succeeded'), findsOneWidget);
        expect(_card('install'), findsNothing);
        expect(_group('delivery'), findsOneWidget);
        expect(_within(_group('delivery'), 'Running'), findsOneWidget);
        expect(_card('build'), findsOneWidget);
        expect(_group('checks'), findsOneWidget);
        expect(_card('review'), findsOneWidget);
        expect(
          find.byKey(DagSkippedMarkerWidget.markerKey('probe')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        await tester.tap(_group('setup'));
        await tester.pumpAndSettle();
        expect(_card('install'), findsOneWidget);
        expect(_card('configure'), findsOneWidget);

        await tester.tap(_group('setup'));
        await tester.pumpAndSettle();
        expect(_card('install'), findsNothing);

        service.emitState(
          DagNodeStateChange.fromJson(const {
            'run_id': 'run-1',
            'node_run_id': 'nr-install',
            'short_id': 'install',
            'state': 'failed',
            'variable_scope': 'run-1',
          }),
        );
        await tester.pumpAndSettle();
        expect(_card('install'), findsNothing);
        expect(_within(_group('setup'), 'Failed'), findsOneWidget);
        expect(_within(_group('setup'), '1 failed'), findsOneWidget);
      });

      testWidgets('an open group whose nodes are folded outside it says so', (
        tester,
      ) async {
        final (controller, _) = await pumpRunMonitor(
          tester,
          DagSnapshot(
            runId: 'run-1',
            nodes: [
              groupedNode('x', DagNodeState.skipped, group: 'left'),
              groupedNode('y', DagNodeState.skipped, group: 'right'),
              groupedNode('z', DagNodeState.completed, group: 'right'),
            ],
            edges: const [DagEdge(source: 'x', target: 'y')],
            groups: const {'left': null, 'right': null},
          ),
          flags: flags(),
        );
        controller
          ..toggleGroup('left')
          ..toggleGroup('right');
        await tester.pumpAndSettle();

        expect(
          find.byKey(DagGroupWidget.foldedOutsideKey('left')),
          findsOneWidget,
        );
        expect(
          find.byKey(DagGroupWidget.foldedOutsideKey('right')),
          findsNothing,
        );
        expect(_within(_group('left'), '1 skipped'), findsOneWidget);
        expect(
          find.byKey(DagSkippedMarkerWidget.markerKey('x')),
          findsOneWidget,
        );
      });

      testWidgets('a run refused for a parent cycle is drawn', (tester) async {
        final (controller, _) = await pumpRunMonitor(
          tester,
          DagSnapshot(
            runId: 'run-1',
            nodes: [
              groupedNode('first', DagNodeState.idle, group: 'A'),
              groupedNode('second', DagNodeState.idle, group: 'B'),
              groupedNode('third', DagNodeState.idle, group: 'self'),
            ],
            edges: const [DagEdge(source: 'first', target: 'second')],
            groups: const {'A': 'B', 'B': 'A', 'self': 'self'},
          ),
          runStatus: 'failed',
          flags: flags(),
        );
        for (final name in ['A', 'B', 'self']) {
          controller.toggleGroup(name);
        }
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(_group('A'), findsOneWidget);
        expect(_group('B'), findsOneWidget);
        expect(_group('self'), findsOneWidget);
      });
    });
  }

  testWidgets('nested groups in the list fit a phone', (tester) async {
    await pumpRunMonitor(
      tester,
      groupedRun,
      flags: FeatureFlags()..useCanvasRenderer = false,
      size: const Size(360, 2400),
    );

    expect(tester.takeException(), isNull);
    final outer = tester.getRect(_card('build'));
    final inner = tester.getRect(_card('review'));
    expect(inner.left, greaterThan(outer.left));
    expect(inner.right, lessThanOrEqualTo(360));
  });
}
