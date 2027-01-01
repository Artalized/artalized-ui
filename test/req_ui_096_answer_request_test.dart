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
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:artalized_ui/src/screens/monitor/monitor_cockpit_body.dart';

import 'support/req_ui_096_fakes.dart';

// REQ-UI-096 AC2/AC3 groundwork: `PipelineMonitorController.requestAnswer`
// selects the waiting node, centres it on the canvas, puts the inspector on
// its Thread tab and focuses the reply input. Each case starts from a state
// where one of those surfaces does not exist yet, or shows something else,
// when the request is made -- the ordering the prior attempt kept regressing
// on.

Future<PipelineMonitorController> _readyController(
  FakeWaitingMonitorService service,
) async {
  final controller = PipelineMonitorController(
    service: service,
    projectId: 'proj-1',
    pipelineId: 'pipe-1',
  );
  await controller.initialize();
  return controller;
}

void _expectAnswerLanded(WidgetTester tester, PipelineMonitorController controller) {
  expect(controller.selectedNodeId, waitingNodeId);
  final tabBar = tester.widget<TabBar>(find.byType(TabBar));
  expect(
    MonitorInspector.tabNames[tabBar.controller!.index],
    'Thread',
    reason: 'the inspector must show the reply composer',
  );
  expect(find.byKey(NodeThreadView.inputFieldKey), findsOneWidget);
  expect(replyInputHasFocus(tester), isTrue, reason: 'reply input must hold focus');
  final nodeCenter = tester.getCenter(find.byKey(DagNodeWidget.nodeKey(waitingNodeId)));
  expect(
    (nodeCenter - canvasViewportCenter(tester)).distance,
    lessThan(2.0),
    reason: 'the waiting node must be centred on the canvas',
  );
}

void main() {
  testWidgets('desktop: no node selected yet -- inspector, Thread tab and '
      'composer all mount after the request', (tester) async {
    await setSurface(tester, const Size(1400, 900));
    final service = FakeWaitingMonitorService();
    final controller = await _readyController(service);
    addTearDown(controller.dispose);
    await tester.pumpWidget(cockpitHost(controller, service));
    await tester.pumpAndSettle();
    expect(find.byType(MonitorInspector), findsNothing);

    controller.requestAnswer(waitingNodeId);
    await tester.pumpAndSettle();

    _expectAnswerLanded(tester, controller);
  });

  testWidgets('desktop: inspector already open on another node and on the '
      'Output tab -- switches node and tab, then focuses', (tester) async {
    await setSurface(tester, const Size(1400, 900));
    final service = FakeWaitingMonitorService();
    final controller = await _readyController(service);
    addTearDown(controller.dispose);
    await tester.pumpWidget(cockpitHost(controller, service));
    await tester.pumpAndSettle();

    controller.selectNode('build');
    await tester.pumpAndSettle();
    final tabBar = tester.widget<TabBar>(find.byType(TabBar));
    expect(MonitorInspector.tabNames[tabBar.controller!.index], 'Output');

    controller.requestAnswer(waitingNodeId);
    await tester.pumpAndSettle();

    _expectAnswerLanded(tester, controller);
  });

  testWidgets('desktop: the waiting node is already selected but the user '
      'moved to Overview and focus is elsewhere -- Answer again re-lands', (
    tester,
  ) async {
    await setSurface(tester, const Size(1400, 900));
    final service = FakeWaitingMonitorService();
    final controller = await _readyController(service);
    addTearDown(controller.dispose);
    await tester.pumpWidget(cockpitHost(controller, service));
    await tester.pumpAndSettle();

    controller.requestAnswer(waitingNodeId);
    await tester.pumpAndSettle();
    // The inspector opens at a third of the body, so a tab can sit scrolled
    // out of the tab bar's view; bring it in before tapping it.
    await tester.ensureVisible(
      find.byKey(MonitorInspector.tabKey('Overview')),
    );
    await tester.tap(find.byKey(MonitorInspector.tabKey('Overview')));
    await tester.pumpAndSettle();
    expect(replyInputHasFocus(tester), isFalse);

    controller.requestAnswer(waitingNodeId);
    await tester.pumpAndSettle();

    _expectAnswerLanded(tester, controller);
  });

  testWidgets('medium width: the closed inspector sheet opens on Thread with '
      'the input focused', (tester) async {
    await setSurface(tester, const Size(900, 800));
    final service = FakeWaitingMonitorService();
    final controller = await _readyController(service);
    addTearDown(controller.dispose);
    await tester.pumpWidget(cockpitHost(controller, service));
    await tester.pumpAndSettle();
    expect(find.byKey(MonitorCockpitBody.inspectorSheetKey), findsNothing);

    controller.requestAnswer(waitingNodeId);
    await tester.pumpAndSettle();

    expect(find.byKey(MonitorCockpitBody.inspectorSheetKey), findsOneWidget);
    _expectAnswerLanded(tester, controller);
  });

  testWidgets('selecting another node drops a pending answer request', (
    tester,
  ) async {
    final service = FakeWaitingMonitorService();
    final controller = await _readyController(service);
    addTearDown(controller.dispose);

    controller.requestAnswer(waitingNodeId);
    expect(controller.answerRequest?.nodeId, waitingNodeId);
    controller.selectNode('build');
    expect(controller.answerRequest, isNull);
  });
}
