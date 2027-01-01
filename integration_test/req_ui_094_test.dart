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

// REQ-UI-094 task-09: TC-001 through TC-004 -- resuming the last active
// project on launch/sign-in (AC-1), the launch fallback (REQ-UI-120 reversed
// AC-2: the workbench opens on the home project instead of a Projects
// screen) and the no-project workbench's stripped chrome, persisting a
// rail-driven switch (AC-3), and the
// start page replacing the empty tab area (AC-4) -- since REQ-UI-111 the
// project overview tab carries the start page's View all runs and Quick
// launch. TC-005 is manual demo
// verification and belongs to task-08.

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
import 'helpers/fake_pipeline_launcher_api_service.dart';
import 'helpers/fake_pipeline_monitor_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/fake_secure_session_store.dart';
import 'helpers/mock_server.dart';
import 'helpers/shell_navigation.dart';

const _userId = 'test-user'; // FakeAuthClient's default userId.

const _projectA = Project(
  id: 'project-a',
  name: 'Project A',
  workspacePath: '/tmp/project-a',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _projectB = Project(
  id: 'project-b',
  name: 'Project B',
  workspacePath: '/tmp/project-b',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _projectHome = Project(
  id: 'project-home',
  name: 'home',
  workspacePath: '/tmp/home',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
  home: true,
);

const _pipelineA = Pipeline(
  id: 'pipe-a',
  pipelineConfig: '.artalized/pipelines/a.yaml',
  status: 'registered',
  userInvocable: true,
);

const _hitlRun = PipelineRun(
  id: 'run-hitl',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

const _plainRun = PipelineRun(
  id: 'run-plain',
  runNumber: 2,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:01:00Z',
);

// Minimal fake editor service: none of these tests open an editor tab, but
// ArtalizedApp requires the parameter.
class _NoopEditorApiService implements PipelineEditorApiService {

  @override
  Future<List<BindingCopyTarget>> bindingCopyTargets(
    String workspace,
    String sourcePipelineConfig,
  ) async => const <BindingCopyTarget>[];

  @override
  Future<List<String>> copyBindings(
    String workspace,
    String sourcePipelineConfig,
  ) async => const <String>[];
  @override
  Future<PipelineReadResult> readPipeline(
    String workspace,
    String pipelineConfig,
  ) async => const PipelineReadResult(yaml: '');

  @override
  Future<String?> writePipeline(
    String workspace,
    String pipelineConfig,
    String yaml,
  ) async => null;

  @override
  Future<StubRunReport?> stubRunPipeline(
    String workspace,
    String pipelineConfig,
  ) async => null;

  @override
  Future<PipelineValidationResult> validatePipeline(
          String workspace, String pipelineConfig, String yaml) async =>
      const PipelineValidationResult(valid: true);

  @override
  Future<ReviewReport?> reviewPipeline(
    String workspace,
    String pipelineConfig,
  ) async => null;

  @override
  Future<WorkspaceBrowseResult> browseWorkspace(
    String projectId,
    String path,
  ) async => const WorkspaceBrowseResult(path: '', entries: []);

  @override
  Future<Map<String, String>> readArtializedModels(String workspace) async =>
      const {};

  @override
  Future<Map<String, String>> readArtializedConfigKeys(
    String workspace,
  ) async => const {};

  @override
  Future<List<ContractInfo>> readWorkspaceContracts(String workspace) async =>
      const [];
}

/// Builds an [ArtalizedApp] with every API surface faked, no live server
/// involved (this suite never needs a WebSocket-backed monitor -- the run
/// monitor tabs it opens use [FakePipelineMonitorApiService]).
/// REQ-BUG-011: the no-project workbench only offers Add project while the
/// server is reachable, so every [_buildApp] points at a healthy `/health`.
late MockServer _healthServer;

Widget _buildApp({
  required List<Project> projects,
  FakeSecureSessionStore? sessionStore,
  FakeRunningPipelinesApiService? runningApi,
  FakePipelineOverviewApiService? overviewApi,
  Duration? projectLoadDelay,
  bool projectListFails = false,
  List<ServerEndpoint>? endpoints,
}) {
  return ArtalizedApp(
    initialEndpoints: endpoints,
    initialServerUrl: _healthServer.url,
    authClient: FakeAuthClient(userId: _userId),
    sessionStore: sessionStore ?? FakeSecureSessionStore(),
    projectApiService: FakeProjectApiService(
      initialProjects: projects,
      loadDelay: projectLoadDelay,
      shouldFail: projectListFails,
    ),
    pipelineApiService: FakePipelineApiService(initialPipelines: const [_pipelineA]),
    // A non-empty scan so the launcher renders its form and waits for
    // interaction, rather than auto-triggering immediately (AC-005's
    // empty-descriptor-list behavior, which would close the dialog before
    // a test ever gets to assert on it).
    pipelineLauncherApiService: FakePipelineLauncherApiService(
      scan: const [
        InputDescriptor(inputId: 'note', label: 'Note', type: InputType.text),
      ],
    ),
    editorApiService: _NoopEditorApiService(),
    monitorServiceFactory: (_, _) => FakePipelineMonitorApiService(),
    pipelineOverviewApiServiceFactory: () =>
        overviewApi ?? FakePipelineOverviewApiService(),
    runningPipelinesApiServiceFactory: () =>
        runningApi ?? FakeRunningPipelinesApiService(),
    packsApiServiceFactory: () => FakePacksApiService(),
    incidentsApiServiceFactory: () => FakeIncidentsApiService(),
  );
}

/// TC-001/TC-003 step 3/7's frame-by-frame pump: asserts the no-project
/// workbench is never built at any intermediate frame while waiting for
/// `WorkbenchShell` to mount, rather than settling once and checking only
/// the final frame -- which cannot distinguish "never shown" from "shown
/// for two frames".
Future<void> _pumpUntilShellWithNoPlaceholderFrame(WidgetTester tester) async {
  for (var i = 0; i < 60; i++) {
    expect(
      find.byType(WorkbenchNoProjectShell),
      findsNothing,
      reason: 'the no-project workbench must never be built while resuming',
    );
    if (find.byType(WorkbenchShell).evaluate().isNotEmpty) break;
    await tester.pump(const Duration(milliseconds: 25));
  }
  await tester.pumpAndSettle();
  expect(find.byType(WorkbenchShell), findsOneWidget);
}

/// REQ-UI-111 AC-001, retargeted by REQ-UI-128: resuming into a project lands
/// on the editor with the Overview destination shown (no tab), not merely on
/// the project's shell.
void _expectOverviewTabFocused(WidgetTester tester) {
  final pageController = Provider.of<WorkbenchPageController>(
    tester.element(find.byType(WorkbenchPageHost)),
    listen: false,
  );
  expect(pageController.activePage, isNull);
  expect(pageController.activeDestination, WorkbenchDestination.overview);
  expect(find.byKey(ProjectOverviewTab.rootKey), findsOneWidget);
}

/// The project ids currently recorded as last active, across every scope.
Future<Set<String>> _persistedLastActiveProjectIds() async {
  final prefs = await SharedPreferences.getInstance();
  return {
    for (final key in prefs.getKeys())
      if (key.startsWith('last-active-project/') && prefs.getString(key) != null)
        prefs.getString(key)!,
  };
}

/// Enlarges the test surface so the overview tab's sections are all
/// built and hittable without scrolling -- must be called before pumping.
void _useTallSurface(WidgetTester tester) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1200, 2400);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    _healthServer = await MockServer.start();
    _healthServer.respondTo(
      '/health',
      (_) => const MockResponse(body: '{"status":"ok"}'),
    );
  });

  tearDown(() async {
    await _healthServer.stop();
  });

  group('TC-001 (AC-1): resume the last active project', () {
    testWidgets('launch (persisted session) resumes into the recorded project '
        'with no no-project frame', (tester) async {
      SharedPreferences.setMockInitialValues({
        'last-active-project/$_userId': _projectA.id,
      });
      await tester.pumpWidget(_buildApp(
        projects: const [_projectA, _projectB],
        sessionStore: FakeSecureSessionStore(
          initial: const PersistedSession(sessionToken: 'tok', userId: _userId),
        ),
      ));

      await _pumpUntilShellWithNoPlaceholderFrame(tester);

      final shell = tester.widget<WorkbenchShell>(find.byType(WorkbenchShell));
      expect(shell.key, const ValueKey('workbench-shell-project-a'));
      _expectOverviewTabFocused(tester);
    });

    testWidgets('sign-in resumes into the recorded project with no '
        'no-project frame', (tester) async {
      SharedPreferences.setMockInitialValues({
        'last-active-project/$_userId': _projectA.id,
      });
      await tester.pumpWidget(_buildApp(projects: const [_projectA, _projectB]));
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));

      await _pumpUntilShellWithNoPlaceholderFrame(tester);

      final shell = tester.widget<WorkbenchShell>(find.byType(WorkbenchShell));
      expect(shell.key, const ValueKey('workbench-shell-project-a'));
      _expectOverviewTabFocused(tester);
    });
  });

  group('TC-002 (AC-2, reversed by REQ-UI-120): launch fallback and the '
      'no-project workbench chrome', () {
    testWidgets('case A: nothing recorded opens the home project, no '
        'no-project workbench', (tester) async {
      await tester.pumpWidget(
        _buildApp(projects: const [_projectA, _projectB, _projectHome]),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await _pumpUntilShellWithNoPlaceholderFrame(tester);

      expect(find.byType(WorkbenchNoProjectShell), findsNothing);
      final shell = tester.widget<WorkbenchShell>(find.byType(WorkbenchShell));
      expect(shell.project.id, _projectHome.id);
    });

    testWidgets('case B: a recorded project that no longer exists falls back '
        'to the home project', (tester) async {
      SharedPreferences.setMockInitialValues({
        'last-active-project/$_userId': 'project-deleted',
      });
      await tester.pumpWidget(
        _buildApp(projects: const [_projectA, _projectB, _projectHome]),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await _pumpUntilShellWithNoPlaceholderFrame(tester);

      expect(find.byType(WorkbenchNoProjectShell), findsNothing);
      final shell = tester.widget<WorkbenchShell>(find.byType(WorkbenchShell));
      expect(shell.project.id, _projectHome.id);
    });

    testWidgets('case B2: with no project flagged home, the first listed '
        'project opens', (tester) async {
      await tester.pumpWidget(_buildApp(projects: const [_projectA, _projectB]));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await _pumpUntilShellWithNoPlaceholderFrame(tester);

      final shell = tester.widget<WorkbenchShell>(find.byType(WorkbenchShell));
      expect(shell.project.id, _projectA.id);
    });

    testWidgets(
        'case C: when the project list fails the no-project workbench keeps '
        'Settings and Sign out reachable',
        (tester) async {
      await tester.pumpWidget(
        _buildApp(projects: const [_projectA], projectListFails: true),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pumpAndSettle();

      expect(find.byKey(WorkbenchNoProjectShell.rootKey), findsOneWidget);
      expect(find.byType(WorkbenchShell), findsNothing);
      expect(find.byType(SettingsScreen), findsNothing);
      expect(find.byKey(const Key('open-settings')), findsNothing);
      expect(find.byKey(const Key('logout-button')), findsNothing);

      // The relocated affordance is present and functional.
      expect(find.byKey(WorkbenchNoProjectShell.settingsKey), findsOneWidget);
      expect(find.byKey(WorkbenchNoProjectShell.signOutKey), findsOneWidget);
      await tester.tap(find.byKey(WorkbenchNoProjectShell.settingsKey));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
    });

    testWidgets(
        'case D: a slow-loading project list shows neither the no-project '
        'workbench nor a shell in flight, then resolves to the recorded '
        'project',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'last-active-project/$_userId': _projectA.id,
      });
      await tester.pumpWidget(_buildApp(
        projects: const [_projectA, _projectB],
        sessionStore: FakeSecureSessionStore(
          initial: const PersistedSession(sessionToken: 'tok', userId: _userId),
        ),
        projectLoadDelay: const Duration(milliseconds: 300),
      ));

      // While the list is in flight, neither surface has appeared yet.
      for (var i = 0; i < 5; i++) {
        expect(find.byType(WorkbenchNoProjectShell), findsNothing);
        expect(find.byType(WorkbenchShell), findsNothing);
        await tester.pump(const Duration(milliseconds: 25));
      }

      await _pumpUntilShellWithNoPlaceholderFrame(tester);
      final shell = tester.widget<WorkbenchShell>(find.byType(WorkbenchShell));
      expect(shell.key, const ValueKey('workbench-shell-project-a'));
    });
  });

  group('TC-003 (AC-3): rail-driven project switch persists', () {
    testWidgets(
        'switching projects from the rail switches in place and persists the '
        'new project, which the next launch resumes into', (tester) async {
      // The record is scoped to the endpoint, so the endpoint's id must be
      // stable across the relaunch below (a seeded endpoint gets a fresh id
      // on every mount).
      final endpoint = ServerEndpoint(
        id: 'endpoint-094',
        url: _healthServer.url,
        name: 'Local',
        colorValue: 0xFF1565C0,
      );
      SharedPreferences.setMockInitialValues({
        'last-active-project/${endpoint.id}/$_userId': _projectA.id,
      });
      await tester.pumpWidget(_buildApp(
        endpoints: [endpoint],
        projects: const [_projectA, _projectB],
        sessionStore: FakeSecureSessionStore(
          initial: const PersistedSession(sessionToken: 'tok', userId: _userId),
        ),
      ));
      await _pumpUntilShellWithNoPlaceholderFrame(tester);

      final beforeState =
          tester.state(find.byType(WorkbenchShell));

      await switchProjectFromSidebar(tester, _projectB.id);

      // Read the switched-to project from the shell's own `Provider<Project>`
      // (updated by `switchProject`'s internal `setState`) -- NOT from the
      // `WorkbenchShell` widget's `project` constructor field, which stays
      // whatever `AuthGate` last built it with (unchanged by a switch,
      // by design: this in-place switch never triggers a rebuild of AuthGate).
      final currentProject = Provider.of<Project>(
        tester.element(find.byType(WorkbenchRail)),
        listen: false,
      );
      expect(currentProject.id, _projectB.id);
      // Switched in place, not remounted: the shell's State instance and
      // its ValueKey are both unchanged.
      final shellAfter =
          tester.widget<WorkbenchShell>(find.byType(WorkbenchShell));
      expect(
        tester.state(find.byType(WorkbenchShell)),
        same(beforeState),
        reason: 'a remount would discard switchProject\'s in-place work',
      );
      expect(shellAfter.key, const ValueKey('workbench-shell-project-a'));

      expect(await _persistedLastActiveProjectIds(), {_projectB.id});

      // No-op guard: switching to the same project again leaves the
      // persisted value unchanged.
      await switchProjectFromSidebar(tester, _projectB.id);
      expect(await _persistedLastActiveProjectIds(), {_projectB.id});

      // Relaunch: a fresh app against the same (mocked) preferences backend
      // resumes into project-b, not project-a -- proving the write and the
      // resume read agree.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pumpWidget(_buildApp(
        endpoints: [endpoint],
        projects: const [_projectA, _projectB],
        sessionStore: FakeSecureSessionStore(
          initial: const PersistedSession(sessionToken: 'tok', userId: _userId),
        ),
      ));
      await _pumpUntilShellWithNoPlaceholderFrame(tester);
      final relaunchedShell =
          tester.widget<WorkbenchShell>(find.byType(WorkbenchShell));
      expect(relaunchedShell.project.id, _projectB.id);
    });
  });

  group('TC-004 (AC-4): the overview tab carries the start page features', () {
    Future<FakeRunningPipelinesApiService> pumpIntoProjectA(
      WidgetTester tester, {
      required List<RunningRunSummary> terminalRuns,
    }) async {
      SharedPreferences.setMockInitialValues({
        'last-active-project/$_userId': _projectA.id,
      });
      final runningApi = FakeRunningPipelinesApiService(
        pipelinesByProject: {
          _projectA.id: const [_pipelineA],
        },
        runsByPipeline: {
          _pipelineA.id: const [_hitlRun, _plainRun],
        },
      );
      final overviewApi = FakePipelineOverviewApiService(
        initialPipelines: const [_pipelineA],
        initialTerminal: terminalRuns,
      );
      await tester.pumpWidget(_buildApp(
        projects: const [_projectA],
        sessionStore: FakeSecureSessionStore(
          initial: const PersistedSession(sessionToken: 'tok', userId: _userId),
        ),
        runningApi: runningApi,
        overviewApi: overviewApi,
      ));
      await _pumpUntilShellWithNoPlaceholderFrame(tester);
      return runningApi;
    }

    List<RunningRunSummary> terminalRuns(int count) => List.generate(
      count,
      (i) => RunningRunSummary(
        pipelineId: _pipelineA.id,
        run: PipelineRun(
          id: 'term-$i',
          runNumber: i,
          branch: 'main',
          status: 'completed',
          startedAt:
              '2026-01-${(i + 1).toString().padLeft(2, '0')}T00:00:00Z',
        ),
      ),
    );

    testWidgets(
        'the overview tab (not the old placeholder) shows a '
        'View all runs button, and no run rows (REQ-UI-099, REQ-UI-111)',
        (tester) async {
      _useTallSurface(tester);
      final runningApi = await pumpIntoProjectA(
        tester,
        terminalRuns: terminalRuns(12),
      );

      expect(find.byKey(ProjectOverviewTab.rootKey), findsOneWidget);
      expect(find.byType(ProjectOverviewTab), findsOneWidget);
      expect(
        find.text('No tabs open. Pick a destination from the rail.'),
        findsNothing,
      );
      expect(find.byKey(ProjectOverviewTab.viewAllRunsKey), findsOneWidget);

      runningApi.emitNodeRunState(
        NodeRunStateChange(
          runId: _hitlRun.id,
          nodeRunId: 'nr-1',
          nodeId: 'node-1',
          nodeName: 'Approval',
          status: 'hitl_needed',
        ),
      );
      await tester.pumpAndSettle();

      // The run lives in the sidebar's Needs you section, never on the
      // overview tab.
      expect(
        find.byKey(WorkbenchSidebar.needsYouRowKey(_hitlRun.id, 'Approval')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(ProjectOverviewTab),
          matching: find.byType(WorkbenchRunRow),
        ),
        findsNothing,
      );

      // View all runs lands on the Runs tab listing every run.
      await tester.tap(find.byKey(ProjectOverviewTab.viewAllRunsKey));
      await tester.pumpAndSettle();
      expect(find.byType(WorkbenchRunsDocument), findsOneWidget);
      expect(
        find.byKey(WorkbenchRunsDocument.rowKey('term-11')),
        findsOneWidget,
      );
    });

    testWidgets('tapping a needs-you row opens its run monitor tab',
        (tester) async {
      _useTallSurface(tester);
      final runningApi = await pumpIntoProjectA(tester, terminalRuns: const []);
      runningApi.emitNodeRunState(
        NodeRunStateChange(
          runId: _hitlRun.id,
          nodeRunId: 'nr-1',
          nodeId: 'node-1',
          nodeName: 'Approval',
          status: 'hitl_needed',
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(WorkbenchSidebar.needsYouRowKey(_hitlRun.id, 'Approval')),
      );
      await tester.pumpAndSettle();

      final pageId = WorkbenchPage.idFor(
        kind: WorkbenchPageKind.runMonitor,
        runId: _hitlRun.id,
      );
      expect(pagesOf(tester).activePage?.id, pageId);
      expect(find.byType(PipelineMonitorScreen), findsOneWidget);
      expect(find.byKey(ProjectOverviewTab.rootKey), findsNothing);

      await leavePage(tester);
      expect(find.byKey(ProjectOverviewTab.rootKey), findsOneWidget);
      expect(find.byType(ProjectOverviewTab), findsOneWidget);
    });

    testWidgets('tapping a Runs-tab row opens its run monitor tab',
        (tester) async {
      _useTallSurface(tester);
      await pumpIntoProjectA(tester, terminalRuns: terminalRuns(1));

      await openRunFromRunsPage(tester, 'term-0');

      final pageId = WorkbenchPage.idFor(
        kind: WorkbenchPageKind.runMonitor,
        runId: 'term-0',
      );
      expect(pagesOf(tester).activePage?.id, pageId);
      expect(find.byType(PipelineMonitorScreen), findsOneWidget);
    });

    testWidgets('every section still renders (with its empty state) when '
        'there is no data', (tester) async {
      SharedPreferences.setMockInitialValues({
        'last-active-project/$_userId': _projectA.id,
      });
      await tester.pumpWidget(_buildApp(
        projects: const [_projectA],
        sessionStore: FakeSecureSessionStore(
          initial: const PersistedSession(sessionToken: 'tok', userId: _userId),
        ),
        runningApi: FakeRunningPipelinesApiService(),
        overviewApi: FakePipelineOverviewApiService(),
      ));
      await _pumpUntilShellWithNoPlaceholderFrame(tester);

      expect(find.byKey(ProjectOverviewTab.viewAllRunsKey), findsOneWidget);
      expect(
        find.byKey(ProjectOverviewTab.emptyAvailableKey),
        findsOneWidget,
      );
    });
  });
}
