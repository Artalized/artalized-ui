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

// REQ-UI-083 task-07 (AC-004) widget tests for MonitorRunHeader's
// Waiting-for-you state and wait-duration display.

class _FakeMonitorService implements PipelineMonitorApiService {
  _FakeMonitorService({
    this.runs = const [],
    DagSnapshot? dag,
    this.freshRunObjects = false,
  }) : _dag = dag ?? DagSnapshot.fromJson(const {'run_id': 'run-1', 'nodes': [], 'edges': []});

  final List<PipelineRun> runs;
  // REQ-PIPELINE-107 bug-011: the real service decodes every `runs.list`
  // reply into new PipelineRun objects; when true, [listRuns] mirrors that
  // instead of handing back the same const instances each call.
  final bool freshRunObjects;
  final DagSnapshot _dag;

  final _stateChanges = StreamController<DagNodeStateChange>.broadcast();
  final _outputChunks = StreamController<NodeOutputChunk>.broadcast();
  final _hitlPending = StreamController<HitlPendingItem>.broadcast();
  final _hitlPromptChunks = StreamController<HitlPromptChunk>.broadcast();
  final _runStateChanges = StreamController<RunStatusChange>.broadcast();
  final _draftUpdates = StreamController<HitlDraft>.broadcast();
  final _chatPosted = StreamController<ChatMessagePosted>.broadcast();

  void emitPending(HitlPendingItem item) => _hitlPending.add(item);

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
  Future<List<PipelineRun>> listRuns() async => freshRunObjects
      ? [
          for (final run in runs)
            PipelineRun(
              id: run.id,
              runNumber: run.runNumber,
              branch: run.branch,
              status: run.status,
              startedAt: run.startedAt,
            ),
        ]
      : runs;
  @override
  Future<DagSnapshot> getDag(String runId) async => _dag;
  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async => const {};
  @override
  Future<void> triggerRun() async {}
  @override
  Future<void> fetchPrompt(String runId, String nodeRunId) async {}
  @override
  Future<NodeThreadHistory> fetchThreadHistory(String runId, String nodeId) async =>
      const NodeThreadHistory(nodeRunId: null, turns: []);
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
  Future<List<ChatThread>> listChatThreads(String runId) async => const [];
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

// REQ-PIPELINE-108: a monitor service that also serves node history, so the
// replay banner's link back to the replayed execution can open it.
class _HistoryMonitorService extends _FakeMonitorService
    with MonitorNodeHistorySource {
  _HistoryMonitorService({super.runs});

  final executionRequests = <String>[];

  @override
  Future<NodeHistoryPage> listNodeHistory(
    String identity, {
    Map<String, Object> filters = const {},
    String? cursor,
    int? limit,
  }) async =>
      const NodeHistoryPage(executions: []);

  @override
  Future<NodeExecutionDetail> getNodeExecution(String nodeRunId) async {
    executionRequests.add(nodeRunId);
    return NodeExecutionDetail(
      summary: NodeExecutionSummary(
        nodeRunId: nodeRunId,
        runId: 'run-1',
        status: 'completed',
        nodeIdentity: 'pack:pipe/draft',
      ),
    );
  }

  @override
  Future<NodeHistoryStorage> getNodeHistoryStorage() async =>
      const NodeHistoryStorage();
}

// REQ-PIPELINE-108: adds analytics and replay, so the comparison link shows.
class _FullReplayService extends _HistoryMonitorService
    with MonitorNodeAnalyticsSource, MonitorNodeReplaySource {
  _FullReplayService({super.runs});

  final comparisonRequests = <String>[];

  @override
  Future<NodeAnalytics> getNodeAnalytics(
    String identity, {
    Map<String, Object> filters = const {},
  }) async =>
      NodeAnalytics(
        nodeIdentity: identity,
        aggregates: const NodeAggregates(executionCount: 0),
      );

  @override
  Future<NodeComparison> compareNodeDefinitions(
    String identity,
    String hashA,
    String hashB, {
    Map<String, Object> filters = const {},
    int? minSample,
  }) =>
      throw UnimplementedError();

  @override
  Future<NodeReplayLaunch> launchNodeReplay(
    String nodeRunId, {
    int? samples,
    String? patchPrompt,
    Map<String, String>? patchAssets,
  }) =>
      throw UnimplementedError();

  @override
  Future<NodeReplayComparison> getReplayComparison(String comparisonId) async {
    comparisonRequests.add(comparisonId);
    return const NodeReplayComparison(
      id: 'cmp-1',
      nodeIdentity: 'pack:pipe/draft',
      status: 'completed',
      definitionHashA: 'hash-a',
      definitionHashB: 'hash-b',
      dispatchClass: 'deterministic',
      outputDiff: '-x\n+y\n',
    );
  }

  @override
  Future<NodeReplayComparisonList> listReplayComparisons(
    String identity, {
    String? hashA,
    String? hashB,
  }) async =>
      const NodeReplayComparisonList(nodeIdentity: 'pack:pipe/draft');
}

const _replayRun = PipelineRun(
  id: 'run-2',
  runNumber: 2,
  branch: 'main',
  status: 'completed',
  startedAt: '2026-05-16T10:05:00Z',
  replayOf: ReplayOf(
    nodeRunId: 'nr-0123456789',
    nodeIdentity: 'pack:pipe/draft',
    runId: 'run-1',
  ),
  replayComparisonId: 'cmp-1',
);

const _endedCompletedRun = PipelineRun(
  id: 'run-3',
  runNumber: 3,
  branch: 'main',
  status: 'completed',
  startedAt: '2026-05-16T10:10:00Z',
  endStatus: 'completed',
  endMessage: 'No open requirements -- nothing to plan.',
);

const _endedHaltedRun = PipelineRun(
  id: 'run-4',
  runNumber: 4,
  branch: 'main',
  status: 'incomplete',
  startedAt: '2026-05-16T10:20:00Z',
  failureReason: 'stopped: nothing to deliver',
  failureKind: 'halted',
  endStatus: 'halted',
  endMessage: 'stopped: nothing to deliver',
);

const _completedRun = PipelineRun(
  id: 'run-1',
  runNumber: 1,
  branch: 'main',
  status: 'completed',
  startedAt: '2026-05-16T10:00:00Z',
);


const _run = PipelineRun(
  id: 'run-1',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-05-16T10:00:00Z',
);

// Rebuilds on every `controller` notification -- mirroring how
// `PipelineMonitorScreen` drives `MonitorRunHeader` in production (its own
// `controller.addListener` + `setState`) -- so a test can push a pending
// item onto the fake service's stream after the initial pump and see the
// header react, instead of asserting only the widget's first frame.
Widget _wrap(PipelineMonitorController controller) => MaterialApp(
      home: Scaffold(
        body: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => MonitorRunHeader(
            runs: controller.runs,
            selectedRun: controller.selectedRun,
            onChanged: (_) {},
            controller: controller,
          ),
        ),
      ),
    );

void main() {
  // bug-010: an empty run list used to render nothing, which reads as "the
  // picker never loaded" rather than as a genuinely empty history.
  testWidgets('run selector shows a visible empty state with no runs', (
    tester,
  ) async {
    final service = _FakeMonitorService();
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    await controller.initialize();

    await tester.pumpWidget(_wrap(controller));

    expect(find.text('No previous runs'), findsOneWidget);
    expect(find.byKey(PipelineMonitorScreen.runSelectorKey), findsNothing);
  });

  // REQ-PIPELINE-107 bug-011: an audited launch starts an auditor run whose
  // status broadcasts name a run id this monitor does not list. Each one
  // refreshes the run list into new objects; the selector used to keep the
  // stale selected object and crash on DropdownButton's exactly-one-item
  // assertion.
  testWidgets(
      'an unknown-run status broadcast followed by a run-list refresh '
      'keeps the run selector rendering', (tester) async {
    final service = _FakeMonitorService(
      runs: const [_run],
      freshRunObjects: true,
    );
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    await controller.initialize();
    await tester.pumpWidget(_wrap(controller));
    expect(find.text('#1 · main'), findsOneWidget);

    service._runStateChanges.add(
      const RunStatusChange(runId: 'auditor-run', status: 'running'),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(PipelineMonitorScreen.runSelectorKey), findsOneWidget);
    expect(find.text('#1 · main'), findsOneWidget);
    expect(controller.selectedRun, same(controller.runs.single),
        reason: 'the refresh re-resolves the selection by id');

    controller.dispose();
  });

  testWidgets(
      'a selected run absent from the run list renders no selection instead '
      'of crashing', (tester) async {
    final controller = PipelineMonitorController(
      service: _FakeMonitorService(runs: const [_run]),
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    await controller.initialize();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MonitorRunHeader(
          runs: const [_run],
          selectedRun: const PipelineRun(
            id: 'run-unlisted',
            runNumber: 9,
            branch: 'main',
            status: 'running',
            startedAt: '2026-05-16T11:00:00Z',
          ),
          onChanged: (_) {},
          controller: controller,
        ),
      ),
    ));

    expect(tester.takeException(), isNull);
    expect(find.byKey(PipelineMonitorScreen.runSelectorKey), findsOneWidget);

    controller.dispose();
  });

  testWidgets('no waiting banner when nothing is pending', (tester) async {
    final service = _FakeMonitorService(runs: const [_run]);
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    await controller.initialize();

    await tester.pumpWidget(_wrap(controller));

    expect(find.byKey(MonitorRunHeader.waitingForYouKey), findsNothing);
  });

  testWidgets('a pending HITL item shows the Waiting-for-you banner with the '
      "node's label and a wait duration", (tester) async {
    final service = _FakeMonitorService(runs: const [_run]);
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    await controller.initialize();
    await tester.pumpWidget(_wrap(controller));

    expect(find.byKey(MonitorRunHeader.waitingForYouKey), findsNothing);

    service.emitPending(
      HitlPendingItem(
        runId: 'run-1',
        nodeId: 'node-a',
        nodeRunId: 'nr-1',
        nodeLabel: 'Draft Review',
        timestamp: DateTime.now().subtract(const Duration(seconds: 5)).toIso8601String(),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byKey(MonitorRunHeader.waitingForYouKey), findsOneWidget);
    expect(find.textContaining('Draft Review'), findsOneWidget);
    expect(find.byKey(MonitorRunHeader.waitDurationKey), findsOneWidget);

    final durationText = tester.widget<Text>(
      find.descendant(
        of: find.byKey(MonitorRunHeader.waitDurationKey),
        matching: find.byType(Text),
      ),
    );
    expect(durationText.data, matches(RegExp(r'^Waiting \d+s$')));

    controller.dispose();
  });

  testWidgets(
    'a node stuck in hitlNeeded state with no pending-item push yet still '
    'shows the banner, without a duration (defensive AC-004 fallback)',
    (tester) async {
      final dag = DagSnapshot(
        runId: 'run-1',
        nodes: const [
          DagNode(
            id: 'node-a',
            label: 'Draft Review',
            kind: DagNodeKind.hitl,
            state: DagNodeState.hitlNeeded,
          ),
        ],
        edges: const [],
      );
      final service = _FakeMonitorService(runs: const [_run], dag: dag);
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );
      await controller.initialize();

      await tester.pumpWidget(_wrap(controller));

      expect(find.byKey(MonitorRunHeader.waitingForYouKey), findsOneWidget);
      expect(find.byKey(MonitorRunHeader.waitDurationKey), findsNothing);

      controller.dispose();
    },
  );

  // REQ-UI-096 AC4: a run that has ended can still carry a stale pending item
  // or a node left in hitlNeeded; the banner must not announce a wait the run
  // can no longer resolve.
  group('REQ-UI-096 AC4: no Waiting-for-you banner on a terminal run', () {
    for (final status in const ['failed', 'cancelled', 'completed']) {
      testWidgets('status $status with a stale pending item', (tester) async {
        final service = _FakeMonitorService(
          runs: [
            PipelineRun(
              id: 'run-1',
              runNumber: 1,
              branch: 'main',
              status: status,
              startedAt: '2026-05-16T10:00:00Z',
            ),
          ],
        );
        final controller = PipelineMonitorController(
          service: service,
          projectId: 'p1',
          pipelineId: 'pl1',
        );
        await controller.initialize();
        await tester.pumpWidget(_wrap(controller));

        service.emitPending(
          HitlPendingItem(
            runId: 'run-1',
            nodeId: 'node-a',
            nodeRunId: 'nr-1',
            nodeLabel: 'Draft Review',
            timestamp: DateTime.now().toIso8601String(),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(controller.hitlPendingItems, isNotEmpty);
        expect(find.byKey(MonitorRunHeader.waitingForYouKey), findsNothing);

        controller.dispose();
      });

      testWidgets('status $status with a node left in hitlNeeded', (
        tester,
      ) async {
        final dag = DagSnapshot(
          runId: 'run-1',
          nodes: const [
            DagNode(
              id: 'node-a',
              label: 'Draft Review',
              kind: DagNodeKind.hitl,
              state: DagNodeState.hitlNeeded,
            ),
          ],
          edges: const [],
        );
        final service = _FakeMonitorService(
          runs: [
            PipelineRun(
              id: 'run-1',
              runNumber: 1,
              branch: 'main',
              status: status,
              startedAt: '2026-05-16T10:00:00Z',
            ),
          ],
          dag: dag,
        );
        final controller = PipelineMonitorController(
          service: service,
          projectId: 'p1',
          pipelineId: 'pl1',
        );
        await controller.initialize();
        await tester.pumpWidget(_wrap(controller));

        expect(find.byKey(MonitorRunHeader.waitingForYouKey), findsNothing);

        controller.dispose();
      });
    }
  });

  // REQ-PIPELINE-108 AC-008: only a replay run carries the badge, in the run
  // list and in the run header.
  testWidgets('only the replay run shows the Replay of badge', (tester) async {
    final service = _HistoryMonitorService(runs: const [_replayRun, _completedRun]);
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    await controller.initialize();
    await tester.pumpWidget(_wrap(controller));

    // The newest run (the replay) is selected and shows the header badge.
    expect(controller.selectedRun!.id, 'run-2');
    expect(find.byKey(MonitorRunHeader.replayBadgeKey), findsOneWidget);
    expect(
      find.text('Replay of pack:pipe/draft (23456789)'),
      findsOneWidget,
    );

    // Open the selector: the list marks the replay run and not the other.
    await tester.tap(find.byKey(PipelineMonitorScreen.runSelectorKey));
    await tester.pumpAndSettle();
    expect(
      find.byKey(MonitorRunHeader.runRowReplayKey('run-2')),
      findsWidgets,
    );
    expect(find.byKey(MonitorRunHeader.runRowReplayKey('run-1')), findsNothing);

    controller.dispose();
  });

  // REQ-PIPELINE-126 AC-004: a run a node ended shows the node's message.
  testWidgets('a run a node ended completed shows its message', (tester) async {
    final service = _HistoryMonitorService(runs: const [_endedCompletedRun]);
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    await controller.initialize();
    await tester.pumpWidget(_wrap(controller));

    expect(find.byKey(MonitorRunHeader.runEndedKey), findsOneWidget);
    expect(find.text('No open requirements -- nothing to plan.'), findsOneWidget);

    controller.dispose();
  });

  testWidgets('a run a node halted shows its message as the reason', (tester) async {
    final service = _HistoryMonitorService(runs: const [_endedHaltedRun]);
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    await controller.initialize();
    await tester.pumpWidget(_wrap(controller));

    expect(find.byKey(MonitorRunHeader.runEndedKey), findsNothing);
    expect(find.textContaining('stopped: nothing to deliver'), findsWidgets);

    controller.dispose();
  });

  testWidgets('a run no node ended shows no ending note', (tester) async {
    final service = _HistoryMonitorService(runs: const [_completedRun]);
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    await controller.initialize();
    await tester.pumpWidget(_wrap(controller));

    expect(find.byKey(MonitorRunHeader.runEndedKey), findsNothing);

    controller.dispose();
  });

  testWidgets('a normal run shows no replay badge', (tester) async {
    final service = _HistoryMonitorService(runs: const [_completedRun]);
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    await controller.initialize();
    await tester.pumpWidget(_wrap(controller));

    expect(find.byKey(MonitorRunHeader.replayBadgeKey), findsNothing);
    expect(find.textContaining('Replay of'), findsNothing);

    controller.dispose();
  });

  testWidgets('the badge link opens the replayed execution in node history', (
    tester,
  ) async {
    final service = _HistoryMonitorService(runs: const [_replayRun]);
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    await controller.initialize();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MonitorRunHeader(
          runs: controller.runs,
          selectedRun: controller.selectedRun,
          onChanged: (_) {},
          controller: controller,
          service: service,
        ),
      ),
    ));

    // Without analytics and replay on the service there is no comparison link.
    expect(find.byKey(MonitorRunHeader.replayComparisonLinkKey), findsNothing);

    await tester.tap(find.byKey(MonitorRunHeader.replaySourceLinkKey));
    await tester.pumpAndSettle();

    expect(service.executionRequests, contains('nr-0123456789'));
    expect(find.byType(NodeHistoryScreen), findsOneWidget);
    expect(find.textContaining('Node history · pack:pipe/draft'), findsOneWidget);

    controller.dispose();
  });

  testWidgets('a replay-state broadcast keeps the replay link of the run', (
    tester,
  ) async {
    final service = _HistoryMonitorService(runs: const [_replayRun]);
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    await controller.initialize();

    service._runStateChanges.add(
      const RunStatusChange(runId: 'run-2', status: 'failed'),
    );
    await tester.pump();
    await tester.pump();

    expect(controller.selectedRun!.status, 'failed');
    expect(controller.selectedRun!.replayOf!.nodeRunId, 'nr-0123456789');
    expect(controller.selectedRun!.replayComparisonId, 'cmp-1');

    controller.dispose();
  });

  testWidgets('Open comparison opens the compare view on the run comparison', (
    tester,
  ) async {
    final service = _FullReplayService(runs: const [_replayRun]);
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    await controller.initialize();
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MonitorRunHeader(
          runs: controller.runs,
          selectedRun: controller.selectedRun,
          onChanged: (_) {},
          controller: controller,
          service: service,
        ),
      ),
    ));

    await tester.tap(find.byKey(MonitorRunHeader.replayComparisonLinkKey));
    await tester.pumpAndSettle();

    expect(service.comparisonRequests, ['cmp-1']);
    expect(find.byKey(NodeHistoryScreen.nodeCompareKey), findsOneWidget);
    expect(find.byKey(NodeHistoryScreen.replayDiffKey), findsOneWidget);

    controller.dispose();
  });
}
