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

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/shell_navigation.dart';
import 'package:shared_preferences/shared_preferences.dart';

RunningPipelinesApiServiceFactory _emptyRunningFactory() =>
    () => FakeRunningPipelinesApiService();

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

Future<void> _loginAndSettle(WidgetTester tester) async {
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
}

PipelineOverviewApiServiceFactory _emptyOverviewFactory() =>
    () => FakePipelineOverviewApiService();

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // REQ-UI-082: WorkbenchShell persists per-project tab/geometry state
  // through real SharedPreferences by default -- unmocked, that store
  // is backed by an on-disk file that survives across separate
  // `flutter test` process invocations (and is shared by every test
  // file that happens to reuse a project id), so a tab left open by an
  // earlier run can silently restore into this one. Reset per test so
  // every project shell here starts from a clean slate.
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'launch opens the project and its overview names it (TC-001 + TC-003)',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      final projectService = FakeProjectApiService(
        initialProjects: [
          const Project(
            id: '1',
            name: 'Alpha Project',
            workspacePath: '/home/user/alpha',
            createdAt: '2026-01-01T00:00:00Z',
            updatedAt: '2026-01-01T00:00:00Z',
            status: 'idle',
          ),
        ],
      );

      await tester.pumpWidget(
        ArtalizedApp(
          authClient: FakeAuthClient(),
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
          projectApiService: projectService,
          pipelineApiService: FakePipelineApiService(),
          pipelineOverviewApiServiceFactory: _emptyOverviewFactory(),
          runningPipelinesApiServiceFactory: _emptyRunningFactory(),
          incidentsApiServiceFactory: () => FakeIncidentsApiService(),
        ),
      );
      await tester.pumpAndSettle();
      await _loginAndSettle(tester);

      await openProjectInShell(tester);

      expect(find.byType(ProjectOverviewTab), findsOneWidget);
      expect(find.byType(WorkbenchNoProjectShell), findsNothing);
      // REQ-UI-111: the overview tab's header names the project.
      expect(
        find.descendant(
          of: find.byType(ProjectOverviewTab),
          matching: find.text('Alpha Project'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'the rail project menu lists each project as a selectable item (TC-002)',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      final projectService = FakeProjectApiService(
        initialProjects: [
          const Project(
            id: '1',
            name: 'Beta Project',
            workspacePath: '/home/user/beta',
            createdAt: '2026-01-01T00:00:00Z',
            updatedAt: '2026-01-01T00:00:00Z',
            status: 'idle',
          ),
        ],
      );

      await tester.pumpWidget(
        ArtalizedApp(
          authClient: FakeAuthClient(),
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
          projectApiService: projectService,
          pipelineApiService: FakePipelineApiService(),
          pipelineOverviewApiServiceFactory: _emptyOverviewFactory(),
          runningPipelinesApiServiceFactory: _emptyRunningFactory(),
          incidentsApiServiceFactory: () => FakeIncidentsApiService(),
        ),
      );
      await tester.pumpAndSettle();
      await _loginAndSettle(tester);

      await waitForWorkbench(tester);
      await openProjectsPage(tester);
      final item = find.byKey(ProjectsPage.cardKey('1'));
      expect(item, findsOneWidget);
      expect(
        find.descendant(of: item, matching: find.text('Beta Project')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'the shell carries no back arrow; the sidebar switcher moves between '
    "projects without returning to the picker, loading each project's own "
    'tab set (TC-004, REQ-UI-082 AC-005/AC-002)',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      final projectService = FakeProjectApiService(
        initialProjects: [
          const Project(
            id: '1',
            name: 'Gamma Project',
            workspacePath: '/home/user/gamma',
            createdAt: '2026-01-01T00:00:00Z',
            updatedAt: '2026-01-01T00:00:00Z',
            status: 'idle',
          ),
          const Project(
            id: '2',
            name: 'Delta Project',
            workspacePath: '/home/user/delta',
            createdAt: '2026-01-01T00:00:00Z',
            updatedAt: '2026-01-01T00:00:00Z',
            status: 'idle',
          ),
        ],
      );

      await tester.pumpWidget(
        ArtalizedApp(
          authClient: FakeAuthClient(),
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
          projectApiService: projectService,
          pipelineApiService: FakePipelineApiService(),
          pipelineOverviewApiServiceFactory: _emptyOverviewFactory(),
          runningPipelinesApiServiceFactory: _emptyRunningFactory(),
          incidentsApiServiceFactory: () => FakeIncidentsApiService(),
        ),
      );
      await tester.pumpAndSettle();
      await _loginAndSettle(tester);

      await openProjectInShell(tester, projectName: 'Gamma Project');
      expect(find.byType(ProjectOverviewTab), findsOneWidget);

      // REQ-UI-082 AC-005: no back arrow exists anywhere in the shell --
      // this is the coverage-preserving replacement for the removed "back
      // navigation returns to the picker" assertion; the shell design
      // deliberately removes that affordance (task-09).
      expect(find.byType(BackButton), findsNothing);
      expect(find.byType(WorkbenchNoProjectShell), findsNothing);

      // The sidebar's project switcher (AC-002) is how a user now moves
      // between projects -- it re-points the same shell instead of
      // popping back to the picker.
      await switchProjectFromSidebar(tester, '2');

      expect(find.byType(WorkbenchNoProjectShell), findsNothing,
          reason: 'switching projects stays inside the shell');

      expect(find.byKey(WorkbenchSidebar.headerKey), findsOneWidget);
      expect(find.text('Delta Project'), findsWidgets,
          reason: 'the sidebar header now reflects the switched-to project');
      // REQ-UI-111: the switched-to project lands on its own pinned
      // overview tab, which now names Delta rather than Gamma.
      expect(
        find.descendant(
          of: find.byType(ProjectOverviewTab),
          matching: find.text('Delta Project'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(ProjectOverviewTab),
          matching: find.text('Gamma Project'),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'full flow: add project, select it, verify pipeline overview context (TC-005)',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      final projectService = FakeProjectApiService();

      await tester.pumpWidget(
        ArtalizedApp(
          authClient: FakeAuthClient(),
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
          projectApiService: projectService,
          pipelineApiService: FakePipelineApiService(),
          pipelineOverviewApiServiceFactory: _emptyOverviewFactory(),
          runningPipelinesApiServiceFactory: _emptyRunningFactory(),
          incidentsApiServiceFactory: () => FakeIncidentsApiService(),
        ),
      );
      await tester.pumpAndSettle();
      await _loginAndSettle(tester);

      expect(find.byKey(WorkbenchNoProjectShell.emptyKey), findsOneWidget);

      await tester.tap(find.byKey(WorkbenchNoProjectShell.addProjectKey));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(ProjectManagementKeys.projectNameFieldKey),
        'Delta Project',
      );
      await tester.enterText(
        find.byKey(ProjectManagementKeys.workspacePathFieldKey),
        '/home/user/delta',
      );
      await tester.tap(find.byKey(ProjectManagementKeys.createProjectConfirmKey));
      await tester.pumpAndSettle();

      // The added project is listed, so the no-project workbench hands over
      // to the workbench on it.
      await waitForWorkbench(tester);
      expect(find.byType(WorkbenchNoProjectShell), findsNothing);
      await openProjectInShell(tester);

      expect(find.byType(ProjectOverviewTab), findsOneWidget);
      // REQ-UI-111: the overview tab's header names the project.
      expect(
        find.descendant(
          of: find.byType(ProjectOverviewTab),
          matching: find.text('Delta Project'),
        ),
        findsOneWidget,
      );
      expect(find.byType(WorkbenchNoProjectShell), findsNothing);
      expect(find.byType(BackButton), findsNothing,
          reason: 'REQ-UI-082 AC-005: the shell carries no back arrow');
    },
  );
}
