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

// REQ-UI-082 task-11: in-memory fake of [PipelineMonitorApiService], for
// driving `WorkbenchStatusBar`'s unread-thread count (via
// `RunningPipelinesThreadUnreadSource`) without a real WebSocket. Mirrors
// `test/workbench_thread_unread_source_test.dart`'s own `_FakeMonitorService`
// -- the unit test for the same seam -- rather than inventing a second shape
// for it; kept in `integration_test/helpers/` since none of the four
// existing fakes this suite already reuses cover the monitor surface.
class FakePipelineMonitorApiService
    with MonitorRunControlSource
    implements PipelineMonitorApiService {
  FakePipelineMonitorApiService({
    List<ChatThread>? initialThreads,
    this.runs = const [],
    this.dagNodes = const [],
  }) : threadsToReturn = initialThreads ?? const [];

  // REQ-UI-099 bug-007: the run list and DAG a monitor tab loads, so a test
  // can select a node through the rendered canvas. Both default to empty,
  // which leaves the monitor with no run selected.
  final List<PipelineRun> runs;
  final List<DagNode> dagNodes;

  List<ChatThread> threadsToReturn;

  // REQ-UI-083: records every runId passed to [cancelRun] so tests can
  // assert a Stop action reached the service.
  final List<String> cancelledRunIds = [];

  @override
  Future<void> cancelRun(String runId) async {
    cancelledRunIds.add(runId);
  }

  // REQ-SERVER-037: mirrors [cancelledRunIds] for pauseRun/resumeRun.
  final List<String> pausedRunIds = [];
  final List<String> resumedRunIds = [];

  @override
  Future<void> pauseRun(String runId) async {
    pausedRunIds.add(runId);
  }

  @override
  Future<void> resumeRun(String runId) async {
    resumedRunIds.add(runId);
  }

  final _chatPostedController =
      StreamController<ChatMessagePosted>.broadcast();

  void emitChatMessagePosted(ChatMessagePosted event) =>
      _chatPostedController.add(event);

  @override
  Future<void> initialize(String projectId, String pipelineId) async {}

  @override
  Future<List<ChatThread>> listChatThreads(String runId) async =>
      threadsToReturn;

  @override
  Stream<ChatMessagePosted> get chatMessagePosted =>
      _chatPostedController.stream;

  @override
  void dispose() {
    _chatPostedController.close();
  }

  // -- Unused surface below: not exercised by the status bar's live-value
  // coverage, which only needs thread-unread aggregation from this fake. --

  @override
  Future<List<PipelineRun>> listRuns() async => runs;

  @override
  Future<DagSnapshot> getDag(String runId) async =>
      DagSnapshot(runId: runId, nodes: dagNodes, edges: const []);

  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async =>
      const {};

  @override
  Future<void> triggerRun() async {}

  @override
  Stream<DagNodeStateChange> get stateChanges => const Stream.empty();

  @override
  Stream<NodeOutputChunk> get outputChunks => const Stream.empty();

  @override
  Stream<RunStatusChange> get runStateChanges => const Stream.empty();

  @override
  Stream<HitlPendingItem> get hitlPending => const Stream.empty();

  @override
  Stream<HitlPromptChunk> get hitlPromptChunks => const Stream.empty();

  @override
  Future<void> fetchPrompt(String runId, String nodeRunId) async {}

  @override
  Future<NodeThreadHistory> fetchThreadHistory(
    String runId,
    String nodeId,
  ) async => const NodeThreadHistory(nodeRunId: null, turns: []);

  @override
  Future<void> respondToHitlMessage(
    String runId,
    String nodeRunId,
    String response, {
    int turnIndex = 0,
  }) async {}

  @override
  Future<void> respondToHitlAccept(
    String runId,
    String nodeRunId, {
    int turnIndex = 0,
  }) async {}

  @override
  Future<void> respondToHitlReviewDecide(
    String runId,
    String nodeRunId, {
    required String decision,
    String? feedback,
    Object? editedOutput,
  }) async {}

  @override
  Stream<HitlDraft> get draftUpdates => const Stream.empty();

  @override
  Future<void> fetchDraft(String runId, String nodeRunId) async {}

  @override
  Future<List<ChatMessage>> getGlobalThread(
    String runId, {
    int cursor = 0,
  }) async => const [];

  @override
  Future<({int id, String createdAt})> postChatMessage(
    String runId,
    String body,
  ) => throw UnimplementedError();

  @override
  Future<void> markChatRead(
    String runId,
    String threadKey,
    int lastSeenMessageId,
  ) async {}

  @override
  Future<void> subscribeRun(String runId) async {}

  @override
  Future<void> unsubscribeRun(String runId) async {}
}
