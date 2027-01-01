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

// REQ-UI-089 task-11 (all AC): integration coverage over the real
// `ArtalizedApp`, one group per acceptance criterion, in the house style of
// `req_ui_083_test.dart` -- real widgets, in-process fakes, no server.
//
// AC-002 and AC-005 already carry an exhaustive matrix in
// `req_ui_089_toast_test.dart` and `req_ui_089_focus_test.dart` (tasks 09 and
// 10); their groups here assert the AC directly rather than repeat that
// matrix, so this file is a genuine fifth witness, not a fork of the other
// two.

import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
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
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

const _project = Project(
  id: 'proj-089',
  name: 'Feedback States Project',
  workspacePath: '/tmp/feedback-states',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'pipe-089',
  pipelineConfig: '.artalized/pipelines/feedback.yaml',
  status: 'registered',
);

// A few minutes in the past (computed at test-run time rather than a fixed
// calendar literal) so the relative-time rendering (AC-004) is never a
// boundary-adjacent "0s ago"/"0m ago" flake, and never drifts past task-01's
// 7-day absolute-date fallback the way a fixed past literal eventually does
// as real time elapses since this file was authored.
final _startedAt = DateTime.now()
    .toUtc()
    .subtract(const Duration(minutes: 5))
    .toIso8601String();

final _runningRun = PipelineRun(
  id: 'run-089',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: _startedAt,
);

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

// ─────────────────────────────────────────────────────────────────────────
// Delaying decorators (AC-003 only): each wraps a real fake and holds one
// bootstrap call open on [gate] until the test completes it, so
// `controller.isLoading` / `isInitialized` stays `true` for as long as the
// test wants rather than racing an already-resolved Future for one frame.
// Every other method forwards straight to the wrapped fake.
// ─────────────────────────────────────────────────────────────────────────

class _DelayedPipelineOverviewApiService
    implements PipelineOverviewApiService {
  _DelayedPipelineOverviewApiService(this._inner, this._gate);
  final PipelineOverviewApiService _inner;
  final Future<void> _gate;

  @override
  Future<void> initialize(String projectId) async {
    await _gate;
    return _inner.initialize(projectId);
  }

  @override
  Future<List<Pipeline>> listPipelines() => _inner.listPipelines();

  @override
  Future<List<RunningRunSummary>> listRunningRuns(
    List<Pipeline> pipelines,
  ) =>
      _inner.listRunningRuns(pipelines);

  @override
  Future<TerminalRunsPage> listTerminalRuns(
    Pipeline pipeline, {
    int page = 0,
  }) =>
      _inner.listTerminalRuns(pipeline, page: page);

  @override
  Future<void> subscribeRun(String runId) => _inner.subscribeRun(runId);

  @override
  Future<void> unsubscribeRun(String runId) => _inner.unsubscribeRun(runId);

  @override
  Stream<RunStateChange> get runStateChanges => _inner.runStateChanges;

  @override
  Stream<NodeRunStateChange> get nodeRunStateChanges =>
      _inner.nodeRunStateChanges;

  @override
  void dispose() => _inner.dispose();
}

class _DelayedIncidentsApiService implements IncidentsApiService {
  _DelayedIncidentsApiService(this._inner, this._gate);
  final IncidentsApiService _inner;
  final Future<void> _gate;

  @override
  Future<void> initialize() async {
    await _gate;
    return _inner.initialize();
  }

  @override
  Future<List<Incident>> listIncidents({
    bool? resolved,
    String? pipelineId,
    String? projectId,
  }) => _inner.listIncidents(
    resolved: resolved,
    pipelineId: pipelineId,
    projectId: projectId,
  );

  @override
  Future<List<int>> resolveIncidents(
    List<int> incidentIds, {
    required String projectId,
  }) => _inner.resolveIncidents(incidentIds, projectId: projectId);

  @override
  Stream<List<int>> get incidentsClosed => _inner.incidentsClosed;

  @override
  Stream<Incident> get incidentCreated => _inner.incidentCreated;

  @override
  void dispose() => _inner.dispose();
}

class _DelayedRunningPipelinesApiService
    implements RunningPipelinesApiService {
  _DelayedRunningPipelinesApiService(this._inner, this._gate);
  final RunningPipelinesApiService _inner;
  final Future<void> _gate;

  @override
  Future<void> initialize() async {
    await _gate;
    return _inner.initialize();
  }

  @override
  Future<void> subscribeProject(String projectId) =>
      _inner.subscribeProject(projectId);

  @override
  Future<void> unsubscribeProject(String projectId) =>
      _inner.unsubscribeProject(projectId);

  @override
  Future<List<Pipeline>> listPipelines(String projectId) =>
      _inner.listPipelines(projectId);

  @override
  Future<List<PipelineRun>> listRunsForPipeline(
    String projectId,
    String pipelineId,
  ) =>
      _inner.listRunsForPipeline(projectId, pipelineId);

  @override
  Future<List<ProjectRun>> listRunsForProject(
    String projectId, {
    required List<String> statuses,
  }) => _inner.listRunsForProject(projectId, statuses: statuses);

  @override
  Future<DagSnapshot> getDag(String runId, String projectId) =>
      _inner.getDag(runId, projectId);

  @override
  Future<void> subscribeRun(String runId) => _inner.subscribeRun(runId);

  @override
  Future<void> unsubscribeRun(String runId) => _inner.unsubscribeRun(runId);

  @override
  Stream<RunStateChange> get runStateChanges => _inner.runStateChanges;

  @override
  Stream<NodeRunStateChange> get nodeRunStateChanges =>
      _inner.nodeRunStateChanges;

  @override
  void dispose() => _inner.dispose();
}

/// Builds and pumps [ArtalizedApp] against a loopback-only `/health` server,
/// logs in, and returns. Every service default to an empty, non-delaying
/// fake unless overridden -- callers needing a non-empty fixture or a
/// delaying decorator pass it explicitly.
Future<void> _pumpApp(
  WidgetTester tester, {
  ProjectApiService? projectApiService,
  PipelineOverviewApiServiceFactory? pipelineOverviewApiServiceFactory,
  RunningPipelinesApiServiceFactory? runningPipelinesApiServiceFactory,
  IncidentsApiServiceFactory? incidentsApiServiceFactory,
  // AC-003 only: `SkeletonList`'s shimmer is an infinite `repeat(reverse:
  // true)` animation (see skeleton.dart's own doc comment) -- while any
  // service above is a delaying decorator holding its gate open, landing on
  // a screen that renders one means `pumpAndSettle()` never returns (it
  // keeps scheduling frames forever chasing an animation that never ends).
  // Pass `true` to drive every step here with bounded `pump()` calls
  // instead, all the way up to (not including) the login tap's settle.
  bool bounded = false,
}) async {
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  addTearDown(server.stop);

  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(),
      sessionStore: FakeSecureSessionStore(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService:
          projectApiService ?? FakeProjectApiService(initialProjects: const [_project]),
      pipelineApiService:
          FakePipelineApiService(initialPipelines: const [_pipeline]),
      pipelineLauncherApiService: FakePipelineLauncherApiService(),
      pipelineOverviewApiServiceFactory: pipelineOverviewApiServiceFactory ??
          () => FakePipelineOverviewApiService(),
      runningPipelinesApiServiceFactory: runningPipelinesApiServiceFactory ??
          () => FakeRunningPipelinesApiService(),
      incidentsApiServiceFactory:
          incidentsApiServiceFactory ?? () => FakeIncidentsApiService(),
      packsApiServiceFactory: () => FakePacksApiService(),
      monitorServiceFactory: (_, _) => FakePipelineMonitorApiService(),
    ),
  );
  if (bounded) {
    await _pumpFrames(tester);
    await tester.tap(find.byKey(LoginScreen.loginButtonKey));
    await _pumpFrames(tester);
    return;
  }
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
}

/// Bounded wait for the workbench shell to mount after launch (REQ-UI-120:
/// launch opens the project directly). `pumpAndSettle()` cannot be used
/// here for the same reason as [_pumpFrames].
Future<void> _pumpUntilWorkbench(WidgetTester tester) async {
  await _pumpFrames(tester);
  expect(find.byType(WorkbenchShell), findsOneWidget);
}

/// Pumps a bounded number of fixed-size frames rather than
/// `pumpAndSettle()`, which never returns while an infinite animation (the
/// AC-003 skeleton shimmer) is on screen.
Future<void> _pumpFrames(
  WidgetTester tester, {
  int times = 40,
  Duration step = const Duration(milliseconds: 50),
}) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(step);
  }
}

/// Taps [finder] and settles with bounded frames rather than
/// `pumpAndSettle()` -- see [_pumpFrames].
Future<void> _tapBounded(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await _pumpFrames(tester);
}

/// The rendered relative-time `Text` inside [finder]'s subtree, or null.
Finder _relativeTextWithin(Finder finder) => find.descendant(
      of: finder,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.data != null &&
            RegExp(r'^(just now|\d+[smhd] ago)$').hasMatch(widget.data!),
      ),
    );

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-UI-089 AC-001: designed empty states with one primary action',
      () {
    testWidgets(
      'zero projects: the no-project workbench shows one action, and the '
      'old bare-text placeholder is gone',
      (tester) async {
        await _pumpApp(
          tester,
          projectApiService: FakeProjectApiService(),
        );

        expect(find.byKey(WorkbenchNoProjectShell.emptyKey), findsOneWidget);
        expect(find.byKey(WorkbenchNoProjectShell.addProjectKey),
            findsOneWidget);

        // The bare-text placeholders the designed empty states replaced.
        expect(
          find.text('No projects yet. Tap + to add one.'),
          findsNothing,
        );
        expect(find.text('No pipelines running.'), findsNothing);

        // The primary action is wired to a real path, not decorative: it
        // opens the create-project dialog.
        await tester.tap(find.byKey(WorkbenchNoProjectShell.addProjectKey));
        await tester.pumpAndSettle();
        expect(find.byKey(ProjectManagementKeys.createProjectConfirmKey),
            findsOneWidget);
      },
    );

    testWidgets(
      'one project, nothing else: every remaining empty site renders, each '
      'with at most one action, and the old bare-text placeholders are gone',
      (tester) async {
        await _pumpApp(
          tester,
          pipelineOverviewApiServiceFactory: () =>
              FakePipelineOverviewApiService(),
        );
        await openProjectInShell(tester);

        // Available pipelines: nothing installed -> "Install a pack".
        expect(
          find.byKey(ProjectOverviewTab.emptyAvailableKey),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(ProjectOverviewTab.emptyAvailableKey),
            matching: find.byKey(EmptyState.actionKey),
          ),
          findsOneWidget,
        );

        // REQ-UI-086 migration note: the running/recent runs sections this
        // screen used to render (each with its own empty state) no longer
        // exist -- running runs surface in `WorkbenchSidebar`'s "Runs"
        // section instead, and a pipeline's most recent run (if any) is
        // covered by the pipelines table's own last-run cell, not a separate
        // empty-state site. Only the single available-pipelines empty state
        // above remains on this screen.
        expect(
          find.text('No pipelines available.'),
          findsNothing,
        );

        // Incidents: nothing has ever gone wrong -> no filter to clear.
        await openRailDestination(tester, WorkbenchRail.incidentsKey);
        expect(find.byKey(IncidentsScreen.emptyKey), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(IncidentsScreen.emptyKey),
            matching: find.byKey(EmptyState.actionKey),
          ),
          findsNothing,
        );
        expect(
          find.text('No incidents match the current filter.'),
          findsNothing,
        );

        // Runs and threads documents: no run in flight -> "Browse pipelines".
        await openRailDestination(tester, WorkbenchRail.runsKey);
        final runsEmpty = find.byKey(const Key('workbench-runs-document-empty'));
        expect(runsEmpty, findsOneWidget);
        expect(
          find.descendant(
            of: runsEmpty,
            matching: find.byKey(EmptyState.actionKey),
          ),
          findsOneWidget,
        );

        await openRailDestination(tester, WorkbenchRail.threadsKey);
        final threadsEmpty =
            find.byKey(const Key('workbench-threads-document-empty'));
        expect(threadsEmpty, findsOneWidget);
        expect(
          find.descendant(
            of: threadsEmpty,
            matching: find.byKey(EmptyState.actionKey),
          ),
          findsOneWidget,
        );
      },
    );
  });

  group('REQ-UI-089 AC-002: run event toasts', () {
    // The started/finished/failed/waitingForYou matrix, suppression, and
    // auto-dismiss are exhaustively covered in `req_ui_089_toast_test.dart`
    // (task 09), which reads the live `FakeRunningPipelinesApiService`
    // instance back out of a box populated by the factory -- the same
    // pattern used here, since `WorkbenchShell` builds its own
    // `RunningPipelinesController`/api instance on mount, not shared
    // with any other screen. This group asserts the one thing that test does
    // not: the toast's stack actually renders in the bottom-right quadrant
    // of the viewport, which is what AC-002 names explicitly.
    testWidgets(
      'a run-failed toast renders in the bottom-right quadrant of the '
      'viewport',
      (tester) async {
        FakeRunningPipelinesApiService? runningApi;
        await _pumpApp(
          tester,
          pipelineOverviewApiServiceFactory: () =>
              FakePipelineOverviewApiService(initialPipelines: const [_pipeline]),
          runningPipelinesApiServiceFactory: () {
            final api = FakeRunningPipelinesApiService(
              pipelinesByProject: const {
                'proj-089': [_pipeline],
              },
            );
            runningApi = api;
            return api;
          },
        );
        await openProjectInShell(tester);

        // REQ-BUG-013 AC-007: `started` no longer toasts; seed running (no
        // toast), then fail it -- `failed` always toasts, which is what this
        // group's remaining assertion (the toast's on-screen quadrant) needs
        // a rendered toast for.
        runningApi!.emitRunState(
          const RunStateChange(
            runId: 'run-toast-089',
            pipelineId: 'pipe-089',
            status: 'running',
            projectId: 'proj-089',
          ),
        );
        await tester.pumpAndSettle();
        runningApi!.emitRunState(
          const RunStateChange(
            runId: 'run-toast-089',
            pipelineId: 'pipe-089',
            status: 'failed',
            projectId: 'proj-089',
          ),
        );
        await tester.pumpAndSettle();

        final toast = find.byKey(RunEventToast.toastKeyFor('run-toast-089'));
        expect(toast, findsOneWidget);

        final toastRect = tester.getRect(toast);
        final viewport = tester.getRect(find.byType(WorkbenchShell));
        expect(
          toastRect.center.dx,
          greaterThan(viewport.center.dx),
          reason: 'the toast must sit in the right half of the viewport',
        );
        expect(
          toastRect.center.dy,
          greaterThan(viewport.center.dy),
          reason: 'the toast must sit in the bottom half of the viewport',
        );
      },
    );
  });

  group('REQ-UI-089 AC-003: skeleton rows replace centred spinners', () {
    testWidgets(
      'pipelines (overview) list: SkeletonList renders while loading, with '
      'no CircularProgressIndicator, and resolves to the real (empty) state',
      (tester) async {
        final gate = Completer<void>();
        await _pumpApp(
          tester,
          bounded: true,
          pipelineOverviewApiServiceFactory: () =>
              _DelayedPipelineOverviewApiService(
            FakePipelineOverviewApiService(),
            gate.future,
          ),
        );
        await _pumpUntilWorkbench(tester);
        await _tapBounded(tester, find.byKey(WorkbenchRail.overviewKey));

        expect(
          find.byKey(ProjectOverviewTab.loadingKey),
          findsOneWidget,
        );
        expect(find.byType(CircularProgressIndicator), findsNothing);

        gate.complete();
        await tester.pumpAndSettle();
        expect(find.byKey(ProjectOverviewTab.loadingKey), findsNothing);
        expect(
          find.byKey(ProjectOverviewTab.emptyAvailableKey),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'runs (workbench runs document): SkeletonList renders while loading, '
      'with no CircularProgressIndicator, and resolves to the real (empty) '
      'state',
      (tester) async {
        final gate = Completer<void>();
        await _pumpApp(
          tester,
          bounded: true,
          runningPipelinesApiServiceFactory: () =>
              _DelayedRunningPipelinesApiService(
            FakeRunningPipelinesApiService(),
            gate.future,
          ),
        );
        await _pumpUntilWorkbench(tester);
        await _tapBounded(tester, find.byKey(WorkbenchRail.runsKey));

        expect(
          find.byKey(const Key('workbench-runs-document-loading')),
          findsOneWidget,
        );
        expect(find.byType(CircularProgressIndicator), findsNothing);

        gate.complete();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('workbench-runs-document-loading')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('workbench-runs-document-empty')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'incidents list: SkeletonList renders while loading, with no '
      'CircularProgressIndicator, and resolves to the real (empty) state',
      (tester) async {
        final gate = Completer<void>();
        await _pumpApp(
          tester,
          bounded: true,
          incidentsApiServiceFactory: () => _DelayedIncidentsApiService(
            FakeIncidentsApiService(),
            gate.future,
          ),
        );
        await _pumpUntilWorkbench(tester);
        await _tapBounded(tester, find.byKey(WorkbenchRail.incidentsKey));

        expect(find.byKey(IncidentsScreen.loadingKey), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);

        gate.complete();
        await tester.pumpAndSettle();
        expect(find.byKey(IncidentsScreen.loadingKey), findsNothing);
        expect(find.byKey(IncidentsScreen.emptyKey), findsOneWidget);
      },
    );
  });

  group('REQ-UI-089 AC-004: relative timestamps from one shared formatter',
      () {
    testWidgets(
      // REQ-UI-086 migration note: the pipeline overview screen no longer
      // renders a dedicated running-run row -- a pipeline's newest run (
      // running or terminal) surfaces through the pipelines table's own
      // last-run cell instead, so this asserts the relative-time contract
      // there.
      'the pipeline overview table last-run cell renders a relative-time '
      'text with a tooltip carrying the absolute ISO value',
      (tester) async {
        await _pumpApp(
          tester,
          pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
            initialPipelines: const [_pipeline],
            initialRunning: [
              RunningRunSummary(pipelineId: 'pipe-089', run: _runningRun),
            ],
          ),
        );
        await openProjectInShell(tester);

        final cell = find.byKey(
          ProjectOverviewTab.lastRunCellKey('pipe-089'),
        );
        await pumpUntil(
          tester,
          () => cell.evaluate().isNotEmpty,
          description: 'pipeline last-run cell',
        );

        final relativeText = _relativeTextWithin(cell);
        expect(
          relativeText,
          findsOneWidget,
          reason: 'the last-run cell must render relative time matching '
              '"just now" or "<n>[smhd] ago"',
        );

        final tooltip = tester.widget<Tooltip>(
          find.ancestor(of: relativeText, matching: find.byType(Tooltip)).first,
        );
        expect(
          tooltip.message,
          contains(_startedAt),
          reason: 'the tooltip must carry the absolute ISO value',
        );
      },
    );

    testWidgets(
      'the workbench runs document list renders the same relative time + '
      'tooltip contract',
      (tester) async {
        await _pumpApp(
          tester,
          runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(
            pipelinesByProject: const {
              'proj-089': [_pipeline],
            },
            runsByPipeline: {
              'pipe-089': [_runningRun],
            },
          ),
        );
        await openProjectInShell(tester);
        await openRailDestination(tester, WorkbenchRail.runsKey);

        final list = find.byKey(const Key('workbench-runs-document-list'));
        await pumpUntil(
          tester,
          () => list.evaluate().isNotEmpty,
          description: 'workbench runs document list',
        );

        final relativeText = _relativeTextWithin(list);
        expect(relativeText, findsOneWidget);

        final tooltip = tester.widget<Tooltip>(
          find.ancestor(of: relativeText, matching: find.byType(Tooltip)).first,
        );
        expect(tooltip.message, contains(_startedAt));
      },
    );
  });

  group('REQ-UI-089 AC-005: visible hover and keyboard focus', () {
    // The Tab-traversal and hover matrix over the shell's own hand-rolled
    // clickables is exhaustively covered in `req_ui_089_focus_test.dart`
    // (task 10); this group asserts the AC directly on a different surface:
    // an `EmptyState` primary action button (an ordinary `FilledButton`,
    // which the theme change must reach just as much as the hand-rolled
    // shell clickables).
    testWidgets(
      "the no-project shell's primary action is reachable by Tab "
      'traversal',
      (tester) async {
        await _pumpApp(tester, projectApiService: FakeProjectApiService());

        final actionFinder = find.byKey(WorkbenchNoProjectShell.addProjectKey);
        expect(actionFinder, findsOneWidget);
        // `FocusNode.context` is the element of the `Focus` widget
        // `FilledButton` builds internally, one level BELOW the keyed
        // element itself -- so the match has to include Focus descendants
        // of the action, not just the keyed element (same subtlety
        // `req_ui_089_focus_test.dart`'s `_tabUntilFocused` documents).
        final actionFocusDescendants = find.descendant(
          of: actionFinder,
          matching: find.byType(Focus),
          matchRoot: true,
        );

        var reached = false;
        for (var i = 0; i < 60; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          final focused = FocusManager.instance.primaryFocus?.context;
          if (focused == null) continue;
          if (actionFinder.evaluate().contains(focused) ||
              actionFocusDescendants.evaluate().contains(focused)) {
            reached = true;
            break;
          }
        }
        expect(
          reached,
          isTrue,
          reason: "the EmptyState action button must be part of the app's "
              'keyboard Tab traversal (AC-005)',
        );
      },
    );

    testWidgets(
      'hovering the no-project shell action with a mouse pointer does '
      'not throw',
      (tester) async {
        await _pumpApp(tester, projectApiService: FakeProjectApiService());

        final actionFinder = find.byKey(WorkbenchNoProjectShell.addProjectKey);
        final gesture =
            await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(gesture.removePointer);
        await gesture.addPointer(location: Offset.zero);
        await tester.pump();
        await gesture.moveTo(tester.getCenter(actionFinder));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(actionFinder, findsOneWidget);
      },
    );
  });
}
