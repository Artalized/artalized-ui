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

// REQ-UI-128 AC-001: rail destinations replace the main view, wherever they are
// selected from. Runs and editors opening in place, and what a relaunch
// restores, are REQ-UI-136 (req_ui_136_test.dart). Every case drives the
// rendered affordances (rail, breadcrumbs, command palette) of the
// real offline demo composition -- the same `Demo*ApiService` set
// `buildDemoApp()` wires, resuming straight into Demo Project -- so the
// assertions describe what the demo walkthrough in doc/demo.md shows.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/pump_helpers.dart';

const _testActivityPhase = Duration(milliseconds: 250);

Widget _demoApp() {
  return ArtalizedApp(
    authClient: DemoAuthClient(),
    httpClient: DemoHttpClient(),
    projectApiService: DemoProjectApiService(),
    pipelineApiService: DemoPipelineApiService(),
    pipelineLauncherApiService: DemoPipelineLauncherApiService(),
    editorApiService: DemoPipelineEditorApiService(),
    monitorServiceFactory: (_, _) => DemoPipelineMonitorApiService(),
    pipelineOverviewApiServiceFactory: () => DemoPipelineOverviewApiService(),
    runningPipelinesApiServiceFactory: () =>
        DemoRunningPipelinesApiService(activityPhase: _testActivityPhase),
    packsApiServiceFactory: () => DemoPacksApiService(),
    incidentsApiServiceFactory: () => DemoIncidentsApiService(),
    lastActiveProjectPreferences: DemoLastActiveProjectPreferences(),
    testRunnerApiService: DemoTestRunnerApiService(),
  );
}

Future<void> _signIntoDemoProject(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1280, 800);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await tester.pumpWidget(_demoApp());
  await pumpUntil(
    tester,
    () => find.byKey(LoginScreen.loginButtonKey).evaluate().isNotEmpty,
    description: 'demo login screen',
  );
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await pumpUntil(
    tester,
    () => find.byType(WorkbenchSidebar).evaluate().isNotEmpty,
    description: 'Demo Project workbench after demo login',
  );
}

/// Taps [finder] and pumps until [ready] holds. Not `pumpAndSettle`: the
/// demo ticker rebuilds the shell every [_testActivityPhase], so the tree
/// never settles.
Future<void> _tapUntil(
  WidgetTester tester,
  Finder finder,
  bool Function() ready, {
  required String description,
}) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await pumpUntil(tester, ready, description: description);
}

WorkbenchPageController _pageController(WidgetTester tester) => tester
    .element(find.byType(WorkbenchPageHost))
    .read<WorkbenchPageController>();

WorkbenchDestination? _activeDestination(WidgetTester tester) =>
    _pageController(tester).activeDestination;

// The rail's destination order: Projects comes first.
const _railOrder = <String>[
  'Projects',
  'Overview',
  'Runs',
  'Incidents',
  'Packs',
  'Threads',
  'Settings',
];

/// The rail destination the NavigationRail marks selected, by label (the
/// rail is icon-only below the expanded breakpoint, so the index is read).
String? _railSelectedLabel(WidgetTester tester) {
  final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
  final index = rail.selectedIndex;
  return index == null ? null : _railOrder[index];
}

Future<void> _selectRailDestination(
  WidgetTester tester,
  Key railKey,
  bool Function() ready, {
  required String description,
}) => _tapUntil(
  tester,
  find.byKey(railKey),
  ready,
  description: description,
);

bool _runsListShown() =>
    find.byKey(WorkbenchRunsDocument.listKey).evaluate().isNotEmpty;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'AC-001: the project lands on the Overview destination; '
    'every rail destination replaces the main view and the rail marks it active',
    (tester) async {
      await _signIntoDemoProject(tester);

      expect(find.byKey(ProjectOverviewTab.rootKey), findsOneWidget);
      expect(_activeDestination(tester), WorkbenchDestination.overview);
      expect(_railSelectedLabel(tester), 'Overview');
      expect(_pageController(tester).activePage, isNull);

      await _selectRailDestination(
        tester,
        WorkbenchRail.runsKey,
        _runsListShown,
        description: 'Runs destination',
      );
      expect(_activeDestination(tester), WorkbenchDestination.runs);
      expect(_railSelectedLabel(tester), 'Runs');
      expect(find.byKey(ProjectOverviewTab.rootKey), findsNothing);

      await _selectRailDestination(
        tester,
        WorkbenchRail.incidentsKey,
        () => _activeDestination(tester) == WorkbenchDestination.incidents,
        description: 'Incidents destination',
      );
      expect(_railSelectedLabel(tester), 'Incidents');

      await _selectRailDestination(
        tester,
        WorkbenchRail.packsKey,
        () => find.byType(PacksScreen).evaluate().isNotEmpty,
        description: 'Packs destination',
      );
      expect(_railSelectedLabel(tester), 'Packs');

      await _selectRailDestination(
        tester,
        WorkbenchRail.threadsKey,
        () => _activeDestination(tester) == WorkbenchDestination.threads,
        description: 'Threads destination',
      );
      expect(_railSelectedLabel(tester), 'Threads');

      await _selectRailDestination(
        tester,
        WorkbenchRail.settingsKey,
        () => find.byType(SettingsScreen).evaluate().isNotEmpty,
        description: 'Settings destination',
      );
      expect(_railSelectedLabel(tester), 'Settings');

      await _selectRailDestination(
        tester,
        WorkbenchRail.overviewKey,
        () => find.byKey(ProjectOverviewTab.rootKey).evaluate().isNotEmpty,
        description: 'Overview destination',
      );
      expect(_railSelectedLabel(tester), 'Overview');
    },
  );

  testWidgets(
    'AC-001: the breadcrumb project crumb and the command palette select a '
    'destination the same way the rail does',
    (tester) async {
      await _signIntoDemoProject(tester);

      await _selectRailDestination(
        tester,
        WorkbenchRail.packsKey,
        () => find.byType(PacksScreen).evaluate().isNotEmpty,
        description: 'Packs destination',
      );

      // The project crumb returns to the Overview destination.
      await _tapUntil(
        tester,
        find.byKey(WorkbenchBreadcrumbs.projectCrumbKey),
        () => find.byKey(ProjectOverviewTab.rootKey).evaluate().isNotEmpty,
        description: 'Overview after the project crumb',
      );
      expect(_activeDestination(tester), WorkbenchDestination.overview);

      // Ctrl+K, then the Incidents action.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await pumpUntil(
        tester,
        () => find.byKey(CommandPalette.dialogKey).evaluate().isNotEmpty,
        description: 'command palette',
      );
      final incidentsRow = find.byKey(
        CommandPalette.rowKey('action:openIncidents'),
      );
      await pumpUntil(
        tester,
        () => incidentsRow.evaluate().isNotEmpty,
        description: 'palette Incidents action',
      );
      await tester.tap(incidentsRow);
      await pumpUntil(
        tester,
        () => _activeDestination(tester) == WorkbenchDestination.incidents,
        description: 'Incidents destination after the palette action',
      );
      expect(_railSelectedLabel(tester), 'Incidents');
    },
  );
}
