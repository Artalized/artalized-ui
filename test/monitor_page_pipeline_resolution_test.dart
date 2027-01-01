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

// REQ-UI-104 bug-003: a run-monitor tab must hand the monitor the project's
// real pipeline metadata, including the server's `user_invocable`, for a
// finished run as well as a running one. The bug-002 tests built the
// `Pipeline` themselves and so never saw the tab path substitute a stand-in
// that claimed the helper was user-invocable. These tests open the tab
// through the real `WorkbenchShell` + `WorkbenchPageController` path, the
// same way the Runs list does.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/shell/monitor_page_pipeline.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../integration_test/helpers/fake_auth_client.dart';
import '../integration_test/helpers/fake_editor_launch_service.dart';
import '../integration_test/helpers/fake_incidents_api_service.dart';
import '../integration_test/helpers/fake_pipeline_api_service.dart';
import '../integration_test/helpers/fake_pipeline_monitor_api_service.dart';
import '../integration_test/helpers/fake_pipeline_overview_api_service.dart';
import '../integration_test/helpers/fake_project_api_service.dart';
import '../integration_test/helpers/fake_running_pipelines_api_service.dart';

const _project = Project(
  id: 'proj-104-bug-003',
  name: 'Fix Helper Project',
  workspacePath: '/tmp/fix-helper-bug-003',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _helperPipeline = Pipeline(
  id: 'pipe-editor-fix-helper',
  pipelineConfig: '.artalized/pipelines/editor-fix-helper.yaml',
  status: 'registered',
  userInvocable: false,
);

const _invocablePipeline = Pipeline(
  id: 'pipe-fan-out-static',
  pipelineConfig: '.artalized/pipelines/example-fan-out-static.yaml',
  status: 'registered',
);

const _helperRun = PipelineRun(
  id: 'run-helper-finished',
  runNumber: 44,
  branch: 'main',
  status: 'completed',
  startedAt: '2026-01-01T00:00:00Z',
  endedAt: '2026-01-01T00:01:00Z',
);

const _invocableRun = PipelineRun(
  id: 'run-fan-out-finished',
  runNumber: 7,
  branch: 'main',
  status: 'completed',
  startedAt: '2026-01-01T00:00:00Z',
  endedAt: '2026-01-01T00:01:00Z',
);

class _MonitorFake extends FakePipelineMonitorApiService {
  _MonitorFake(this._run);

  final PipelineRun _run;

  @override
  Future<List<PipelineRun>> listRuns() async => [_run];

  @override
  Future<DagSnapshot> getDag(String runId) async => DagSnapshot.fromJson({
    'run_id': runId,
    'nodes': const [
      {
        'id': 'build',
        'type': 'script',
        'name': 'Build',
        'run_state': 'succeeded',
      },
    ],
    'edges': const <Map<String, Object?>>[],
  });
}

Widget _shellHarness() {
  final auth = AuthController(FakeAuthClient());
  final serverConfig = ServerConfig(initialUrl: 'http://localhost:8765');
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthController>.value(value: auth),
      ChangeNotifierProvider<ServerConfig>.value(value: serverConfig),
      ChangeNotifierProvider<FeatureFlags>(create: (_) => FeatureFlags()),
      ChangeNotifierProvider<ConnectionController>(
        create: (_) => ConnectionController(
          serverConfig: serverConfig,
          authController: auth,
          requestTimeout: const Duration(milliseconds: 200),
        ),
      ),
      ChangeNotifierProvider<ProjectListController>(
        create: (_) => ProjectListController(
          FakeProjectApiService(initialProjects: const [_project]),
        )..loadProjects(),
      ),
      // Nothing is running: both runs have finished, so the tab cannot
      // borrow a live row's metadata.
      Provider<RunningPipelinesApiServiceFactory>.value(
        value: () => FakeRunningPipelinesApiService(
          pipelinesByProject: {
            _project.id: [_helperPipeline, _invocablePipeline],
          },
        ),
      ),
      Provider<IncidentsApiServiceFactory>.value(
        value: () => FakeIncidentsApiService(initialIncidents: const []),
      ),
      Provider<PipelineApiService>.value(value: FakePipelineApiService()),
      // REQ-UI-062: the project overview header offers "Open in editor".
      Provider<EditorLaunchServiceFactory>.value(
        value: () => FakeEditorLaunchService(available: false),
      ),
      Provider<PipelineOverviewApiServiceFactory>.value(
        value: () => FakePipelineOverviewApiService(
          initialPipelines: const [_helperPipeline, _invocablePipeline],
          initialRunning: const [],
          initialTerminal: [
            RunningRunSummary(pipelineId: _helperPipeline.id, run: _helperRun),
            RunningRunSummary(
              pipelineId: _invocablePipeline.id,
              run: _invocableRun,
            ),
          ],
        ),
      ),
      Provider<MonitorServiceFactory>.value(
        value: (projectId, pipelineId) => _MonitorFake(
          pipelineId == _helperPipeline.id ? _helperRun : _invocableRun,
        ),
      ),
      Provider<TestRunnerApiService>.value(value: _TestRunnerFake()),
      Provider<LaunchedRunsRegistry>.value(value: LaunchedRunsRegistry()),
    ],
    child: MaterialApp(home: WorkbenchShell(project: _project)),
  );
}

// Opens the monitor the way the Runs list does: a `runMonitor` tab that
// carries the run's pipeline id, through `WorkbenchPageController`.
void _openMonitorTab(
  WidgetTester tester, {
  required Pipeline pipeline,
  required PipelineRun run,
}) {
  final controller = Provider.of<WorkbenchPageController>(
    tester.element(find.byType(WorkbenchPageHost)),
    listen: false,
  );
  controller.open(
    WorkbenchPage(
      id: WorkbenchPage.idFor(kind: WorkbenchPageKind.runMonitor, runId: run.id),
      kind: WorkbenchPageKind.runMonitor,
      title: pipeline.name,
      pipelineId: pipeline.id,
      runId: run.id,
    ),
  );
}

Future<void> _useWidth(WidgetTester tester, double width) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('desktop run-monitor tab', () {
    testWidgets(
      'a finished run of a non-user-invocable pipeline offers no Restart',
      (tester) async {
        await _useWidth(tester, 1600);
        await tester.pumpWidget(_shellHarness());
        await tester.pumpAndSettle();

        _openMonitorTab(tester, pipeline: _helperPipeline, run: _helperRun);
        await tester.pumpAndSettle();

        expect(find.byKey(MonitorRunControls.restartKey), findsNothing);
        expect(find.byKey(MonitorRunControls.runKey), findsNothing);
        expect(
          find.byKey(MonitorRunControls.notInvocableHintKey),
          findsOneWidget,
        );
      },
    );

    testWidgets('a finished run of a user-invocable pipeline offers Restart', (
      tester,
    ) async {
      await _useWidth(tester, 1600);
      await tester.pumpWidget(_shellHarness());
      await tester.pumpAndSettle();

      _openMonitorTab(tester, pipeline: _invocablePipeline, run: _invocableRun);
      await tester.pumpAndSettle();

      expect(find.byKey(MonitorRunControls.restartKey), findsOneWidget);
      expect(find.byKey(MonitorRunControls.notInvocableHintKey), findsNothing);
    });
  });

  // REQ-UI-096 AC5: the run monitor's run-scope panes register as soon as a
  // run opens; that registration must not push the panel open over the
  // canvas the way REQ-UI-083's streamed node output once did.
  testWidgets('opening a run monitor registers its run panes without '
      'expanding a collapsed bottom panel', (tester) async {
    await _useWidth(tester, 1600);
    await tester.pumpWidget(_shellHarness());
    await tester.pumpAndSettle();
    expect(find.byKey(WorkbenchBottomPanel.contentKey), findsNothing);

    _openMonitorTab(tester, pipeline: _invocablePipeline, run: _invocableRun);
    await tester.pumpAndSettle();

    expect(find.byKey(WorkbenchBottomPanel.expandToggleKey), findsOneWidget);
    expect(find.byKey(WorkbenchBottomPanel.contentKey), findsNothing);
  });

  // REQ-UI-096: in a short window the bottom panel used to be allowed all
  // but 300 px of the window, leaving a run monitor too short to show its
  // reply composer (seen in the offscreen demo at 1100 x 700).
  group('bottom panel ceiling', () {
    for (final (height, ceiling) in const [(700.0, 280.0), (1000.0, 480.0)]) {
      testWidgets('a ${height.toInt()} px window caps the panel at '
          '${ceiling.toInt()} px', (tester) async {
        tester.view.physicalSize = Size(1100, height);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(_shellHarness());
        await tester.pumpAndSettle();
        _openMonitorTab(tester, pipeline: _invocablePipeline, run: _invocableRun);
        await tester.pumpAndSettle();

        final panel = tester.widget<WorkbenchBottomPanel>(
          find.byType(WorkbenchBottomPanel),
        );
        expect(panel.maxHeight, ceiling);
        expect(panel.height, lessThanOrEqualTo(ceiling));
      });
    }
  });

  testWidgets(
    'compact: a finished run of a non-user-invocable pipeline offers no '
    'Restart',
    (tester) async {
      await _useWidth(tester, 360);
      await tester.pumpWidget(_shellHarness());
      await tester.pumpAndSettle();

      final controller = Provider.of<WorkbenchPageController>(
        tester.element(find.byType(CompactShell)),
        listen: false,
      );
      controller.open(
        WorkbenchPage(
          id: WorkbenchPage.idFor(
            kind: WorkbenchPageKind.runMonitor,
            runId: _helperRun.id,
          ),
          kind: WorkbenchPageKind.runMonitor,
          title: _helperPipeline.name,
          pipelineId: _helperPipeline.id,
          runId: _helperRun.id,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(MonitorRunControls.notInvocableHintKey),
        findsOneWidget,
      );
      // The compact controls list Restart in the overflow menu; the monitor
      // the shell pushed must hold the real, non-invocable metadata.
      final monitor = tester.widget<PipelineMonitorScreen>(
        find.byType(PipelineMonitorScreen),
      );
      expect(monitor.pipeline.id, _helperPipeline.id);
      expect(monitor.pipeline.userInvocable, isFalse);
    },
  );

  group('stand-in pipelines never claim to be user-invocable', () {
    test('resolveMonitorPipeline without metadata returns a stand-in', () {
      final overview = PipelineOverviewController(
        projectId: _project.id,
        api: FakePipelineOverviewApiService(initialPipelines: const []),
      );
      addTearDown(overview.dispose);
      final running = RunningPipelinesController(
        api: FakeRunningPipelinesApiService(),
      );
      addTearDown(running.dispose);

      final pipeline = resolveMonitorPipeline(
        WorkbenchPage(
          id: WorkbenchPage.idFor(
            kind: WorkbenchPageKind.runMonitor,
            runId: 'run-unknown',
          ),
          kind: WorkbenchPageKind.runMonitor,
          title: 'unknown',
          pipelineId: 'pipe-unknown',
          runId: 'run-unknown',
        ),
        overview: overview,
        runningPipelines: running,
      );

      expect(pipeline.id, 'pipe-unknown');
      expect(pipeline.userInvocable, isFalse);
    });

    test('Pipeline.standIn is not user-invocable', () {
      final standIn = Pipeline.standIn(id: 'pipe-x', status: 'running');
      expect(standIn.pipelineConfig, 'pipe-x.yaml');
      expect(standIn.userInvocable, isFalse);
    });
  });
}

// `WorkbenchShell.initState` reads `TestRunnerApiService`; this harness
// only opens monitors, so an empty fixture satisfies the lookup.
class _TestRunnerFake implements TestRunnerApiService {
  @override
  Future<List<TestCaseSummary>> listTestCases(String pipelineId) async =>
      const [];

  @override
  Future<TestCase> readTestCase(String pipelineId, String caseName) {
    throw UnimplementedError();
  }
}
