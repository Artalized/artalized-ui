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

// REQ-UI-111 AC-001, retargeted by REQ-UI-128 AC-001/AC-005: opening a project
// lands the real shell on its Overview destination (not a tab) -- never a
// start page or a pipelines-list page -- relaunching restores the last shown
// destination or tab, and destination tabs an older session saved are dropped.
// Harness modelled on `shell_ramp_steps_test.dart`.

import 'dart:convert';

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
  id: 'proj-overview-landing',
  name: 'Overview Landing Project',
  workspacePath: '/tmp/overview-landing-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'pipe-overview-landing',
  pipelineConfig: '.artalized/pipelines/overview-landing.yaml',
  status: 'registered',
);

const _runningRun = PipelineRun(
  id: 'run-overview-landing-active',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

final _run = WorkbenchPage(
  id: WorkbenchPage.idFor(
    kind: WorkbenchPageKind.runMonitor,
    runId: _runningRun.id,
  ),
  kind: WorkbenchPageKind.runMonitor,
  title: 'overview-landing',
  pipelineId: _pipeline.id,
  runId: _runningRun.id,
);

class _TestRunnerFake implements TestRunnerApiService {
  @override
  Future<List<TestCaseSummary>> listTestCases(String pipelineId) async => const [];

  @override
  Future<TestCase> readTestCase(String pipelineId, String caseName) =>
      throw UnimplementedError();
}

Widget _shellHarness() {
  final auth = AuthController(FakeAuthClient());
  final serverConfig = ServerConfig(initialUrl: 'http://localhost:8765');
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthController>.value(value: auth),
      ChangeNotifierProvider<ServerConfig>.value(value: serverConfig),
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
            _project.id: [_pipeline],
          },
          runsByPipeline: {
            _pipeline.id: [_runningRun],
          },
        ),
      ),
      Provider<TestRunnerApiService>.value(value: _TestRunnerFake()),
      Provider<IncidentsApiServiceFactory>.value(
        value: () => FakeIncidentsApiService(initialIncidents: const []),
      ),
      Provider<PipelineApiService>.value(value: FakePipelineApiService()),
      Provider<EditorLaunchServiceFactory>.value(
        value: () => FakeEditorLaunchService(available: false),
      ),
      Provider<PipelineOverviewApiServiceFactory>.value(
        value: () => FakePipelineOverviewApiService(
          initialPipelines: const [_pipeline],
        ),
      ),
      Provider<MonitorServiceFactory>.value(
        value: (projectId, pipelineId) => FakePipelineMonitorApiService(),
      ),
      ChangeNotifierProvider<FeatureFlags>(create: (_) => FeatureFlags()),
      Provider<LaunchedRunsRegistry>.value(value: LaunchedRunsRegistry()),
    ],
    child: MaterialApp(
      home: WorkbenchShell(project: _project),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpShell(WidgetTester tester) async {
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(_shellHarness());
    await tester.pumpAndSettle();
  }

  WorkbenchPageController pageControllerOf(WidgetTester tester) =>
      Provider.of<WorkbenchPageController>(
        tester.element(find.byType(WorkbenchPageHost)),
        listen: false,
      );

  testWidgets('a project with no saved session lands on the Overview '
      'destination', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await pumpShell(tester);

    final pageController = pageControllerOf(tester);
    expect(pageController.activePage, isNull);
    expect(pageController.activeDestination, WorkbenchDestination.overview);
    expect(find.byKey(ProjectOverviewTab.rootKey), findsOneWidget);
    expect(find.byKey(const ValueKey('available-pipe-overview-landing')),
        findsOneWidget);
  });

  testWidgets(
    'a session saved by an older build with tabs lands on the Overview',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'workbench/${_project.id}': jsonEncode(<String, dynamic>{
          'openTabs': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'pipelinesList',
              'kind': 'pipelinesList',
              'title': 'Pipelines',
            },
            <String, dynamic>{
              'id': 'incidents',
              'kind': 'incidents',
              'title': 'Incidents',
            },
            _run.toMap(),
          ],
          'activeTabId': _run.id,
        }),
      });
      await pumpShell(tester);

      final pageController = pageControllerOf(tester);
      expect(pageController.activePage, isNull);
      expect(pageController.canGoBack, isFalse);
      expect(pageController.activeDestination, WorkbenchDestination.overview);
    },
  );

  testWidgets('a resumed session restores the destination it last showed', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'workbench/${_project.id}': jsonEncode(<String, dynamic>{
        'location': const WorkbenchLocation.destination(
          WorkbenchDestination.incidents,
        ).toMap(),
      }),
    });
    await pumpShell(tester);

    final pageController = pageControllerOf(tester);
    expect(pageController.activePage, isNull);
    expect(pageController.activeDestination, WorkbenchDestination.incidents);
  });

  testWidgets('a resumed session restores the run it last showed', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'workbench/${_project.id}': jsonEncode(<String, dynamic>{
        'location': WorkbenchLocation.page(_run).toMap(),
      }),
    });
    await pumpShell(tester);

    final pageController = pageControllerOf(tester);
    expect(pageController.activePage?.id, _run.id);
    expect(pageController.activeDestination, isNull);
  });

  testWidgets('the rail Overview destination replaces the main view', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await pumpShell(tester);
    await tester.tap(find.byKey(WorkbenchRail.incidentsKey));
    await tester.pumpAndSettle();
    expect(pageControllerOf(tester).activeDestination,
        WorkbenchDestination.incidents);

    await tester.tap(find.byKey(WorkbenchRail.overviewKey));
    await tester.pumpAndSettle();

    final pageController = pageControllerOf(tester);
    expect(pageController.activeDestination, WorkbenchDestination.overview);
  });
}
