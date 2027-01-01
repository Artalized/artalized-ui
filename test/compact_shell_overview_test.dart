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

// REQ-UI-111: on a compact width the phone shell lands on an Overview
// destination rendering the project overview tab body; editor-only actions
// started from it show the desktop-only placeholder, and a project switch
// returns to Overview.

import 'package:artalized_ui/artalized_ui.dart';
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
  id: 'proj-111-compact',
  name: 'Compact Overview Project',
  workspacePath: '/tmp/compact-overview-111',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _otherProject = Project(
  id: 'proj-111-compact-other',
  name: 'Other Project',
  workspacePath: '/tmp/compact-overview-111-other',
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
          FakeProjectApiService(initialProjects: const [_project, _otherProject]),
        )..loadProjects(),
      ),
      Provider<RunningPipelinesApiServiceFactory>.value(
        value: () => FakeRunningPipelinesApiService(
          pipelinesByProject: {
            _project.id: [_pipelineAlpha],
            _otherProject.id: [_pipelineAlpha],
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
      ChangeNotifierProvider<ThemeModeController>(
        create: (_) => ThemeModeController(),
      ),
    ],
    child: MaterialApp(home: WorkbenchShell(project: _project)),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<void> pumpCompactShell(WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_shellHarness());
    await tester.pumpAndSettle();
  }

  NavigationBar navBar(WidgetTester tester) =>
      tester.widget<NavigationBar>(find.byKey(CompactShell.navBarKey));

  testWidgets('the phone shell lands on the Overview destination', (
    tester,
  ) async {
    await pumpCompactShell(tester);

    expect(
      find.byKey(CompactShell.destinationKey('overview')),
      findsOneWidget,
    );
    expect(navBar(tester).selectedIndex, 0);
    expect(find.byKey(ProjectOverviewTab.rootKey), findsOneWidget);
    expect(
      find.byKey(ValueKey('available-${_pipelineAlpha.id}')),
      findsOneWidget,
    );
  });

  testWidgets(
    'selecting a pipeline shows the desktop-only placeholder with a way back',
    (tester) async {
      await pumpCompactShell(tester);

      await tester.tap(find.byKey(ValueKey('available-${_pipelineAlpha.id}')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(WorkbenchPageBodyBuilder.desktopOnlyBodyKey),
        findsOneWidget,
      );
      await tester.tap(find.byKey(WorkbenchPageBodyBuilder.desktopOnlyBackKey));
      await tester.pumpAndSettle();

      expect(
        find.byKey(WorkbenchPageBodyBuilder.desktopOnlyBodyKey),
        findsNothing,
      );
      expect(find.byKey(ProjectOverviewTab.rootKey), findsOneWidget);
    },
  );

  testWidgets(
    'REQ-PLATFORM-081: the menu opens Settings with Check for updates',
    (tester) async {
      await pumpCompactShell(tester);

      await tester.tap(find.byKey(CompactShell.overflowMenuKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(CompactShell.overflowSettingsKey));
      await tester.pumpAndSettle();

      final checkForUpdates = find.byKey(SettingsScreen.checkForUpdatesKey);
      await tester.scrollUntilVisible(
        checkForUpdates,
        200,
        scrollable: find
            .descendant(
              of: find.byType(SettingsScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(checkForUpdates, findsOneWidget);

      await tester.tap(find.byType(BackButtonIcon));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsNothing);
      expect(find.byKey(CompactShell.navBarKey), findsOneWidget);
    },
  );

  testWidgets('the phone shows what the shared page controller names', (
    tester,
  ) async {
    await pumpCompactShell(tester);
    final pages = Provider.of<WorkbenchPageController>(
      tester.element(find.byType(CompactShell)),
      listen: false,
    );

    // View all runs on the Overview, a link that selects a destination.
    await tester.tap(find.byKey(ProjectOverviewTab.viewAllRunsKey));
    await tester.pumpAndSettle();
    expect(navBar(tester).selectedIndex, 1);
    expect(find.byType(CompactRunsView), findsOneWidget);

    // A run opens over Runs; closing it goes back to the page before it.
    openRunMonitorPage(pages, pipeline: _pipelineAlpha, runId: _runningRun.id);
    await tester.pumpAndSettle();
    expect(find.byType(PipelineMonitorScreen), findsOneWidget);
    await tester.tap(find.byKey(CompactContentHost.closeButtonKey));
    await tester.pumpAndSettle();
    expect(find.byType(PipelineMonitorScreen), findsNothing);
    expect(pages.activeDestination, WorkbenchDestination.runs);

    // The picker lies over Runs and gives way to any other destination.
    await tester.tap(find.byKey(CompactShell.destinationKey('launch')));
    await tester.pumpAndSettle();
    expect(navBar(tester).selectedIndex, 2);
    expect(pages.activeDestination, WorkbenchDestination.runs);
    await tester.tap(find.byKey(CompactShell.destinationKey('overview')));
    await tester.pumpAndSettle();
    expect(navBar(tester).selectedIndex, 0);
    expect(pages.activeDestination, WorkbenchDestination.overview);
  });

  testWidgets('back and forward walk the pages on the phone too', (
    tester,
  ) async {
    await pumpCompactShell(tester);
    final pages = Provider.of<WorkbenchPageController>(
      tester.element(find.byType(CompactShell)),
      listen: false,
    );
    openRunMonitorPage(pages, pipeline: _pipelineAlpha, runId: _runningRun.id);
    await tester.pumpAndSettle();

    await pages.goBack();
    await tester.pumpAndSettle();
    expect(find.byType(PipelineMonitorScreen), findsNothing);
    await pages.goForward();
    await tester.pumpAndSettle();
    expect(find.byType(PipelineMonitorScreen), findsOneWidget);
    expect(find.byType(BackButton), findsNothing);
  });

  testWidgets('a project switch returns the phone shell to Overview', (
    tester,
  ) async {
    await pumpCompactShell(tester);
    await tester.tap(find.byKey(CompactShell.destinationKey('runs')));
    await tester.pumpAndSettle();
    expect(navBar(tester).selectedIndex, isNot(0));

    final switchProject = Provider.of<WorkbenchProjectSwitcher>(
      tester.element(find.byType(CompactShell)),
      listen: false,
    );
    await switchProject(_otherProject);
    await tester.pumpAndSettle();

    expect(navBar(tester).selectedIndex, 0);
    expect(find.byKey(ProjectOverviewTab.rootKey), findsOneWidget);
  });
}

class _TestRunnerFake implements TestRunnerApiService {
  @override
  Future<List<TestCaseSummary>> listTestCases(String pipelineId) async => const [];

  @override
  Future<TestCase> readTestCase(String pipelineId, String caseName) {
    throw UnimplementedError();
  }
}
