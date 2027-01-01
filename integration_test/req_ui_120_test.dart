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

// REQ-UI-120: project management lives in the workbench and the pre-workbench
// Projects screen is gone. TC-001 launch always opens the workbench, TC-002
// Add project, TC-003 rename and remove for owned non-home projects, TC-004 the
// no-project workbench, TC-005 the compact layout. Every case drives the
// rendered affordances against the real `ArtalizedApp`, mocked at the service
// boundary. REQ-UI-135 moved add, rename and remove from the project menus to
// the Projects page, so the cases reach them there.
//
// This file also carries the dialog cases that used to live in the deleted
// pre-workbench Projects-screen suite (REQ-UI-075/REQ-UI-076/REQ-CLI-025), now driven
// from the Projects page. Cases dropped with the screen because they
// were about the screen itself, not the dialogs: project tile name/status
// text, workspace path text, long-path tile overflow, the status tooltip
// explanations, the empty-state tile list (the no-project workbench's empty
// state is covered by TC-004) and the home badge (the menu offers a home
// project neither rename nor remove, which TC-003 covers).

import 'dart:async';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_packs_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_monitor_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/fake_secure_session_store.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

const _userId = 'test-user'; // FakeAuthClient's default userId.

Project _project(
  String id,
  String name, {
  String? ownerId = _userId,
  bool home = false,
}) => Project(
  id: id,
  name: name,
  workspacePath: '/tmp/$id',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
  ownerId: ownerId,
  home: home,
);

final _projectA = _project('project-a', 'Project A');
final _projectB = _project('project-b', 'Project B');
final _projectHome = _project('project-home', 'home', home: true);
final _projectForeign = _project(
  'project-foreign',
  'Foreign Project',
  ownerId: 'someone-else',
);
final _projectLegacy = _project(
  'project-legacy',
  'Legacy Project',
  ownerId: null,
);

late MockServer _healthServer;

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

MockResponse _downHealth(MockRequest _) =>
    const MockResponse(statusCode: 503, body: 'unavailable');

Widget _buildApp(
  FakeProjectApiService projectService, {
  bool persistedSession = true,
  String? serverUrl,
}) {
  return ArtalizedApp(
    initialServerUrl: serverUrl ?? _healthServer.url,
    connectionPollInterval: const Duration(milliseconds: 200),
    connectionRequestTimeout: const Duration(seconds: 1),
    authClient: FakeAuthClient(userId: _userId),
    sessionStore: FakeSecureSessionStore(
      initial: persistedSession
          ? const PersistedSession(sessionToken: 'tok', userId: _userId)
          : null,
    ),
    projectApiService: projectService,
    pipelineApiService: FakePipelineApiService(),
    monitorServiceFactory: (_, _) => FakePipelineMonitorApiService(),
    pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(),
    runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
    packsApiServiceFactory: () => FakePacksApiService(),
    incidentsApiServiceFactory: () => FakeIncidentsApiService(),
  );
}

void _useWideSurface(WidgetTester tester) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1440, 900);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void _useCompactSurface(WidgetTester tester) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(360, 800);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

/// Pumps the app and lands on the workbench (launching with a persisted
/// session, or signing in interactively when [persistedSession] is false).
Future<void> _launchToWorkbench(
  WidgetTester tester,
  FakeProjectApiService projectService, {
  bool persistedSession = true,
}) async {
  await tester.pumpWidget(
    _buildApp(projectService, persistedSession: persistedSession),
  );
  if (!persistedSession) {
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  }
  await waitForWorkbench(tester);
}

/// The id of the project the workbench currently shows.
String _activeProjectId(WidgetTester tester) {
  final anchor = find.byType(WorkbenchPageHost).evaluate().isNotEmpty
      ? find.byType(WorkbenchPageHost)
      : find.byType(CompactShell);
  return tester.element(anchor).read<Project>().id;
}

/// The sidebar header names the active project.
void _expectHeaderNames(String name) {
  expect(
    find.descendant(
      of: find.byKey(WorkbenchSidebar.headerKey),
      matching: find.text(name),
    ),
    findsWidgets,
    reason: 'the sidebar header must name the active project "$name"',
  );
}

Future<void> _openPage(WidgetTester tester) => openProjectsPage(tester);

Future<void> _openSidebarSwitcher(WidgetTester tester) async {
  await tester.tap(find.byKey(WorkbenchSidebar.switcherKey));
  await tester.pumpAndSettle();
}

Future<void> _openCompactSwitcher(WidgetTester tester) async {
  await tester.tap(find.byKey(CompactShell.appBarProjectSwitcherKey));
  await tester.pumpAndSettle();
}

Future<void> _openAddDialogFromPage(WidgetTester tester) async {
  await _openPage(tester);
  await tester.tap(find.byKey(ProjectsPage.addProjectKey));
  await tester.pumpAndSettle();
}

Future<void> _fillAddDialog(
  WidgetTester tester, {
  required String name,
  required String path,
}) async {
  await tester.enterText(
    find.byKey(ProjectManagementKeys.projectNameFieldKey),
    name,
  );
  await tester.enterText(
    find.byKey(ProjectManagementKeys.workspacePathFieldKey),
    path,
  );
}

Future<void> _submitAddDialog(WidgetTester tester) async {
  await tester.tap(find.byKey(ProjectManagementKeys.createProjectConfirmKey));
  await tester.pumpAndSettle();
}

/// Opens the rename dialog for [projectId] from the Projects page.
Future<void> _openRenameFromPage(WidgetTester tester, String projectId) async {
  await _openPage(tester);
  await tester.tap(find.byKey(ProjectsPage.renameKey(projectId)));
  await tester.pumpAndSettle();
}

/// Opens the remove confirmation for [projectId] from the Projects page.
Future<void> _openRemoveFromPage(WidgetTester tester, String projectId) async {
  await _openPage(tester);
  await tester.tap(find.byKey(ProjectsPage.removeKey(projectId)));
  await tester.pumpAndSettle();
}

/// Whether the persisted last-active-project record names [projectId].
Future<bool> _lastActiveProjectIs(String projectId) async {
  final prefs = await SharedPreferences.getInstance();
  return prefs
      .getKeys()
      .where((key) => key.startsWith('last-active-project/'))
      .any((key) => prefs.getString(key) == projectId);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    _healthServer = await MockServer.start();
    _healthServer.respondTo('/health', _okHealth);
  });

  tearDown(() async {
    await _healthServer.stop();
  });

  // -- TC-001 ---------------------------------------------------------------

  group('TC-001: launch always opens the workbench', () {
    for (final persistedSession in [true, false]) {
      final via = persistedSession ? 'launch' : 'sign-in';

      testWidgets('$via: the recorded project opens', (tester) async {
        _useWideSurface(tester);
        SharedPreferences.setMockInitialValues({
          'last-active-project/$_userId': _projectA.id,
        });
        await _launchToWorkbench(
          tester,
          FakeProjectApiService(initialProjects: [_projectA, _projectHome]),
          persistedSession: persistedSession,
        );

        expect(_activeProjectId(tester), _projectA.id);
        _expectHeaderNames('Project A');
        _expectNoPickerSurface();
      });

      testWidgets('$via: nothing recorded opens the home project', (
        tester,
      ) async {
        _useWideSurface(tester);
        await _launchToWorkbench(
          tester,
          FakeProjectApiService(initialProjects: [_projectA, _projectHome]),
          persistedSession: persistedSession,
        );

        expect(_activeProjectId(tester), _projectHome.id);
        _expectHeaderNames('home');
        _expectNoPickerSurface();
      });

      testWidgets('$via: a recorded project that is gone opens home', (
        tester,
      ) async {
        _useWideSurface(tester);
        SharedPreferences.setMockInitialValues({
          'last-active-project/$_userId': 'project-deleted',
        });
        await _launchToWorkbench(
          tester,
          FakeProjectApiService(initialProjects: [_projectA, _projectHome]),
          persistedSession: persistedSession,
        );

        expect(_activeProjectId(tester), _projectHome.id);
        _expectNoPickerSurface();
      });

      testWidgets('$via: with no home flag the first listed project opens', (
        tester,
      ) async {
        _useWideSurface(tester);
        await _launchToWorkbench(
          tester,
          FakeProjectApiService(initialProjects: [_projectA, _projectB]),
          persistedSession: persistedSession,
        );

        expect(_activeProjectId(tester), _projectA.id);
        _expectHeaderNames('Project A');
        _expectNoPickerSurface();
      });
    }
  });

  // -- TC-002 ---------------------------------------------------------------

  group('TC-002: Add project from the Projects page', () {
    testWidgets('rail: the add dialog opens, a new project is listed on the '
        'page and in the switcher and becomes the active project', (tester) async {
      _useWideSurface(tester);
      final service = FakeProjectApiService(
        initialProjects: [_projectHome, _projectA],
      );
      await _launchToWorkbench(tester, service);
      expect(_activeProjectId(tester), _projectHome.id);

      await _openAddDialogFromPage(tester);
      expect(
        find.byKey(ProjectManagementKeys.projectNameFieldKey),
        findsOneWidget,
      );
      expect(
        find.byKey(ProjectManagementKeys.workspacePathFieldKey),
        findsOneWidget,
      );
      expect(
        find.byKey(ProjectManagementKeys.browsePathButtonKey),
        findsOneWidget,
      );
      expect(
        find.byKey(ProjectManagementKeys.configRootToggleKey),
        findsOneWidget,
      );
      await tester.tap(find.byKey(ProjectManagementKeys.configRootToggleKey));
      await tester.pumpAndSettle();
      expect(
        find.byKey(ProjectManagementKeys.configRootFieldKey),
        findsOneWidget,
      );
      await tester.tap(find.byKey(ProjectManagementKeys.configRootToggleKey));
      await tester.pumpAndSettle();

      await _fillAddDialog(
        tester,
        name: 'Gamma Project',
        path: '/home/user/gamma',
      );
      await _submitAddDialog(tester);

      expect(service.addProjectCalls, hasLength(1));
      expect(service.addProjectCalls.single['name'], 'Gamma Project');
      expect(
        service.addProjectCalls.single['workspacePath'],
        '/home/user/gamma',
      );
      final addedId = 'fake-3';
      expect(_activeProjectId(tester), addedId);
      _expectHeaderNames('Gamma Project');
      expect(await _lastActiveProjectIs(addedId), isTrue);

      await _openPage(tester);
      expect(
        find.byKey(ProjectsPage.cardKey(addedId)),
        findsOneWidget,
      );
      await _openSidebarSwitcher(tester);
      expect(
        find.byKey(WorkbenchSidebar.switcherItemKey(addedId)),
        findsOneWidget,
      );
    });

    testWidgets('sidebar switcher: Manage projects leads to Add project, which '
        'switches to the new project', (tester) async {
      _useWideSurface(tester);
      final service = FakeProjectApiService(initialProjects: [_projectHome]);
      await _launchToWorkbench(tester, service);

      await _openSidebarSwitcher(tester);
      await tester.tap(find.byKey(ProjectMenu.manageProjectsKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ProjectsPage.addProjectKey));
      await tester.pumpAndSettle();
      expect(
        find.byKey(ProjectManagementKeys.projectNameFieldKey),
        findsOneWidget,
      );
      await _fillAddDialog(tester, name: 'Delta Project', path: '/home/u/d');
      await _submitAddDialog(tester);

      expect(_activeProjectId(tester), 'fake-2');
      _expectHeaderNames('Delta Project');
    });

    testWidgets('the dialog validates required fields', (tester) async {
      _useWideSurface(tester);
      await _launchToWorkbench(
        tester,
        FakeProjectApiService(initialProjects: [_projectHome]),
      );
      await _openAddDialogFromPage(tester);
      await _submitAddDialog(tester);

      expect(
        find.byKey(ProjectManagementKeys.createProjectConfirmKey),
        findsOneWidget,
      );
      expect(find.text('Required'), findsWidgets);
    });

    testWidgets('the dialog validates an absolute workspace path', (
      tester,
    ) async {
      _useWideSurface(tester);
      final service = FakeProjectApiService(initialProjects: [_projectHome]);
      await _launchToWorkbench(tester, service);
      await _openAddDialogFromPage(tester);
      await _fillAddDialog(tester, name: 'Test Project', path: 'relative/path');
      await _submitAddDialog(tester);

      expect(find.text('Must be an absolute path'), findsOneWidget);
      expect(service.addProjectCalls, isEmpty);
    });

    testWidgets('a pack pipeline that failed to register is reported, the '
        'project is still added (REQ-UI-075 AC-002)', (tester) async {
      _useWideSurface(tester);
      final service = FakeProjectApiService(
        initialProjects: [_projectHome],
        pipelineErrors: const [
          PackPipelineError(
            pack: 'acme',
            pipeline: 'broken.yaml',
            reason: 'malformed hitl node',
          ),
        ],
      );
      await _launchToWorkbench(tester, service);
      await _openAddDialogFromPage(tester);
      await _fillAddDialog(
        tester,
        name: 'Epsilon Project',
        path: '/home/user/epsilon',
      );
      await _submitAddDialog(tester);

      expect(_activeProjectId(tester), 'fake-2');
      final warning = find.byKey(
        ProjectManagementKeys.pipelineErrorsSnackBarKey,
      );
      expect(warning, findsOneWidget);
      for (final fragment in ['acme', 'broken.yaml', 'malformed hitl']) {
        expect(
          find.descendant(of: warning, matching: find.textContaining(fragment)),
          findsOneWidget,
        );
      }
    });

    for (final scenario in [
      (checked: true, mode: 'local-exclude'),
      (checked: false, mode: 'tracked'),
    ]) {
      testWidgets('the dialog sends ignoreMode ${scenario.mode} (AC-005)', (
        tester,
      ) async {
        _useWideSurface(tester);
        final service = FakeProjectApiService(initialProjects: [_projectHome])
          ..registrationWarnings = scenario.checked
              ? const ['.artalized/ already contains tracked files']
              : const [];
        await _launchToWorkbench(tester, service);
        await _openAddDialogFromPage(tester);
        await _fillAddDialog(
          tester,
          name: 'Untracked Project',
          path: '/home/user/untracked',
        );
        if (scenario.checked) {
          await tester.tap(
            find.byKey(ProjectManagementKeys.untrackedOptionKey),
          );
          await tester.pumpAndSettle();
        }
        await _submitAddDialog(tester);

        expect(service.addProjectCalls, hasLength(1));
        expect(service.addProjectCalls.single['ignoreMode'], scenario.mode);
        expect(
          find.byKey(ProjectManagementKeys.registrationWarningsSnackBarKey),
          scenario.checked ? findsOneWidget : findsNothing,
        );
      });
    }

    for (final scenario in [
      (root: '/home/user/cfg/demo', expectCall: true),
      (root: 'relative/cfg', expectCall: false),
    ]) {
      testWidgets('the dialog with config root ${scenario.root} '
          '(REQ-CLI-025)', (tester) async {
        _useWideSurface(tester);
        final service = FakeProjectApiService(initialProjects: [_projectHome]);
        await _launchToWorkbench(tester, service);
        await _openAddDialogFromPage(tester);
        await _fillAddDialog(
          tester,
          name: 'External Project',
          path: '/home/user/external',
        );
        await tester.tap(find.byKey(ProjectManagementKeys.configRootToggleKey));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(ProjectManagementKeys.configRootFieldKey),
          scenario.root,
        );
        await _submitAddDialog(tester);

        if (scenario.expectCall) {
          expect(service.addProjectCalls, hasLength(1));
          expect(service.addProjectCalls.single['ignoreMode'], 'external');
          expect(service.addProjectCalls.single['configRoot'], scenario.root);
          expect(_activeProjectId(tester), 'fake-2');
        } else {
          // The relative path is refused at the server boundary and the error
          // renders on the config-root field, not as a dialog-wide one.
          expect(find.text('Must be an absolute path'), findsOneWidget);
          expect(
            find.byKey(ProjectManagementKeys.configRootFieldKey),
            findsOneWidget,
          );
        }
      });
    }
  });

  // -- TC-003 ---------------------------------------------------------------

  group('TC-003: rename and remove for owned, non-home projects', () {
    FakeProjectApiService manageFixture() => FakeProjectApiService(
      initialProjects: [
        _projectHome,
        _projectA,
        _projectForeign,
        _projectLegacy,
      ],
    );

    void expectGating() {
      expect(find.byKey(ProjectsPage.renameKey(_projectA.id)), findsOneWidget);
      expect(find.byKey(ProjectsPage.removeKey(_projectA.id)), findsOneWidget);
      for (final other in [_projectHome, _projectForeign, _projectLegacy]) {
        expect(
          find.byKey(ProjectsPage.renameKey(other.id)),
          findsNothing,
          reason: 'rename must be hidden for ${other.name}',
        );
        expect(
          find.byKey(ProjectsPage.removeKey(other.id)),
          findsNothing,
          reason: 'remove must be hidden for ${other.name}',
        );
      }
    }

    testWidgets('the Projects page offers rename and remove only for an owned '
        'non-home project', (tester) async {
      _useWideSurface(tester);
      await _launchToWorkbench(tester, manageFixture());
      await _openPage(tester);
      expectGating();
    });

    testWidgets('rename updates the page, the switcher and the sidebar header when the '
        'project is active', (tester) async {
      _useWideSurface(tester);
      SharedPreferences.setMockInitialValues({
        'last-active-project/$_userId': _projectA.id,
      });
      final service = manageFixture();
      await _launchToWorkbench(tester, service);
      _expectHeaderNames('Project A');

      await _openRenameFromPage(tester, _projectA.id);
      final field = tester.widget<TextFormField>(
        find.byKey(ProjectManagementKeys.renameProjectNameFieldKey),
      );
      expect(field.controller?.text, 'Project A');
      await tester.enterText(
        find.byKey(ProjectManagementKeys.renameProjectNameFieldKey),
        'Project A Renamed',
      );
      await tester.tap(
        find.byKey(ProjectManagementKeys.renameProjectConfirmKey),
      );
      await tester.pumpAndSettle();

      expect(service.renameProjectCalls, hasLength(1));
      expect(service.renameProjectCalls.single['projectId'], _projectA.id);
      expect(service.renameProjectCalls.single['newName'], 'Project A Renamed');
      expect(_activeProjectId(tester), _projectA.id);
      _expectHeaderNames('Project A Renamed');

      await _openPage(tester);
      expect(
        find.descendant(
          of: find.byKey(ProjectsPage.cardKey(_projectA.id)),
          matching: find.text('Project A Renamed'),
        ),
        findsOneWidget,
      );
      await _openSidebarSwitcher(tester);
      expect(
        find.descendant(
          of: find.byKey(WorkbenchSidebar.switcherItemKey(_projectA.id)),
          matching: find.text('Project A Renamed'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('rename shows an inline field error on a name collision and '
        'keeps the dialog open', (tester) async {
      _useWideSurface(tester);
      final service = manageFixture()
        ..renameError = ProjectApiException(
          "Project name already exists: 'Taken Name'",
          field: 'name',
        );
      await _launchToWorkbench(tester, service);
      await _openRenameFromPage(tester, _projectA.id);
      await tester.enterText(
        find.byKey(ProjectManagementKeys.renameProjectNameFieldKey),
        'Taken Name',
      );
      await tester.tap(
        find.byKey(ProjectManagementKeys.renameProjectConfirmKey),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('already exists'), findsOneWidget);
      expect(
        find.byKey(ProjectManagementKeys.renameProjectConfirmKey),
        findsOneWidget,
      );
      // The project keeps its original name.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await _openPage(tester);
      expect(
        find.descendant(
          of: find.byKey(ProjectsPage.cardKey(_projectA.id)),
          matching: find.text('Project A'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('removing the active project leaves the workbench on the '
        'home project and drops it from the page and the switcher', (tester) async {
      _useWideSurface(tester);
      SharedPreferences.setMockInitialValues({
        'last-active-project/$_userId': _projectA.id,
      });
      final service = manageFixture();
      await _launchToWorkbench(tester, service);
      expect(_activeProjectId(tester), _projectA.id);

      await _openRemoveFromPage(tester, _projectA.id);
      // The confirmation names the project and says files are not deleted.
      expect(
        find.byKey(ProjectManagementKeys.removeProjectDialogKey),
        findsOneWidget,
      );
      expect(find.textContaining('Project A'), findsWidgets);
      expect(find.textContaining('not deleted'), findsOneWidget);
      await tester.tap(
        find.byKey(ProjectManagementKeys.removeProjectConfirmKey),
      );
      await tester.pumpAndSettle();

      expect(service.removeProjectCalls, [_projectA.id]);
      expect(_activeProjectId(tester), _projectHome.id);
      _expectHeaderNames('home');
      // The outcome states what was cleared.
      expect(
        find.byKey(ProjectManagementKeys.removeProjectSnackBarKey),
        findsOneWidget,
      );
      expect(
        find.textContaining('2 pipelines and 1 allowlist entry cleared'),
        findsOneWidget,
      );

      await _openPage(tester);
      expect(
        find.byKey(ProjectsPage.cardKey(_projectA.id)),
        findsNothing,
      );
      await _openSidebarSwitcher(tester);
      expect(
        find.byKey(WorkbenchSidebar.switcherItemKey(_projectA.id)),
        findsNothing,
      );
    });

    testWidgets('removing a project that is not active keeps the current '
        'project', (tester) async {
      _useWideSurface(tester);
      final service = manageFixture();
      await _launchToWorkbench(tester, service);
      expect(_activeProjectId(tester), _projectHome.id);

      await _openRemoveFromPage(tester, _projectA.id);
      await tester.tap(
        find.byKey(ProjectManagementKeys.removeProjectConfirmKey),
      );
      await tester.pumpAndSettle();

      expect(service.removeProjectCalls, [_projectA.id]);
      expect(_activeProjectId(tester), _projectHome.id);
      _expectHeaderNames('home');
    });

    testWidgets('a removal refused for a non-terminal run keeps the project '
        'and the dialog shows the refusal (REQ-UI-076 AC-004)', (tester) async {
      _useWideSurface(tester);
      final service = manageFixture()
        ..removeError = ProjectApiException(
          'Project has 1 non-terminal run: run-abc (running). '
          'Wait for them to finish or cancel them before removing the project.',
          field: 'project_id',
        );
      await _launchToWorkbench(tester, service);
      await _openRemoveFromPage(tester, _projectA.id);
      await tester.tap(
        find.byKey(ProjectManagementKeys.removeProjectConfirmKey),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(ProjectManagementKeys.removeProjectDialogKey),
        findsOneWidget,
      );
      expect(
        find.byKey(ProjectManagementKeys.removeProjectErrorKey),
        findsOneWidget,
      );
      expect(find.textContaining('run-abc'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await _openPage(tester);
      expect(
        find.byKey(ProjectsPage.cardKey(_projectA.id)),
        findsOneWidget,
      );
    });
  });

  // -- TC-004 ---------------------------------------------------------------

  group('TC-004: the no-project workbench', () {
    testWidgets('a failed project list shows the error with Retry; a '
        'successful retry opens the home project', (tester) async {
      _useWideSurface(tester);
      final service = FakeProjectApiService(
        initialProjects: [_projectA, _projectHome],
        shouldFail: true,
      );
      await tester.pumpWidget(_buildApp(service));
      await pumpUntil(
        tester,
        () => find.byKey(WorkbenchNoProjectShell.rootKey).evaluate().isNotEmpty,
        description: 'the no-project workbench',
      );
      await tester.pumpAndSettle();

      expect(find.byType(ErrorNotice), findsOneWidget);
      expect(find.byKey(ErrorNotice.retryKey), findsOneWidget);
      expect(find.byType(WorkbenchShell), findsNothing);

      service.shouldFail = false;
      await tester.tap(find.byKey(ErrorNotice.retryKey));
      await waitForWorkbench(tester);

      expect(find.byType(WorkbenchNoProjectShell), findsNothing);
      expect(_activeProjectId(tester), _projectHome.id);
    });

    testWidgets('an empty project list shows Add project; adding one opens '
        'the workbench on it', (tester) async {
      _useWideSurface(tester);
      final service = FakeProjectApiService();
      await tester.pumpWidget(_buildApp(service));
      await pumpUntil(
        tester,
        () =>
            find.byKey(WorkbenchNoProjectShell.emptyKey).evaluate().isNotEmpty,
        description: 'the no-project empty state',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(WorkbenchNoProjectShell.addProjectKey), findsOneWidget);

      await tester.tap(find.byKey(WorkbenchNoProjectShell.addProjectKey));
      await tester.pumpAndSettle();
      await _fillAddDialog(
        tester,
        name: 'First Project',
        path: '/home/user/first',
      );
      await _submitAddDialog(tester);
      await waitForWorkbench(tester);

      expect(find.byType(WorkbenchNoProjectShell), findsNothing);
      expect(_activeProjectId(tester), 'fake-1');
      _expectHeaderNames('First Project');
    });

    testWidgets('an unreachable server shows the connection state, the '
        'server switcher, no Add project, and Settings with sign-out', (
      tester,
    ) async {
      _useWideSurface(tester);
      _healthServer.respondTo('/health', _downHealth);
      final service = FakeProjectApiService(shouldFail: true);
      await tester.pumpWidget(_buildApp(service));
      await pumpUntil(
        tester,
        () => find
            .byKey(WorkbenchNoProjectShell.disconnectedKey)
            .evaluate()
            .isNotEmpty,
        description: 'the disconnected no-project state',
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byKey(WorkbenchNoProjectShell.addProjectKey), findsNothing);
      expect(find.byKey(WorkbenchNoProjectShell.retryKey), findsOneWidget);
      expect(find.byKey(EndpointChip.chipKey), findsOneWidget);

      await tester.tap(find.byKey(WorkbenchNoProjectShell.settingsKey));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.byKey(SettingsScreen.logoutButtonKey), findsOneWidget);
    });
  });

  group('TC-004 (bug-001): a server that never answers', () {
    testWidgets('launch resolution gives up and shows the no-project workbench '
        'with the server switcher and Retry, not a blank frame', (
      tester,
    ) async {
      _useWideSurface(tester);
      final previousTimeout = AuthGate.resolutionTimeout;
      AuthGate.resolutionTimeout = const Duration(milliseconds: 500);
      addTearDown(() => AuthGate.resolutionTimeout = previousTimeout);
      final service = _HangingProjectApiService();
      await tester.pumpWidget(_buildApp(service));
      await pumpUntil(
        tester,
        () => find.byKey(WorkbenchNoProjectShell.rootKey).evaluate().isNotEmpty,
        description: 'the no-project workbench after the resolution timeout',
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(EndpointChip.chipKey), findsOneWidget);
      expect(find.byKey(WorkbenchNoProjectShell.retryKey), findsOneWidget);
      expect(find.byType(WorkbenchShell), findsNothing);

      service.release([_projectA]);
      await waitForWorkbench(tester);
      expect(_activeProjectId(tester), _projectA.id);
    });
  });

  // -- TC-005 ---------------------------------------------------------------

  group('TC-005: the compact app-bar switcher', () {
    testWidgets('Manage projects opens the page with Add project and gated '
        'rename/remove; adding switches the compact title', (tester) async {
      _useCompactSurface(tester);
      final service = FakeProjectApiService(
        initialProjects: [
          _projectHome,
          _projectA,
          _projectForeign,
          _projectLegacy,
        ],
      );
      await tester.pumpWidget(_buildApp(service));
      await pumpUntil(
        tester,
        () => find.byType(CompactShell).evaluate().isNotEmpty,
        description: 'the compact shell',
        timeout: const Duration(seconds: 30),
      );
      await tester.pumpAndSettle();
      expect(_activeProjectId(tester), _projectHome.id);

      await _openCompactSwitcher(tester);
      await tester.tap(find.byKey(ProjectMenu.manageProjectsKey));
      await tester.pumpAndSettle();
      expect(find.byKey(ProjectsPage.addProjectKey), findsOneWidget);
      expect(find.byKey(ProjectsPage.renameKey(_projectA.id)), findsOneWidget);
      expect(find.byKey(ProjectsPage.removeKey(_projectA.id)), findsOneWidget);
      for (final other in [_projectHome, _projectForeign, _projectLegacy]) {
        expect(find.byKey(ProjectsPage.renameKey(other.id)), findsNothing);
        expect(find.byKey(ProjectsPage.removeKey(other.id)), findsNothing);
      }

      await tester.tap(find.byKey(ProjectsPage.addProjectKey));
      await tester.pumpAndSettle();
      await _fillAddDialog(tester, name: 'Phone Project', path: '/home/u/p');
      await _submitAddDialog(tester);

      expect(_activeProjectId(tester), 'fake-5');
      expect(
        find.descendant(
          of: find.byKey(CompactShell.appBarProjectSwitcherKey),
          matching: find.text('Phone Project'),
        ),
        findsOneWidget,
      );
    });
  });
}

/// TC-001 (e): neither the no-project workbench nor any trace of the removed
/// Projects screen (its project tiles and section headers) is in the tree.
void _expectNoPickerSurface() {
  expect(find.byType(WorkbenchNoProjectShell), findsNothing);
  expect(
    find.byWidgetPredicate((widget) {
      final key = widget.key;
      return key is ValueKey<String> &&
          (key.value == 'project-tile' ||
              key.value.startsWith('projects-section-header') ||
              key.value.startsWith('running-tile'));
    }),
    findsNothing,
  );
}

/// A project service whose `loadProjects` stays pending until [release] --
/// a server that accepts the connection but never answers.
class _HangingProjectApiService extends FakeProjectApiService {
  final Completer<List<Project>> _gate = Completer<List<Project>>();

  void release(List<Project> projects) => _gate.complete(projects);

  @override
  Future<List<Project>> loadProjects() => _gate.future;
}
