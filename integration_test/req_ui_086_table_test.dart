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

// Integration tests for REQ-UI-086 TC-001:
// The pipelines table replaces the three previously stacked
// Available/Running/Recent lists with one filterable, sortable table whose
// rows carry name, pack badge, binding profile, last run and a Run action.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_editor_launch_service.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';

const _project = Project(
  id: 'proj-086-table',
  name: 'Table Project',
  workspacePath: '/tmp/req-ui-086-table',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

// One pack-labelled pipeline (badge-present path), one plain (badge-absent
// path), and one that carries two runs so the last-run cell's "newest wins"
// rule is actually reachable.
const _alpha = Pipeline(
  id: 'alpha',
  pipelineConfig: '.artalized/pipelines/alpha.yaml',
  status: 'registered',
  pack: 'artalized/demo',
);
const _beta = Pipeline(
  id: 'beta',
  pipelineConfig: '.artalized/pipelines/beta.yaml',
  status: 'registered',
);
const _delta = Pipeline(
  id: 'delta',
  pipelineConfig: '.artalized/pipelines/delta.yaml',
  status: 'registered',
);

const _deltaOlderRun = PipelineRun(
  id: 'run-delta-old',
  runNumber: 1,
  branch: 'main',
  status: 'completed',
  startedAt: '2026-01-01T00:00:00Z',
  endedAt: '2026-01-01T00:05:00Z',
);
const _deltaNewerRun = PipelineRun(
  id: 'run-delta-new',
  runNumber: 2,
  branch: 'main',
  status: 'completed',
  startedAt: '2026-01-01T01:00:00Z',
  endedAt: '2026-01-01T01:05:00Z',
);

/// [text] inside the pipelines table only.
Finder _inTable(String text) => find.descendant(
  of: find.byKey(ProjectOverviewTab.availableListKey),
  matching: find.text(text),
);

Widget _harness({
  required FakePipelineOverviewApiService api,
  WorkbenchPageController? pageController,
}) {
  // REQ-UI-070: ProjectOverviewTab also owns an IncidentsController for
  // its nav badge, sourced from these two providers -- none of this file's
  // tests exercise incidents, so bare fakes with nothing seeded are enough
  // to satisfy initState.
  return MultiProvider(
    providers: [
      Provider<PipelineOverviewApiServiceFactory>.value(value: () => api),
      // REQ-UI-111: ProjectOverviewTab reads the shell's controller.
      ChangeNotifierProvider<PipelineOverviewController>(
        create: (_) =>
            PipelineOverviewController(projectId: _project.id, api: api)
              ..initialize(),
      ),
      Provider<EditorLaunchServiceFactory>.value(
        value: () => FakeEditorLaunchService(available: false),
      ),
      Provider<IncidentsApiServiceFactory>.value(
        value: () => FakeIncidentsApiService(),
      ),
      Provider<PipelineApiService>.value(value: FakePipelineApiService()),
      if (pageController != null)
        ChangeNotifierProvider<WorkbenchPageController>.value(
          value: pageController,
        ),
    ],
    child: MaterialApp(home: ProjectOverviewTab(project: _project)),
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // Mock-init does not flush the live singleton between tests, so clear
    // any preferences written by a prior case in the same process.
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
  });

  testWidgets(
    'TC-001: single table renders name/pack/binding-profile/last-run/Run '
    'columns, filters case-insensitively on name and pack, and the deleted '
    'stacked-list keys are gone -- AC-001',
    (tester) async {
      final api = FakePipelineOverviewApiService(
        initialPipelines: const [_alpha, _beta, _delta],
        initialTerminal: const [
          RunningRunSummary(pipelineId: 'delta', run: _deltaOlderRun),
          RunningRunSummary(pipelineId: 'delta', run: _deltaNewerRun),
        ],
      );
      final pageController = WorkbenchPageController(
        projectId: _project.id,
        preferences: WorkbenchPreferences(),
      );
      await tester.pumpWidget(
        _harness(api: api, pageController: pageController),
      );
      await tester.pumpAndSettle();

      // One table; one row per pipeline; one Run action per row.
      expect(
        find.byKey(ProjectOverviewTab.availableListKey),
        findsOneWidget,
      );
      expect(
        find.byKey(ProjectOverviewTab.availableTileKey),
        findsNWidgets(3),
      );
      expect(_inTable('alpha'), findsOneWidget);
      expect(_inTable('beta'), findsOneWidget);
      expect(_inTable('delta'), findsOneWidget);
      expect(
        find.byKey(ProjectOverviewTab.runPipelineKey),
        findsNWidgets(3),
      );

      // Pack badge: present for alpha (declares `pack:`), absent for beta
      // and delta (neither declares one).
      expect(find.text('demo'), findsOneWidget);

      // Binding profile: every fixture here defaults to 'default', which
      // renders the "Real" badge label on all three rows.
      expect(find.text('Real'), findsNWidgets(3));

      // Last-run cell: beta has no seeded run -> non-tappable "never run".
      // delta has two -> shows the NEWEST run's number, not the first
      // seeded one.
      expect(
        tester
            .widget<Text>(
              find.byKey(ProjectOverviewTab.lastRunCellKey('beta')),
            )
            .data,
        'never run',
      );
      expect(
        find.descendant(
          of: find.byKey(ProjectOverviewTab.lastRunCellKey('delta')),
          matching: find.textContaining('#${_deltaNewerRun.runNumber}'),
        ),
        findsOneWidget,
      );

      // Negative assertions -- literal key strings on purpose: task-02
      // deletes the constants these used to be, so a regression that
      // resurrects one of these sections must still fail this check even
      // though `ProjectOverviewTab` no longer declares the key at all.
      expect(
        find.byKey(const Key('pipeline-overview-running-list')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('pipeline-overview-recent-list')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('pipeline-overview-running-header')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('pipeline-overview-recent-header')),
        findsNothing,
      );

      // Filter: name match.
      await tester.enterText(
        find.byKey(ProjectOverviewTab.filterFieldKey),
        'alpha',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(ProjectOverviewTab.availableTileKey),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(ProjectOverviewTab.availableTileKey),
          matching: find.text('alpha'),
        ),
        findsOneWidget,
      );

      // Filter: pack-label match, case-insensitive.
      await tester.enterText(
        find.byKey(ProjectOverviewTab.filterFieldKey),
        'DEMO',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(ProjectOverviewTab.availableTileKey),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(ProjectOverviewTab.availableTileKey),
          matching: find.text('alpha'),
        ),
        findsOneWidget,
      );

      // Filter: query matching nothing -> empty state.
      await tester.enterText(
        find.byKey(ProjectOverviewTab.filterFieldKey),
        'zzz-no-match',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(ProjectOverviewTab.emptyAvailableKey),
        findsOneWidget,
      );
      expect(find.byKey(ProjectOverviewTab.availableTileKey), findsNothing);

      // Clear filter -> every row returns.
      await tester.enterText(
        find.byKey(ProjectOverviewTab.filterFieldKey),
        '',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(ProjectOverviewTab.availableTileKey),
        findsNWidgets(3),
      );

      // Tapping the two-run pipeline's last-run cell opens the NEWEST run's
      // monitor tab -- seeding only one run would not be able to tell this
      // apart from "opens runs.first".
      await tester.tap(
        find.byKey(ProjectOverviewTab.lastRunCellKey('delta')),
      );
      await tester.pumpAndSettle();
      final activePage = pageController.activePage;
      expect(activePage, isNotNull);
      expect(activePage!.kind, WorkbenchPageKind.runMonitor);
      expect(activePage.runId, _deltaNewerRun.id);
      expect(activePage.runId, isNot(_deltaOlderRun.id));

      // The never-run cell itself carries no tap handler -- it is a plain
      // `Text`, unlike the populated cell above which resolves to the
      // tappable `InkWell` that opened the run monitor. (The row it sits in
      // stays tappable to open the editor, per REQ-UI-041 -- that is a
      // separate, already-covered behaviour, not this cell's.)
      expect(
        tester.widget(
          find.byKey(ProjectOverviewTab.lastRunCellKey('beta')),
        ),
        isA<Text>(),
      );
    },
  );

  testWidgets(
    'TC-001b: sort toggle flips row order between persisted manual order '
    'and alphabetical -- AC-001',
    (tester) async {
      // Seed a manual order that is deliberately NOT alphabetical so the
      // toggle has an observable effect.
      await PipelineOverviewPreferences().save(
        _project.id,
        const PipelineOverviewState(
          sortMode: PipelineSortMode.manual,
          manualOrder: ['delta', 'alpha'],
          showNonInvocable: false,
        ),
      );
      final api = FakePipelineOverviewApiService(
        initialPipelines: const [_alpha, _delta],
      );
      await tester.pumpWidget(_harness(api: api));
      await tester.pumpAndSettle();

      // Manual order: delta above alpha.
      expect(
        tester.getTopLeft(_inTable('delta')).dy,
        lessThan(tester.getTopLeft(_inTable('alpha')).dy),
      );

      await tester.tap(find.byKey(ProjectOverviewTab.sortToggleKey));
      await tester.pumpAndSettle();

      // Alphabetical order: alpha above delta.
      expect(
        tester.getTopLeft(_inTable('alpha')).dy,
        lessThan(tester.getTopLeft(_inTable('delta')).dy),
      );
    },
  );
}
