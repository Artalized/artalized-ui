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

// REQ-UI-135: the Projects page in the real app. Opened from the rail and from
// "Manage projects" in the sidebar and phone switchers; adds, renames and
// removes a project; its counts lead to that project's runs. The last group
// walks the offline demo, whose fakes seed the page. The per-field details are
// in test/projects_page_test.dart; the dialogs' own cases in
// req_ui_120_test.dart.

import 'package:artalized_ui/artalized_ui.dart';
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
import 'helpers/fake_pipeline_monitor_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/fake_secure_session_store.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

const _userId = 'test-user'; // FakeAuthClient's default userId.

Project _project(String id, String name, {bool home = false}) => Project(
  id: id,
  name: name,
  workspacePath: '/tmp/$id',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
  ownerId: _userId,
  home: home,
);

final _home = _project('project-home', 'home', home: true);
final _alpha = _project('project-a', 'Project A');
final _beta = _project('project-b', 'Project B');

const _betaPipeline = Pipeline(
  id: 'pipe-b',
  pipelineConfig: 'b.yaml',
  status: 'registered',
);
const _betaRun = PipelineRun(
  id: 'run-b1',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

late MockServer _healthServer;

void _useSurface(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}

const _wide = Size(1440, 900);
const _phone = Size(360, 800);

Future<FakeProjectApiService> _launch(WidgetTester tester, Size size) async {
  _useSurface(tester, size);
  final service = FakeProjectApiService(initialProjects: [_home, _alpha, _beta])
    ..addedProjectOwnerId = _userId;
  await tester.pumpWidget(
    ArtalizedApp(
      initialServerUrl: _healthServer.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      authClient: FakeAuthClient(userId: _userId),
      sessionStore: FakeSecureSessionStore(
        initial: const PersistedSession(sessionToken: 'tok', userId: _userId),
      ),
      projectApiService: service,
      pipelineApiService: FakePipelineApiService(),
      monitorServiceFactory: (_, _) => FakePipelineMonitorApiService(),
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(),
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(
        pipelinesByProject: {
          _beta.id: [_betaPipeline],
        },
        runsByPipeline: {
          _betaPipeline.id: [_betaRun],
        },
      ),
      packsApiServiceFactory: () => FakePacksApiService(),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
    ),
  );
  await waitForWorkbench(tester);
  return service;
}

String _activeProjectId(WidgetTester tester) => tester
    .element(
      find.byType(_size(tester).width < 600 ? CompactShell : WorkbenchPageHost),
    )
    .read<Project>()
    .id;

Size _size(WidgetTester tester) =>
    tester.view.physicalSize / tester.view.devicePixelRatio;

Future<void> _tapKey(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

Future<void> _addRenameRemove(
  WidgetTester tester,
  FakeProjectApiService service,
  Future<void> Function() openPage,
) async {
  await openPage();
  await _tapKey(tester, ProjectsPage.addProjectKey);
  await tester.enterText(
    find.byKey(ProjectManagementKeys.projectNameFieldKey),
    'Gamma',
  );
  await tester.enterText(
    find.byKey(ProjectManagementKeys.workspacePathFieldKey),
    '/srv/gamma',
  );
  await _tapKey(tester, ProjectManagementKeys.createProjectConfirmKey);
  const addedId = 'fake-4';
  expect(_activeProjectId(tester), addedId);

  await openPage();
  expect(find.byKey(ProjectsPage.currentKey(addedId)), findsOneWidget);
  await _tapKey(tester, ProjectsPage.renameKey(addedId));
  await tester.enterText(
    find.byKey(ProjectManagementKeys.renameProjectNameFieldKey),
    'Gamma renamed',
  );
  await _tapKey(tester, ProjectManagementKeys.renameProjectConfirmKey);
  expect(service.renameProjectCalls.single['newName'], 'Gamma renamed');
  expect(
    find.descendant(
      of: find.byKey(ProjectsPage.cardKey(addedId)),
      matching: find.text('Gamma renamed'),
    ),
    findsOneWidget,
  );

  await _tapKey(tester, ProjectsPage.removeKey(addedId));
  await _tapKey(tester, ProjectManagementKeys.removeProjectConfirmKey);
  expect(service.removeProjectCalls, [addedId]);
  expect(_activeProjectId(tester), _home.id);
  await openPage();
  expect(find.byKey(ProjectsPage.cardKey(addedId)), findsNothing);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    _healthServer = await MockServer.start();
    _healthServer.respondTo(
      '/health',
      (_) => const MockResponse(body: '{"status":"ok"}'),
    );
  });

  tearDown(() => _healthServer.stop());

  testWidgets('the rail opens the page in the main area, never a popup', (
    tester,
  ) async {
    await _launch(tester, _wide);

    await tester.tap(find.byKey(WorkbenchRail.projectsKey));
    await tester.pumpAndSettle();

    expect(find.byType(PopupMenuItem<ProjectMenuAction>), findsNothing);
    expect(
      find.descendant(
        of: find.byType(WorkbenchPageHost),
        matching: find.byType(ProjectsPage),
      ),
      findsOneWidget,
    );
    expect(
      tester.widget<NavigationRail>(find.byType(NavigationRail)).selectedIndex,
      0,
    );
  });

  testWidgets('Manage projects ends the sidebar switcher and opens the page', (
    tester,
  ) async {
    await _launch(tester, _wide);

    await tester.tap(find.byKey(WorkbenchSidebar.switcherKey));
    await tester.pumpAndSettle();
    expect(find.byKey(ProjectMenu.runningCountKey(_beta.id)), findsOneWidget);
    expect(find.byKey(WorkbenchSidebar.currentProjectMarkKey), findsOneWidget);
    expect(find.text('Add project'), findsNothing);
    expect(find.text('Rename'), findsNothing);
    expect(find.text('Remove'), findsNothing);
    await tester.tap(find.byKey(ProjectMenu.manageProjectsKey));
    await tester.pumpAndSettle();

    expect(find.byType(ProjectsPage), findsOneWidget);
  });

  testWidgets('add, rename and remove a project on the page', (tester) async {
    final service = await _launch(tester, _wide);
    await _addRenameRemove(tester, service, () => openProjectsPage(tester));
  });

  testWidgets('on a phone Manage projects fills the screen and manages '
      'projects', (tester) async {
    final service = await _launch(tester, _phone);
    Future<void> openPage() async {
      await tester.tap(find.byKey(CompactShell.appBarProjectSwitcherKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ProjectMenu.manageProjectsKey));
      await tester.pumpAndSettle();
    }

    await openPage();
    expect(find.byType(ProjectsPage), findsOneWidget);
    expect(tester.getSize(find.byType(ProjectsPage)).width, _phone.width);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(CompactContentHost.closeButtonKey));
    await tester.pumpAndSettle();
    expect(find.byType(ProjectsPage), findsNothing);

    await _addRenameRemove(tester, service, openPage);
  });

  for (final surface in [_wide, _phone]) {
    testWidgets('a count opens that project\'s runs at '
        '${surface.width.toInt()} px', (tester) async {
      await _launch(tester, surface);
      if (surface == _phone) {
        await tester.tap(find.byKey(CompactShell.appBarProjectSwitcherKey));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ProjectMenu.manageProjectsKey));
        await tester.pumpAndSettle();
      } else {
        await openProjectsPage(tester);
      }
      await _tapKey(tester, ProjectsPage.runningCountKey(_beta.id));

      expect(_activeProjectId(tester), _beta.id);
      expect(find.byType(ProjectsPage), findsNothing);
      if (surface == _phone) {
        expect(find.byType(CompactRunsView), findsOneWidget);
      } else {
        expect(
          tester
              .widget<ChoiceChip>(
                find.byKey(
                  WorkbenchRunsDocument.statusFilterKey(
                    RunsStatusFilter.active.name,
                  ),
                ),
              )
              .selected,
          isTrue,
        );
        expect(
          find.byKey(WorkbenchRunsDocument.rowKey(_betaRun.id)),
          findsOneWidget,
        );
      }
    });
  }

  testWidgets('the page is operable from the keyboard', (tester) async {
    await _launch(tester, _wide);
    await openProjectsPage(tester);

    // From the page's first control, Tab reaches a card's Open button and
    // Enter activates it.
    Focus.of(
      tester.element(
        find.descendant(
          of: find.byKey(ProjectsPage.addProjectKey),
          matching: find.text('Add project'),
        ),
      ),
    ).requestFocus();
    await tester.pumpAndSettle();
    bool openFocused() => Focus.of(
      tester.element(
        find.descendant(
          of: find.byKey(ProjectsPage.openKey(_alpha.id)),
          matching: find.text('Open'),
        ),
      ),
    ).hasPrimaryFocus;
    for (var i = 0; i < 20 && !openFocused(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    expect(openFocused(), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_activeProjectId(tester), _alpha.id);
  });

  testWidgets('the offline demo carries the page', (tester) async {
    _useSurface(tester, _wide);
    await tester.pumpWidget(buildDemoApp());
    await pumpUntil(
      tester,
      () => find.byKey(LoginScreen.loginButtonKey).evaluate().isNotEmpty,
      description: 'demo login screen',
    );
    await tester.tap(find.byKey(LoginScreen.loginButtonKey));
    await pumpUntil(
      tester,
      () => find.byKey(WorkbenchRail.projectsKey).evaluate().isNotEmpty,
      description: 'the demo workbench',
    );
    await tester.tap(find.byKey(WorkbenchRail.projectsKey));
    // The demo's ticker never settles, so wait for what the page shows.
    await pumpUntil(
      tester,
      () => find
          .descendant(
            of: find.byKey(
              ProjectsPage.waitingCountKey('demo-project-sandbox'),
            ),
            matching: find.text('1 waiting for you'),
          )
          .evaluate()
          .isNotEmpty,
      description: "Demo Sandbox's waiting run on the Projects page",
      timeout: const Duration(seconds: 30),
    );
    for (final project in demoSeedProjects()) {
      expect(find.byKey(ProjectsPage.cardKey(project.id)), findsOneWidget);
    }
    expect(
      find.byKey(ProjectsPage.homeKey('demo-project-home')),
      findsOneWidget,
    );
    expect(
      find.byKey(ProjectsPage.renameKey('demo-project-home')),
      findsNothing,
    );
  });
}
