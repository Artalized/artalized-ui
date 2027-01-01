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

// REQ-UI-099 bug-001..bug-003: the three defects the rejected live demo
// found, each reproduced against the REAL offline demo composition (the
// same `Demo*ApiService` set `buildDemoApp()` wires, resuming straight into
// Demo Project) and driven only through rendered affordances -- the rail,
// the rail's Runs destination, the login button. Follows the
// `req_bug_013_demo_fixtures_test.dart` pattern of injecting a short ticker
// `activityPhase` so the looping demo run is observable within a test's
// patience.

import 'dart:convert';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/pump_helpers.dart';

const _testActivityPhase = Duration(milliseconds: 250);

const _seededRunId = 'demo-run-12345678';
const _tickerRunId = 'demo-run-ticker001';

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

String? _rowStatus(WidgetTester tester, Finder row, String runId) {
  final status = find.descendant(
    of: row,
    matching: find.byKey(WorkbenchRunRow.statusKey(runId)),
  );
  if (status.evaluate().isEmpty) return null;
  return tester.widget<Text>(status.first).data;
}

String? _rowRunNumber(WidgetTester tester, Finder row, String runId) {
  final number = find.descendant(
    of: row,
    matching: find.byKey(WorkbenchRunRow.runNumberKey(runId)),
  );
  if (number.evaluate().isEmpty) return null;
  return tester.widget<Text>(number.first).data;
}

Finder _needsYouRow(String runId) => find.byWidgetPredicate((widget) {
  final key = widget.key;
  return key is ValueKey<String> &&
      key.value.startsWith('workbench-sidebar-needs-you-row-$runId-');
});

Future<void> _openRunsTab(WidgetTester tester) => _tapUntil(
  tester,
  find.byKey(WorkbenchRail.runsKey),
  () => find.byKey(WorkbenchRunsDocument.listKey).evaluate().isNotEmpty,
  description: 'Runs tab list',
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'bug-001 (narrowed by REQ-UI-124 AC-001): a run waiting on a human '
    'reads "Waiting for you" in the sidebar Needs you section and the Runs '
    'tab, and is not repeated under Active runs',
    (tester) async {
      await _signIntoDemoProject(tester);

      final needsYouRow = _needsYouRow(_seededRunId);
      await pumpUntil(
        tester,
        () => needsYouRow.evaluate().isNotEmpty,
        description: 'seeded run in the sidebar Needs you section',
      );

      expect(_rowStatus(tester, needsYouRow, _seededRunId), 'Waiting for you');
      expect(
        find.byKey(WorkbenchSidebar.runRowKey(_seededRunId)),
        findsNothing,
        reason: 'a waiting run is listed under Needs you only',
      );

      await _openRunsTab(tester);
      final tabRow = find.byKey(WorkbenchRunsDocument.rowKey(_seededRunId));
      await pumpUntil(
        tester,
        () => tabRow.evaluate().isNotEmpty,
        description: 'seeded run row in the Runs tab',
      );
      expect(_rowStatus(tester, tabRow, _seededRunId), 'Waiting for you');
    },
  );

  testWidgets(
    'bug-002 (retargeted by REQ-UI-128 AC-005): a session saved with the old '
    'preview slot and a Pipelines tab lands on the Overview',
    (tester) async {
      // The exact shape a pre-REQ-UI-099 session persisted for Demo Project
      // (observed in the live demo's shared_preferences.json).
      SharedPreferences.setMockInitialValues(<String, Object>{
        'workbench/demo-project': jsonEncode(<String, dynamic>{
          'openTabs': [
            {
              'id': 'pipelinesList',
              'kind': 'pipelinesList',
              'title': 'Pipelines',
              'projectId': null,
              'pipelineId': null,
              'runId': null,
              'documentPath': null,
              'nodeId': null,
              'pinned': false,
            },
          ],
          'activeTabId': 'pipelinesList',
          'previewTabId': 'pipelinesList',
        }),
      });
      await _signIntoDemoProject(tester);

      expect(find.byKey(ProjectOverviewTab.rootKey), findsOneWidget);

      await _openRunsTab(tester);
    },
  );

  testWidgets(
    'bug-003: the looping demo run reads as #5 -- never an id fragment -- in '
    'the sidebar, the Runs tab and its toast',
    (tester) async {
      await _signIntoDemoProject(tester);

      final sidebarRow = find.byKey(WorkbenchSidebar.runRowKey(_tickerRunId));
      await pumpUntil(
        tester,
        () => sidebarRow.evaluate().isNotEmpty,
        description: 'ticker run in the sidebar Active runs section',
      );
      expect(_rowRunNumber(tester, sidebarRow, _tickerRunId), '#5');

      await _openRunsTab(tester);
      final tabRow = find.byKey(WorkbenchRunsDocument.rowKey(_tickerRunId));
      await pumpUntil(
        tester,
        () => tabRow.evaluate().isNotEmpty,
        timeout: const Duration(seconds: 10),
        description: 'ticker run row in the Runs tab',
      );
      expect(_rowRunNumber(tester, tabRow, _tickerRunId), '#5');

      // Every other loop ends in `failed`, which always toasts.
      final toast = find.byKey(RunEventToast.toastKeyFor(_tickerRunId));
      await pumpUntil(
        tester,
        () => toast.evaluate().isNotEmpty,
        timeout: const Duration(seconds: 10),
        description: 'a toast for the ticker run',
      );
      expect(
        find.descendant(of: toast.first, matching: find.textContaining('#5')),
        findsOneWidget,
      );
      expect(find.textContaining('icker001'), findsNothing);
    },
  );
}
