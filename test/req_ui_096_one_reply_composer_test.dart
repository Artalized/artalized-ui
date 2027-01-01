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

// REQ-UI-096 AC1: a waiting node has exactly one reply composer on screen at
// desktop width -- the inspector Thread tab. Every bottom-panel pane,
// the All threads pane the chat icon opens included, mentions the wait
// without an input of their own, and its thread links to the inspector
// composer instead.

Future<void> _pumpWaiting(
  WidgetTester tester,
  FakeWaitingMonitorService service,
  WorkbenchPageController tabs,
  WorkbenchBottomPanelController bottomPanel,
) async {
  await setSurface(tester, const Size(1600, 1000));
  await tester.pumpWidget(monitorShellHost(service, tabs, bottomPanel));
  await tester.pumpAndSettle();
  service.emitPending(fixturePendingItem());
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(MonitorRunHeader.answerButtonKey));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('every bottom-panel pane and the open All threads thread leave exactly '
      'one reply input -- the inspector composer', (tester) async {
    final tabs = openFixtureTab();
    addTearDown(tabs.dispose);
    final bottomPanel = WorkbenchBottomPanelController();
    addTearDown(bottomPanel.dispose);
    final service = FakeWaitingMonitorService(threads: const [waitingNodeThread]);
    await _pumpWaiting(tester, service, tabs, bottomPanel);

    // The one composer: conversation + input + Send in the inspector.
    expect(
      find.descendant(
        of: find.byKey(MonitorInspector.tabViewKey('Thread')),
        matching: find.byKey(NodeThreadView.inputFieldKey),
      ),
      findsOneWidget,
    );
    expect(find.byKey(NodeThreadView.sendButtonKey), findsOneWidget);

    // Open the All threads pane on the waiting node's thread.
    await tester.tap(find.byKey(PipelineMonitorScreen.chatIconKey));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(WorkbenchBottomPanel.contentKey),
        matching: find.byKey(ThreadListDrawer.nodeRowKey(waitingNodeId)),
      ),
    );
    await tester.pumpAndSettle();

    final panes = bottomPanel.contentFor(fixtureTabId)!.panes;
    for (final pane in panes) {
      await tester.tap(find.byKey(WorkbenchBottomPanel.paneTabKey(pane.id)));
      await tester.pumpAndSettle();
      final threadsList = find.descendant(
        of: find.byKey(WorkbenchBottomPanel.contentKey),
        matching: find.byKey(ThreadListDrawer.nodeRowKey(waitingNodeId)),
      );
      if (threadsList.evaluate().isNotEmpty) {
        await tester.tap(threadsList);
        await tester.pumpAndSettle();
      }
      expect(
        editableTextCount(),
        1,
        reason: 'pane "${pane.label}" must not add a second reply input',
      );
    }
  });

  testWidgets('the All threads pane shows the waiting thread read-only with an Answer '
      'link that lands on the inspector composer', (tester) async {
    final tabs = openFixtureTab();
    addTearDown(tabs.dispose);
    final bottomPanel = WorkbenchBottomPanelController();
    addTearDown(bottomPanel.dispose);
    final service = FakeWaitingMonitorService(threads: const [waitingNodeThread]);
    await _pumpWaiting(tester, service, tabs, bottomPanel);

    // Move the inspector away from the composer first.
    // The inspector opens at a third of the body, so a tab can sit scrolled
    // out of the tab bar's view; bring it in before tapping it.
    await tester.ensureVisible(
      find.byKey(MonitorInspector.tabKey('Overview')),
    );
    await tester.tap(find.byKey(MonitorInspector.tabKey('Overview')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(PipelineMonitorScreen.chatIconKey));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(WorkbenchBottomPanel.contentKey),
        matching: find.byKey(ThreadListDrawer.nodeRowKey(waitingNodeId)),
      ),
    );
    await tester.pumpAndSettle();

    final pane = find.byKey(WorkbenchBottomPanel.contentKey);
    expect(
      find.descendant(of: pane, matching: find.byKey(NodeThreadView.inputFieldKey)),
      findsNothing,
    );
    final link = find.descendant(
      of: pane,
      matching: find.byKey(NodeThreadView.answerElsewhereKey),
    );
    expect(link, findsOneWidget);

    await tester.tap(link);
    await tester.pumpAndSettle();

    final tabBar = tester.widget<TabBar>(
      find.descendant(
        of: find.byType(MonitorInspector),
        matching: find.byType(TabBar),
      ),
    );
    expect(MonitorInspector.tabNames[tabBar.controller!.index], 'Thread');
    expect(replyInputHasFocus(tester), isTrue);
  });
}
