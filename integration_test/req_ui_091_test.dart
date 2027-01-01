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

// REQ-UI-091 task-08: one test group per acceptance criterion, driven
// through the real rendered affordances of the workbench shell composition
// -- never a widget's `onPressed!()` called directly. AC 7 (demo fake
// services + doc/demo.md) is a documentation/manual check per the test
// plan and is not re-asserted here.
//
// The monitor tab's service is supplied through `ArtalizedApp
// .monitorServiceFactory`, the same documented test seam
// `req_ui_082_status_bar_test.dart` already uses to drive
// `PipelineMonitorScreen` without a real WebSocket -- this keeps AC 4/AC 6's
// fixtures (incidents, threads, DAG nodes) exactly the wire shape the
// controller consumes (`MonitorIncidentSource.listIncidents`,
// `PipelineMonitorApiService.getDag`/`listChatThreads`) without standing up
// a full WebSocket protocol handler this file has no other reason to own.

import 'dart:async';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

const _project = Project(
  id: 'proj-1',
  name: 'REQ-UI-091 Project',
  workspacePath: '/tmp/test-req-ui-091',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'pipe-1',
  pipelineConfig: '.artalized/pipelines/req-ui-091.yaml',
  status: 'registered',
);

const _packedPipeline = Pipeline(
  id: 'pipe-packed',
  pipelineConfig: '.artalized/pipelines/packed.yaml',
  status: 'registered',
  pack: 'artalized/demo',
);

const _unpackedPipeline = Pipeline(
  id: 'pipe-unpacked',
  pipelineConfig: '.artalized/pipelines/unpacked.yaml',
  status: 'registered',
);

const _activeRun = PipelineRun(
  id: 'run-active-0001',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

const _completedRun = PipelineRun(
  id: 'run-completed-0002',
  runNumber: 2,
  branch: 'main',
  status: 'completed',
  startedAt: '2026-01-01T00:01:00Z',
  endedAt: '2026-01-01T00:01:30Z',
);

const _failedRun = PipelineRun(
  id: 'run-failed-0003',
  runNumber: 3,
  branch: 'main',
  status: 'failed',
  startedAt: '2026-01-01T00:02:00Z',
  endedAt: '2026-01-01T00:02:05Z',
  failureReason: "node 'deploy': connection refused",
  failureKind: 'node_failure',
);

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

// Minimal editor service: no test in this file saves through the editor, it
// only needs to open and render without erroring.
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
  static const _yaml = '''
pipeline:
  id: req-ui-091-pipeline
  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
''';

  @override
  Future<PipelineReadResult> readPipeline(String workspace, String pipelineConfig) async =>
      const PipelineReadResult(yaml: _yaml);

  @override
  Future<String?> writePipeline(String workspace, String pipelineConfig, String yaml) async =>
      null;

  @override
  Future<StubRunReport?> stubRunPipeline(String workspace, String pipelineConfig) async => null;

  @override
  Future<PipelineValidationResult> validatePipeline(
          String workspace, String pipelineConfig, String yaml) async =>
      const PipelineValidationResult(valid: true);

  @override
  Future<ReviewReport?> reviewPipeline(String workspace, String pipelineConfig) async => null;

  @override
  Future<WorkspaceBrowseResult> browseWorkspace(String projectId, String path) async =>
      WorkspaceBrowseResult(path: path, entries: const []);

  @override
  Future<Map<String, String>> readArtializedModels(String workspace) async => const {};

  @override
  Future<Map<String, String>> readArtializedConfigKeys(String workspace) async => const {};

  @override
  Future<List<ContractInfo>> readWorkspaceContracts(String workspace) async => const [];
}

// REQ-UI-091 AC 4 / AC 6: controllable fake monitor service exercising the
// exact seams `PipelineMonitorController` consumes -- `listRuns`/`getDag`
// for the DAG the docked node detail (AC 6) selects into, and
// `MonitorIncidentSource.listIncidents` / `listChatThreads` for the bottom
// panel's Incidents/Threads counts (AC 4). Every other member is a harmless
// stub, mirroring `node_detail_test.dart`'s and `req_ui_033_test.dart`'s own
// fakes for the surface this file does not drive.
class _FakeMonitorService with MonitorRunControlSource implements PipelineMonitorApiService, MonitorIncidentSource {
  _FakeMonitorService({
    required this.run,
    required this.nodes,
    this.incidents = const [],
    this.threads = const [],
  });

  final PipelineRun run;
  final List<DagNode> nodes;
  final List<Incident> incidents;
  final List<ChatThread> threads;

  final _stateChanges = StreamController<DagNodeStateChange>.broadcast();
  final _outputChunks = StreamController<NodeOutputChunk>.broadcast();
  final _hitlPending = StreamController<HitlPendingItem>.broadcast();
  final _hitlPromptChunks = StreamController<HitlPromptChunk>.broadcast();
  final _runStateChanges = StreamController<RunStatusChange>.broadcast();
  final _draftUpdates = StreamController<HitlDraft>.broadcast();
  final _chatPosted = StreamController<ChatMessagePosted>.broadcast();
  final _incidentCreated = StreamController<Incident>.broadcast();

  @override
  Future<void> cancelRun(String runId) async {}

  @override
  Future<void> pauseRun(String runId) async {}

  @override
  Future<void> resumeRun(String runId) async {}

  @override
  Future<void> initialize(String projectId, String pipelineId) async {}

  @override
  Future<List<PipelineRun>> listRuns() async => [run];

  @override
  Future<DagSnapshot> getDag(String runId) async =>
      DagSnapshot(runId: run.id, nodes: nodes, edges: const []);

  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async => const {};

  @override
  Future<void> triggerRun() async {}

  @override
  Future<List<Incident>> listIncidents({String? runId}) async => incidents;

  @override
  Future<Incident> resolveIncident(int incidentId) =>
      throw UnimplementedError();

  @override
  Stream<Incident> get incidentCreated => _incidentCreated.stream;

  @override
  Future<List<ChatThread>> listChatThreads(String runId) async => threads;

  @override
  Future<NodeThreadHistory> fetchThreadHistory(String runId, String nodeId) async =>
      const NodeThreadHistory(nodeRunId: null, turns: []);

  @override
  Future<void> fetchPrompt(String runId, String nodeRunId) async {}

  @override
  Future<void> respondToHitlMessage(
    String runId,
    String nodeRunId,
    String response, {
    int turnIndex = 0,
  }) async {}

  @override
  Future<void> respondToHitlAccept(String runId, String nodeRunId, {int turnIndex = 0}) async {}

  @override
  Future<void> respondToHitlReviewDecide(
    String runId,
    String nodeRunId, {
    required String decision,
    String? feedback,
    Object? editedOutput,
  }) async {}

  @override
  Future<void> fetchDraft(String runId, String nodeRunId) async {}

  @override
  Future<void> subscribeRun(String runId) async {}

  @override
  Future<void> unsubscribeRun(String runId) async {}

  @override
  Future<List<ChatMessage>> getGlobalThread(String runId, {int cursor = 0}) async => const [];

  @override
  Future<({int id, String createdAt})> postChatMessage(String runId, String body) =>
      throw UnimplementedError();

  @override
  Future<void> markChatRead(String runId, String threadKey, int lastSeenMessageId) async {}

  @override
  Stream<DagNodeStateChange> get stateChanges => _stateChanges.stream;
  @override
  Stream<NodeOutputChunk> get outputChunks => _outputChunks.stream;
  @override
  Stream<HitlPendingItem> get hitlPending => _hitlPending.stream;
  @override
  Stream<HitlPromptChunk> get hitlPromptChunks => _hitlPromptChunks.stream;
  @override
  Stream<RunStatusChange> get runStateChanges => _runStateChanges.stream;
  @override
  Stream<HitlDraft> get draftUpdates => _draftUpdates.stream;
  @override
  Stream<ChatMessagePosted> get chatMessagePosted => _chatPosted.stream;

  @override
  void dispose() {
    _stateChanges.close();
    _outputChunks.close();
    _hitlPending.close();
    _hitlPromptChunks.close();
    _runStateChanges.close();
    _draftUpdates.close();
    _chatPosted.close();
    _incidentCreated.close();
  }
}

/// Pumps a full [ArtalizedApp], logs in and opens [_project] in the shell.
/// [monitorService] (when supplied) backs every `runMonitor` tab opened
/// during the test -- see the file header for why this seam is used instead
/// of a real WebSocket.
Future<void> _pumpShell(
  WidgetTester tester, {
  required List<Pipeline> pipelines,
  List<RunningRunSummary> running = const [],
  List<RunningRunSummary> terminal = const [],
  _FakeMonitorService? monitorService,
}) async {
  // REQ-UI-091: `WorkbenchActivityController`/`RunningPipelinesThreadUnreadSource`
  // build a per-active-run monitor service through `MonitorServiceFactory`
  // to compute unread counts, even when a test here never opens a monitor
  // tab itself. Leaving `monitorServiceFactory` unset resolves that to a
  // real `WebSocketPipelineMonitorApiService` dialing the `MockServer`'s
  // plain HTTP endpoint, which throws and corrupts the test binding's frame
  // state for every later test in this file -- so a fake always backs it,
  // defaulting to an empty one when the test has no opinion on content.
  final effectiveMonitorService = monitorService ??
      _FakeMonitorService(
        run: running.isNotEmpty ? running.first.run : _activeRun,
        nodes: const [],
      );
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  addTearDown(server.stop);

  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: [_project]),
      pipelineApiService: FakePipelineApiService(initialPipelines: pipelines),
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
        initialPipelines: pipelines,
        initialRunning: running,
        initialTerminal: terminal,
      ),
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(
        pipelinesByProject: {_project.id: pipelines},
        runsByPipeline: running.isEmpty
            ? const {}
            : {
                for (final summary in running)
                  summary.pipelineId: [summary.run],
              },
      ),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      editorApiService: _NoopEditorApiService(),
      monitorServiceFactory: (_, _) => effectiveMonitorService,
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openProjectInShell(tester);
}

WorkbenchPageController _pageController(WidgetTester tester) => Provider.of<WorkbenchPageController>(
      tester.element(find.byType(WorkbenchSidebar)),
      listen: false,
    );

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('AC-001 sidebar run history', () {
    testWidgets(
      'finished rows live on the Runs tab, carry status + age, '
      'and open a run monitor',
      (tester) async {
        await _pumpShell(
          tester,
          pipelines: const [_pipeline],
          running: const [RunningRunSummary(pipelineId: 'pipe-1', run: _activeRun)],
          terminal: const [
            RunningRunSummary(pipelineId: 'pipe-1', run: _completedRun),
            RunningRunSummary(pipelineId: 'pipe-1', run: _failedRun),
          ],
        );

        await pumpUntil(
          tester,
          () => find.byKey(WorkbenchSidebar.runRowKey(_activeRun.id)).evaluate().isNotEmpty,
          description: 'active run row seeded in sidebar',
        );
        // REQ-UI-099: the sidebar lists only active runs; finished runs
        // live on the Runs tab.
        expect(find.byKey(WorkbenchSidebar.runRowKey(_failedRun.id)), findsNothing);
        expect(find.byKey(WorkbenchSidebar.runRowKey(_completedRun.id)), findsNothing);

        await openRunsPage(tester);
        await pumpUntil(
          tester,
          () => find.byKey(WorkbenchRunsDocument.rowKey(_failedRun.id)).evaluate().isNotEmpty,
          description: 'finished run rows seeded on the Runs tab',
        );
        final completedRow = find.byKey(WorkbenchRunsDocument.rowKey(_completedRun.id));
        final failedRow = find.byKey(WorkbenchRunsDocument.rowKey(_failedRun.id));
        expect(completedRow, findsOneWidget);
        expect(find.descendant(of: failedRow, matching: find.text('Failed')), findsOneWidget);
        expect(
          find.descendant(of: failedRow, matching: find.byType(RelativeTimestamp)),
          findsOneWidget,
        );

        await tester.tap(failedRow);
        await tester.pumpAndSettle();

        final page = _pageController(tester).activePage;
        expect(
          page?.id,
          WorkbenchPage.idFor(
            kind: WorkbenchPageKind.runMonitor,
            runId: _failedRun.id,
          ),
        );
        expect(page?.title, isNot(_failedRun.id));
      },
    );
  });

  group('AC-002 idle Runs page shows history', () {
    testWidgets(
      'the Runs page lists recent finished runs instead of only a Browse '
      'pipelines action',
      (tester) async {
        await _pumpShell(
          tester,
          pipelines: const [_pipeline],
          terminal: const [
            RunningRunSummary(pipelineId: 'pipe-1', run: _completedRun),
            RunningRunSummary(pipelineId: 'pipe-1', run: _failedRun),
          ],
        );

        await openRailDestination(tester, WorkbenchRail.runsKey);
        await pumpUntil(
          tester,
          () => find.byKey(WorkbenchRunsDocument.listKey).evaluate().isNotEmpty,
          description: 'Runs page list',
        );
        // REQ-UI-099: the Runs page is the one full run list.
        expect(find.byKey(WorkbenchRunsDocument.rowKey(_completedRun.id)), findsOneWidget);
        expect(find.byKey(WorkbenchRunsDocument.rowKey(_failedRun.id)), findsOneWidget);
        expect(find.text('Succeeded'), findsWidgets);
        expect(find.text('Failed'), findsWidgets);
      },
    );

    testWidgets(
      'with no active and no finished runs, both pages fall back to their '
      'EmptyState with a Browse pipelines action',
      (tester) async {
        await _pumpShell(tester, pipelines: const [_pipeline]);

        await openRailDestination(tester, WorkbenchRail.runsKey);
        await pumpUntil(
          tester,
          () => find.byKey(const Key('workbench-runs-document-empty')).evaluate().isNotEmpty,
          description: 'Runs page empty state',
        );
        expect(find.text('Browse pipelines'), findsOneWidget);

        await openRailDestination(tester, WorkbenchRail.threadsKey);
        await pumpUntil(
          tester,
          () => find.byKey(const Key('workbench-threads-document-empty')).evaluate().isNotEmpty,
          description: 'Threads page empty state',
        );
        expect(find.text('Browse pipelines'), findsOneWidget);
      },
    );
  });

  group('AC-003 no leftover screen chrome', () {
    testWidgets(
      'no AppBar or back arrow renders anywhere in the shell once a project '
      'is open, and the run header carries labelled Open in editor / Run '
      'test cases buttons',
      (tester) async {
        final monitorService = _FakeMonitorService(
          run: _activeRun,
          nodes: const [
            DagNode(id: 'start', label: 'Start', kind: DagNodeKind.start, state: DagNodeState.completed),
          ],
        );
        await _pumpShell(
          tester,
          pipelines: const [_pipeline],
          running: const [RunningRunSummary(pipelineId: 'pipe-1', run: _activeRun)],
          monitorService: monitorService,
        );

        expect(find.byType(AppBar), findsNothing);
        expect(find.byType(BackButton), findsNothing);

        await openRailDestination(tester, WorkbenchRail.overviewKey);
        expect(find.byType(AppBar), findsNothing);
        expect(find.byType(BackButton), findsNothing);
        // AC 3: no standalone Incidents/Packs entry points on the Pipelines
        // tab body itself (task-03's commit removed them outright) -- scoped
        // to the tab body, since the shell's own rail legitimately carries
        // destinations with the same labels.
        final pipelinesTabBody = find.byType(ProjectOverviewTab);
        expect(pipelinesTabBody, findsOneWidget);
        expect(
          find.descendant(of: pipelinesTabBody, matching: find.text('Incidents')),
          findsNothing,
        );
        expect(
          find.descendant(of: pipelinesTabBody, matching: find.text('Packs')),
          findsNothing,
        );

        await openPipelineEditor(tester, _pipeline.id);
        expect(find.byType(AppBar), findsNothing);
        expect(find.byType(BackButton), findsNothing);

        await openRunMonitorFromSidebar(tester, _activeRun.id);
        await tester.pumpAndSettle();
        await pumpUntil(
          tester,
          () => find.text('Open in editor').evaluate().isNotEmpty,
          description: 'run header actions loaded',
        );
        expect(find.byType(AppBar), findsNothing);
        expect(find.byType(BackButton), findsNothing);

        final runHeader = find.byType(MonitorRunHeader);
        expect(runHeader, findsOneWidget);
        expect(
          find.descendant(of: runHeader, matching: find.text('Open in editor')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: runHeader, matching: find.text('Run test cases')),
          findsOneWidget,
        );

        // Not tapped further: `TestRunnerDialog` opens a real
        // `WebSocketTestRunnerApiService` with no fake-injection seam at
        // this level, and this file otherwise avoids a real WebSocket (see
        // the file header) -- the labelled-button assertion above is AC 3's
        // actual subject.
      },
    );
  });

  group('AC-004 bottom panel panes', () {
    testWidgets(
      'four named panes render, Incidents/Threads show their counts, and '
      'the run-scoped panes stay put when the DAG selection changes',
      (tester) async {
        final monitorService = _FakeMonitorService(
          run: _activeRun,
          nodes: const [
            DagNode(id: 'start', label: 'Start', kind: DagNodeKind.start, state: DagNodeState.completed),
            DagNode(id: 'build', label: 'Build', kind: DagNodeKind.script, state: DagNodeState.completed),
          ],
          incidents: [
            Incident(
              id: 1,
              runId: _activeRun.id,
              pipelineId: _pipeline.id,
              nodeId: 'build',
              failureReason: 'boom',
              severity: 'high',
              resolved: false,
              occurrenceCount: 1,
              createdAt: '2026-01-01T00:00:00Z',
              lastOccurredAt: '2026-01-01T00:00:00Z',
            ),
            Incident(
              id: 2,
              runId: _activeRun.id,
              pipelineId: _pipeline.id,
              nodeId: 'build',
              failureReason: 'boom again',
              severity: 'low',
              resolved: false,
              occurrenceCount: 1,
              createdAt: '2026-01-01T00:00:01Z',
              lastOccurredAt: '2026-01-01T00:00:01Z',
            ),
          ],
          threads: const [
            ChatThread(threadKey: 't1', kind: 'node', nodeId: 'start', label: 'Start', unreadCount: 0),
            ChatThread(threadKey: 't2', kind: 'node', nodeId: 'build', label: 'Build', unreadCount: 0),
            ChatThread(threadKey: 't3', kind: 'global', label: 'Global', unreadCount: 0),
          ],
        );
        await _pumpShell(
          tester,
          pipelines: const [_pipeline],
          running: const [RunningRunSummary(pipelineId: 'pipe-1', run: _activeRun)],
          monitorService: monitorService,
        );
        await openRunMonitorFromSidebar(tester, _activeRun.id);
        await tester.pumpAndSettle();
        await pumpUntil(
          tester,
          () => find.byKey(DagNodeWidget.nodeKey('start')).evaluate().isNotEmpty,
          description: 'DAG loaded',
        );
        // REQ-UI-096 AC5: the run-scope panes register with the run alone;
        // selecting a node changes nothing in the bottom panel.
        await tester.tap(find.byKey(DagNodeWidget.nodeKey('start')));
        await tester.pumpAndSettle();

        if (find.byKey(WorkbenchBottomPanel.expandToggleKey).evaluate().isNotEmpty) {
          await tester.tap(find.byKey(WorkbenchBottomPanel.expandToggleKey));
          await tester.pumpAndSettle();
        }
        expect(find.byKey(WorkbenchBottomPanel.headerKey), findsOneWidget);

        // REQ-UI-096 AC5: the node-scoped Output stream pane is gone (the
        // inspector's Output tab covers it) and the run-scope panes are named
        // apart from the inspector's tabs.
        expect(find.byKey(WorkbenchBottomPanel.paneTabKey('output')), findsNothing);
        // REQ-PIPELINE-090 AC-003: the Tokens tab sits beside the others.
        expect(find.byKey(WorkbenchBottomPanel.paneTabKey('tokens')), findsOneWidget);
        expect(find.byKey(WorkbenchBottomPanel.paneTabKey('run-log')), findsOneWidget);
        expect(find.byKey(WorkbenchBottomPanel.paneTabKey('incidents')), findsOneWidget);
        expect(find.byKey(WorkbenchBottomPanel.paneTabKey('threads')), findsOneWidget);
        expect(find.text('Output stream'), findsNothing);
        expect(find.text('Run log'), findsOneWidget);
        expect(find.text('All incidents'), findsOneWidget);
        expect(find.text('All threads'), findsOneWidget);

        // Threads' count is loaded eagerly with the screen; Incidents'
        // total is fetched lazily by `RunIncidentsPane.initState`
        // (`ensureIncidentsLoadedForSelectedRun`), so its tab-strip count
        // only reflects reality once that pane has mounted once -- select
        // it first, the same way a supervisor would to see the detail.
        expect(
          find.descendant(
            of: find.byKey(WorkbenchBottomPanel.paneTabKey('threads')),
            matching: find.text('3'),
          ),
          findsOneWidget,
        );

        await tester.tap(find.byKey(WorkbenchBottomPanel.paneTabKey('incidents')));
        await tester.pumpAndSettle();
        expect(find.byKey(WorkbenchBottomPanel.contentKey), findsOneWidget);
        expect(find.byKey(const Key('monitor-run-incidents-list')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(WorkbenchBottomPanel.paneTabKey('incidents')),
            matching: find.byKey(WorkbenchBottomPanel.paneCountKey('incidents')),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(WorkbenchBottomPanel.paneTabKey('incidents')),
            matching: find.text('2'),
          ),
          findsOneWidget,
        );

        // Switching the DAG selection must not reset the currently selected
        // run-scoped pane back to pane one.
        await tester.tap(find.byKey(DagNodeWidget.nodeKey('build')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('monitor-run-incidents-list')), findsOneWidget);

        await tester.tap(find.byKey(WorkbenchBottomPanel.collapseToggleKey));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(WorkbenchBottomPanel.expandToggleKey));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('monitor-run-incidents-list')), findsOneWidget);
      },
    );
  });

  group('AC-005 pack column', () {
    testWidgets(
      'the Pipelines table renders a Pack column, populated and null-safe, '
      'with no duplicate inline chip',
      (tester) async {
        await _pumpShell(
          tester,
          pipelines: const [_packedPipeline, _unpackedPipeline],
        );
        await openRailDestination(tester, WorkbenchRail.overviewKey);
        await pumpUntil(
          tester,
          () => find.text('Pack').evaluate().isNotEmpty,
          description: 'Pipelines table header',
        );

        expect(find.text('Name'), findsOneWidget);
        expect(find.text('Pack'), findsOneWidget);

        final packedCell = find.byKey(PipelinesTable.packCellKey(_packedPipeline.id));
        expect(packedCell, findsOneWidget);
        expect(find.descendant(of: packedCell, matching: find.text('demo')), findsOneWidget);
        expect(find.descendant(of: packedCell, matching: find.text('null')), findsNothing);

        final unpackedCell = find.byKey(PipelinesTable.packCellKey(_unpackedPipeline.id));
        expect(unpackedCell, findsOneWidget);
        expect(find.descendant(of: unpackedCell, matching: find.text('null')), findsNothing);

        final headerCenter = tester.getCenter(find.text('Pack'));
        final cellCenter = tester.getCenter(packedCell);
        expect((headerCenter.dx - cellCenter.dx).abs(), lessThan(6));
      },
    );
  });

  group('AC-006 docked node detail', () {
    testWidgets(
      'selecting a node opens its detail inside the docked panel with no '
      'pushed route, no AppBar and no back arrow',
      (tester) async {
        final monitorService = _FakeMonitorService(
          run: _activeRun,
          nodes: const [
            DagNode(id: 'start', label: 'Start', kind: DagNodeKind.start, state: DagNodeState.completed),
            DagNode(id: 'build', label: 'Build', kind: DagNodeKind.script, state: DagNodeState.running),
          ],
        );
        await _pumpShell(
          tester,
          pipelines: const [_pipeline],
          running: const [RunningRunSummary(pipelineId: 'pipe-1', run: _activeRun)],
          monitorService: monitorService,
        );
        await openRunMonitorFromSidebar(tester, _activeRun.id);
        await tester.pumpAndSettle();

        final pageBefore = _pageController(tester).activePage?.id;

        await tester.tap(find.byKey(DagNodeWidget.nodeKey('build')));
        await tester.pumpAndSettle();

        expect(find.byType(BackButton), findsNothing);
        expect(find.byType(AppBar), findsNothing);
        final pageController = _pageController(tester);
        expect(pageController.activePage?.id, pageBefore);
        expect(Navigator.of(tester.element(find.byType(WorkbenchShell))).canPop(), isFalse);
      },
    );
  });
}
