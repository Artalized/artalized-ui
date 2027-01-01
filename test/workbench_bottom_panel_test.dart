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

import 'package:artalized_ui/src/shell/workbench_bottom_panel.dart';
import 'package:artalized_ui/src/shell/workbench_bottom_panel_controller.dart';
import 'package:artalized_ui/src/shell/workbench_preferences.dart';
import 'package:artalized_ui/src/shell/workbench_page.dart';
import 'package:artalized_ui/src/shell/workbench_page_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _contentTab = WorkbenchPage(
  id: 'content-tab',
  kind: WorkbenchPageKind.runMonitor,
  title: 'Content tab',
);
const _plainTab = WorkbenchPage(
  id: 'plain-tab',
  kind: WorkbenchPageKind.pipelineEditor,
  title: 'Plain tab',
);

void main() {
  late WorkbenchPageController pageController;
  late WorkbenchBottomPanelController panelController;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    pageController = WorkbenchPageController(
      projectId: 'proj-1',
      preferences: WorkbenchPreferences(),
    );
    panelController = WorkbenchBottomPanelController();
    pageController.open(_contentTab);
    pageController.open(_plainTab);
  });

  tearDown(() {
    pageController.dispose();
    panelController.dispose();
  });

  Future<void> pumpPanel(WidgetTester tester, {bool collapsed = true}) =>
      tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<WorkbenchPageController>.value(
          value: pageController,
        ),
        ChangeNotifierProvider<WorkbenchBottomPanelController>.value(
          value: panelController,
        ),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              const Expanded(child: SizedBox()),
              WorkbenchBottomPanel(
                height: 200,
                collapsed: collapsed,
                minHeight: 80,
                maxHeight: 400,
                onHeightChanged: (_) {},
                onHeightCommitted: (_) {},
                onCollapsedToggle: () {},
              ),
            ],
          ),
        ),
      ),
    ),
  );

  testWidgets('collapsed with no registered content renders no bar', (
    tester,
  ) async {
    await pumpPanel(tester);

    expect(find.byKey(WorkbenchBottomPanel.expandToggleKey), findsNothing);
    expect(find.text('Bottom panel'), findsNothing);
    expect(
      tester.getSize(find.byKey(WorkbenchBottomPanel.absentKey)).height,
      0,
    );
  });

  testWidgets('collapsed edge bar appears only on tabs with content', (
    tester,
  ) async {
    await pumpPanel(tester);
    panelController.register(
      _contentTab.id,
      title: 'Run output',
      panes: [
        WorkbenchBottomPanelPane(
          id: 'output',
          label: 'Output',
          builder: (_) => const SizedBox(),
        ),
      ],
    );
    pageController.open(_contentTab);
    await tester.pump();

    expect(find.byKey(WorkbenchBottomPanel.expandToggleKey), findsOneWidget);
    expect(find.text('Output'), findsOneWidget);

    pageController.open(_plainTab);
    await tester.pump();

    expect(find.byKey(WorkbenchBottomPanel.expandToggleKey), findsNothing);
    expect(find.byKey(WorkbenchBottomPanel.absentKey), findsOneWidget);
  });

  testWidgets('expanded with no registered content renders no panel '
      '(bug-006)', (tester) async {
    await pumpPanel(tester, collapsed: false);

    expect(find.byKey(WorkbenchBottomPanel.absentKey), findsOneWidget);
    expect(find.byKey(WorkbenchBottomPanel.headerKey), findsNothing);
    expect(find.byKey(WorkbenchBottomPanel.splitterKey), findsNothing);
    expect(find.text('Bottom panel'), findsNothing);

    panelController.register(
      _plainTab.id,
      title: 'Run output',
      panes: [
        WorkbenchBottomPanelPane(
          id: 'output',
          label: 'Output',
          builder: (_) => const SizedBox(),
        ),
      ],
    );
    await tester.pump();

    expect(find.byKey(WorkbenchBottomPanel.headerKey), findsOneWidget);
    expect(find.byKey(WorkbenchBottomPanel.absentKey), findsNothing);
  });

  group('requestOpenPane (REQ-UI-129 AC-002)', () {
    void registerTwoPanes() => panelController.register(
      _contentTab.id,
      title: 'Run output',
      panes: [
        WorkbenchBottomPanelPane(
          id: 'run-log',
          label: 'Run log',
          builder: (_) => const SizedBox(),
        ),
        WorkbenchBottomPanelPane(
          id: 'threads',
          label: 'All threads',
          builder: (_) => const SizedBox(),
        ),
      ],
    );

    test('selects the pane and leaves one open request to consume', () {
      registerTwoPanes();

      panelController.requestOpenPane(_contentTab.id, 'threads');

      expect(panelController.selectedPaneFor(_contentTab.id), 'threads');
      expect(panelController.consumeOpenRequest(), isTrue);
      expect(panelController.consumeOpenRequest(), isFalse);
    });

    test('asks again when the pane is already selected', () {
      registerTwoPanes();
      panelController.selectPane(_contentTab.id, 'threads');
      var notifications = 0;
      panelController.addListener(() => notifications++);

      panelController.requestOpenPane(_contentTab.id, 'threads');

      expect(notifications, 1);
      expect(panelController.consumeOpenRequest(), isTrue);
    });

    test('ignores a tab or pane that is not registered', () {
      registerTwoPanes();

      panelController.requestOpenPane('unknown-tab', 'threads');
      panelController.requestOpenPane(_contentTab.id, 'unknown-pane');

      expect(panelController.consumeOpenRequest(), isFalse);
      expect(panelController.selectedPaneFor(_contentTab.id), 'run-log');
    });
  });
}
