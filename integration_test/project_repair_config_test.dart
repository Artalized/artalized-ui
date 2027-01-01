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

// REQ-FEATURE-003: add-project offers to repair a corrupt or outdated
// workspace instead of dead-ending on `invalid_config`. REQ-UI-120: the add
// dialog is reached from the workbench rail's Projects menu.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_packs_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_monitor_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/shell_navigation.dart';

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

RunningPipelinesApiServiceFactory _emptyRunningFactory() =>
    () => FakeRunningPipelinesApiService();

Future<void> _loginAndSettle(WidgetTester tester) async {
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
}

Future<FakeProjectApiService> _pumpAppAndOpenAddDialog(
  WidgetTester tester, {
  required ProjectApiException addProjectConfigError,
}) async {
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  addTearDown(server.stop);

  final projectService = FakeProjectApiService(
    initialProjects: const [
      Project(
        id: 'project-home',
        name: 'home',
        workspacePath: '/tmp/home',
        createdAt: '2026-01-01T00:00:00Z',
        updatedAt: '2026-01-01T00:00:00Z',
        status: 'idle',
        home: true,
      ),
    ],
  )..addProjectConfigError = addProjectConfigError;

  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: projectService,
      pipelineApiService: FakePipelineApiService(),
      monitorServiceFactory: (_, _) => FakePipelineMonitorApiService(),
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(),
      runningPipelinesApiServiceFactory: _emptyRunningFactory(),
      packsApiServiceFactory: () => FakePacksApiService(),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
    ),
  );
  await tester.pumpAndSettle();
  await _loginAndSettle(tester);
  await waitForWorkbench(tester);

  await openProjectsPage(tester);
  await tester.tap(find.byKey(ProjectsPage.addProjectKey));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(ProjectManagementKeys.projectNameFieldKey),
    'Repaired Project',
  );
  await tester.enterText(
    find.byKey(ProjectManagementKeys.workspacePathFieldKey),
    '/home/user/needs-repair',
  );
  await tester.tap(find.byKey(ProjectManagementKeys.createProjectConfirmKey));
  await tester.pumpAndSettle();

  return projectService;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'presents the repair prompt on invalid_config for a corrupt workspace (AC-001)',
    (tester) async {
      await _pumpAppAndOpenAddDialog(
        tester,
        addProjectConfigError: ProjectApiException(
          'Workspace has an invalid Artalized configuration (corrupt): '
          'VERSION missing',
          code: 'invalid_config',
          kind: 'corrupt',
          details: 'VERSION missing',
          workspacePath: '/home/user/needs-repair',
        ),
      );

      expect(find.byKey(ProjectManagementKeys.repairConfigDialogKey), findsOneWidget);
      expect(find.textContaining('VERSION missing'), findsOneWidget);
    },
  );

  testWidgets(
    'presents the repair prompt on invalid_config for an outdated workspace (AC-001)',
    (tester) async {
      await _pumpAppAndOpenAddDialog(
        tester,
        addProjectConfigError: ProjectApiException(
          'Workspace has an invalid Artalized configuration (outdated): '
          'VERSION is stale',
          code: 'invalid_config',
          kind: 'outdated',
          details: 'VERSION is stale',
          workspacePath: '/home/user/needs-repair',
        ),
      );

      expect(find.byKey(ProjectManagementKeys.repairConfigDialogKey), findsOneWidget);
      expect(find.textContaining('VERSION is stale'), findsOneWidget);
    },
  );

  testWidgets(
    'accepting repair sends repair_project_config then retries add_project '
    'with the original inputs (AC-002)',
    (tester) async {
      final projectService = await _pumpAppAndOpenAddDialog(
        tester,
        addProjectConfigError: ProjectApiException(
          'invalid config',
          code: 'invalid_config',
          kind: 'corrupt',
          details: 'VERSION missing',
          workspacePath: '/home/user/needs-repair',
        ),
      );

      await tester.tap(find.byKey(ProjectManagementKeys.repairConfigAcceptKey));
      await tester.pumpAndSettle();

      expect(
        projectService.repairProjectConfigCalls,
        ['/home/user/needs-repair'],
      );
      // Retried with the same name/path the user entered — no re-entry.
      expect(projectService.addProjectCalls, hasLength(2));
      expect(projectService.addProjectCalls.last['name'], 'Repaired Project');
      expect(
        projectService.addProjectCalls.last['workspacePath'],
        '/home/user/needs-repair',
      );
      // The added project is listed and active.
      expect(find.text('Repaired Project'), findsWidgets);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  testWidgets(
    'declining repair sends neither repair_project_config nor add_project again (AC-003)',
    (tester) async {
      final projectService = await _pumpAppAndOpenAddDialog(
        tester,
        addProjectConfigError: ProjectApiException(
          'invalid config',
          code: 'invalid_config',
          kind: 'corrupt',
          details: 'VERSION missing',
          workspacePath: '/home/user/needs-repair',
        ),
      );

      await tester.tap(find.byKey(ProjectManagementKeys.repairConfigDeclineKey));
      await tester.pumpAndSettle();

      expect(projectService.repairProjectConfigCalls, isEmpty);
      // Only the original, rejected attempt — no retry was sent.
      expect(projectService.addProjectCalls, hasLength(1));
      // The project was never registered: only the home project is listed.
      expect(await projectService.loadProjects(), hasLength(1));
    },
  );

  testWidgets(
    'a repair_project_config failure is surfaced, not silently retried (AC-005)',
    (tester) async {
      final projectService = await _pumpAppAndOpenAddDialog(
        tester,
        addProjectConfigError: ProjectApiException(
          'invalid config',
          code: 'invalid_config',
          kind: 'corrupt',
          details: 'VERSION missing',
          workspacePath: '/home/user/needs-repair',
        ),
      );
      projectService.repairError = ProjectApiException('deploy failed: disk full');

      await tester.tap(find.byKey(ProjectManagementKeys.repairConfigAcceptKey));
      await tester.pumpAndSettle();

      expect(projectService.repairProjectConfigCalls, isNotEmpty);
      // The repair failure is shown; add_project is not resent past it.
      expect(projectService.addProjectCalls, hasLength(1));
      expect(find.textContaining('deploy failed: disk full'), findsOneWidget);
      expect(await projectService.loadProjects(), hasLength(1));
    },
  );
}
