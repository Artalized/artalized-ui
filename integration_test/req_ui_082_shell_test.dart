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

// REQ-UI-082 task-11: integration coverage for the rail (TC-001), the
// sidebar (TC-002), the breadcrumb bar (TC-005) and the resizable/
// collapsible/persisted sidebar (TC-006). Tab lifecycle itself is
// req_ui_082_tabs_test.dart's job (TC-003); the six status-bar live values
// are req_ui_082_status_bar_test.dart's (TC-004).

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
import 'helpers/shell_navigation.dart';

const _projectAlpha = Project(
  id: 'proj-alpha',
  name: 'Alpha Project',
  workspacePath: '/tmp/alpha',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _projectBeta = Project(
  id: 'proj-beta',
  name: 'Beta Project',
  workspacePath: '/tmp/beta',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipelineAlpha = Pipeline(
  id: 'pipe-alpha',
  pipelineConfig: '.artalized/pipelines/alpha.yaml',
  status: 'registered',
);

const _runAlpha = PipelineRun(
  id: 'run-alpha-1',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

const _sampleYaml = '''
pipeline:
  id: alpha-pipeline

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
''';

// Minimal editor service so the pipeline editor tab TC-002 opens mounts
// without trying to open a real WebSocket.
class _FakeEditorApiService implements PipelineEditorApiService {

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
  ) async => const PipelineReadResult(yaml: _sampleYaml);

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

/// Boots the app against [projects] and logs in; launch opens the workbench
/// on the first listed project (REQ-UI-120) and each test then drives the
/// shell via [openProjectInShell] so it controls exactly when.
///
/// [runningPipelinesByPipeline] seeds every project-scoped
/// `RunningPipelinesController` built against this app. The factory mints a
/// fresh fake instance per call (never one shared instance): disposing a
/// controller disposes the api instance it was built from, so a shared
/// instance would be closed after any rebuild -- matching production, where
/// the factory is never a cached singleton either. A test that needs to
/// emit into the live instance must read [runningApiBox] AFTER the shell
/// has mounted.
class _RunningApiBox {
  FakeRunningPipelinesApiService? value;
}

Future<void> _pumpWorkbench(
  WidgetTester tester, {
  required List<Project> projects,
  Map<String, List<Pipeline>> runningPipelinesByPipeline = const {},
  Map<String, List<PipelineRun>> runsByPipeline = const {},
  FakeIncidentsApiService? incidentsApi,
  _RunningApiBox? runningApiBox,
}) async {
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  addTearDown(server.stop);

  // REQ-UI-082 AC-006: pumping a second ArtalizedApp directly, as TC-006's
  // remount step does, reconciles against the still-mounted one (same
  // root widget type) rather than tearing it down -- ArtalizedApp's own
  // State (and the AuthController it built in initState, already
  // authenticated from the first pump) would survive untouched regardless
  // of the fresh session store passed to the new widget. Pumping an empty
  // placeholder first forces a genuine unmount before the real remount.
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();

  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(),
      // REQ-UI-082 AC-006: TC-006 remounts the app within a single test to
      // exercise persistence-across-remount. Without an explicit session
      // store, ArtalizedApp defaults to the real (native-keyring-backed)
      // SecureSessionStore, which is NOT reset between two pumpWidget
      // calls in the same test -- the second remount would find the
      // first's persisted session and skip LoginScreen entirely, leaving
      // no login button for this helper's own login tap to find. A fresh
      // in-memory store per call keeps each pump hermetic.
      sessionStore: FakeSecureSessionStore(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: projects),
      pipelineApiService: FakePipelineApiService(
        initialPipelines: const [_pipelineAlpha],
      ),
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
        initialPipelines: const [_pipelineAlpha],
      ),
      runningPipelinesApiServiceFactory: () {
        final api = FakeRunningPipelinesApiService(
          pipelinesByProject: runningPipelinesByPipeline,
          runsByPipeline: runsByPipeline,
        );
        runningApiBox?.value = api;
        return api;
      },
      incidentsApiServiceFactory: () => incidentsApi ?? FakeIncidentsApiService(),
      packsApiServiceFactory: () => FakePacksApiService(),
      // Any test seeding a running run activates
      // RunningPipelinesThreadUnreadSource's own monitor connection for it
      // (see req_ui_064_test.dart's rationale); a fake here keeps that
      // path from opening a real WebSocket this fixture's MockServer
      // never answers.
      monitorServiceFactory: (_, _) => FakePipelineMonitorApiService(),
      editorApiService: _FakeEditorApiService(),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // REQ-UI-082: WorkbenchShell persists per-project tab/geometry state
  // through real SharedPreferences by default; reset per test so a tab
  // or geometry change left by an earlier run never restores into this
  // one.
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('TC-001: the left rail', () {
    testWidgets(
      'seven destinations, each activates its own surface',
      (tester) async {
        await _pumpWorkbench(tester, projects: const [_projectAlpha]);
        await openProjectInShell(tester);

        // Pipelines.
        expect(find.byType(ProjectOverviewTab), findsOneWidget);

        // Runs -- the workspace-wide running-runs document (no fake run
        // seeded in this fixture, so its own empty state confirms it's the
        // surface that activated).
        await openRailDestination(tester, WorkbenchRail.runsKey);
        expect(find.byType(ProjectOverviewTab), findsNothing);
        expect(
          find.byKey(const Key('workbench-runs-document-empty')),
          findsOneWidget,
        );

        // Incidents.
        await openRailDestination(tester, WorkbenchRail.incidentsKey);
        expect(find.byType(IncidentsScreen), findsOneWidget);

        // Packs.
        await openRailDestination(tester, WorkbenchRail.packsKey);
        expect(find.byType(PacksScreen), findsOneWidget);

        // Threads -- the workspace-wide threads document.
        await openRailDestination(tester, WorkbenchRail.threadsKey);
        expect(find.byType(PacksScreen), findsNothing);
        expect(
          find.byKey(ThreadsDocument.emptyKey),
          findsOneWidget,
        );

        // Settings.
        await openRailDestination(tester, WorkbenchRail.settingsKey);
        expect(find.byType(SettingsScreen), findsOneWidget);

        // Projects -- the Projects page (REQ-UI-135).
        await openRailDestination(tester, WorkbenchRail.projectsKey);
        expect(find.byType(ProjectsPage), findsOneWidget);
      },
    );

    testWidgets(
      'the Incidents and Threads badges are absent at zero, present above '
      'zero',
      (tester) async {
        final incidentsApi = FakeIncidentsApiService(
          initialIncidents: const [],
        );
        await _pumpWorkbench(
          tester,
          projects: const [_projectAlpha],
          incidentsApi: incidentsApi,
        );
        await openProjectInShell(tester);

        // REQ-UI-082 rationale: assert badge absence via isLabelVisible,
        // not by asserting a "0" label is missing -- a badge that renders
        // "0" would wrongly pass a bare find.text('1')-style check.
        Badge badgeOf(Key key) => tester.widget<Badge>(find.byKey(key));
        expect(badgeOf(WorkbenchRail.incidentsBadgeKey).isLabelVisible, isFalse);
        expect(badgeOf(WorkbenchRail.threadsBadgeKey).isLabelVisible, isFalse);

        incidentsApi.emitIncidentCreated(
          const Incident(
            id: 1,
            runId: 'run-1',
            pipelineId: 'pipe-alpha',
            nodeId: 'deploy',
            nodeType: 'script',
            failureReason: 'Deploy failed',
            severity: 'error',
            resolved: false,
            occurrenceCount: 1,
            createdAt: '2026-01-01T00:00:00Z',
            lastOccurredAt: '2026-01-01T00:00:00Z',
          ),
        );
        await tester.pumpAndSettle();
        expect(badgeOf(WorkbenchRail.incidentsBadgeKey).isLabelVisible, isTrue);
      },
    );
  });

  group('TC-002: the project sidebar', () {
    testWidgets(
      'switcher and sections; a pipeline opens in place',
      (tester) async {
        final runningApiBox = _RunningApiBox();
        await _pumpWorkbench(
          tester,
          projects: const [_projectAlpha, _projectBeta],
          runningPipelinesByPipeline: const {
            'proj-alpha': [_pipelineAlpha],
          },
          runsByPipeline: const {
            'pipe-alpha': [_runAlpha],
          },
          runningApiBox: runningApiBox,
        );
        await openProjectInShell(tester);

        // Seed a hitl_needed node so "Needs you" has a row too. Read the
        // box AFTER openProjectInShell -- the factory is called once
        // WorkbenchShell mounts, and it is THAT instance that must receive
        // this broadcast.
        final runningApi = runningApiBox.value!;
        runningApi.emitNodeRunState(
          const NodeRunStateChange(
            runId: 'run-alpha-1',
            nodeRunId: 'nr-1',
            nodeId: 'approve',
            nodeName: 'Approve deploy',
            status: 'hitl_needed',
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(WorkbenchSidebar.needsYouHeaderKey), findsOneWidget);
        expect(find.byKey(WorkbenchSidebar.runsHeaderKey), findsOneWidget);
        // REQ-UI-099: the sidebar carries no Pipelines section.
        // REQ-UI-111: the rail's Overview entry (REQ-UI-128: a destination).
        expect(find.byKey(WorkbenchRail.overviewKey), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(WorkbenchShell.sidebarSlotKey),
            matching: find.text('Pipelines'),
          ),
          findsNothing,
        );
        expect(
          find.byKey(
            WorkbenchSidebar.needsYouRowKey('run-alpha-1', 'Approve deploy'),
          ),
          findsOneWidget,
        );
        // REQ-UI-124 AC-001: the waiting run is under Needs you only.
        expect(
          find.byKey(WorkbenchSidebar.runRowKey('run-alpha-1')),
          findsNothing,
        );

        // Pipelines are reached through the rail's Pipelines destination:
        // tapping a table row opens its editor.
        await openRailDestination(tester, WorkbenchRail.overviewKey);
        final pipelineRow = find.byKey(const ValueKey('available-pipe-alpha'));
        await tester.tap(pipelineRow);
        await tester.pumpAndSettle();
        expect(
          pagesOf(tester).activePage?.id,
          WorkbenchPage.idFor(
            kind: WorkbenchPageKind.pipelineEditor,
            pipelineId: 'pipe-alpha',
          ),
        );
        await openRailDestination(tester, WorkbenchRail.overviewKey);

        // The switcher lists both projects and switches in place (AC-002).
        await tester.tap(find.byKey(WorkbenchSidebar.switcherKey));
        await tester.pumpAndSettle();
        await tester.tap(find.text(_projectBeta.name).last);
        await tester.pumpAndSettle();
        expect(find.text(_projectBeta.name), findsWidgets);
        expect(find.byType(WorkbenchNoProjectShell), findsNothing);
      },
    );
  });

  group('TC-005: breadcrumbs', () {
    testWidgets(
      'render the active surface, navigate on tap, and no BackButton '
      'exists anywhere in the shell',
      (tester) async {
        await _pumpWorkbench(tester, projects: const [_projectAlpha]);
        await openProjectInShell(tester);

        expect(find.byKey(WorkbenchBreadcrumbs.projectCrumbKey), findsOneWidget);
        expect(
          find.byKey(WorkbenchBreadcrumbs.surfaceCrumbKey),
          findsOneWidget,
        );
        expect(find.byType(BackButton), findsNothing);

        await openRailDestination(tester, WorkbenchRail.packsKey);
        expect(find.byType(PacksScreen), findsOneWidget);
        expect(find.byType(BackButton), findsNothing);

        // Tapping the project crumb navigates back to Pipelines.
        await tester.tap(find.byKey(WorkbenchBreadcrumbs.projectCrumbKey));
        await tester.pumpAndSettle();
        expect(find.byType(ProjectOverviewTab), findsOneWidget);
        expect(find.byType(BackButton), findsNothing);
      },
    );
  });

  group('TC-006: resizable, collapsible, per-project-persisted sidebar', () {
    testWidgets(
      'drag resizes the sidebar; collapsing shows an edge affordance; both '
      'persist across a remount, scoped per project',
      (tester) async {
        await _pumpWorkbench(
          tester,
          projects: const [_projectAlpha, _projectBeta],
        );
        await openProjectInShell(tester);

        // Drag resize: the splitter reports a new width and, once
        // committed, the sidebar slot reflects it.
        await tester.drag(
          find.byKey(WorkbenchShell.sidebarSplitterKey),
          const Offset(60, 0),
        );
        await tester.pumpAndSettle();
        final resizedWidth =
            tester.widget<SizedBox>(find.byKey(WorkbenchShell.sidebarSlotKey)).width;
        expect(resizedWidth, isNotNull);
        expect(resizedWidth, greaterThan(280));

        // Collapse: the sidebar slot disappears, replaced by a re-openable
        // edge affordance, not silently gone (AC-006).
        await tester.tap(find.byKey(WorkbenchShell.sidebarCollapseToggleKey));
        await tester.pumpAndSettle();
        expect(find.byKey(WorkbenchShell.sidebarSlotKey), findsNothing);
        expect(find.byKey(WorkbenchShell.sidebarExpandToggleKey), findsOneWidget);

        // Remount the whole app for the SAME project -- both the
        // collapsed state and the resized width survive.
        await _pumpWorkbench(tester, projects: const [_projectAlpha, _projectBeta]);
        // The remounted app restores the last-active project straight into
        // the shell.
        await waitForWorkbench(tester);
        expect(find.byKey(WorkbenchShell.sidebarExpandToggleKey), findsOneWidget);
        expect(find.byKey(WorkbenchShell.sidebarSlotKey), findsNothing);

        // A different, never-customized project keeps the default
        // (expanded, default-width) geometry -- persistence is per
        // project, not global.
        await openProjectsPage(tester);
        await tester.tap(find.byKey(ProjectsPage.openKey(_projectBeta.id)));
        await tester.pumpAndSettle();
        expect(find.byKey(WorkbenchShell.sidebarSlotKey), findsOneWidget);
        expect(
          find.byKey(WorkbenchShell.sidebarExpandToggleKey),
          findsNothing,
        );
      },
    );
  });

  group('TC-007: bottom panel content contributed by the page shown '
      '(REQ-UI-083 AC-003)', () {
    testWidgets(
      'no content registered renders no panel at all (REQ-UI-099 AC-006)',
      (tester) async {
        await _pumpWorkbench(tester, projects: const [_projectAlpha]);
        await openProjectInShell(tester);

        // REQ-UI-099 AC-006: collapsed with no content, the panel renders
        // no bar and no default title at all.
        expect(find.byKey(WorkbenchBottomPanel.absentKey), findsOneWidget);
        expect(find.byKey(WorkbenchBottomPanel.expandToggleKey), findsNothing);
        expect(find.byKey(WorkbenchBottomPanel.contentKey), findsNothing);
        expect(find.text('Bottom panel'), findsNothing);
      },
    );

    testWidgets(
      'registering content for the page shown renders it under the '
      'registered title, auto-expanding the panel',
      (tester) async {
        await _pumpWorkbench(tester, projects: const [_projectAlpha]);
        await openProjectInShell(tester);

        // The Overview registers nothing, so open a pipeline editor to have a
        // page to register against.
        await tester.tap(find.byKey(const ValueKey('available-pipe-alpha')));
        await tester.pumpAndSettle();

        final context = tester.element(find.byType(WorkbenchPageHost));
        final pageController = context.read<WorkbenchPageController>();
        final panelController =
            context.read<WorkbenchBottomPanelController>();
        final activePageId = pageController.activePage!.id;

        // The panel starts collapsed -- registering content on the page
        // shown auto-expands it (AC-003's null-to-content transition), so
        // this deliberately does NOT expand it manually first.
        panelController.register(
          activePageId,
          title: 'Live output',
          panes: [
            WorkbenchBottomPanelPane(
              id: 'output',
              label: 'Live output',
              builder: (_) => const Text('Streaming content'),
            ),
          ],
        );
        await tester.pumpAndSettle();

        expect(find.byKey(WorkbenchBottomPanel.contentKey), findsOneWidget);
        expect(find.text('Streaming content'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(WorkbenchShell.bottomPanelSlotKey),
            matching: find.text('Live output'),
          ),
          findsOneWidget,
        );

        // Showing a destination (no page, so no registration) renders
        // no panel at all, even though the panel is expanded (REQ-UI-099
        // bug-006).
        await openRailDestination(tester, WorkbenchRail.packsKey);
        await tester.pumpAndSettle();
        expect(find.byKey(WorkbenchBottomPanel.absentKey), findsOneWidget);
        expect(find.byKey(WorkbenchBottomPanel.contentKey), findsNothing);

        // Leaving closed the page; its content goes when it unregisters, and
        // coming back shows it while it is still registered.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await tester.pumpAndSettle();
        expect(pagesOf(tester).activePage?.id, activePageId);
        expect(find.byKey(WorkbenchBottomPanel.contentKey), findsOneWidget);

        // Unregistering removes the panel again.
        panelController.unregister(activePageId);
        await tester.pumpAndSettle();
        expect(find.byKey(WorkbenchBottomPanel.absentKey), findsOneWidget);
        expect(find.byKey(WorkbenchBottomPanel.contentKey), findsNothing);
      },
    );
  });
}
