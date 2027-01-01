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

import 'dart:async';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:artalized_ui/src/screens/monitor/monitor_cockpit_body.dart';
import 'package:provider/provider.dart';

// REQ-UI-096: shared fixtures for the one-reply-surface tests -- a running
// run with one node waiting for a human ("Reviewer gate", id `wait`) beside
// a few ordinary nodes, served by an in-memory monitor service that answers
// the thread history with a resolved node run so the reply composer renders.

const waitingNodeId = 'wait';
const waitingNodeLabel = 'Reviewer gate';
const waitingNodeRunId = 'nr-wait';

PipelineRun fixtureRun({String status = 'running'}) => PipelineRun(
      id: 'run-1',
      runNumber: 1,
      branch: 'main',
      status: status,
      startedAt: '2026-05-16T10:00:00Z',
    );

const fixtureDag = DagSnapshot(
  runId: 'run-1',
  nodes: [
    DagNode(id: 'root', label: 'Root', kind: DagNodeKind.start, state: DagNodeState.completed),
    DagNode(id: 'build', label: 'Build', kind: DagNodeKind.script, state: DagNodeState.completed),
    DagNode(id: 'lint', label: 'Lint', kind: DagNodeKind.script, state: DagNodeState.completed),
    DagNode(id: 'docs', label: 'Docs', kind: DagNodeKind.agent, state: DagNodeState.completed),
    DagNode(
      id: waitingNodeId,
      label: waitingNodeLabel,
      kind: DagNodeKind.hitl,
      interactive: true,
      state: DagNodeState.hitlNeeded,
    ),
  ],
  edges: [
    DagEdge(source: 'root', target: 'build'),
    DagEdge(source: 'root', target: 'lint'),
    DagEdge(source: 'root', target: 'docs'),
    DagEdge(source: 'root', target: waitingNodeId),
  ],
);

HitlPendingItem fixturePendingItem() => HitlPendingItem(
      runId: 'run-1',
      nodeId: waitingNodeId,
      nodeRunId: waitingNodeRunId,
      nodeLabel: waitingNodeLabel,
      timestamp: DateTime.now()
          .toUtc()
          .subtract(const Duration(minutes: 2))
          .toIso8601String(),
    );

class FakeWaitingMonitorService implements PipelineMonitorApiService {
  FakeWaitingMonitorService({
    List<PipelineRun>? runs,
    this.dag = fixtureDag,
    this.threads = const [],
    this.draft,
  }) : runs = runs ?? [fixtureRun()];

  final List<PipelineRun> runs;
  final DagSnapshot dag;
  final List<ChatThread> threads;

  /// When set, served for the waiting node's run on `fetchDraft`, turning
  /// its wait into an artifact approval (Send + Accept).
  final HitlDraft? draft;

  final _stateChanges = StreamController<DagNodeStateChange>.broadcast();
  final _outputChunks = StreamController<NodeOutputChunk>.broadcast();
  final _hitlPending = StreamController<HitlPendingItem>.broadcast();
  final _hitlPromptChunks = StreamController<HitlPromptChunk>.broadcast();
  final _runStateChanges = StreamController<RunStatusChange>.broadcast();
  final _draftUpdates = StreamController<HitlDraft>.broadcast();
  final _chatPosted = StreamController<ChatMessagePosted>.broadcast();

  void emitPending(HitlPendingItem item) => _hitlPending.add(item);
  void emitState(DagNodeStateChange change) => _stateChanges.add(change);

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
  Future<void> initialize(String projectId, String pipelineId) async {}
  @override
  Future<List<PipelineRun>> listRuns() async => runs;
  @override
  Future<DagSnapshot> getDag(String runId) async => dag;
  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async => const {};
  @override
  Future<void> triggerRun() async {}
  @override
  Future<void> fetchPrompt(String runId, String nodeRunId) async {}
  @override
  Future<NodeThreadHistory> fetchThreadHistory(String runId, String nodeId) async =>
      NodeThreadHistory(
        nodeRunId: nodeId == waitingNodeId ? waitingNodeRunId : null,
        turns: const [],
      );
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
  Future<void> fetchDraft(String runId, String nodeRunId) async {
    final served = draft;
    if (served != null && nodeRunId == served.nodeRunId) {
      scheduleMicrotask(() => _draftUpdates.add(served));
    }
  }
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
  Future<List<ChatThread>> listChatThreads(String runId) async => threads;
  @override
  void dispose() {
    _stateChanges.close();
    _outputChunks.close();
    _hitlPending.close();
    _hitlPromptChunks.close();
    _runStateChanges.close();
    _draftUpdates.close();
    _chatPosted.close();
  }
}

const fixtureProject = Project(
  id: 'proj-1',
  name: 'Test Project',
  workspacePath: '/tmp/test',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const fixturePipeline = Pipeline(
  id: 'pipe-1',
  pipelineConfig: 'pipeline.yaml',
  status: 'running',
);

class FakeAuthClient implements AuthClient {
  @override
  Future<AuthResult> login() async => const AuthResult(token: 't', userId: 'u');

  @override
  Future<void> logout() async {}
}

/// Hosts [MonitorCockpitBody] for [controller] the way
/// `PipelineMonitorScreen` does: rebuilt on every controller notification.
/// The caller keeps ownership of [flags], which can outlive this host.
Widget cockpitHost(
  PipelineMonitorController controller,
  PipelineMonitorApiService service, {
  FeatureFlags? flags,
}) {
  final app = MaterialApp(
    home: Scaffold(
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => MonitorCockpitBody(
          controller: controller,
          service: service,
        ),
      ),
    ),
  );
  return flags == null
      ? ChangeNotifierProvider<FeatureFlags>(
          create: (_) => FeatureFlags(),
          child: app,
        )
      : ChangeNotifierProvider<FeatureFlags>.value(value: flags, child: app);
}

/// True when the focused widget is the reply composer's text field.
bool replyInputHasFocus(WidgetTester tester) {
  final field = find.byKey(NodeThreadView.inputFieldKey);
  if (field.evaluate().isEmpty) return false;
  final editable = tester.widget<EditableText>(
    find.descendant(of: field.first, matching: find.byType(EditableText)),
  );
  return editable.focusNode.hasFocus;
}

/// The centre of the canvas viewport, for "node is centred" assertions.
Offset canvasViewportCenter(WidgetTester tester) =>
    tester.getCenter(find.byType(InteractiveViewer));

Future<void> setSurface(WidgetTester tester, Size size) async {
  await tester.binding.setSurfaceSize(size);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

/// Hosts a standalone [PipelineMonitorScreen] (outside the workbench shell)
/// over [service], opened on `run-1`.
Widget monitorScreenHost(
  PipelineMonitorApiService service, {
  String? initialNodeId,
}) {
  return MaterialApp(
    home: MultiProvider(
      providers: [
        ChangeNotifierProvider<FeatureFlags>(create: (_) => FeatureFlags()),
        ChangeNotifierProvider<AuthController>(
          create: (_) => AuthController(FakeAuthClient()),
        ),
      ],
      child: PipelineMonitorScreen(
        project: fixtureProject,
        pipeline: fixturePipeline,
        initialRunId: 'run-1',
        initialNodeId: initialNodeId,
        monitorService: service,
      ),
    ),
  );
}

/// The run-monitor tab id for `run-1`.
final fixtureTabId = WorkbenchPage.idFor(
  kind: WorkbenchPageKind.runMonitor,
  runId: 'run-1',
);

/// Hosts [PipelineMonitorScreen] for `run-1` the way the workbench tab body
/// does: under [pageController], opened on the tab's persisted node.
Widget monitorTabHost(
  PipelineMonitorApiService service,
  WorkbenchPageController pageController,
) {
  return MaterialApp(
    home: MultiProvider(
      providers: [
        ChangeNotifierProvider<FeatureFlags>(create: (_) => FeatureFlags()),
        ChangeNotifierProvider<AuthController>(
          create: (_) => AuthController(FakeAuthClient()),
        ),
        ChangeNotifierProvider<WorkbenchPageController>.value(
          value: pageController,
        ),
      ],
      child: ListenableBuilder(
        listenable: pageController,
        builder: (context, _) {
          final page = pageController.activePage;
          return PipelineMonitorScreen(
            project: fixtureProject,
            pipeline: fixturePipeline,
            initialRunId: 'run-1',
            initialNodeId: page?.id == fixtureTabId ? page?.nodeId : null,
            monitorService: service,
          );
        },
      ),
    ),
  );
}

/// A node chat thread for the waiting node, as the dock / All threads list
/// shows it.
const waitingNodeThread = ChatThread(
  threadKey: 'node:$waitingNodeId',
  kind: 'node',
  nodeId: waitingNodeId,
  nodeRunId: waitingNodeRunId,
  label: waitingNodeLabel,
  unreadCount: 0,
);

/// Hosts the run monitor tab the way the desktop workbench shell lays it
/// out: the tab body above a live [WorkbenchBottomPanel] fed by the shared
/// [WorkbenchBottomPanelController].
Widget monitorShellHost(
  PipelineMonitorApiService service,
  WorkbenchPageController pageController,
  WorkbenchBottomPanelController bottomPanel, {
  double bottomPanelHeight = 300,
}) {
  return MaterialApp(
    home: MultiProvider(
      providers: [
        ChangeNotifierProvider<FeatureFlags>(create: (_) => FeatureFlags()),
        ChangeNotifierProvider<AuthController>(
          create: (_) => AuthController(FakeAuthClient()),
        ),
        ChangeNotifierProvider<WorkbenchPageController>.value(
          value: pageController,
        ),
        ChangeNotifierProvider<WorkbenchBottomPanelController>.value(
          value: bottomPanel,
        ),
      ],
      child: Scaffold(
        body: Column(
          children: [
            Expanded(
              child: PipelineMonitorScreen(
                project: fixtureProject,
                pipeline: fixturePipeline,
                initialRunId: 'run-1',
                monitorService: service,
              ),
            ),
            WorkbenchBottomPanel(
              height: bottomPanelHeight,
              collapsed: false,
              minHeight: 80,
              maxHeight: 600,
              onHeightChanged: (_) {},
              onHeightCommitted: (_) {},
              onCollapsedToggle: () {},
            ),
          ],
        ),
      ),
    ),
  );
}

/// A tab controller with `run-1`'s monitor tab open and active.
WorkbenchPageController openFixtureTab() {
  final tabs = WorkbenchPageController(
    projectId: fixtureProject.id,
    preferences: WorkbenchPreferences(),
  );
  tabs.open(
    WorkbenchPage(
      id: fixtureTabId,
      kind: WorkbenchPageKind.runMonitor,
      title: 'Pipe',
      pipelineId: 'pipe-1',
      runId: 'run-1',
    ),
  );
  return tabs;
}

/// Every text-entry field currently on screen. Counts [TextField]s, not
/// [EditableText]s: a [SelectableText] (e.g. a draft preview) is built on an
/// EditableText without being an input.
int editableTextCount() => find.byType(TextField).evaluate().length;
