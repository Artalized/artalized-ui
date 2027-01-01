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
import 'package:shared_preferences/shared_preferences.dart';


import 'support/req_ui_096_fakes.dart';

// REQ-UI-096 AC3: opening a run from a Needs-you entry lands with the
// waiting node selected, centred and its reply input focused -- both when
// the run's tab is opened fresh and when it was already open. A run opened
// any other way keeps today's behaviour and never grabs focus.

WorkbenchPageController _tabs() => WorkbenchPageController(
      projectId: fixtureProject.id,
      preferences: WorkbenchPreferences(),
    );

void _expectLanded(WidgetTester tester) {
  final tabBar = tester.widget<TabBar>(find.byType(TabBar));
  expect(MonitorInspector.tabNames[tabBar.controller!.index], 'Thread');
  expect(replyInputHasFocus(tester), isTrue, reason: 'reply input must hold focus');
  final nodeCenter =
      tester.getCenter(find.byKey(DagNodeWidget.nodeKey(waitingNodeId)));
  expect((nodeCenter - canvasViewportCenter(tester)).distance, lessThan(2.0));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('openRunToAnswer opens the tab on the node and leaves one pending '
      'answer for it', () {
    final tabs = _tabs();
    addTearDown(tabs.dispose);

    openRunToAnswer(
      tabs,
      runId: 'run-1',
      pipelineId: 'pipe-1',
      title: 'Pipe',
      nodeId: waitingNodeId,
    );

    expect(tabs.activePage?.id, fixtureTabId);
    expect(tabs.activePage?.nodeId, waitingNodeId);
    expect(tabs.consumeAnswer(fixtureTabId), waitingNodeId);
    expect(tabs.consumeAnswer(fixtureTabId), isNull);
  });

  testWidgets('a freshly opened tab lands answer-focused', (tester) async {
    await setSurface(tester, const Size(1400, 900));
    final tabs = _tabs();
    addTearDown(tabs.dispose);
    openRunToAnswer(
      tabs,
      runId: 'run-1',
      pipelineId: 'pipe-1',
      title: 'Pipe',
      nodeId: waitingNodeId,
    );
    final service = FakeWaitingMonitorService();

    await tester.pumpWidget(monitorTabHost(service, tabs));
    await tester.pumpAndSettle();

    _expectLanded(tester);
  });

  testWidgets('an already-open tab lands answer-focused again', (tester) async {
    await setSurface(tester, const Size(1400, 900));
    final tabs = _tabs();
    addTearDown(tabs.dispose);
    openRunToAnswer(
      tabs,
      runId: 'run-1',
      pipelineId: 'pipe-1',
      title: 'Pipe',
      nodeId: waitingNodeId,
    );
    final service = FakeWaitingMonitorService();
    await tester.pumpWidget(monitorTabHost(service, tabs));
    await tester.pumpAndSettle();

    // The user wanders off: another inspector tab, focus gone.
    // The inspector opens at a third of the body, so a tab can sit scrolled
    // out of the tab bar's view; bring it in before tapping it.
    await tester.ensureVisible(
      find.byKey(MonitorInspector.tabKey('Overview')),
    );
    await tester.tap(find.byKey(MonitorInspector.tabKey('Overview')));
    await tester.pumpAndSettle();
    expect(replyInputHasFocus(tester), isFalse);

    openRunToAnswer(
      tabs,
      runId: 'run-1',
      pipelineId: 'pipe-1',
      title: 'Pipe',
      nodeId: waitingNodeId,
    );
    await tester.pumpAndSettle();

    _expectLanded(tester);
  });

  testWidgets('a run opened on a node without an answer request does not '
      'grab focus', (tester) async {
    await setSurface(tester, const Size(1400, 900));
    final tabs = _tabs();
    addTearDown(tabs.dispose);
    tabs.open(
      WorkbenchPage(
        id: fixtureTabId,
        kind: WorkbenchPageKind.runMonitor,
        title: 'Pipe',
        pipelineId: 'pipe-1',
        runId: 'run-1',
        nodeId: waitingNodeId,
      ),
    );
    final service = FakeWaitingMonitorService();

    await tester.pumpWidget(monitorTabHost(service, tabs));
    await tester.pumpAndSettle();

    expect(find.byKey(NodeThreadView.inputFieldKey), findsOneWidget);
    expect(replyInputHasFocus(tester), isFalse);
  });
}
