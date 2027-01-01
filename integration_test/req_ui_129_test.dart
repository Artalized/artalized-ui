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

// REQ-UI-129: the run monitor drops the right-hand thread dock; the bottom
// panel's All threads pane is the run's thread list. One group per acceptance
// criterion, driven through the real rendered affordances of the workbench
// composition (the chat icon, the keyboard chord, the bottom panel's own
// controls) -- never a widget callback invoked directly.
//
// The monitor's service comes through `ArtalizedApp.monitorServiceFactory`,
// the same documented seam `req_ui_091_test.dart` uses.

import 'dart:async';
import 'dart:convert';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/screens/monitor/monitor_cockpit_body.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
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
  id: 'proj-129',
  name: 'REQ-UI-129 Project',
  workspacePath: '/tmp/test-req-ui-129',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'pipe-129',
  pipelineConfig: '.artalized/pipelines/req-ui-129.yaml',
  status: 'registered',
);

const _run = PipelineRun(
  id: 'run-129',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

const _nodes = [
  DagNode(id: 'start', label: 'Start', kind: DagNodeKind.start, state: DagNodeState.completed),
  DagNode(id: 'build', label: 'Build', kind: DagNodeKind.script, state: DagNodeState.running),
];

const _threads = [
  ChatThread(threadKey: 'global', kind: 'global', label: 'Pipeline run notes', unreadCount: 0),
  ChatThread(threadKey: 'node:start', kind: 'node', nodeId: 'start', label: 'Start', unreadCount: 1),
  ChatThread(threadKey: 'node:build', kind: 'node', nodeId: 'build', label: 'Build', unreadCount: 2),
];

// The dock's retired widget keys, spelled out: the classes are gone, so a
// regression that reintroduces one cannot be named through a symbol.
const _retiredDockKeys = [
  Key('monitor-thread-dock'),
  Key('monitor-thread-dock-splitter'),
  Key('monitor-thread-dock-collapse'),
  Key('monitor-thread-dock-expand'),
];

const _expandedSize = Size(1440, 900);
const _mediumSize = Size(800, 900);
const _compactSize = Size(480, 900);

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
  id: req-ui-129-pipeline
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

// REQ-UI-129: controllable fake monitor service exercising the
// exact seams `PipelineMonitorController` consumes -- `listRuns`/`getDag`
// for the DAG and `listChatThreads` for the run's thread list. Every other
// member is a harmless stub, mirroring `req_ui_091_test.dart`'s own fake.
class _FakeMonitorService with MonitorRunControlSource implements PipelineMonitorApiService, MonitorIncidentSource {
  _FakeMonitorService({
    required this.run,
    required this.nodes,
    this.threads = const [],
  });

  final PipelineRun run;
  final List<DagNode> nodes;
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
  Future<List<Incident>> listIncidents({String? runId}) async => const [];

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

/// Pumps a full [ArtalizedApp] at [size], logs in and opens the run's monitor.
Future<void> _openMonitor(
  WidgetTester tester, {
  required Size size,
  Map<String, Object> savedPreferences = const <String, Object>{},
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(savedPreferences);
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  addTearDown(server.stop);
  final monitorService = _FakeMonitorService(
    run: _run,
    nodes: _nodes,
    threads: _threads,
  );

  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: [_project]),
      pipelineApiService: FakePipelineApiService(initialPipelines: const [_pipeline]),
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
        initialPipelines: const [_pipeline],
        initialRunning: const [RunningRunSummary(pipelineId: 'pipe-129', run: _run)],
      ),
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(
        pipelinesByProject: {
          _project.id: const [_pipeline],
        },
        runsByPipeline: {
          _pipeline.id: const [_run],
        },
      ),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      editorApiService: _NoopEditorApiService(),
      monitorServiceFactory: (_, _) => monitorService,
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  if (size.width < AppBreakpoints.compactMax) {
    await waitForWorkbench(tester);
    await openCompactDestination(tester, 'runs');
    await pumpUntil(
      tester,
      () => find.byKey(CompactRunsView.activeRowKey(_run.id)).evaluate().isNotEmpty,
      description: 'compact active run row',
    );
    await tester.tap(find.byKey(CompactRunsView.openKey(_run.id)));
  } else {
    await openProjectInShell(tester);
    await pumpUntil(
      tester,
      () => find
          .byKey(ProjectOverviewTab.lastRunCellKey(_pipeline.id))
          .evaluate()
          .isNotEmpty,
      description: 'last-run cell',
    );
    await tester.tap(find.byKey(ProjectOverviewTab.lastRunCellKey(_pipeline.id)));
  }
  await tester.pumpAndSettle();
  await pumpUntil(
    tester,
    () => find.byKey(DagNodeWidget.nodeKey('start')).evaluate().isNotEmpty,
    description: 'DAG loaded',
    timeout: const Duration(seconds: 10),
  );
}

// The pane's first row: the list is lazy and the panel short, so a later row
// can sit below the fold.
Finder get _threadsPaneRows => find.descendant(
  of: find.byKey(WorkbenchBottomPanel.contentKey),
  matching: find.byKey(ThreadListDrawer.globalRowKey),
);

Future<void> _openRunThreadsWithChatIcon(WidgetTester tester) async {
  await tester.tap(find.byKey(PipelineMonitorScreen.chatIconKey));
  await tester.pumpAndSettle();
}

void _expectNoDock(WidgetTester tester) {
  for (final key in _retiredDockKeys) {
    expect(find.byKey(key), findsNothing, reason: '$key must not render');
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('AC-001 no right-hand thread dock at any width', () {
    for (final (label, size) in [
      ('expanded', _expandedSize),
      ('medium', _mediumSize),
      ('compact', _compactSize),
    ]) {
      testWidgets('$label width renders no dock, edge bar or splitter', (
        tester,
      ) async {
        await _openMonitor(tester, size: size);

        _expectNoDock(tester);
        expect(
          find.descendant(
            of: find.byType(MonitorCockpitBody),
            matching: find.text('Threads'),
          ),
          findsNothing,
        );
      });
    }

    testWidgets('the canvas row holds the DAG alone, reserving no width for a '
        'dock, and shares it with the inspector only once a node is selected',
        (tester) async {
      await _openMonitor(tester, size: _expandedSize);

      final body = tester.getRect(find.byType(MonitorCockpitBody));
      final dag = tester.getRect(
        find.byKey(PipelineMonitorScreen.dagOverviewViewKey),
      );
      // REQ-UI-125: with no node selected the canvas has the whole body.
      expect(dag.right, closeTo(body.right, 1));
      expect(dag.width, closeTo(body.width, 1));

      await tester.tap(find.byKey(DagNodeWidget.nodeKey('start')));
      await tester.pumpAndSettle();
      final inspector = tester.getRect(
        find.byKey(PipelineMonitorScreen.nodeDetailViewKey),
      );
      expect(inspector.right, closeTo(body.right, 1));
      final sharedDag = tester.getRect(
        find.byKey(PipelineMonitorScreen.dagOverviewViewKey),
      );
      expect(sharedDag.width + inspector.width, lessThanOrEqualTo(body.width));
    });
  });

  group('AC-002 the chat icon opens the All threads pane', () {
    testWidgets('keeps its unread badge and expands a collapsed bottom '
        'panel onto the All threads pane', (tester) async {
      await _openMonitor(tester, size: _expandedSize);

      expect(find.byKey(PipelineMonitorScreen.chatUnreadBadgeKey), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(PipelineMonitorScreen.chatUnreadBadgeKey),
          matching: find.text('2'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(WorkbenchBottomPanel.headerKey), findsNothing);

      await _openRunThreadsWithChatIcon(tester);

      expect(find.byKey(WorkbenchBottomPanel.headerKey), findsOneWidget);
      expect(_threadsPaneRows, findsOneWidget);
      _expectNoDock(tester);
    });

    testWidgets('moves an open panel from another pane to All threads and '
        'never collapses it', (tester) async {
      await _openMonitor(tester, size: _expandedSize);
      await _openRunThreadsWithChatIcon(tester);
      await tester.tap(find.byKey(WorkbenchBottomPanel.paneTabKey('run-log')));
      await tester.pumpAndSettle();
      expect(_threadsPaneRows, findsNothing);

      await _openRunThreadsWithChatIcon(tester);
      expect(_threadsPaneRows, findsOneWidget);

      await _openRunThreadsWithChatIcon(tester);
      expect(find.byKey(WorkbenchBottomPanel.headerKey), findsOneWidget);
      expect(_threadsPaneRows, findsOneWidget);
    });

    testWidgets('opens the same list as a full-screen page at compact '
        'width, where there is no bottom panel', (tester) async {
      await _openMonitor(tester, size: _compactSize);
      expect(find.byKey(PipelineMonitorScreen.chatUnreadBadgeKey), findsOneWidget);

      await _openRunThreadsWithChatIcon(tester);

      expect(find.byKey(RunThreadsPage.pageKey), findsOneWidget);
      expect(find.byKey(ThreadListDrawer.nodeRowKey('build')), findsOneWidget);
      expect(find.byKey(WorkbenchBottomPanel.headerKey), findsNothing);

      await tester.tap(find.byKey(ThreadListDrawer.nodeRowKey('build')));
      await tester.pumpAndSettle();
      expect(find.byType(NodeThreadView), findsOneWidget);

      await tester.tap(find.byKey(RunThreadsPane.backToListKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(RunThreadsPage.backKey));
      await tester.pumpAndSettle();
      expect(find.byKey(RunThreadsPage.pageKey), findsNothing);
      expect(find.byKey(PipelineMonitorScreen.chatIconKey), findsOneWidget);
    });
  });

  group('AC-003 the toggle-threads shortcut does the same', () {
    testWidgets('Ctrl+Shift+C opens the All threads pane and its hint names '
        'it', (tester) async {
      await _openMonitor(tester, size: _expandedSize);
      expect(AppShortcuts.monitor.toggleThreads.label, contains('All threads'));
      expect(
        tester
            .widget<IconButton>(find.byKey(PipelineMonitorScreen.chatIconKey))
            .tooltip,
        contains('All threads'),
      );

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      expect(find.byKey(WorkbenchBottomPanel.headerKey), findsOneWidget);
      expect(_threadsPaneRows, findsOneWidget);
    });
  });

  group('AC-004 the dock geometry is no longer persisted', () {
    testWidgets('a value saved by an older session is ignored and never '
        'written back', (tester) async {
      await _openMonitor(
        tester,
        size: _expandedSize,
        savedPreferences: <String, Object>{
          'workbench/${_project.id}': jsonEncode(<String, Object?>{
            'threadDockWidth': 480.0,
            'threadDockCollapsed': false,
          }),
        },
      );

      _expectNoDock(tester);
      final body = tester.getRect(find.byType(MonitorCockpitBody));
      expect(
        tester.getRect(find.byKey(PipelineMonitorScreen.dagOverviewViewKey)).right,
        closeTo(body.right, 1),
      );

      await _openRunThreadsWithChatIcon(tester);
      await tester.tap(find.byKey(WorkbenchBottomPanel.collapseToggleKey));
      await tester.pumpAndSettle();

      final preferences = await SharedPreferences.getInstance();
      final saved = preferences
          .getKeys()
          .map(preferences.getString)
          .whereType<String>()
          .where((value) => value.contains('bottomPanelCollapsed'))
          .toList();
      expect(saved, isNotEmpty);
      for (final value in saved) {
        expect(value, isNot(contains('threadDock')));
      }
    });
  });
}
