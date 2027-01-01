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

// REQ-UI-082 task-10: shared shell-navigation steps for the integration
// suite. Launch opens the persistent `WorkbenchShell` on a project directly
// (REQ-UI-120: recorded project, else home, else first listed); reaching any
// page requires an explicit rail or sidebar action first, and switching
// to another project goes through the sidebar switcher. Routing every
// test through these helpers, rather than open-coding the taps in each file, means a future
// shell change (a renamed key, a different destination order) is a
// one-file fix instead of a forty-file one.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'pump_helpers.dart';

/// Waits for the workbench to be on stage. Launch (REQ-UI-120) opens the
/// recorded project, else the home project, else the first listed one, so
/// the shell is what a signed-in session lands on.
Future<void> waitForWorkbench(WidgetTester tester) async {
  await pumpUntil(
    tester,
    () => find.byType(WorkbenchShell).evaluate().isNotEmpty,
    description: 'the workbench shell',
    timeout: const Duration(seconds: 30),
  );
  await tester.pumpAndSettle();
}

/// Switches the workbench to [projectId] through the sidebar switcher
/// (REQ-UI-135: the rail's Projects button opens the Projects page instead).
Future<void> switchProjectFromSidebar(
  WidgetTester tester,
  String projectId,
) async {
  await tester.tap(find.byKey(WorkbenchSidebar.switcherKey));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(WorkbenchSidebar.switcherItemKey(projectId)));
  await tester.pumpAndSettle();
}

/// Opens the Projects page from the rail.
Future<void> openProjectsPage(WidgetTester tester) =>
    openRailDestination(tester, WorkbenchRail.projectsKey);

/// Waits for the workbench and, when [projectName] is given and is not the
/// project launch opened, switches to it through the sidebar switcher.
/// Then opens the rail's Overview destination, landing on `ProjectOverviewTab`.
Future<void> openProjectInShell(
  WidgetTester tester, {
  String? projectName,
}) async {
  await waitForWorkbench(tester);
  if (projectName != null) {
    final currentProject = tester
        .element(find.byType(WorkbenchPageHost))
        .read<Project>();
    if (currentProject.name != projectName) {
      await tester.tap(find.byKey(WorkbenchSidebar.switcherKey));
      await tester.pumpAndSettle();
      final menuItem = find.ancestor(
        of: find.text(projectName),
        matching: find.byWidgetPredicate((widget) {
          final key = widget.key;
          return key is ValueKey<String> &&
              key.value.startsWith('workbench-sidebar-switcher-item-');
        }),
      );
      await tester.tap(menuItem.first);
      await tester.pumpAndSettle();
    }
  }
  await openRailDestination(tester, WorkbenchRail.overviewKey);
}

/// Taps a left-rail destination by its `WorkbenchRail` key and settles.
Future<void> openRailDestination(WidgetTester tester, Key key) async {
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

/// Opens [pipelineId]'s editor from the rail's Pipelines
/// destination: opens that destination when its table is not already
/// showing, waits for the pipeline's `PipelinesTable` row to be seeded, and
/// taps it.
Future<void> openPipelineEditor(WidgetTester tester, String pipelineId) async {
  final rowFinder = find.byKey(ValueKey('available-$pipelineId'));
  if (rowFinder.evaluate().isEmpty) {
    await openRailDestination(tester, WorkbenchRail.overviewKey);
  }
  await pumpUntil(
    tester,
    () => rowFinder.evaluate().isNotEmpty,
    description: 'pipelines table row for "$pipelineId"',
  );
  await tester.tap(rowFinder);
  await tester.pumpAndSettle();
}

/// Opens the rail's Runs destination -- the full run list.
Future<void> openRunsPage(WidgetTester tester) async {
  await openRailDestination(tester, WorkbenchRail.runsKey);
}

/// Opens the Runs page, waits for [runId]'s row and taps it to open that
/// run's monitor.
Future<void> openRunFromRunsPage(WidgetTester tester, String runId) async {
  await openRunsPage(tester);
  final rowFinder = find.byKey(WorkbenchRunsDocument.rowKey(runId));
  await pumpUntil(
    tester,
    () => find.byKey(WorkbenchRunsDocument.listKey).evaluate().isNotEmpty,
    description: 'Runs page list',
  );
  // The list is lazy, so a row below the fold has to be scrolled to.
  final list = find.byKey(WorkbenchRunsDocument.listKey);
  for (var i = 0; i < 40 && rowFinder.evaluate().isEmpty; i++) {
    await tester.drag(list, const Offset(0, -240));
    await tester.pumpAndSettle();
  }
  if (rowFinder.evaluate().isEmpty) {
    // The row may sit above the viewport after an earlier scroll.
    for (var i = 0; i < 40 && rowFinder.evaluate().isEmpty; i++) {
      await tester.drag(list, const Offset(0, 240));
      await tester.pumpAndSettle();
    }
  }
  // Centre the row: aligned to an edge it can sit under the list header or
  // the status bar and miss the tap.
  await Scrollable.ensureVisible(
    tester.element(rowFinder),
    alignment: 0.5,
  );
  await tester.pumpAndSettle();
  await tester.tap(rowFinder);
  await tester.pumpAndSettle();
}

/// REQ-UI-087: forces the surface to a 360px-wide compact viewport, pumps
/// [app] and signs in so launch opens the project and the shell mounts as
/// `CompactShell` -- the compact-width equivalent of [openProjectInShell]
/// (which lands on the rail's Pipelines destination, meaningless at compact
/// width where there is no rail). `devicePixelRatio` is pinned alongside
/// `physicalSize` for the same reason task-06's sweep pins it: without it
/// the logical width silently drifts off 360.
Future<void> pumpCompactApp(WidgetTester tester, Widget app) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(app);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await pumpUntil(
    tester,
    () => find.byType(CompactShell).evaluate().isNotEmpty,
    description: 'the compact shell',
    timeout: const Duration(seconds: 30),
  );
  await tester.pumpAndSettle();
  // REQ-UI-111: the phone shell lands on Overview; the compact suites drive
  // the Runs destination, so open it the way a user would.
  await openCompactDestination(tester, 'runs');
}

/// Taps a `CompactShell` bottom-nav destination by name ('overview', 'runs',
/// 'launch', 'incidents' or 'threads') and settles.
Future<void> openCompactDestination(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(CompactShell.destinationKey(name)));
  await tester.pumpAndSettle();
}

/// REQ-UI-086: waits for [runId]'s row to appear in the sidebar's "Runs"
/// section and taps it to open that run's monitor -- the
/// successor to tapping a `ProjectOverviewTab` running tile directly,
/// which task-02 removed. The sidebar is rendered alongside every page, so no destination switch is needed first as
/// long as a project is already open in the shell.
Future<void> openRunMonitorFromSidebar(
  WidgetTester tester,
  String runId,
) async {
  final rowFinder = find.byKey(WorkbenchSidebar.runRowKey(runId));
  await pumpUntil(
    tester,
    () => rowFinder.evaluate().isNotEmpty,
    description: 'sidebar run row for "$runId"',
  );
  await tester.tap(rowFinder);
  await tester.pumpAndSettle();
}

/// Leaves the page shown for the Overview, through the rail. When it is an editor
/// with unsaved changes, answers the question with [answerKey] (Discard by
/// default).
Future<void> leavePage(WidgetTester tester, {Key? answerKey}) async {
  await openRailDestination(tester, WorkbenchRail.overviewKey);
  if (find.byKey(UnsavedChangesDialog.dialogKey).evaluate().isEmpty) return;
  await tester.tap(find.byKey(answerKey ?? UnsavedChangesDialog.discardKey));
  await tester.pumpAndSettle();
}

/// The controller of the workbench on screen.
WorkbenchPageController pagesOf(WidgetTester tester) => tester
    .element(find.byType(WorkbenchShortcutScope))
    .read<WorkbenchPageController>();
