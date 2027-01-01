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

// REQ-UI-093 task-01: opening a run monitor from the compact (360px) shell
// must render it *inside* `CompactShell` via `CompactContentHost` -- the
// bottom `NavigationBar` stays visible and tappable, no back arrow is
// rendered anywhere, and the host's own Close action restores the Runs
// destination. This exercises the host through the real `CompactShell` +
// `WorkbenchPageController` path (not `CompactContentHost` in isolation) --
// that wiring, not the widget alone, is the behaviour AC-001 describes.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/screens/monitor/monitor_cockpit_body.dart';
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
  id: 'proj-093-host',
  name: 'Content Host Project',
  workspacePath: '/tmp/content-host-093',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipelineAlpha = Pipeline(
  id: 'pipe-093-alpha',
  pipelineConfig: '.artalized/pipelines/alpha.yaml',
  status: 'registered',
);

const _runningRun = PipelineRun(
  id: 'run-093-active',
  runNumber: 5,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

class _MonitorFake extends FakePipelineMonitorApiService {
  @override
  Future<List<PipelineRun>> listRuns() async => const [_runningRun];

  @override
  Future<DagSnapshot> getDag(String runId) async => DagSnapshot.fromJson({
        'run_id': runId,
        'nodes': const [
          {
            'id': 'build',
            'type': 'script',
            'name': 'Build',
            'run_state': 'running',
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
      Provider<RunningPipelinesApiServiceFactory>.value(
        value: () => FakeRunningPipelinesApiService(
          pipelinesByProject: {
            _project.id: [_pipelineAlpha],
          },
          runsByPipeline: {
            _pipelineAlpha.id: [_runningRun],
          },
        ),
      ),
      Provider<IncidentsApiServiceFactory>.value(
        value: () => FakeIncidentsApiService(initialIncidents: const []),
      ),
      Provider<PipelineApiService>.value(value: FakePipelineApiService()),
      Provider<EditorLaunchServiceFactory>.value(
        value: () => FakeEditorLaunchService(available: false),
      ),
      Provider<PipelineOverviewApiServiceFactory>.value(
        value: () => FakePipelineOverviewApiService(
          initialPipelines: const [_pipelineAlpha],
          initialRunning: [
            RunningRunSummary(pipelineId: _pipelineAlpha.id, run: _runningRun),
          ],
          initialTerminal: const [],
        ),
      ),
      Provider<MonitorServiceFactory>.value(
        value: (projectId, pipelineId) => _MonitorFake(),
      ),
      Provider<TestRunnerApiService>.value(value: _TestRunnerFake()),
      Provider<LaunchedRunsRegistry>.value(value: LaunchedRunsRegistry()),
    ],
    child: MaterialApp(home: WorkbenchShell(project: _project)),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<void> setCompactWidth(WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  // Opens the run monitor exactly as `CompactRunsView`'s active-run row does
  // (`_openRun`) -- via `WorkbenchPageController.open`, the shared
  // mechanism this task's Rationale says every tab-opening surface goes
  // through. Driving the controller directly (rather than tapping the row)
  // keeps this test focused on `CompactContentHost`'s own wiring and
  // insulated from `CompactRunsView`'s unrelated layout/scroll behaviour.
  void openRunMonitorPage(WidgetTester tester) {
    final controller = Provider.of<WorkbenchPageController>(
      tester.element(find.byType(CompactShell)),
      listen: false,
    );
    controller.open(
      WorkbenchPage(
        id: WorkbenchPage.idFor(
          kind: WorkbenchPageKind.runMonitor,
          runId: _runningRun.id,
        ),
        kind: WorkbenchPageKind.runMonitor,
        title: 'Active run',
        pipelineId: _pipelineAlpha.id,
        runId: _runningRun.id,
      ),
    );
  }

  testWidgets(
    'opening a run monitor keeps the nav bar visible and shows no back arrow',
    (tester) async {
      await setCompactWidth(tester);
      await tester.pumpWidget(_shellHarness());
      await tester.pumpAndSettle();

      expect(find.byKey(CompactShell.navBarKey), findsOneWidget);

      openRunMonitorPage(tester);
      await tester.pumpAndSettle();

      // The monitor is now hosted inside the shell: the nav bar is still
      // present, and nothing renders a back affordance.
      expect(find.byKey(CompactShell.navBarKey), findsOneWidget);
      expect(find.byType(MonitorCockpitBody), findsOneWidget);
      expect(find.byIcon(Icons.arrow_back), findsNothing);
      expect(find.byType(BackButton), findsNothing);

      // The nav bar stays tappable while the detail is open.
      await tester.tap(find.byKey(CompactShell.destinationKey('incidents')));
      await tester.pumpAndSettle();
      expect(find.byType(MonitorCockpitBody), findsNothing);

      // Re-open the monitor, then close it via the host's Close action.
      await tester.tap(find.byKey(CompactShell.destinationKey('runs')));
      await tester.pumpAndSettle();
      openRunMonitorPage(tester);
      await tester.pumpAndSettle();
      expect(find.byType(MonitorCockpitBody), findsOneWidget);

      await tester.tap(find.byKey(CompactContentHost.closeButtonKey));
      await tester.pumpAndSettle();

      expect(find.byType(MonitorCockpitBody), findsNothing);
      expect(find.byKey(CompactRunsView.sectionActiveKey), findsOneWidget);
      expect(find.byKey(CompactShell.navBarKey), findsOneWidget);
    },
  );
}

// REQ-UI-092 wired `TestRunnerApiService` into `WorkbenchShell.initState`;
// this harness only exercises REQ-UI-093's compact-shell navigation, so an
// empty fixture is enough to satisfy the provider lookup.
class _TestRunnerFake implements TestRunnerApiService {
  @override
  Future<List<TestCaseSummary>> listTestCases(String pipelineId) async => const [];

  @override
  Future<TestCase> readTestCase(String pipelineId, String caseName) {
    throw UnimplementedError();
  }
}
