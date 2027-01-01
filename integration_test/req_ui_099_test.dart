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

// REQ-UI-099: the run as the primary object in the workbench shell. One
// testWidgets per test case, each driving the rendered affordance (tap,
// enterText, sendKeyEvent, long-press) on the real `ArtalizedApp`
// composition over fake API services -- never a callback or controller call
// standing in for the user (AC-011). Run fixtures mirror the wire shape the
// services return: `run_number`, `status`, `started_at`, one run per
// pipeline, terminal plus running runs and one `hitl_needed` node.

import 'dart:convert';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_packs_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_editor_api_service.dart';
import 'helpers/fake_pipeline_launcher_api_service.dart';
import 'helpers/fake_pipeline_monitor_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/fake_secure_session_store.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

const _userId = 'test-user'; // FakeAuthClient's default userId.

const _projectA = Project(
  id: 'project-a',
  name: 'Project A',
  workspacePath: '/tmp/project-a',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _projectB = Project(
  id: 'project-b',
  name: 'Project B',
  workspacePath: '/tmp/project-b',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _alpha = Pipeline(
  id: 'pipe-alpha',
  pipelineConfig: '.artalized/pipelines/alpha.yaml',
  status: 'registered',
  userInvocable: true,
  pack: 'artalized/demo',
);

const _beta = Pipeline(
  id: 'pipe-beta',
  pipelineConfig: '.artalized/pipelines/beta.yaml',
  status: 'registered',
  userInvocable: true,
);

PipelineRun _run(String id, int number, String status, {String? endedAt}) =>
    PipelineRun(
      id: id,
      runNumber: number,
      branch: 'main',
      status: status,
      startedAt: '2026-01-01T00:0$number:00Z',
      endedAt: endedAt,
    );

final _hitlRun = _run('run-hitl', 1, 'running');
final _plainRun = _run('run-plain', 2, 'running');
final _betaRun = _run('run-beta', 3, 'running');
final _okRun = _run('term-ok', 4, 'completed', endedAt: '2026-01-01T00:04:30Z');
final _failedRun = _run('term-fail', 5, 'failed', endedAt: '2026-01-01T00:05:30Z');
final _cancelledRun = _run(
  'term-cancel',
  6,
  'cancelled',
  endedAt: '2026-01-01T00:06:30Z',
);

final _terminalRuns = [
  RunningRunSummary(pipelineId: _beta.id, run: _okRun),
  RunningRunSummary(pipelineId: _alpha.id, run: _failedRun),
  RunningRunSummary(pipelineId: _alpha.id, run: _cancelledRun),
];

/// Every run id the Runs tab must list for the default fixture.
final _allRunIds = [
  _hitlRun.id,
  _plainRun.id,
  _betaRun.id,
  _okRun.id,
  _failedRun.id,
  _cancelledRun.id,
];

class _NoopEditorApiService implements PipelineEditorApiService {

  @override
  Future<List<BindingCopyTarget>> bindingCopyTargets(
    String workspace,
    String sourcePipelineConfig,
  ) async => const <BindingCopyTarget>[];

  @override
  Future<List<String>> copyBindings(
    String workspace,
    String sourcePipelineConfig,
  ) async => const <String>[];
  @override
  Future<PipelineReadResult> readPipeline(
    String workspace,
    String pipelineConfig,
  ) async => const PipelineReadResult(yaml: '');

  @override
  Future<String?> writePipeline(
    String workspace,
    String pipelineConfig,
    String yaml,
  ) async => null;

  @override
  Future<StubRunReport?> stubRunPipeline(
    String workspace,
    String pipelineConfig,
  ) async => null;

  @override
  Future<PipelineValidationResult> validatePipeline(
          String workspace, String pipelineConfig, String yaml) async =>
      const PipelineValidationResult(valid: true);

  @override
  Future<ReviewReport?> reviewPipeline(
    String workspace,
    String pipelineConfig,
  ) async => null;

  @override
  Future<WorkspaceBrowseResult> browseWorkspace(
    String projectId,
    String path,
  ) async => const WorkspaceBrowseResult(path: '', entries: []);

  @override
  Future<Map<String, String>> readArtializedModels(String workspace) async =>
      const {};

  @override
  Future<Map<String, String>> readArtializedConfigKeys(
    String workspace,
  ) async => const {};

  @override
  Future<List<ContractInfo>> readWorkspaceContracts(String workspace) async =>
      const [];
}

/// Mounts the workbench straight into project A (last-active resume) on a
/// 1280x800 surface and returns the live running-pipelines fake so a test
/// can broadcast the `hitl_needed` node event. [overviewRunning] seeds the
/// overview service's own running-runs fetch (the Pipelines table's Last
/// run source); [savedWorkbench] seeds project A's persisted workbench
/// session, as a previous app launch would have left it.
Future<FakeRunningPipelinesApiService> _pumpWorkbench(
  WidgetTester tester, {
  List<RunningRunSummary>? terminalRuns,
  List<RunningRunSummary>? overviewRunning,
  WorkbenchState? savedWorkbench,
  PipelineEditorApiService? editorApi,
  List<DagNode> monitorDagNodes = const [],
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1280, 800);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  SharedPreferences.setMockInitialValues({
    'last-active-project/$_userId': _projectA.id,
    if (savedWorkbench != null)
      'workbench/${_projectA.id}': jsonEncode(savedWorkbench.toMap()),
  });
  final runningApi = FakeRunningPipelinesApiService(
    pipelinesByProject: {
      _projectA.id: const [_alpha, _beta],
    },
    runsByPipeline: {
      _alpha.id: [_hitlRun, _plainRun],
      _beta.id: [_betaRun],
    },
  );
  final server = await MockServer.start();
  server.respondTo(
    '/health',
    (_) => const MockResponse(body: '{"status":"ok"}'),
  );
  addTearDown(server.stop);
  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(userId: _userId),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      sessionStore: FakeSecureSessionStore(
        initial: const PersistedSession(sessionToken: 'tok', userId: _userId),
      ),
      projectApiService: FakeProjectApiService(
        initialProjects: const [_projectA, _projectB],
      ),
      pipelineApiService: FakePipelineApiService(
        initialPipelines: const [_alpha, _beta],
      ),
      pipelineLauncherApiService: FakePipelineLauncherApiService(),
      editorApiService: editorApi ?? _NoopEditorApiService(),
      monitorServiceFactory: (_, _) => FakePipelineMonitorApiService(
        runs: [_hitlRun, _plainRun, _betaRun],
        dagNodes: monitorDagNodes,
      ),
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
        initialPipelines: const [_alpha, _beta],
        initialRunning: overviewRunning,
        initialTerminal: terminalRuns ?? _terminalRuns,
      ),
      runningPipelinesApiServiceFactory: () => runningApi,
      packsApiServiceFactory: () => FakePacksApiService(),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
    ),
  );
  await pumpUntil(
    tester,
    () => find.byType(WorkbenchShell).evaluate().isNotEmpty,
    description: 'workbench shell mounted',
  );
  await tester.pumpAndSettle();
  runningApi.emitNodeRunState(
    NodeRunStateChange(
      runId: _hitlRun.id,
      nodeRunId: 'nr-1',
      nodeId: 'node-1',
      nodeName: 'Approval',
      status: 'hitl_needed',
    ),
  );
  await tester.pumpAndSettle();
  return runningApi;
}

WorkbenchPageController _pageController(WidgetTester tester) =>
    Provider.of<WorkbenchPageController>(
      tester.element(find.byType(WorkbenchSidebar)),
      listen: false,
    );

/// Number of widgets whose string key starts with [prefix].
int _countKeysWithPrefix(String prefix) => find
    .byWidgetPredicate((widget) {
      final key = widget.key;
      return key is ValueKey<String> && key.value.startsWith(prefix);
    })
    .evaluate()
    .length;

int _needsYouRowCount() =>
    _countKeysWithPrefix('workbench-sidebar-needs-you-row-');
int _activeRunRowCount() => _countKeysWithPrefix('workbench-sidebar-run-row-');

Text _sectionCountText(WidgetTester tester, String sectionId) =>
    tester.widget<Text>(
      find.descendant(
        of: find.byKey(WorkbenchSidebar.sectionCountKey(sectionId)),
        matching: find.byType(Text),
      ),
    );

IconData _rowIcon(WidgetTester tester, Finder row) => tester
    .widget<Icon>(
      find.descendant(of: row, matching: find.byType(Icon)).first,
    )
    .icon!;

Color? _rowIconColor(WidgetTester tester, Finder row) => tester
    .widget<Icon>(
      find.descendant(of: row, matching: find.byType(Icon)).first,
    )
    .color;

/// Waits until project A's persisted workbench session satisfies [ready]
/// and returns it -- the state a relaunch would restore. Read through the
/// real [WorkbenchPreferences], since the shell persists asynchronously.
Future<WorkbenchState> _savedSession(
  WidgetTester tester,
  bool Function(WorkbenchState state) ready, {
  required String description,
}) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  var state = await WorkbenchPreferences().load(_projectA.id);
  while (DateTime.now().isBefore(deadline)) {
    state = await WorkbenchPreferences().load(_projectA.id);
    if (ready(state)) return state;
    await tester.pump(const Duration(milliseconds: 50));
  }
  fail('Timed out waiting for the saved session: $description '
      '(last saved: ${state.toMap()})');
}

/// Quits the app and launches it again on [session], as a relaunch does.
Future<void> _relaunch(
  WidgetTester tester,
  WorkbenchState session, {
  required List<DagNode> monitorDagNodes,
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
  await _pumpWorkbench(
    tester,
    savedWorkbench: session,
    monitorDagNodes: monitorDagNodes,
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('TC-001 (AC-001): sidebar vs Runs tab vs start page', () {
    testWidgets(
      'the sidebar lists only Needs you and Active runs (REQ-UI-124: no All '
      'runs link); the Runs tab lists every run and filters narrow it; the '
      'start page carries no run rows',
      (tester) async {
        await _pumpWorkbench(tester);

        expect(find.byKey(WorkbenchSidebar.needsYouHeaderKey), findsOneWidget);
        expect(find.byKey(WorkbenchSidebar.runsHeaderKey), findsOneWidget);
        expect(find.text('All runs'), findsNothing);
        for (final finished in [_okRun, _failedRun, _cancelledRun]) {
          expect(
            find.byKey(WorkbenchSidebar.runRowKey(finished.id)),
            findsNothing,
            reason: 'finished runs never render in the sidebar',
          );
        }

        await openRunsPage(tester);
        expect(find.byType(WorkbenchRunsDocument), findsOneWidget);

        // Every run, with status word, pipeline, run number and start time.
        final expectations = {
          _hitlRun.id: ('Running', 'alpha', '#1'),
          _plainRun.id: ('Running', 'alpha', '#2'),
          _betaRun.id: ('Running', 'beta', '#3'),
          _okRun.id: ('Succeeded', 'beta', '#4'),
          _failedRun.id: ('Failed', 'alpha', '#5'),
          _cancelledRun.id: ('Cancelled', 'alpha', '#6'),
        };
        for (final runId in _allRunIds) {
          final row = find.byKey(WorkbenchRunsDocument.rowKey(runId));
          expect(row, findsOneWidget, reason: 'Runs tab row for $runId');
          final (statusWord, pipelineName, runNumber) = expectations[runId]!;
          expect(
            find.descendant(of: row, matching: find.text(pipelineName)),
            findsOneWidget,
          );
          expect(
            find.descendant(of: row, matching: find.text(runNumber)),
            findsOneWidget,
          );
          expect(
            find.descendant(of: row, matching: find.byType(RelativeTimestamp)),
            findsOneWidget,
          );
          expect(
            tester
                .widget<Text>(
                  find.descendant(
                    of: row,
                    matching: find.byKey(WorkbenchRunRow.statusKey(runId)),
                  ),
                )
                .data,
            anyOf(statusWord, 'Waiting for you'),
          );
        }

        // Status filter chip.
        await tester.tap(
          find.byKey(WorkbenchRunsDocument.statusFilterKey('failed')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(WorkbenchRunsDocument.rowKey(_failedRun.id)),
          findsOneWidget,
        );
        expect(
          find.byKey(WorkbenchRunsDocument.rowKey(_okRun.id)),
          findsNothing,
        );
        await tester.tap(
          find.byKey(WorkbenchRunsDocument.statusFilterKey('all')),
        );
        await tester.pumpAndSettle();

        // Pipeline dropdown.
        await tester.tap(find.byKey(WorkbenchRunsDocument.pipelineFilterKey));
        await tester.pumpAndSettle();
        await tester.tap(find.text('beta').last);
        await tester.pumpAndSettle();
        expect(
          find.byKey(WorkbenchRunsDocument.rowKey(_betaRun.id)),
          findsOneWidget,
        );
        expect(
          find.byKey(WorkbenchRunsDocument.rowKey(_failedRun.id)),
          findsNothing,
        );

        // The Overview carries no run rows, only a link to them.
        await openRunFromRunsPage(tester, _betaRun.id);
        await leavePage(tester);
        expect(find.byType(ProjectOverviewTab), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(ProjectOverviewTab),
            matching: find.byType(WorkbenchRunRow),
          ),
          findsNothing,
        );
        expect(find.byKey(ProjectOverviewTab.viewAllRunsKey), findsOneWidget);
      },
    );
  });

  group('TC-002 (AC-002): one run row for every surface', () {
    testWidgets(
      'the same run renders as a WorkbenchRunRow in the sidebar and the Runs '
      'tab with the same status icon and colour',
      (tester) async {
        await _pumpWorkbench(tester);
        await openRunsPage(tester);

        final sidebarRow = find.byKey(WorkbenchSidebar.runRowKey(_plainRun.id));
        final tabRow = find.byKey(WorkbenchRunsDocument.rowKey(_plainRun.id));
        expect(sidebarRow, findsOneWidget);
        expect(tabRow, findsOneWidget);
        // Both surfaces build the shared row widget itself.
        expect(tester.widget(sidebarRow), isA<WorkbenchRunRow>());
        expect(tester.widget(tabRow), isA<WorkbenchRunRow>());

        expect(_rowIcon(tester, sidebarRow), _rowIcon(tester, tabRow));
        expect(
          _rowIconColor(tester, sidebarRow),
          _rowIconColor(tester, tabRow),
        );
        expect(
          find.descendant(
            of: sidebarRow,
            matching: find.byKey(WorkbenchRunRow.statusKey(_plainRun.id)),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: tabRow,
            matching: find.byKey(WorkbenchRunRow.statusKey(_plainRun.id)),
          ),
          findsOneWidget,
        );
      },
    );
  });

  group('TC-003 (AC-003): legible section counts', () {
    testWidgets(
      'each section count equals its row count before and after filtering, '
      'and is not the de-emphasised outline colour',
      (tester) async {
        await _pumpWorkbench(tester);

        void expectCountsMatchRows() {
          expect(
            _sectionCountText(tester, WorkbenchSidebar.needsYouSectionId).data,
            '${_needsYouRowCount()}',
          );
          expect(
            _sectionCountText(tester, WorkbenchSidebar.activeRunsSectionId)
                .data,
            '${_activeRunRowCount()}',
          );
        }

        expect(_needsYouRowCount(), greaterThan(0));
        expect(_activeRunRowCount(), greaterThan(0));
        expectCountsMatchRows();

        final context = tester.element(find.byType(WorkbenchSidebar));
        final theme = Theme.of(context);
        for (final sectionId in [
          WorkbenchSidebar.needsYouSectionId,
          WorkbenchSidebar.activeRunsSectionId,
        ]) {
          final style = _sectionCountText(tester, sectionId).style!;
          expect(style.color, isNot(theme.colorScheme.outline));
          expect(
            style.fontSize,
            greaterThanOrEqualTo(theme.textTheme.labelMedium!.fontSize!),
          );
        }

        await tester.enterText(
          find.byKey(WorkbenchSidebar.searchFieldKey),
          'beta',
        );
        await tester.pumpAndSettle();
        expect(_activeRunRowCount(), 1);
        expect(_needsYouRowCount(), 0);
        expectCountsMatchRows();
      },
    );
  });

  group('TC-004 (AC-004): sidebar search', () {
    testWidgets(
      'typing narrows the rows, Enter opens the first match, and the '
      'Pipelines page keeps its pack column',
      (tester) async {
        await _pumpWorkbench(tester);
        final total = _activeRunRowCount();
        expect(total, greaterThan(1));

        await tester.enterText(
          find.byKey(WorkbenchSidebar.searchFieldKey),
          'no-such-run',
        );
        await tester.pumpAndSettle();
        expect(find.byKey(WorkbenchSidebar.noMatchesKey), findsOneWidget);

        await tester.enterText(
          find.byKey(WorkbenchSidebar.searchFieldKey),
          'beta',
        );
        await tester.pumpAndSettle();
        expect(_activeRunRowCount(), 1);
        expect(
          find.byKey(WorkbenchSidebar.runRowKey(_betaRun.id)),
          findsOneWidget,
        );

        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        final tabId = WorkbenchPage.idFor(
          kind: WorkbenchPageKind.runMonitor,
          runId: _betaRun.id,
        );
        expect(_pageController(tester).activePage?.id, tabId);

        await openRailDestination(tester, WorkbenchRail.overviewKey);
        final packCell = find.byKey(PipelinesTable.packCellKey(_alpha.id));
        expect(packCell, findsOneWidget);
        expect(
          find.descendant(of: packCell, matching: find.text('—')),
          findsNothing,
          reason: 'the pack chip stays on the Pipelines table',
        );
      },
    );
  });

  group('TC-005 (AC-005): pipelines reach the editor from the rail', () {
    testWidgets(
      'no Pipelines sidebar section; a Pipelines table row opens the editor '
      'whose Test cases tab shows the test cases view',
      (tester) async {
        await _pumpWorkbench(
          tester,
          editorApi: FakePipelineEditorApiService(
            yamlByPipelineConfig: {
              _alpha.pipelineConfig:
                  'pipeline:\n  id: p\n  nodes:\n    start:\n      uuid: start\n      name: Start\n      type: start\n      run_lane: main\n',
              _beta.pipelineConfig:
                  'pipeline:\n  id: p\n  nodes:\n    start:\n      uuid: start\n      name: Start\n      type: start\n      run_lane: main\n',
            },
          ),
        );

        expect(
          find.descendant(
            of: find.byKey(WorkbenchShell.sidebarSlotKey),
            matching: find.text('Pipelines'),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byKey(WorkbenchShell.sidebarSlotKey),
            matching: find.textContaining('Test cases'),
          ),
          findsNothing,
        );

        await openPipelineEditor(tester, _alpha.id);
        expect(find.byType(PipelineEditorScreen), findsOneWidget);

        await tester.tap(find.byKey(EditorRightPanel.testCasesTabKey));
        await tester.pumpAndSettle();
        expect(find.byType(EditorTestCasesPanel), findsOneWidget);
      },
    );
  });

  group('TC-006 (AC-006): bottom panel only with content', () {
    testWidgets('a tab with no bottom content renders no panel and no title; a tab '
        'that contributes content shows the panel', (tester) async {
      await _pumpWorkbench(
        tester,
        editorApi: FakePipelineEditorApiService(
          yamlByPipelineConfig: {
            _alpha.pipelineConfig:
                'pipeline:\n  id: p\n  nodes:\n    start:\n      uuid: start\n      name: Start\n      type: start\n      run_lane: main\n',
            _beta.pipelineConfig:
                'pipeline:\n  id: p\n  nodes:\n    start:\n      uuid: start\n      name: Start\n      type: start\n      run_lane: main\n',
          },
        ),
      );

      await openRailDestination(tester, WorkbenchRail.overviewKey);
      expect(find.byKey(WorkbenchBottomPanel.absentKey), findsOneWidget);
      expect(find.byKey(WorkbenchBottomPanel.expandToggleKey), findsNothing);
      expect(find.text('Bottom panel'), findsNothing);

      await openPipelineEditor(tester, _alpha.id);
      expect(find.byKey(WorkbenchBottomPanel.absentKey), findsNothing);
      expect(find.byKey(WorkbenchBottomPanel.headerKey), findsOneWidget);
    });
  });

  group('TC-007 (AC-007): status bar words', () {
    testWidgets(
      'each status-bar count carries its word label and a tooltip',
      (tester) async {
        await _pumpWorkbench(tester);

        for (final label in ['Runs', 'Incidents', 'Threads', 'Needs you']) {
          expect(
            find.byKey(WorkbenchStatusBar.labelKey(label)),
            findsOneWidget,
            reason: 'status bar label "$label"',
          );
        }

        final labelFinder = find.byKey(WorkbenchStatusBar.labelKey('Runs'));
        final before = find.text('Runs').evaluate().length;
        final gesture = await tester.startGesture(
          tester.getCenter(labelFinder),
          kind: PointerDeviceKind.touch,
        );
        await tester.pump(const Duration(milliseconds: 800));
        await gesture.up();
        await tester.pump();
        expect(find.text('Runs').evaluate().length, greaterThan(before));
      },
    );
  });

  group('TC-008 (AC-008): current project mark', () {
    testWidgets(
      'the sidebar switcher and the rail Projects menu mark only the '
      'current project',
      (tester) async {
        await _pumpWorkbench(tester);

        await tester.tap(find.byKey(WorkbenchSidebar.switcherKey));
        await tester.pumpAndSettle();
        expect(
          find.byKey(WorkbenchSidebar.currentProjectMarkKey),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(WorkbenchSidebar.switcherItemKey(_projectA.id)),
            matching: find.byKey(WorkbenchSidebar.currentProjectMarkKey),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(WorkbenchSidebar.switcherItemKey(_projectB.id)),
            matching: find.byKey(WorkbenchSidebar.currentProjectMarkKey),
          ),
          findsNothing,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        // REQ-UI-135: the Projects page marks it too.
        await openRailDestination(tester, WorkbenchRail.projectsKey);
        expect(
          find.byKey(ProjectsPage.currentKey(_projectA.id)),
          findsOneWidget,
        );
        expect(
          find.byKey(ProjectsPage.currentKey(_projectB.id)),
          findsNothing,
        );
      },
    );
  });

  // REQ-UI-128 AC-001 retargets REQ-UI-099 AC-009: rail destinations no
  // longer open persistent tabs; they replace the main view. (The full
  // REQ-UI-128 coverage lives in req_ui_128_test.dart.)
  group('TC-009 (AC-009, superseded by REQ-UI-128 AC-001): rail destinations '
      'replace the main view', () {
    testWidgets(
      'Overview, Runs and Incidents each show in place',
      (tester) async {
        await _pumpWorkbench(tester);

        await openRailDestination(tester, WorkbenchRail.overviewKey);
        await openRailDestination(tester, WorkbenchRail.runsKey);
        await openRailDestination(tester, WorkbenchRail.incidentsKey);

        final pages = _pageController(tester);
        expect(pages.activePage, isNull);
        expect(pages.activeDestination, WorkbenchDestination.incidents);

        await openRailDestination(tester, WorkbenchRail.overviewKey);
        expect(pages.activeDestination, WorkbenchDestination.overview);

        expect(find.byKey(WorkbenchSidebar.needsYouHeaderKey), findsOneWidget);
        expect(find.byKey(WorkbenchSidebar.runsHeaderKey), findsOneWidget);
      },
    );
  });

  group('review findings (bug-004, bug-005, bug-006)', () {
    testWidgets(
      'bug-004: a live run that fails stays in the Runs tab and lists under '
      'the Failed filter',
      (tester) async {
        final runningApi = await _pumpWorkbench(tester);
        await openRailDestination(tester, WorkbenchRail.runsKey);
        final plainRow = find.byKey(WorkbenchRunsDocument.rowKey(_plainRun.id));
        expect(plainRow, findsOneWidget);

        // Only the live feed carries the transition, as in the offline demo
        // (and whenever the overview's own subscription lags it).
        runningApi.emitRunState(
          RunStateChange(
            runId: _plainRun.id,
            pipelineId: _alpha.id,
            status: 'failed',
            projectId: _projectA.id,
            runNumber: _plainRun.runNumber,
          ),
        );
        await tester.pumpAndSettle();
        expect(plainRow, findsOneWidget);
        expect(
          find.byKey(WorkbenchSidebar.runRowKey(_plainRun.id)),
          findsNothing,
          reason: 'a finished run leaves the sidebar Active runs section',
        );

        await tester.tap(
          find.byKey(WorkbenchRunsDocument.statusFilterKey('failed')),
        );
        await tester.pumpAndSettle();
        for (final failedId in [_plainRun.id, _failedRun.id]) {
          expect(
            find.byKey(WorkbenchRunsDocument.rowKey(failedId)),
            findsOneWidget,
            reason: 'Failed filter lists $failedId',
          );
        }
        expect(
          tester
              .widget<Text>(
                find.descendant(
                  of: plainRow,
                  matching: find.byKey(WorkbenchRunRow.statusKey(_plainRun.id)),
                ),
              )
              .data,
          'Failed',
        );
      },
    );

    testWidgets(
      'bug-005: the Pipelines Last run column reads "Waiting for you" for a '
      'run paused on a human gate, as every other run surface does',
      (tester) async {
        final runningApi = await _pumpWorkbench(
          tester,
          terminalRuns: const [],
          overviewRunning: [
            RunningRunSummary(pipelineId: _alpha.id, run: _hitlRun),
            RunningRunSummary(pipelineId: _alpha.id, run: _plainRun),
            RunningRunSummary(pipelineId: _beta.id, run: _betaRun),
          ],
        );
        // Alpha's newest run (#2) reaches its gate.
        runningApi.emitNodeRunState(
          NodeRunStateChange(
            runId: _plainRun.id,
            nodeRunId: 'nr-2',
            nodeId: 'node-2',
            nodeName: 'Review',
            status: 'hitl_needed',
          ),
        );
        await tester.pumpAndSettle();
        await openRailDestination(tester, WorkbenchRail.overviewKey);

        String lastRunText(String pipelineId) => tester
            .widgetList<Text>(
              find.descendant(
                of: find.byKey(
                  ProjectOverviewTab.lastRunCellKey(pipelineId),
                ),
                matching: find.byType(Text),
              ),
            )
            .map((text) => text.data ?? '')
            .join();

        expect(lastRunText(_alpha.id), startsWith('#2 · Waiting for you · '));
        expect(
          tester
              .widget<Text>(
                find.descendant(
                  of: find.byKey(
                    WorkbenchSidebar.needsYouRowKey(_plainRun.id, 'Review'),
                  ),
                  matching: find.byKey(WorkbenchRunRow.statusKey(_plainRun.id)),
                ),
              )
              .data,
          'Waiting for you',
        );
        // A run with no gate keeps its engine status.
        expect(lastRunText(_beta.id), startsWith('#3 · Running · '));
      },
    );

    testWidgets(
      'bug-006: a restored session saved with the bottom panel expanded '
      'shows no panel on the Overview and Runs destinations',
      (tester) async {
        await _pumpWorkbench(
          tester,
          savedWorkbench: WorkbenchState.defaults().copyWith(
            location: WorkbenchLocation.landing,
            bottomPanelCollapsed: false,
          ),
        );

        final pages = _pageController(tester);
        expect(
          pages.activeDestination,
          WorkbenchDestination.overview,
          reason: 'session restored',
        );
        void expectNoPanel(String where) {
          expect(
            find.byKey(WorkbenchBottomPanel.absentKey),
            findsOneWidget,
            reason: where,
          );
          expect(find.byKey(WorkbenchBottomPanel.headerKey), findsNothing);
          expect(find.byKey(WorkbenchBottomPanel.splitterKey), findsNothing);
          expect(find.text('Bottom panel'), findsNothing, reason: where);
        }

        expectNoPanel('Overview destination');
        await openRailDestination(tester, WorkbenchRail.runsKey);
        expect(pages.activeDestination, WorkbenchDestination.runs);
        expectNoPanel('Runs destination');
      },
    );
  });

  group('review findings (bug-007, bug-008)', () {
    const dagNodes = [
      DagNode(
        id: 'start',
        label: 'Start',
        kind: DagNodeKind.start,
        state: DagNodeState.completed,
      ),
      DagNode(
        id: 'build',
        label: 'Build',
        kind: DagNodeKind.script,
        state: DagNodeState.running,
      ),
    ];
    final runPageId = WorkbenchPage.idFor(
      kind: WorkbenchPageKind.runMonitor,
      runId: _plainRun.id,
    );

    testWidgets(
      'bug-007: a restored run tab comes back with its bottom panel in the '
      'expanded or collapsed state it was saved in',
      (tester) async {
        await _pumpWorkbench(tester, monitorDagNodes: dagNodes);
        await openRunMonitorFromSidebar(tester, _plainRun.id);
        await pumpUntil(
          tester,
          () => find.byKey(DagNodeWidget.nodeKey('build')).evaluate().isNotEmpty,
          description: 'DAG loaded',
        );
        // REQ-UI-125: the canvas now spans the whole body, so its bottom-right
        // fit control sits where a run-event toast appears. Dismiss any toast
        // first, or the tap lands on it and opens the other run's tab.
        final toastDismiss = find.byKey(RunEventToast.dismissKey);
        if (toastDismiss.evaluate().isNotEmpty) {
          await tester.tap(toastDismiss.first);
          await tester.pumpAndSettle();
        }
        final fit = find.byKey(CanvasDagRenderer.fitToViewKey);
        if (fit.evaluate().isNotEmpty) {
          await tester.tap(fit);
          await tester.pumpAndSettle();
        }
        // Select the start node: fit-to-view anchors a graph too wide for
        // the legible zoom floor at its start (REQ-UI-100 AC-002), so the
        // start node is the one guaranteed in view -- later nodes can sit
        // under the top-right minimap.
        await tester.tap(find.byKey(DagNodeWidget.nodeKey('start')));
        await tester.pumpAndSettle();
        final expand = find.byKey(WorkbenchBottomPanel.expandToggleKey);
        if (expand.evaluate().isNotEmpty) {
          await tester.tap(expand);
          await tester.pumpAndSettle();
        }
        expect(find.byKey(WorkbenchBottomPanel.headerKey), findsOneWidget);

        // Quit with the panel expanded on the run tab, and relaunch.
        final expandedSession = await _savedSession(
          tester,
          (state) => state.location?.id == runPageId && !state.bottomPanelCollapsed,
          description: 'run tab saved with an expanded panel',
        );
        await _relaunch(tester, expandedSession, monitorDagNodes: dagNodes);
        // REQ-UI-128 AC-005: a relaunch restores the tab that was last shown,
        // and that run tab keeps its saved panel state.
        expect(_pageController(tester).activePage?.id, runPageId);
        await pumpUntil(
          tester,
          () => find.byKey(WorkbenchBottomPanel.headerKey).evaluate().isNotEmpty,
          description: 'restored run tab shows its expanded bottom panel',
        );
        expect(find.byKey(WorkbenchBottomPanel.absentKey), findsNothing);
        expect(find.byKey(WorkbenchBottomPanel.paneTabKey('run-log')), findsOneWidget);

        // Collapse it, quit, and relaunch: it must come back collapsed --
        // the restored content must not trip the first-content auto-expand.
        await tester.tap(find.byKey(WorkbenchBottomPanel.collapseToggleKey));
        await tester.pumpAndSettle();
        final collapsedSession = await _savedSession(
          tester,
          (state) => state.location?.id == runPageId && state.bottomPanelCollapsed,
          description: 'run tab saved with a collapsed panel',
        );
        await _relaunch(tester, collapsedSession, monitorDagNodes: dagNodes);
        expect(_pageController(tester).activePage?.id, runPageId);
        await pumpUntil(
          tester,
          () => find
              .byKey(WorkbenchBottomPanel.expandToggleKey)
              .evaluate()
              .isNotEmpty,
          description: 'restored run tab shows its collapsed bottom panel',
        );
        await tester.pumpAndSettle();
        expect(find.byKey(WorkbenchBottomPanel.expandToggleKey), findsOneWidget);
        expect(find.byKey(WorkbenchBottomPanel.headerKey), findsNothing);
      },
    );
  });

  group('review findings (bug-001, bug-003)', () {
    testWidgets(
      'bug-001 (narrowed by REQ-UI-124 AC-001): the run waiting on a human '
      'reads "Waiting for you" under Needs you and is not repeated under '
      'Active runs',
      (tester) async {
        await _pumpWorkbench(tester);

        expect(
          find.byKey(WorkbenchSidebar.runRowKey(_hitlRun.id)),
          findsNothing,
        );
        final needsYouRow = find.byWidgetPredicate((widget) {
          final key = widget.key;
          return key is ValueKey<String> &&
              key.value.startsWith(
                'workbench-sidebar-needs-you-row-${_hitlRun.id}-',
              );
        });
        expect(needsYouRow, findsOneWidget);
        expect(
          tester
              .widget<Text>(
                find.descendant(
                  of: needsYouRow,
                  matching: find.byKey(WorkbenchRunRow.statusKey(_hitlRun.id)),
                ),
              )
              .data,
          'Waiting for you',
        );
      },
    );

    testWidgets(
      'bug-003: a run first seen through a run_state_changed broadcast shows '
      'the run_number the server sent, not an id fragment',
      (tester) async {
        final runningApi = await _pumpWorkbench(tester);

        // The real server's project-scope broadcast shape
        // (server/artalized_server/api.py `_check_run_state_changes`).
        runningApi.emitRunState(
          RunStateChange.fromJson(<String, dynamic>{
            'type': 'run_state_changed',
            'project_id': _projectA.id,
            'pipeline_id': _beta.id,
            'run_id': 'run-broadcast-only-0007',
            'run_number': 7,
            'status': 'running',
            'failure_reason': null,
            'failure_kind': null,
          }),
        );
        await tester.pumpAndSettle();

        final row = find.byKey(
          WorkbenchSidebar.runRowKey('run-broadcast-only-0007'),
        );
        expect(row, findsOneWidget);
        expect(
          tester
              .widget<Text>(
                find.descendant(
                  of: row,
                  matching: find.byKey(
                    WorkbenchRunRow.runNumberKey('run-broadcast-only-0007'),
                  ),
                ),
              )
              .data,
          '#7',
        );
      },
    );
  });
}
