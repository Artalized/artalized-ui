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

// REQ-UI-136: the workbench shows one page at a time. Drives the rendered
// affordances (rail, sidebar, breadcrumbs, palette, keyboard, mouse) of the real
// offline demo composition -- the `Demo*ApiService` set `buildDemoApp()` wires,
// resuming into Demo Project -- so the assertions describe what a demo
// walkthrough shows. Every route out of a dirty editor is in
// test/leave_editor_test.dart.

import 'dart:convert';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

const _wide = Size(1280, 800);
const _phone = Size(390, 844);

// Two seeded runs of one pipeline (runs #1 and #2 of the demo seed).
const _firstRunId = 'demo-run-12345678';
const _secondRunId = 'demo-run-87654321';

Widget _demoApp() => ArtalizedApp(
  authClient: DemoAuthClient(),
  httpClient: DemoHttpClient(),
  projectApiService: DemoProjectApiService(),
  pipelineApiService: DemoPipelineApiService(),
  pipelineLauncherApiService: DemoPipelineLauncherApiService(),
  editorApiService: DemoPipelineEditorApiService(),
  monitorServiceFactory: (_, _) => DemoPipelineMonitorApiService(),
  pipelineOverviewApiServiceFactory: () => DemoPipelineOverviewApiService(),
  runningPipelinesApiServiceFactory: () => DemoRunningPipelinesApiService(),
  packsApiServiceFactory: () => DemoPacksApiService(),
  incidentsApiServiceFactory: () => DemoIncidentsApiService(),
  lastActiveProjectPreferences: DemoLastActiveProjectPreferences(),
  testRunnerApiService: DemoTestRunnerApiService(),
);

/// Launches the demo and signs in; called again it is a relaunch.
Future<void> _launch(WidgetTester tester, {Size size = _wide}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await tester.pumpWidget(_demoApp());
  await _waitFor(tester, find.byKey(LoginScreen.loginButtonKey));
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await _waitFor(tester, find.byType(WorkbenchShortcutScope));
  await _pumpFor(tester);
}

// Not `pumpAndSettle` anywhere: the demo ticker keeps rebuilding the shell.
Future<void> _pumpFor(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

Future<void> _waitFor(WidgetTester tester, Finder finder) => pumpUntil(
  tester,
  () => finder.evaluate().isNotEmpty,
  description: '$finder',
  timeout: const Duration(seconds: 20),
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await _waitFor(tester, finder);
  await tester.ensureVisible(finder.first);
  await tester.pump();
  await tester.tap(finder.first);
  await _pumpFor(tester);
}

Future<void> _altArrow(WidgetTester tester, LogicalKeyboardKey arrow) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
  await tester.sendKeyEvent(arrow);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
  await _pumpFor(tester);
}

Future<void> _mouseButton(WidgetTester tester, int button) async {
  final gesture = await tester.startGesture(
    tester.getCenter(find.byKey(WorkbenchShell.statusBarSlotKey)),
    kind: PointerDeviceKind.mouse,
    buttons: button,
  );
  await gesture.up();
  await _pumpFor(tester);
}

Future<void> _openRunFromRunsList(WidgetTester tester, String runId) async {
  await _tap(tester, find.byKey(WorkbenchRail.runsKey));
  await _tap(tester, find.byKey(WorkbenchRunsDocument.rowKey(runId)));
}

String? _runOnScreen(WidgetTester tester) => pagesOf(tester).activePage?.runId;

/// What the last breadcrumb reads.
String _lastCrumb(WidgetTester tester, Key key) => tester
    .widget<Text>(
      find.descendant(of: find.byKey(key), matching: find.byType(Text)),
    )
    .data!;

void _expectNoTabStrip() {
  expect(
    find.byWidgetPredicate((widget) {
      final key = widget.key;
      return key is ValueKey<String> &&
          key.value.startsWith('workbench-tab-');
    }),
    findsNothing,
  );
  expect(find.byTooltip('Close tab'), findsNothing);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('the rail, the sidebar, the Runs page and the Overview open '
      'pages in place, and the breadcrumbs say where the user is', (
    tester,
  ) async {
    await _launch(tester);
    _expectNoTabStrip();

    await _tap(tester, find.byKey(WorkbenchRail.incidentsKey));
    expect(
      _lastCrumb(tester, WorkbenchBreadcrumbs.surfaceCrumbKey),
      'Incidents',
    );

    // A run from the sidebar replaces it.
    final sidebarRow = find.descendant(
      of: find.byType(WorkbenchSidebar),
      matching: find.byType(WorkbenchRunRow),
    );
    await _tap(tester, sidebarRow);
    expect(find.byType(PipelineMonitorScreen), findsOneWidget);
    expect(find.byType(IncidentsScreen), findsNothing);
    _expectNoTabStrip();

    // Two runs of one pipeline, one after the other, told apart by number.
    await _openRunFromRunsList(tester, _firstRunId);
    expect(find.byType(PipelineMonitorScreen), findsOneWidget);
    final first = _lastCrumb(tester, WorkbenchBreadcrumbs.runCrumbKey);
    await _openRunFromRunsList(tester, _secondRunId);
    expect(find.byType(PipelineMonitorScreen), findsOneWidget);
    final second = _lastCrumb(tester, WorkbenchBreadcrumbs.runCrumbKey);
    expect((first, second), ('#1', '#2'));
    _expectNoTabStrip();

    // The pipeline crumb opens its editor in place, the project crumb the
    // Overview, and an Overview row the editor again.
    await _tap(tester, find.byKey(WorkbenchBreadcrumbs.pipelineCrumbKey));
    expect(find.byType(PipelineEditorScreen), findsOneWidget);
    expect(find.byType(PipelineMonitorScreen), findsNothing);
    await _tap(tester, find.byKey(WorkbenchBreadcrumbs.projectCrumbKey));
    expect(find.byKey(ProjectOverviewTab.rootKey), findsOneWidget);
    expect(find.byType(PipelineEditorScreen), findsNothing);
    await _tap(tester, find.byKey(const ValueKey('available-demo-pipeline')));
    expect(find.byType(PipelineEditorScreen), findsOneWidget);
    _expectNoTabStrip();
  });

  testWidgets('keyboard and mouse walk the pages visited, with no back arrow', (
    tester,
  ) async {
    await _launch(tester);
    await _openRunFromRunsList(tester, _firstRunId);
    await _openRunFromRunsList(tester, _secondRunId);

    await _altArrow(tester, LogicalKeyboardKey.arrowLeft);
    expect(pagesOf(tester).activeDestination, WorkbenchDestination.runs);
    await _altArrow(tester, LogicalKeyboardKey.arrowLeft);
    expect(_runOnScreen(tester), _firstRunId);
    await _altArrow(tester, LogicalKeyboardKey.arrowRight);
    await _altArrow(tester, LogicalKeyboardKey.arrowRight);
    expect(_runOnScreen(tester), _secondRunId);

    await _mouseButton(tester, kBackMouseButton);
    await _mouseButton(tester, kBackMouseButton);
    expect(_runOnScreen(tester), _firstRunId);
    await _mouseButton(tester, kForwardMouseButton);
    expect(pagesOf(tester).activeDestination, WorkbenchDestination.runs);

    expect(find.byType(BackButton), findsNothing);
  });

  testWidgets('leaving an edited pipeline asks to save, discard or stay', (
    tester,
  ) async {
    await _launch(tester);
    await _tap(tester, find.byKey(const ValueKey('available-demo-pipeline')));
    await _tap(tester, find.byKey(PipelineEditorScreen.addNodeButtonKey));
    await _tap(tester, find.widgetWithText(ListTile, 'Agent'));
    expect(find.byKey(WorkbenchBreadcrumbs.unsavedMarkerKey), findsOneWidget);

    await _tap(tester, find.byKey(WorkbenchRail.runsKey));
    expect(find.byKey(UnsavedChangesDialog.dialogKey), findsOneWidget);
    await _tap(tester, find.byKey(UnsavedChangesDialog.stayKey));
    expect(find.byType(PipelineEditorScreen), findsOneWidget);
    expect(find.byKey(WorkbenchBreadcrumbs.unsavedMarkerKey), findsOneWidget);

    await _altArrow(tester, LogicalKeyboardKey.arrowLeft);
    expect(find.byKey(UnsavedChangesDialog.dialogKey), findsOneWidget);
    await _tap(tester, find.byKey(UnsavedChangesDialog.discardKey));
    expect(pagesOf(tester).activeDestination, WorkbenchDestination.overview);
  });

  testWidgets('a palette run and an incident open their run in place', (
    tester,
  ) async {
    await _launch(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await _waitFor(tester, find.byKey(CommandPalette.dialogKey));
    await tester.enterText(
      find.byKey(CommandPalette.searchFieldKey),
      'tab',
    );
    await _pumpFor(tester);
    expect(find.textContaining('Close tab'), findsNothing);
    await tester.enterText(find.byKey(CommandPalette.searchFieldKey), '#');
    await _tap(tester, find.byKey(CommandPalette.rowKey('run:$_firstRunId')));
    expect(_runOnScreen(tester), _firstRunId);

    await _tap(tester, find.byKey(WorkbenchRail.incidentsKey));
    await _tap(
      tester,
      find.byWidgetPredicate((widget) {
        final key = widget.key;
        return key is ValueKey<String> &&
            RegExp(r'^incidents-row-\d+$').hasMatch(key.value);
      }),
    );
    expect(find.byType(PipelineMonitorScreen), findsOneWidget);
    expect(pagesOf(tester).activePage?.nodeId, isNotNull);
  });

  testWidgets('a relaunch restores the run last open and its selected node', (
    tester,
  ) async {
    await _launch(tester);
    await _openRunFromRunsList(tester, _firstRunId);
    await _waitFor(tester, find.byType(DagNodeWidget));
    await _tap(tester, find.byKey(CanvasDagRenderer.fitToViewKey));
    // Fit-to-view anchors the graph at its start, so the first node is in view.
    await tester.tap(find.byType(DagNodeWidget).first);
    await pumpUntil(
      tester,
      () => pagesOf(tester).activePage?.nodeId != null,
      description: 'the node selection',
    );
    final nodeId = pagesOf(tester).activePage!.nodeId;

    await _launch(tester);
    expect(_runOnScreen(tester), _firstRunId);
    expect(pagesOf(tester).activePage?.nodeId, nodeId);
    await _waitFor(tester, find.byKey(PipelineMonitorScreen.nodeDetailViewKey));
    await _pumpFor(tester);
    expect(pagesOf(tester).activePage?.nodeId, nodeId);
  });

  testWidgets('tabs saved by an older build are ignored', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'workbench/demo-project': jsonEncode(<String, dynamic>{
        'openTabs': [
          {
            'id': 'runMonitor:$_firstRunId',
            'kind': 'runMonitor',
            'title': 'development',
            'pipelineId': 'demo-pipeline',
            'runId': _firstRunId,
            'pinned': true,
          },
        ],
        'activeTabId': 'runMonitor:$_firstRunId',
      }),
    });
    await _launch(tester);
    expect(pagesOf(tester).activeDestination, WorkbenchDestination.overview);
    expect(pagesOf(tester).canGoBack, isFalse);
    _expectNoTabStrip();
  });

  testWidgets('a reply typed but not sent is there when the run is opened '
      'again', (tester) async {
    await _launch(tester);
    final needsYou = find.byWidgetPredicate((widget) {
      final key = widget.key;
      return key is ValueKey<String> &&
          key.value.startsWith('workbench-sidebar-needs-you-row-$_firstRunId');
    });
    await _tap(tester, needsYou);
    final input = find.byKey(NodeThreadView.inputFieldKey);
    await _waitFor(tester, input);
    await tester.enterText(input, 'half an answer');
    await _pumpFor(tester);

    await _tap(tester, find.byKey(WorkbenchRail.packsKey));
    expect(find.byType(PipelineMonitorScreen), findsNothing);
    await _tap(tester, needsYou);
    await _waitFor(tester, input);
    expect(
      tester.widget<TextField>(input).controller?.text,
      'half an answer',
    );
  });

  testWidgets('the phone follows the same pages', (tester) async {
    await _launch(tester, size: _phone);
    _expectNoTabStrip();
    await _tap(tester, find.byKey(CompactShell.destinationKey('runs')));
    expect(pagesOf(tester).activeDestination, WorkbenchDestination.runs);

    openRunMonitorPage(
      pagesOf(tester),
      pipeline: const Pipeline(
        id: 'demo-pipeline',
        pipelineConfig: '',
        status: 'registered',
      ),
      runId: _firstRunId,
    );
    await _waitFor(tester, find.byType(PipelineMonitorScreen));
    _expectNoTabStrip();

    await _tap(tester, find.byKey(CompactContentHost.closeButtonKey));
    expect(pagesOf(tester).activeDestination, WorkbenchDestination.runs);
    expect(find.byType(PipelineMonitorScreen), findsNothing);
    expect(find.byType(BackButton), findsNothing);

    // Widening shows the page the phone was on.
    tester.view.physicalSize = _wide;
    await _pumpFor(tester);
    expect(find.byType(WorkbenchRunsDocument), findsOneWidget);
  });
}
