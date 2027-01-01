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

// REQ-UI-120 AC-2/AC-3: the shell-provided project actions switch to an added
// project, fall back to home when the active project is removed, report an
// emptied list and keep the provided Project fresh across a rename.

import 'dart:async';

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

const _home = Project(
  id: 'proj-home',
  name: 'Home',
  workspacePath: '/tmp/actions-home',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
  home: true,
);

const _other = Project(
  id: 'proj-other',
  name: 'Other',
  workspacePath: '/tmp/actions-other',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
  ownerId: 'user-1',
);

class _TestRunnerFake implements TestRunnerApiService {
  @override
  Future<List<TestCaseSummary>> listTestCases(String pipelineId) async =>
      const [];

  @override
  Future<TestCase> readTestCase(String pipelineId, String caseName) =>
      throw UnimplementedError();
}

Widget _harness({
  required Project initial,
  required FakeProjectApiService projectApi,
  required ProjectListController projectList,
  VoidCallback? onNoProjectAvailable,
}) {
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
      ChangeNotifierProvider<ProjectListController>.value(value: projectList),
      Provider<RunningPipelinesApiServiceFactory>.value(
        value: () => FakeRunningPipelinesApiService(),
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
        value: () => FakePipelineOverviewApiService(initialPipelines: const []),
      ),
      Provider<MonitorServiceFactory>.value(
        value: (projectId, pipelineId) => FakePipelineMonitorApiService(),
      ),
      Provider<LaunchedRunsRegistry>.value(value: LaunchedRunsRegistry()),
    ],
    child: MaterialApp(
      home: WorkbenchShell(
        project: initial,
        onNoProjectAvailable: onNoProjectAvailable,
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ProjectListController> pump(
    WidgetTester tester, {
    required Project initial,
    required List<Project> projects,
    VoidCallback? onNoProjectAvailable,
  }) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    final projectApi = FakeProjectApiService(initialProjects: projects);
    final projectList = ProjectListController(projectApi);
    await projectList.loadProjects();
    await tester.pumpWidget(
      _harness(
        initial: initial,
        projectApi: projectApi,
        projectList: projectList,
        onNoProjectAvailable: onNoProjectAvailable,
      ),
    );
    await tester.pumpAndSettle();
    return projectList;
  }

  BuildContext shellContext(WidgetTester tester) =>
      tester.element(find.byType(WorkbenchPageHost));

  Project currentProject(WidgetTester tester) =>
      Provider.of<Project>(shellContext(tester), listen: false);

  WorkbenchProjectActions actions(WidgetTester tester) =>
      Provider.of<WorkbenchProjectActions>(shellContext(tester), listen: false);

  testWidgets('adding a project switches the workbench to it', (tester) async {
    await pump(tester, initial: _home, projects: const [_home]);

    unawaited(actions(tester).addProject(shellContext(tester)));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(ProjectManagementKeys.projectNameFieldKey),
      'Fresh',
    );
    await tester.enterText(
      find.byKey(ProjectManagementKeys.workspacePathFieldKey),
      '/tmp/fresh',
    );
    await tester.tap(find.byKey(ProjectManagementKeys.createProjectConfirmKey));
    await tester.pumpAndSettle();

    expect(currentProject(tester).name, 'Fresh');
  });

  testWidgets('cancelling the add dialog keeps the current project', (
    tester,
  ) async {
    await pump(tester, initial: _home, projects: const [_home]);

    unawaited(actions(tester).addProject(shellContext(tester)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(currentProject(tester).id, _home.id);
  });

  testWidgets('removing the active project switches to the home project', (
    tester,
  ) async {
    await pump(tester, initial: _other, projects: const [_home, _other]);

    unawaited(actions(tester).removeProject(shellContext(tester), _other));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ProjectManagementKeys.removeProjectConfirmKey));
    await tester.pumpAndSettle();

    expect(currentProject(tester).id, _home.id);
  });

  testWidgets('removing a non-active project leaves the current project', (
    tester,
  ) async {
    var noProject = 0;
    await pump(
      tester,
      initial: _home,
      projects: const [_home, _other],
      onNoProjectAvailable: () => noProject++,
    );

    unawaited(actions(tester).removeProject(shellContext(tester), _other));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ProjectManagementKeys.removeProjectConfirmKey));
    await tester.pumpAndSettle();

    expect(currentProject(tester).id, _home.id);
    expect(noProject, 0);
  });

  testWidgets('removing the only project reports no project available', (
    tester,
  ) async {
    var noProject = 0;
    await pump(
      tester,
      initial: _other,
      projects: const [_other],
      onNoProjectAvailable: () => noProject++,
    );

    unawaited(actions(tester).removeProject(shellContext(tester), _other));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ProjectManagementKeys.removeProjectConfirmKey));
    await tester.pumpAndSettle();

    expect(noProject, 1);
  });

  testWidgets('cancelling the remove dialog changes nothing', (tester) async {
    var noProject = 0;
    await pump(
      tester,
      initial: _other,
      projects: const [_home, _other],
      onNoProjectAvailable: () => noProject++,
    );

    unawaited(actions(tester).removeProject(shellContext(tester), _other));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(currentProject(tester).id, _other.id);
    expect(noProject, 0);
  });

  testWidgets('renaming the active project refreshes the provided Project', (
    tester,
  ) async {
    await pump(tester, initial: _other, projects: const [_home, _other]);

    unawaited(actions(tester).renameProject(shellContext(tester), _other));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(ProjectManagementKeys.renameProjectNameFieldKey),
      'Renamed',
    );
    await tester.tap(find.byKey(ProjectManagementKeys.renameProjectConfirmKey));
    await tester.pumpAndSettle();

    expect(currentProject(tester).id, _other.id);
    expect(currentProject(tester).name, 'Renamed');
  });
}
