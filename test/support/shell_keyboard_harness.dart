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

// Shared harness for tests that mount the real `WorkbenchShell` against the
// integration fakes (REQ-UI-097 keyboard and sweep tests). Modelled on
// `workbench_shell_overview_landing_test.dart`.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/connection/connection_failure_simulator.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../integration_test/helpers/fake_auth_client.dart';
import '../../integration_test/helpers/fake_editor_launch_service.dart';
import '../../integration_test/helpers/fake_incidents_api_service.dart';
import '../../integration_test/helpers/fake_pipeline_api_service.dart';
import '../../integration_test/helpers/fake_pipeline_editor_api_service.dart';
import '../../integration_test/helpers/fake_pipeline_launcher_api_service.dart';
import '../../integration_test/helpers/fake_pipeline_monitor_api_service.dart';
import '../../integration_test/helpers/fake_pipeline_overview_api_service.dart';
import '../../integration_test/helpers/fake_project_api_service.dart';
import '../../integration_test/helpers/fake_running_pipelines_api_service.dart';

const keyboardProject = Project(
  id: 'proj-keyboard',
  name: 'Keyboard Project',
  workspacePath: '/tmp/keyboard-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const keyboardPipeline = Pipeline(
  id: 'pipe-keyboard',
  pipelineConfig: '.artalized/pipelines/keyboard.yaml',
  status: 'registered',
);

const keyboardRunningRun = PipelineRun(
  id: 'run-keyboard-active',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

class _TestRunnerFake implements TestRunnerApiService {
  @override
  Future<List<TestCaseSummary>> listTestCases(String pipelineId) async =>
      const [];

  @override
  Future<TestCase> readTestCase(String pipelineId, String caseName) =>
      throw UnimplementedError();
}

Widget shellHarness({
  double textScale = 1,
  PipelineMonitorApiService Function()? monitorService,
  PipelineEditorApiService? editorService,
  List<Project> projects = const [keyboardProject],
  EndpointListController? endpoints,
  AuthController? authController,
}) {
  final auth = authController ?? AuthController(FakeAuthClient());
  final serverConfig = ServerConfig(initialUrl: 'http://localhost:8765');
  return MultiProvider(
    providers: [
      if (endpoints != null)
        ChangeNotifierProvider<EndpointListController>.value(value: endpoints),
      ChangeNotifierProvider<AuthController>.value(value: auth),
      ChangeNotifierProvider<FeatureFlags>(create: (_) => FeatureFlags()),
      Provider<PipelineLauncherApiService>.value(
        value: FakePipelineLauncherApiService(),
      ),
      Provider<PipelineEditorApiService>.value(
        value: editorService ?? FakePipelineEditorApiService(),
      ),
      ChangeNotifierProvider<ThemeModeController>(
        create: (_) => ThemeModeController(),
      ),
      Provider<ConnectionFailureSimulator?>.value(value: null),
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
          FakeProjectApiService(initialProjects: projects),
        )..loadProjects(),
      ),
      Provider<RunningPipelinesApiServiceFactory>.value(
        value: () => FakeRunningPipelinesApiService(
          pipelinesByProject: {
            keyboardProject.id: [keyboardPipeline],
          },
          runsByPipeline: {
            keyboardPipeline.id: [keyboardRunningRun],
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
          initialPipelines: const [keyboardPipeline],
        ),
      ),
      Provider<MonitorServiceFactory>.value(
        value: (projectId, pipelineId) =>
            (monitorService ?? FakePipelineMonitorApiService.new)(),
      ),
      Provider<LaunchedRunsRegistry>.value(value: LaunchedRunsRegistry()),
    ],
    child: MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: WorkbenchShell(project: keyboardProject),
    ),
  );
}
