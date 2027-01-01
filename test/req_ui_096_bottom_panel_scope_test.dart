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

import 'package:artalized_ui/src/screens/monitor/monitor_bottom_panel_panes.dart';

import 'support/req_ui_096_fakes.dart';

// REQ-UI-096 AC5: node-scope content lives in the inspector and run-scope
// content in the bottom panel; no bottom-panel pane shares a name with an
// inspector tab.

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('the bottom panel carries run-scope panes only, registered '
      'without a node selected, none named like an inspector tab', (
    tester,
  ) async {
    await setSurface(tester, const Size(1600, 1000));
    final tabs = openFixtureTab();
    addTearDown(tabs.dispose);
    final bottomPanel = WorkbenchBottomPanelController();
    addTearDown(bottomPanel.dispose);
    final service = FakeWaitingMonitorService();
    await tester.pumpWidget(monitorShellHost(service, tabs, bottomPanel));
    await tester.pumpAndSettle();

    final content = bottomPanel.contentFor(fixtureTabId);
    expect(content, isNotNull, reason: 'run-scope panes need no selected node');
    expect(
      content!.panes.map((pane) => pane.label).toList(),
      ['Run log', 'All incidents', 'All threads', 'Tokens'],
    );

    final inspectorTabs = {
      ...MonitorInspector.tabNames,
      MonitorInspector.interactionsTabName,
    };
    for (final pane in content.panes) {
      expect(inspectorTabs.contains(pane.label), isFalse,
          reason: '"${pane.label}" duplicates an inspector tab name');
    }
  });

  testWidgets('switching the node selection keeps the chosen run-scope pane', (
    tester,
  ) async {
    await setSurface(tester, const Size(1600, 1000));
    final tabs = openFixtureTab();
    addTearDown(tabs.dispose);
    final bottomPanel = WorkbenchBottomPanelController();
    addTearDown(bottomPanel.dispose);
    final service = FakeWaitingMonitorService();
    await tester.pumpWidget(monitorShellHost(service, tabs, bottomPanel));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(WorkbenchBottomPanel.paneTabKey('run-log')));
    await tester.pumpAndSettle();
    expect(find.byKey(RunLogPane.listKey), findsOneWidget);

    await tester.tap(find.byKey(MonitorRunHeader.answerButtonKey));
    await tester.pumpAndSettle();

    expect(bottomPanel.selectedPaneFor(fixtureTabId), 'run-log');
    expect(find.byKey(RunLogPane.listKey), findsOneWidget);
  });
}
