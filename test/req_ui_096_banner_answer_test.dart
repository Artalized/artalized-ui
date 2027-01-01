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
import 'package:artalized_ui/src/screens/monitor/monitor_cockpit_body.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/req_ui_096_fakes.dart';

// REQ-UI-096 AC2: the run header's Waiting-for-you banner carries an Answer
// action that selects the waiting node, centres it on the canvas and focuses
// the reply input -- driven end to end through PipelineMonitorScreen.

const _otherWaitingDag = DagSnapshot(
  runId: 'run-1',
  nodes: [
    DagNode(id: 'root', label: 'Root', kind: DagNodeKind.start, state: DagNodeState.completed),
    DagNode(
      id: 'later',
      label: 'Later gate',
      kind: DagNodeKind.hitl,
      interactive: true,
      state: DagNodeState.hitlNeeded,
    ),
    DagNode(
      id: waitingNodeId,
      label: waitingNodeLabel,
      kind: DagNodeKind.hitl,
      interactive: true,
      state: DagNodeState.hitlNeeded,
    ),
  ],
  edges: [
    DagEdge(source: 'root', target: 'later'),
    DagEdge(source: 'root', target: waitingNodeId),
  ],
);

void _expectLanded(WidgetTester tester, String nodeId) {
  final tabBar = tester.widget<TabBar>(find.byType(TabBar));
  expect(MonitorInspector.tabNames[tabBar.controller!.index], 'Thread');
  expect(replyInputHasFocus(tester), isTrue);
  final nodeCenter = tester.getCenter(find.byKey(DagNodeWidget.nodeKey(nodeId)));
  expect((nodeCenter - canvasViewportCenter(tester)).distance, lessThan(2.0));
}

void main() {
  testWidgets('desktop: Answer selects, centres and focuses the waiting node', (
    tester,
  ) async {
    await setSurface(tester, const Size(1400, 900));
    final service = FakeWaitingMonitorService();
    await tester.pumpWidget(monitorScreenHost(service));
    await tester.pumpAndSettle();
    service.emitPending(fixturePendingItem());
    await tester.pumpAndSettle();

    expect(find.byKey(MonitorRunHeader.answerButtonKey), findsOneWidget);
    expect(find.text('Answer'), findsOneWidget);
    expect(find.byType(MonitorInspector), findsNothing);

    await tester.tap(find.byKey(MonitorRunHeader.answerButtonKey));
    await tester.pumpAndSettle();

    _expectLanded(tester, waitingNodeId);
  });

  testWidgets('Answer targets the longest-waiting pending item when several '
      'nodes wait', (tester) async {
    await setSurface(tester, const Size(1400, 900));
    final service = FakeWaitingMonitorService(dag: _otherWaitingDag);
    await tester.pumpWidget(monitorScreenHost(service));
    await tester.pumpAndSettle();
    service.emitPending(
      HitlPendingItem(
        runId: 'run-1',
        nodeId: 'later',
        nodeRunId: 'nr-later',
        nodeLabel: 'Later gate',
        timestamp: DateTime.now().toUtc().toIso8601String(),
      ),
    );
    service.emitPending(fixturePendingItem());
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(MonitorRunHeader.answerButtonKey));
    await tester.pumpAndSettle();

    _expectLanded(tester, waitingNodeId);
  });

  testWidgets('without a pending item yet, Answer targets the first waiting '
      'node in the graph', (tester) async {
    await setSurface(tester, const Size(1400, 900));
    final service = FakeWaitingMonitorService(dag: _otherWaitingDag);
    await tester.pumpWidget(monitorScreenHost(service));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(MonitorRunHeader.answerButtonKey));
    await tester.pumpAndSettle();

    final tabBar = tester.widget<TabBar>(find.byType(TabBar));
    expect(MonitorInspector.tabNames[tabBar.controller!.index], 'Thread');
    final nodeCenter = tester.getCenter(find.byKey(DagNodeWidget.nodeKey('later')));
    expect((nodeCenter - canvasViewportCenter(tester)).distance, lessThan(2.0));
  });

  testWidgets('phone: Answer pushes the inspector page on Thread with the '
      'input focused', (tester) async {
    await setSurface(tester, const Size(400, 800));
    final service = FakeWaitingMonitorService();
    await tester.pumpWidget(monitorScreenHost(service));
    await tester.pumpAndSettle();
    service.emitPending(fixturePendingItem());
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(MonitorRunHeader.answerButtonKey));
    await tester.pumpAndSettle();

    expect(find.byKey(MonitorCockpitBody.inspectorPageKey), findsOneWidget);
    final tabBar = tester.widget<TabBar>(find.byType(TabBar));
    expect(MonitorInspector.tabNames[tabBar.controller!.index], 'Thread');
    expect(replyInputHasFocus(tester), isTrue);
  });

  testWidgets('low phone: Answer leaves the keyboard closed, so the question '
      'stays in view', (tester) async {
    await setSurface(tester, const Size(400, 640));
    final service = FakeWaitingMonitorService();
    await tester.pumpWidget(monitorScreenHost(service));
    await tester.pumpAndSettle();
    service.emitPending(fixturePendingItem());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(MonitorRunHeader.answerButtonKey));
    await tester.pumpAndSettle();

    expect(find.byKey(MonitorCockpitBody.inspectorPageKey), findsOneWidget);
    expect(replyInputHasFocus(tester), isFalse);
  });

  testWidgets('phone: the inspector title makes room for the keyboard', (
    tester,
  ) async {
    await setSurface(tester, const Size(400, 640));
    final service = FakeWaitingMonitorService();
    await tester.pumpWidget(monitorScreenHost(service));
    await tester.pumpAndSettle();
    service.emitPending(fixturePendingItem());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(MonitorRunHeader.answerButtonKey));
    await tester.pumpAndSettle();
    final back = find.byKey(MonitorCockpitBody.inspectorPageBackKey);
    expect(back, findsOneWidget);
    await tester.tap(find.byKey(NodeThreadView.inputFieldKey));

    tester.view.viewInsets = FakeViewPadding(
      bottom: 420 * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(back, findsNothing);
    expect(replyInputHasFocus(tester), isTrue);

    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(back, findsOneWidget);
  });
}
