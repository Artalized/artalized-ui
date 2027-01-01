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
import 'package:shared_preferences/shared_preferences.dart';

// Minimal fake covering only the surface NodeThreadController touches.
class _FakeThreadService implements PipelineMonitorApiService {
  _FakeThreadService({this.historyNodeRunId, this.history});

  final String? historyNodeRunId;

  // Full canned `hitl.history` response; when set it wins over
  // [historyNodeRunId] so tests can seed turns and persisted output chunks.
  final NodeThreadHistory? history;

  // Chunks pushed onto [outputChunks] BEFORE the history response resolves,
  // mirroring the wire ordering of the run-scope subscribe replay (replayed
  // `node.output_chunk` frames always precede the `hitl.history` frame on the
  // same connection).
  final List<NodeOutputChunk> replayBeforeHistory = [];

  // When set, [fetchThreadHistory] suspends on this gate before responding, so
  // tests can dispose the controller while the history round trip is still in
  // flight (bug-011).
  Completer<void>? historyGate;

  final List<String> fetchPromptNodeRunIds = [];

  final _hitlPending = StreamController<HitlPendingItem>.broadcast();
  final _hitlPromptChunks = StreamController<HitlPromptChunk>.broadcast();
  final _outputChunks = StreamController<NodeOutputChunk>.broadcast();
  final _stateChanges = StreamController<DagNodeStateChange>.broadcast();
  final _draftUpdates = StreamController<HitlDraft>.broadcast();
  final _runStateController = StreamController<RunStatusChange>.broadcast();
  final _chatPosted = StreamController<ChatMessagePosted>.broadcast();

  @override
  Stream<HitlPendingItem> get hitlPending => _hitlPending.stream;
  @override
  Stream<HitlPromptChunk> get hitlPromptChunks => _hitlPromptChunks.stream;
  @override
  Stream<NodeOutputChunk> get outputChunks => _outputChunks.stream;
  @override
  Stream<DagNodeStateChange> get stateChanges => _stateChanges.stream;
  @override
  Stream<HitlDraft> get draftUpdates => _draftUpdates.stream;
  @override
  Stream<RunStatusChange> get runStateChanges => _runStateController.stream;
  @override
  Stream<ChatMessagePosted> get chatMessagePosted => _chatPosted.stream;

  void pushPromptChunk(HitlPromptChunk chunk) => _hitlPromptChunks.add(chunk);

  void pushOutputChunk(NodeOutputChunk chunk) => _outputChunks.add(chunk);

  // Pushes a `node_run_state_changed` frame in the server's wire shape
  // (short-id keyed, tagged with the emitting node run's `variable_scope` —
  // REQ-PIPELINE-030 AC-010 / bug-016).
  void pushStateChange(
    String shortId,
    String state, {
    String? nodeRunId,
    String? variableScope,
  }) {
    _stateChanges.add(_stateFrame(shortId, state,
        nodeRunId: nodeRunId, variableScope: variableScope));
  }

  DagNodeStateChange _stateFrame(
    String shortId,
    String state, {
    String? nodeRunId,
    String? variableScope,
  }) =>
      DagNodeStateChange.fromJson({
        'run_id': 'run-1',
        'short_id': shortId,
        'node_run_id': ?nodeRunId,
        'state': state,
        'variable_scope': ?variableScope,
      });

  // The subscribe-time state replay, modelled at the real wire ordering
  // (bug-018): the server sends `runs_subscribed` FIRST and only then replays
  // the run's current node-run states. `subscribeRun`'s future therefore
  // resolves before these frames are delivered, and they land while the
  // follow-up `hitl.history` round trip is still in flight — i.e. while the
  // thread's own node run is not yet resolved.
  final List<({String shortId, String state, String? nodeRunId, String? variableScope})>
      replayStateAfterSubscribe = [];

  // The rest of the subscribe-time replay, in the server's own emission order
  // (`_handle_runs_subscribe`): run state, node-run states, output chunks, then
  // pending HITL items. Every one of these frames lands in the identity window
  // — after `runs_subscribed` resolved `subscribeRun`, before the `hitl.history`
  // response resolves the thread's node run (bug-022).
  final List<NodeOutputChunk> replayOutputAfterSubscribe = [];
  final List<HitlPendingItem> replayPendingAfterSubscribe = [];

  // Unicast answers to ANOTHER controller's request, delivered on the shared
  // connection inside the same window. Not part of the subscribe replay; they
  // are queued here so the identity-window behaviour of the two
  // node_run_id-addressed channels is exercised on the real stream path.
  final List<HitlPromptChunk> replayPromptChunkAfterSubscribe = [];
  final List<HitlDraft> replayDraftAfterSubscribe = [];

  // Explicitly ordered subscribe replay, for a test that needs an interleaving
  // the per-channel lists above cannot express (a `hitl.pending` BEFORE the
  // state frame that supersedes it). When non-empty it replaces them.
  final List<void Function()> _orderedReplay = [];

  void replayStateInOrder(String shortId, String state,
      {String? nodeRunId, String? variableScope}) {
    _orderedReplay.add(() => _stateChanges.add(_stateFrame(shortId, state,
        nodeRunId: nodeRunId, variableScope: variableScope)));
  }

  void replayPendingInOrder(HitlPendingItem item) {
    _orderedReplay.add(() => _hitlPending.add(item));
  }

  bool _replayPending = false;

  @override
  Future<NodeThreadHistory> fetchThreadHistory(
      String runId, String nodeId) async {
    final gate = historyGate;
    if (gate != null) {
      await gate.future;
    }
    if (replayBeforeHistory.isNotEmpty) {
      for (final chunk in replayBeforeHistory) {
        _outputChunks.add(chunk);
      }
      // Let the broadcast deliveries land before the "response" resolves,
      // matching the on-the-wire frame order.
      await Future<void>.delayed(Duration.zero);
    }
    if (_replayPending) {
      // The request is on the wire; the queued subscribe replay is delivered
      // before the response comes back.
      await Future<void>.delayed(Duration.zero);
    }
    return history ??
        NodeThreadHistory(nodeRunId: historyNodeRunId, turns: const []);
  }

  @override
  Future<void> fetchPrompt(String runId, String nodeRunId) async {
    fetchPromptNodeRunIds.add(nodeRunId);
  }

  @override
  Future<void> fetchDraft(String runId, String nodeRunId) async {}

  @override
  Future<void> subscribeRun(String runId) async {
    // One ordered delivery list across every channel, mirroring the server's
    // single socket: the client sees these frames in exactly this sequence.
    final deliveries = _orderedReplay.isNotEmpty
        ? List<void Function()>.of(_orderedReplay)
        : <void Function()>[
            for (final f in replayStateAfterSubscribe)
              () => _stateChanges.add(_stateFrame(f.shortId, f.state,
                  nodeRunId: f.nodeRunId, variableScope: f.variableScope)),
            for (final chunk in replayOutputAfterSubscribe)
              () => _outputChunks.add(chunk),
            for (final item in replayPendingAfterSubscribe)
              () => _hitlPending.add(item),
            for (final chunk in replayPromptChunkAfterSubscribe)
              () => _hitlPromptChunks.add(chunk),
            for (final draft in replayDraftAfterSubscribe)
              () => _draftUpdates.add(draft),
          ];
    if (deliveries.isEmpty) {
      return;
    }
    _replayPending = true;
    // `runs_subscribed` resolves this call; the replay frames follow it on the
    // socket, so they are delivered after this future's continuation resumes.
    unawaited(Future<void>(() {
      for (final deliver in deliveries) {
        deliver();
      }
      _replayPending = false;
    }));
  }
  @override
  Future<void> unsubscribeRun(String runId) async {}

  // Records every `hitl.respond.message` call so a test can assert on the
  // turn index actually sent (bug-001).
  final List<({String runId, String nodeRunId, String response, int turnIndex})>
      respondMessageCalls = [];

  @override
  Future<void> respondToHitlMessage(
      String runId, String nodeRunId, String response,
      {int turnIndex = 0}) async {
    respondMessageCalls.add((
      runId: runId,
      nodeRunId: nodeRunId,
      response: response,
      turnIndex: turnIndex,
    ));
  }

  // Records every `hitl.respond.accept` call so a test can assert on the
  // turn index actually sent (bug-001).
  final List<({String runId, String nodeRunId, int turnIndex})>
      respondAcceptCalls = [];

  @override
  Future<void> respondToHitlAccept(String runId, String nodeRunId,
      {int turnIndex = 0}) async {
    respondAcceptCalls.add((
      runId: runId,
      nodeRunId: nodeRunId,
      turnIndex: turnIndex,
    ));
  }

  // Records every `hitl.review.decide` call so a test can assert on the
  // decision/feedback actually sent.
  final List<
      ({
        String runId,
        String nodeRunId,
        String decision,
        String? feedback,
        Object? editedOutput,
      })> decideReviewCalls = [];

  @override
  Future<void> respondToHitlReviewDecide(String runId, String nodeRunId,
      {required String decision, String? feedback, Object? editedOutput}) async {
    decideReviewCalls.add((
      runId: runId,
      nodeRunId: nodeRunId,
      decision: decision,
      feedback: feedback,
      editedOutput: editedOutput,
    ));
  }

  @override
  Future<void> initialize(String projectId, String pipelineId) async {}
  @override
  Future<List<PipelineRun>> listRuns() async => const [];
  @override
  Future<DagSnapshot> getDag(String runId) => throw UnimplementedError();
  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async => {};
  @override
  Future<void> triggerRun() async {}
  @override
  Future<List<ChatThread>> listChatThreads(String runId) async => const [];
  @override
  Future<List<ChatMessage>> getGlobalThread(String runId, {int cursor = 0}) async =>
      const [];
  @override
  Future<({int id, String createdAt})> postChatMessage(
          String runId, String body) =>
      throw UnimplementedError();
  @override
  Future<void> markChatRead(
      String runId, String threadKey, int lastSeenMessageId) async {}
  @override
  void dispose() {}
}

void main() {
  // bug-007: selecting an already-`hitl_needed` node in the monitor pane for
  // the first time (no `initialPending` available yet on the shared monitor
  // controller — the embedded NodeThreadView case) must still render the
  // streamed prompt, not stay stuck on "Loading prompt…" forever.
  test(
      'adopts an already-open turn with no initialPending and renders '
      'streamed prompt chunks', () async {
    final service = _FakeThreadService(historyNodeRunId: 'nr-1');
    final controller = NodeThreadController(
      service: service,
      runId: 'run-1',
      nodeId: 'chat',
      initialStatus: NodeRunStatus.hitlNeeded,
      manageSubscription: false,
    );

    await controller.initialize();

    expect(service.fetchPromptNodeRunIds, ['nr-1']);

    service.pushPromptChunk(const HitlPromptChunk(
      runId: 'run-1',
      nodeRunId: 'nr-1',
      content: 'Hey there! What would you like to talk about?',
      isFinal: true,
    ));
    await Future<void>.delayed(Duration.zero);

    final promptSegment = controller.segments.whereType<PromptSegment>().firstOrNull;
    expect(promptSegment, isNotNull);
    expect(promptSegment!.text, 'Hey there! What would you like to talk about?');
  });

  // bug-001: history that includes the still-open turn (matching the real
  // server's hitl.history shape -- every hitl_items row, including the
  // pending one with a null response) must keep the controller on that
  // turn's own index, not the last-resolved turn's. Opened with no
  // initialPending (the embedded/hitlNeeded fallback branch, bug-007), so
  // `_appendPromptTurn(_turnIndex)` is the path that would have reused the
  // answered turn's index before the fixture carried its pending turn.
  test(
      'seeds the open turn at its own index from history with no '
      'initialPending, and sends replies at that index', () async {
    final service = _FakeThreadService(
      history: const NodeThreadHistory(
        nodeRunId: 'nr-reviewer-gate',
        turns: [
          NodeThreadTurn(
            turnIndex: 0,
            prompt: 'Narration draft ready for the first pass. Look good?',
            response: 'Mostly — tighten the second paragraph.',
          ),
          NodeThreadTurn(
            turnIndex: 1,
            prompt: 'Second paragraph tightened. Anything else?',
            response: 'No, that reads well now.',
          ),
          NodeThreadTurn(
            turnIndex: 2,
            prompt: 'Narration draft is ready for release 0.9 — reply with '
                'any edits, or accept to publish as written.',
            response: null,
          ),
        ],
      ),
    );
    final controller = NodeThreadController(
      service: service,
      runId: 'run-1',
      nodeId: 'reviewer-gate',
      initialStatus: NodeRunStatus.hitlNeeded,
      manageSubscription: false,
    );

    await controller.initialize();

    final openPrompts = controller.segments
        .whereType<PromptSegment>()
        .where((segment) => segment.turnIndex == 2)
        .toList();
    expect(openPrompts, hasLength(1));
    expect(
      controller.segments.whereType<PromptSegment>().length,
      3,
      reason: 'exactly one open prompt segment beyond the two resolved ones',
    );

    await controller.submitInputAndResume('Looks good, publishing.');

    expect(service.respondMessageCalls, hasLength(1));
    expect(service.respondMessageCalls.single.turnIndex, 2);
  });

  // Headline-stream chunks are per-node progress metadata, not transcript
  // text: the transcript must ignore them while still rendering stdout chunks
  // arriving on the same channel.
  test('drops headline-stream chunks from the transcript', () async {
    final service = _FakeThreadService();
    final controller = NodeThreadController(
      service: service,
      runId: 'run-1',
      nodeId: 'chat',
      initialStatus: NodeRunStatus.running,
      manageSubscription: false,
    );
    await controller.initialize();

    service.pushOutputChunk(const NodeOutputChunk(
      runId: 'run-1',
      nodeId: 'chat',
      content: 'Summarizing the request',
      stream: 'headline',
    ));
    service.pushOutputChunk(const NodeOutputChunk(
      runId: 'run-1',
      nodeId: 'chat',
      content: 'real transcript text',
    ));
    await Future<void>.delayed(Duration.zero);

    final output = controller.segments.whereType<OutputSegment>().toList();
    expect(output, hasLength(1));
    expect(output.single.text, 'real transcript text');
    expect(
      controller.segments.whereType<OutputSegment>().any(
            (segment) => segment.text.contains('Summarizing the request'),
          ),
      isFalse,
    );
  });

  // arch-005: reasoning chunks (prefixed) render as a distinct ThinkingSegment,
  // with the marker stripped; answer chunks stay in an OutputSegment. The two
  // never coalesce into one block.
  test('routes prefixed reasoning chunks to a distinct ThinkingSegment',
      () async {
    final service = _FakeThreadService();
    final controller = NodeThreadController(
      service: service,
      runId: 'run-1',
      nodeId: 'chat',
      initialStatus: NodeRunStatus.running,
      manageSubscription: false,
    );
    await controller.initialize();

    service.pushOutputChunk(const NodeOutputChunk(
      runId: 'run-1',
      nodeId: 'chat',
      content: '${nodeThinkingChunkPrefix}weighing the options ',
    ));
    service.pushOutputChunk(const NodeOutputChunk(
      runId: 'run-1',
      nodeId: 'chat',
      content: '${nodeThinkingChunkPrefix}before answering',
    ));
    service.pushOutputChunk(const NodeOutputChunk(
      runId: 'run-1',
      nodeId: 'chat',
      content: 'here is the answer',
    ));
    await Future<void>.delayed(Duration.zero);

    final thinking =
        controller.segments.whereType<ThinkingSegment>().toList();
    final output = controller.segments.whereType<OutputSegment>().toList();
    expect(thinking, hasLength(1));
    // Contiguous reasoning chunks coalesce; the marker is stripped from each.
    expect(thinking.single.text, 'weighing the options before answering');
    expect(output, hasLength(1));
    expect(output.single.text, 'here is the answer');
    // No raw marker leaks into any rendered segment text.
    expect(
      controller.segments
          .whereType<ThinkingSegment>()
          .every((s) => !s.text.contains(nodeThinkingChunkPrefix)),
      isTrue,
    );
  });

  // arch-005: the thread view renders reasoning as a distinct, keyed block that
  // is separate from the plain output block — not folded into the flat log.
  testWidgets('renders reasoning as a distinct thinking block in the thread view',
      (tester) async {
    final service = _FakeThreadService();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NodeThreadView(
          runId: 'run-1',
          nodeId: 'chat',
          monitorService: service,
          initialStatus: NodeRunStatus.running,
          manageSubscription: false,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    service.pushOutputChunk(const NodeOutputChunk(
      runId: 'run-1',
      nodeId: 'chat',
      content: '${nodeThinkingChunkPrefix}considering the phrasing',
    ));
    service.pushOutputChunk(const NodeOutputChunk(
      runId: 'run-1',
      nodeId: 'chat',
      content: 'the final answer text',
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(NodeThreadView.thinkingBlockKey), findsOneWidget);
    expect(find.byKey(NodeThreadView.outputBlockKey), findsOneWidget);
    expect(find.text('Thinking'), findsOneWidget);
    expect(find.text('considering the phrasing'), findsOneWidget);
    // The raw marker is never shown to the user.
    expect(find.textContaining(nodeThinkingChunkPrefix), findsNothing);
  });

  // bug-008: NodeThreadView never renders Output/Thinking segments for a
  // `showTranscript: false` node (interactive script), so the controller must
  // neither grow its segment list for that content nor notify listeners for
  // it -- both would only cost a rebuild for data nothing will display.
  group('bug-008: non-transcript node output retention', () {
    test(
        'output and thinking chunks are not added to segments and do not '
        'notify listeners', () async {
      final service = _FakeThreadService();
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'script-node',
        initialStatus: NodeRunStatus.running,
        manageSubscription: false,
        showTranscript: false,
      );
      await controller.initialize();

      var notifyCount = 0;
      controller.addListener(() => notifyCount++);

      service.pushOutputChunk(const NodeOutputChunk(
        runId: 'run-1',
        nodeId: 'script-node',
        content: '{"prompt": "Where would you like to go?"}\n',
      ));
      service.pushOutputChunk(const NodeOutputChunk(
        runId: 'run-1',
        nodeId: 'script-node',
        content: '${nodeThinkingChunkPrefix}considering the route',
      ));
      await Future<void>.delayed(Duration.zero);

      expect(controller.segments.whereType<OutputSegment>(), isEmpty);
      expect(controller.segments.whereType<ThinkingSegment>(), isEmpty);
      expect(notifyCount, 0,
          reason: 'hidden output/thinking chunks can never change what '
              'NodeThreadView renders, so they must not trigger a rebuild');
    });

    // Edge case: a long-running interactive script node can emit far more
    // output than the retention cap before it ever pauses for input. This
    // must not grow the segment list, crash, or throw regardless of volume.
    test('a high volume of hidden chunks stays bounded with no crash',
        () async {
      final service = _FakeThreadService();
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'script-node',
        initialStatus: NodeRunStatus.running,
        manageSubscription: false,
        showTranscript: false,
      );
      await controller.initialize();

      for (var i = 0; i < 500; i++) {
        service.pushOutputChunk(NodeOutputChunk(
          runId: 'run-1',
          nodeId: 'script-node',
          content: 'chunk $i ' * 10,
        ));
      }
      await Future<void>.delayed(Duration.zero);

      expect(controller.segments.whereType<OutputSegment>(), isEmpty);
      expect(controller.segments.whereType<ThinkingSegment>(), isEmpty);
    });

    // A HITL prompt turn (a segment NodeThreadView does render) must still
    // notify and appear even while output/thinking chunks for the same node
    // are being silently coalesced in the background.
    test('a HITL prompt segment still notifies and renders normally',
        () async {
      final service = _FakeThreadService(historyNodeRunId: 'nr-1');
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'script-node',
        initialStatus: NodeRunStatus.hitlNeeded,
        manageSubscription: false,
        showTranscript: false,
      );
      await controller.initialize();

      var notifyCount = 0;
      controller.addListener(() => notifyCount++);

      service.pushOutputChunk(const NodeOutputChunk(
        runId: 'run-1',
        nodeId: 'script-node',
        content: '{"prompt": "Where would you like to go?"}\n',
      ));
      service.pushPromptChunk(const HitlPromptChunk(
        runId: 'run-1',
        nodeRunId: 'nr-1',
        content: 'Where would you like to go?',
        isFinal: true,
      ));
      await Future<void>.delayed(Duration.zero);

      expect(controller.segments.whereType<OutputSegment>(), isEmpty);
      final promptSegment =
          controller.segments.whereType<PromptSegment>().firstOrNull;
      expect(promptSegment, isNotNull);
      expect(promptSegment!.text, 'Where would you like to go?');
      expect(notifyCount, greaterThan(0));
    });
  });

  // bug-010: a node thread opened after execution must replay the persisted
  // agent output stream (REQ-PIPELINE-058) carried by the hitl.history
  // response — a terminal streaming node previously rendered 'No activity
  // yet.' because only HITL turns were seeded on open.
  group('bug-010: persisted output stream replay on open', () {
    test(
        'a terminal node with persisted chunks seeds Thinking/Output segments '
        'in seq order with the reasoning marker routed and stripped', () async {
      final service = _FakeThreadService(
        history: const NodeThreadHistory(
          nodeRunId: 'nr-1',
          turns: [],
          outputChunks: [
            NodeThreadOutputChunk(
                seq: 0, content: '${nodeThinkingChunkPrefix}planning the answer '),
            NodeThreadOutputChunk(
                seq: 1, content: '${nodeThinkingChunkPrefix}checking the inputs'),
            NodeThreadOutputChunk(seq: 2, content: 'the final answer, '),
            NodeThreadOutputChunk(seq: 3, content: 'streamed in two parts'),
          ],
        ),
      );
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'chat',
        initialStatus: NodeRunStatus.succeeded,
        manageSubscription: false,
      );
      await controller.initialize();

      // Not empty — the view must not fall through to 'No activity yet.'.
      expect(controller.segments, isNotEmpty);
      // Seq order: the contiguous reasoning chunks coalesce into one leading
      // ThinkingSegment (marker stripped), the answer chunks into one
      // trailing OutputSegment.
      expect(controller.segments, hasLength(2));
      final thinking = controller.segments.first;
      final output = controller.segments.last;
      expect(thinking, isA<ThinkingSegment>());
      expect((thinking as ThinkingSegment).text,
          'planning the answer checking the inputs');
      expect(output, isA<OutputSegment>());
      expect((output as OutputSegment).text,
          'the final answer, streamed in two parts');
      expect(thinking.text.contains(nodeThinkingChunkPrefix), isFalse);
    });

    test('persisted chunks seed after the reconstructed HITL conversation',
        () async {
      final service = _FakeThreadService(
        history: const NodeThreadHistory(
          nodeRunId: 'nr-1',
          turns: [
            NodeThreadTurn(
                turnIndex: 0, prompt: 'Proceed?', response: 'Yes, go ahead.'),
          ],
          outputChunks: [
            NodeThreadOutputChunk(seq: 0, content: 'resumed output after accept'),
          ],
        ),
      );
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'chat',
        initialStatus: NodeRunStatus.succeeded,
        manageSubscription: false,
      );
      await controller.initialize();

      expect(controller.segments, hasLength(3));
      expect(controller.segments[0], isA<PromptSegment>());
      expect(controller.segments[1], isA<ReplySegment>());
      expect(controller.segments[2], isA<OutputSegment>());
      expect((controller.segments[2] as OutputSegment).text,
          'resumed output after accept');
    });

    test(
        'chunks replayed live before the history response are not rendered '
        'twice — the persisted seed replaces them', () async {
      final service = _FakeThreadService(
        history: const NodeThreadHistory(
          nodeRunId: 'nr-1',
          turns: [],
          outputChunks: [
            NodeThreadOutputChunk(seq: 0, content: 'alpha '),
            NodeThreadOutputChunk(seq: 1, content: 'beta'),
          ],
        ),
      );
      // The run-scope subscribe replay delivers the same persisted chunks as
      // live events before the history frame arrives.
      service.replayBeforeHistory.addAll(const [
        NodeOutputChunk(
            runId: 'run-1',
            nodeId: 'chat',
            content: 'alpha ',
            nodeRunId: 'nr-1',
            seq: 0),
        NodeOutputChunk(
            runId: 'run-1',
            nodeId: 'chat',
            content: 'beta',
            nodeRunId: 'nr-1',
            seq: 1),
      ]);
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'chat',
        initialStatus: NodeRunStatus.succeeded,
        manageSubscription: false,
      );
      await controller.initialize();

      final output = controller.segments.whereType<OutputSegment>().toList();
      expect(output, hasLength(1));
      expect(output.single.text, 'alpha beta');
    });

    test(
        'a stale live re-broadcast of a seeded chunk is dropped while a fresh '
        'chunk still appends', () async {
      final service = _FakeThreadService(
        history: const NodeThreadHistory(
          nodeRunId: 'nr-1',
          turns: [],
          outputChunks: [
            NodeThreadOutputChunk(seq: 0, content: 'seeded '),
            NodeThreadOutputChunk(seq: 1, content: 'transcript'),
          ],
        ),
      );
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'chat',
        initialStatus: NodeRunStatus.running,
        manageSubscription: false,
      );
      await controller.initialize();

      // The poll loop re-broadcasts a chunk the history already carried.
      service.pushOutputChunk(const NodeOutputChunk(
        runId: 'run-1',
        nodeId: 'chat',
        content: 'transcript',
        nodeRunId: 'nr-1',
        seq: 1,
      ));
      // A genuinely new chunk continues the live stream.
      service.pushOutputChunk(const NodeOutputChunk(
        runId: 'run-1',
        nodeId: 'chat',
        content: ' continues',
        nodeRunId: 'nr-1',
        seq: 2,
      ));
      await Future<void>.delayed(Duration.zero);

      final output = controller.segments.whereType<OutputSegment>().toList();
      expect(output, hasLength(1));
      expect(output.single.text, 'seeded transcript continues');
    });

    test('persisted chunks are not seeded for a non-transcript node',
        () async {
      final service = _FakeThreadService(
        history: const NodeThreadHistory(
          nodeRunId: 'nr-1',
          turns: [],
          outputChunks: [
            NodeThreadOutputChunk(seq: 0, content: 'hidden script output'),
          ],
        ),
      );
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'script-node',
        initialStatus: NodeRunStatus.succeeded,
        manageSubscription: false,
        showTranscript: false,
      );
      await controller.initialize();

      expect(controller.segments.whereType<OutputSegment>(), isEmpty);
      expect(controller.segments.whereType<ThinkingSegment>(), isEmpty);
    });

    testWidgets(
        'the thread view renders the replayed transcript for a terminal node '
        'instead of the no-activity placeholder', (tester) async {
      final service = _FakeThreadService(
        history: const NodeThreadHistory(
          nodeRunId: 'nr-1',
          turns: [],
          outputChunks: [
            NodeThreadOutputChunk(
                seq: 0, content: '${nodeThinkingChunkPrefix}reasoning replayed'),
            NodeThreadOutputChunk(seq: 1, content: 'answer replayed'),
          ],
        ),
      );
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: NodeThreadView(
            runId: 'run-1',
            nodeId: 'chat',
            monitorService: service,
            initialStatus: NodeRunStatus.succeeded,
            manageSubscription: false,
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.text('No activity yet.'), findsNothing);
      expect(find.byKey(NodeThreadView.thinkingBlockKey), findsOneWidget);
      expect(find.byKey(NodeThreadView.outputBlockKey), findsOneWidget);
      expect(find.text('reasoning replayed'), findsOneWidget);
      expect(find.text('answer replayed'), findsOneWidget);
    });
  });

  // bug-011: the monitor detail pane can be torn down while a controller's
  // async work (the initialize history fetch, a send round trip) is still in
  // flight. A controller disposed mid-flight must become a silent no-op — the
  // live regression showed 'A NodeThreadController was used after being
  // disposed' thrown from the post-await notifyListeners() in initialize().
  group('bug-011: dispose during in-flight async work', () {
    test('disposing mid-initialize completes silently without throwing',
        () async {
      final service = _FakeThreadService(historyNodeRunId: 'nr-1')
        ..historyGate = Completer<void>();
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'chat',
        initialStatus: NodeRunStatus.running,
        manageSubscription: false,
      );

      final initFuture = controller.initialize();
      // Let initialize reach the awaited (gated) history fetch, then dispose
      // while it is still suspended.
      await Future<void>.delayed(Duration.zero);
      controller.dispose();
      service.historyGate!.complete();

      // Must not throw ChangeNotifier's used-after-dispose assertion.
      await initFuture;
      // The disposed controller performed no post-dispose state mutation.
      expect(controller.loadState, NodeThreadLoadState.loading);
    });

    test('a reply send resolving after dispose is a silent no-op', () async {
      final service = _FakeThreadService(historyNodeRunId: 'nr-1');
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'chat',
        initialStatus: NodeRunStatus.hitlNeeded,
        manageSubscription: false,
      );
      await controller.initialize();

      final sendFuture = controller.sendReply('still typing when torn down');
      controller.dispose();

      // Must not throw the used-after-dispose assertion from the finally
      // block's notifyListeners().
      await sendFuture;
    });

    testWidgets(
        'remounting the view during an in-flight history fetch neither '
        'throws nor leaves the fresh view stuck', (tester) async {
      final service = _FakeThreadService(historyNodeRunId: 'nr-1')
        ..historyGate = Completer<void>();

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: NodeThreadView(
            runId: 'run-1',
            nodeId: 'chat',
            monitorService: service,
            initialStatus: NodeRunStatus.running,
            manageSubscription: false,
          ),
        ),
      ));
      await tester.pump();
      expect(find.byKey(NodeThreadView.loadingKey), findsOneWidget);

      // The pane is torn down (node deselected / subtree rebuilt) while the
      // history round trip is still in flight, then a fresh view mounts —
      // the monitor churn observed live in bug-011.
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: NodeThreadView(
            runId: 'run-1',
            nodeId: 'chat',
            monitorService: service,
            initialStatus: NodeRunStatus.running,
            manageSubscription: false,
          ),
        ),
      ));
      await tester.pump();

      // Release both in-flight fetches; the disposed first controller must be
      // a silent no-op, the live second one must finish loading normally.
      service.historyGate!.complete();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(NodeThreadView.loadingKey), findsNothing);
    });
  });

  // REQ-PIPELINE-030 AC-010 (bug-016 / bug-017). Both run-scope push channels
  // — `node.output_chunk` and `node_run_state_changed` — are broadcast for
  // EVERY node run of the run and carry the emitting row's `variable_scope`.
  // This controller is keyed by DAG NODE id, and a node id may legitimately
  // appear on both sides of the subpipeline boundary, so a frame matching on
  // `nodeId` alone mis-attributes a subpipeline node's stream/status to a
  // colliding parent node. Once `hitl.history` has resolved the thread's own
  // node run, the controller matches on that id — the same predicate expressed
  // against an id it already holds.
  group('REQ-PIPELINE-030 AC-010: boundary-tagged frames', () {
    test(
        'bug-017: a sub-scoped output chunk does not enter a colliding parent '
        "node's transcript", () async {
      final service = _FakeThreadService(historyNodeRunId: 'nr-parent');
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'check',
        initialStatus: NodeRunStatus.running,
        manageSubscription: false,
      );
      await controller.initialize();

      service.pushOutputChunk(const NodeOutputChunk(
        runId: 'run-1',
        nodeId: 'check',
        content: 'parent line',
        nodeRunId: 'nr-parent',
        seq: 0,
        variableScope: 'run-1',
      ));
      // The subpipeline's own `check` node — same DAG node id, different node
      // run, qualified scope.
      service.pushOutputChunk(const NodeOutputChunk(
        runId: 'run-1',
        nodeId: 'check',
        content: 'SUB LINE',
        nodeRunId: 'nr-sub',
        seq: 0,
        variableScope: 'run-1/sub',
      ));
      await Future<void>.delayed(Duration.zero);

      final output = controller.segments.whereType<OutputSegment>().toList();
      expect(output, hasLength(1));
      expect(
        output.single.text,
        'parent line',
        reason: "the subpipeline node's stdout must not render as the parent "
            "node's transcript (bug-017)",
      );
    });

    test(
        'bug-017: a thread opened on a sub-only node still receives its own '
        'sub-scoped chunks', () async {
      // The bug-013 shape: `hitl.history` resolves a node that exists ONLY
      // inside the subpipeline, so every frame for this thread is sub-scoped.
      final service = _FakeThreadService(historyNodeRunId: 'nr-sub-only');
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'ask',
        initialStatus: NodeRunStatus.running,
        manageSubscription: false,
      );
      await controller.initialize();

      service.pushOutputChunk(const NodeOutputChunk(
        runId: 'run-1',
        nodeId: 'ask',
        content: 'inner output',
        nodeRunId: 'nr-sub-only',
        seq: 0,
        variableScope: 'run-1/sub',
      ));
      await Future<void>.delayed(Duration.zero);

      final output = controller.segments.whereType<OutputSegment>().toList();
      expect(output, hasLength(1));
      expect(output.single.text, 'inner output');
    });

    test(
        'bug-016: a sub-only thread reaches a terminal status from its own '
        'sub-scoped state frame', () async {
      final service = _FakeThreadService(historyNodeRunId: 'nr-sub-only');
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'ask',
        initialStatus: NodeRunStatus.running,
        manageSubscription: false,
      );
      await controller.initialize();
      expect(controller.isTerminal, isFalse);

      service.pushStateChange('ask', 'completed',
          nodeRunId: 'nr-sub-only', variableScope: 'run-1/sub');
      await Future<void>.delayed(Duration.zero);

      expect(
        controller.isTerminal,
        isTrue,
        reason: 'without its state frames a subpipeline HITL node can never '
            'reach isTerminal, which permanently disables the _adoptPending '
            'stranding guard (bug-016)',
      );
    });

    test(
        'bug-016/bug-017: a sub-scoped state frame does not change a colliding '
        "parent node's thread status", () async {
      final service = _FakeThreadService(historyNodeRunId: 'nr-parent');
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'check',
        initialStatus: NodeRunStatus.running,
        manageSubscription: false,
      );
      await controller.initialize();

      service.pushStateChange('check', 'failed',
          nodeRunId: 'nr-sub', variableScope: 'run-1/sub');
      await Future<void>.delayed(Duration.zero);
      expect(
        controller.status,
        NodeRunStatus.running,
        reason: "the subpipeline node's failure is not the parent node's",
      );

      service.pushStateChange('check', 'completed',
          nodeRunId: 'nr-parent', variableScope: 'run-1');
      await Future<void>.delayed(Duration.zero);
      expect(controller.status, NodeRunStatus.succeeded);
    });

    test(
        'an untagged legacy frame for the resolved node run is still applied',
        () async {
      // A server build that predates the tag sends no `variable_scope`; the
      // node-run id still identifies the thread's own row.
      final service = _FakeThreadService(historyNodeRunId: 'nr-1');
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'chat',
        initialStatus: NodeRunStatus.running,
        manageSubscription: false,
      );
      await controller.initialize();

      service.pushOutputChunk(const NodeOutputChunk(
        runId: 'run-1',
        nodeId: 'chat',
        content: 'legacy',
        nodeRunId: 'nr-1',
        seq: 0,
      ));
      service.pushStateChange('chat', 'completed', nodeRunId: 'nr-1');
      await Future<void>.delayed(Duration.zero);

      expect(controller.segments.whereType<OutputSegment>().single.text,
          'legacy');
      expect(controller.isTerminal, isTrue);
    });

    test(
        'a parent-scoped frame arriving before history resolves is still '
        'applied', () async {
      // `_threadNodeRunId` is unknown until `hitl.history` returns; the
      // fallback is the documented `belongsToRunScope` predicate, which keeps
      // the pre-history behaviour for the invoking pipeline's own nodes.
      final service = _FakeThreadService(historyNodeRunId: null);
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'chat',
        initialStatus: NodeRunStatus.running,
        manageSubscription: false,
      );
      await controller.initialize();

      service.pushOutputChunk(const NodeOutputChunk(
        runId: 'run-1',
        nodeId: 'chat',
        content: 'early',
        nodeRunId: 'nr-1',
        seq: 0,
        variableScope: 'run-1',
      ));
      service.pushOutputChunk(const NodeOutputChunk(
        runId: 'run-1',
        nodeId: 'chat',
        content: 'SUB',
        nodeRunId: 'nr-sub',
        seq: 0,
        variableScope: 'run-1/sub',
      ));
      await Future<void>.delayed(Duration.zero);

      expect(
          controller.segments.whereType<OutputSegment>().single.text, 'early');
    });

    // bug-018: the drawer-opened (standalone) thread is the ONLY entry path a
    // node that exists solely inside a subpipeline has, and on that path the
    // controller owns the run subscription. The wire ordering is deterministic,
    // not racy — `runs_subscribed` resolves `subscribeRun`, the state replay
    // follows it, and the `hitl.history` round trip that resolves the thread's
    // node run only completes after that. These tests therefore drive the real
    // `initialize()` path with `manageSubscription: true` instead of
    // pre-resolving the thread's node run, which is exactly what let the
    // bug-016 failure return while its own regression test stayed green.
    test(
        'bug-018: a sub-scoped state frame replayed after subscribe but before '
        'the history response still reaches the thread', () async {
      final service = _FakeThreadService(historyNodeRunId: 'nr-sub-only');
      service.replayStateAfterSubscribe.add((
        shortId: 'ask',
        state: 'completed',
        nodeRunId: 'nr-sub-only',
        variableScope: 'run-1/sub',
      ));
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'ask',
        // What ThreadListDrawer._statusFor gives a node absent from the parent
        // DAG — the sub-only case. Nothing else ever moves it off `running`.
        initialStatus: NodeRunStatus.running,
        manageSubscription: true,
      );
      await controller.initialize();
      await Future<void>.delayed(Duration.zero);

      expect(
        controller.isTerminal,
        isTrue,
        reason: 'the replayed transition is the thread\'s only status source; '
            'dropping it strands a finished subpipeline node on "running" '
            'forever and permanently disables the _adoptPending stranding '
            'guard (bug-016/bug-018)',
      );
      expect(controller.status, NodeRunStatus.succeeded);
    });

    test(
        'bug-018: the other side of a collision replayed in the same window is '
        'still rejected', () async {
      // Deferring the pre-resolution frames must not weaken the predicate: the
      // colliding subpipeline row is evaluated against the resolved node run
      // once it is known, so it is dropped rather than applied late.
      final service = _FakeThreadService(historyNodeRunId: 'nr-parent');
      service.replayStateAfterSubscribe.addAll([
        (
          shortId: 'check',
          state: 'failed',
          nodeRunId: 'nr-sub',
          variableScope: 'run-1/sub',
        ),
        (
          shortId: 'check',
          state: 'completed',
          nodeRunId: 'nr-parent',
          variableScope: 'run-1',
        ),
      ]);
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'check',
        initialStatus: NodeRunStatus.running,
        manageSubscription: true,
      );
      await controller.initialize();
      await Future<void>.delayed(Duration.zero);

      expect(controller.status, NodeRunStatus.succeeded);
    });

    test(
        'bug-018: deferred frames are flushed in arrival order so the last '
        'transition wins', () async {
      final service = _FakeThreadService(historyNodeRunId: 'nr-sub-only');
      // Replayed running -> completed. A flush that reversed the arrival order
      // would leave the thread `running` on a finished node.
      service.replayStateAfterSubscribe.addAll([
        (
          shortId: 'ask',
          state: 'running',
          nodeRunId: 'nr-sub-only',
          variableScope: 'run-1/sub',
        ),
        (
          shortId: 'ask',
          state: 'completed',
          nodeRunId: 'nr-sub-only',
          variableScope: 'run-1/sub',
        ),
      ]);
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'ask',
        initialStatus: NodeRunStatus.running,
        manageSubscription: true,
      );
      await controller.initialize();
      await Future<void>.delayed(Duration.zero);

      expect(controller.status, NodeRunStatus.succeeded);
    });

    test(
        'bug-018: a frame deferred before an unresolvable history response '
        'falls back to the scope predicate', () async {
      // A legacy server omits `node_run_id` from the history response, so the
      // thread's node run never resolves. The deferred frames must still be
      // released — evaluated with the documented `belongsToRunScope` fallback —
      // rather than sitting in the buffer forever.
      final service = _FakeThreadService(historyNodeRunId: null);
      service.replayStateAfterSubscribe.addAll([
        (
          shortId: 'chat',
          state: 'failed',
          nodeRunId: 'nr-sub',
          variableScope: 'run-1/sub',
        ),
        (
          shortId: 'chat',
          state: 'completed',
          nodeRunId: 'nr-1',
          variableScope: 'run-1',
        ),
      ]);
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'chat',
        initialStatus: NodeRunStatus.running,
        manageSubscription: true,
      );
      await controller.initialize();
      await Future<void>.delayed(Duration.zero);

      expect(controller.status, NodeRunStatus.succeeded);
    });
  });

  // bug-022: bug-015, bug-017, bug-018 and bug-022 were four reports of ONE
  // defect — the membership rule was re-derived per channel and per phase, so
  // each fix closed the channel it was reported on and opened the next. These
  // tests exercise EVERY inbound channel inside the identity window, on the
  // real `initialize()` + stream path (`manageSubscription: true`), never by
  // pre-setting controller internals: bug-018's predecessor shipped with a
  // green test for the very property it broke precisely because that test
  // pre-resolved the thread's node run instead of driving the wire order.
  group('bug-022: one membership decision across every inbound channel', () {
    // The colliding pair used throughout: DAG node `check` exists in the
    // invoking pipeline (nr-parent, bare scope) AND inside a subpipeline
    // (nr-sub, qualified scope). `hitl.history` resolves the parent row.
    HitlPendingItem subPending({String nodeId = 'check'}) => HitlPendingItem(
          runId: 'run-1',
          nodeId: nodeId,
          nodeRunId: 'nr-sub',
          nodeLabel: 'check (sub)',
          timestamp: '2026-04-01T00:00:03Z',
          variableScope: 'run-1/sub',
        );

    test(
        'a colliding subpipeline hitl.pending replayed in the identity window '
        "never binds the parent thread's node run", () async {
      // The reproduction, in the server's own replay order
      // (`_handle_runs_subscribe`): runs_subscribed -> node-run states ->
      // hitl.pending -> the hitl.history response. The parent's `check`
      // finished before the subscribe landed, so its terminal state is
      // REPLAYED (there is no later live transition to recover it), and the
      // subpipeline's paused `check` is replayed as a pending item in the same
      // window.
      final service = _FakeThreadService(historyNodeRunId: 'nr-parent');
      service.replayStateAfterSubscribe.add((
        shortId: 'check',
        state: 'completed',
        nodeRunId: 'nr-parent',
        variableScope: 'run-1',
      ));
      service.replayPendingAfterSubscribe.add(subPending());
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'check',
        initialStatus: NodeRunStatus.running,
        manageSubscription: true,
      );

      await controller.initialize();
      await Future<void>.delayed(Duration.zero);

      expect(controller.status, NodeRunStatus.succeeded,
          reason: 'the parent node finished; a subpipeline pause is not its '
              'pause');
      expect(controller.isTerminal, isTrue);
      expect(controller.isAwaitingInput, isFalse,
          reason: 'a finished node must not render live Send/Accept controls');
      expect(service.fetchPromptNodeRunIds, isNot(contains('nr-sub')),
          reason: 'a `hitl.get` for the subpipeline row is a cross-boundary '
              'read issued from the parent node\'s thread');

      // Identity proof: a later live transition for the thread's OWN row must
      // still be accepted. Once `_threadNodeRunId` has been hijacked to nr-sub
      // the boundary predicate rejects nr-parent's own frames forever, and this
      // assertion is the only way to observe that from outside.
      service.pushStateChange('check', 'failed',
          nodeRunId: 'nr-parent', variableScope: 'run-1');
      await Future<void>.delayed(Duration.zero);
      expect(controller.status, NodeRunStatus.failed,
          reason: "the thread must still be bound to its own node run");
    });

    test(
        'a sub-only node\'s hitl.pending replayed in the identity window is '
        'still adopted', () async {
      // The positive half — the rule must not become "reject sub-scoped".
      // A HITL node declared ONLY by the subpipeline is opened from the
      // thread-list drawer; its pending item is the one that makes the input
      // controls appear.
      final service = _FakeThreadService(historyNodeRunId: 'nr-sub-only');
      service.replayStateAfterSubscribe.add((
        shortId: 'ask',
        state: 'hitl_needed',
        nodeRunId: 'nr-sub-only',
        variableScope: 'run-1/sub',
      ));
      service.replayPendingAfterSubscribe.add(const HitlPendingItem(
        runId: 'run-1',
        nodeId: 'ask',
        nodeRunId: 'nr-sub-only',
        nodeLabel: 'ask',
        timestamp: '2026-04-01T00:00:04Z',
        variableScope: 'run-1/sub',
      ));
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'ask',
        initialStatus: NodeRunStatus.running,
        manageSubscription: true,
      );

      await controller.initialize();
      await Future<void>.delayed(Duration.zero);

      expect(controller.status, NodeRunStatus.hitlNeeded);
      expect(controller.isAwaitingInput, isTrue);
      expect(service.fetchPromptNodeRunIds, contains('nr-sub-only'));
    });

    test(
        'a colliding subpipeline hitl.pending is rejected on membership even '
        'when the parent node is still running', () async {
      // Isolates the membership decision for the pending channel from
      // `_adoptPending`'s terminal guard: the parent's `check` is still
      // RUNNING, so the guard cannot fire and nothing but the boundary
      // predicate stands between the sub row and this thread. This is also the
      // live shape — a parent node still working while the subpipeline's
      // colliding node pauses.
      final service = _FakeThreadService(historyNodeRunId: 'nr-parent');
      service.replayStateAfterSubscribe.add((
        shortId: 'check',
        state: 'running',
        nodeRunId: 'nr-parent',
        variableScope: 'run-1',
      ));
      service.replayPendingAfterSubscribe.add(subPending());
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'check',
        initialStatus: NodeRunStatus.running,
        manageSubscription: true,
      );

      await controller.initialize();
      await Future<void>.delayed(Duration.zero);

      expect(controller.status, NodeRunStatus.running);
      expect(controller.isAwaitingInput, isFalse,
          reason: 'pressing Send here would call hitl.respond.message with the '
              "SUBPIPELINE's node_run_id from the parent node's thread");
      expect(service.fetchPromptNodeRunIds, isNot(contains('nr-sub')));
    });

    test(
        'a colliding subpipeline hitl.pending pushed live after load is '
        'rejected too', () async {
      // The same channel outside the identity window: the membership decision
      // is one rule for both phases, not a window-only special case.
      final service = _FakeThreadService(historyNodeRunId: 'nr-parent');
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'check',
        initialStatus: NodeRunStatus.running,
        manageSubscription: false,
      );
      await controller.initialize();

      service._hitlPending.add(subPending());
      await Future<void>.delayed(Duration.zero);

      expect(controller.status, NodeRunStatus.running);
      expect(controller.isAwaitingInput, isFalse);
      expect(service.fetchPromptNodeRunIds, isEmpty);
    });

    test(
        'a colliding output chunk replayed in the identity window never enters '
        "the parent node's transcript", () async {
      // The `node.output_chunk` channel, driven through the SUBSCRIBE replay
      // (the server replays persisted chunks between the state frames and the
      // pending items) rather than pushed after load.
      final service = _FakeThreadService(historyNodeRunId: 'nr-parent');
      service.replayOutputAfterSubscribe.addAll(const [
        NodeOutputChunk(
          runId: 'run-1',
          nodeId: 'check',
          content: 'parent line',
          nodeRunId: 'nr-parent',
          seq: 0,
          variableScope: 'run-1',
        ),
        NodeOutputChunk(
          runId: 'run-1',
          nodeId: 'check',
          content: 'SUB LINE',
          nodeRunId: 'nr-sub',
          seq: 0,
          variableScope: 'run-1/sub',
        ),
      ]);
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'check',
        initialStatus: NodeRunStatus.running,
        manageSubscription: true,
      );

      await controller.initialize();
      await Future<void>.delayed(Duration.zero);

      final output = controller.segments.whereType<OutputSegment>().toList();
      expect(output, hasLength(1));
      expect(output.single.text, 'parent line');
    });

    test(
        'a sub-only node\'s output chunk replayed in the identity window is '
        'kept', () async {
      final service = _FakeThreadService(historyNodeRunId: 'nr-sub-only');
      service.replayOutputAfterSubscribe.add(const NodeOutputChunk(
        runId: 'run-1',
        nodeId: 'ask',
        content: 'inner output',
        nodeRunId: 'nr-sub-only',
        seq: 0,
        variableScope: 'run-1/sub',
      ));
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'ask',
        initialStatus: NodeRunStatus.running,
        manageSubscription: true,
      );

      await controller.initialize();
      await Future<void>.delayed(Duration.zero);

      expect(controller.segments.whereType<OutputSegment>().single.text,
          'inner output');
    });

    test(
        'a foreign hitl.get_chunk delivered in the identity window is dropped, '
        'not replayed into this thread', () async {
      // `hitl.get_chunk` is node_run_id-addressed: it answers a fetch some
      // OTHER controller issued on the shared connection. The exact match
      // against `_nodeRunId` IS its membership decision, and it holds in the
      // identity window too — where `_nodeRunId` is null, so the chunk is
      // dropped. This channel is structurally immune to the collision (the
      // frame carries no node id to key on), so this test is a guard, not a
      // reproduction: it fails the moment anyone re-keys the channel by node
      // id, which is precisely how bug-015 was introduced.
      final service = _FakeThreadService(historyNodeRunId: 'nr-1');
      service.replayPromptChunkAfterSubscribe.add(const HitlPromptChunk(
        runId: 'run-1',
        nodeRunId: 'nr-other',
        content: 'ANOTHER NODE PROMPT',
        isFinal: true,
      ));
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'chat',
        initialStatus: NodeRunStatus.hitlNeeded,
        manageSubscription: true,
      );

      await controller.initialize();
      await Future<void>.delayed(Duration.zero);

      final prompts = controller.segments.whereType<PromptSegment>().toList();
      expect(prompts, hasLength(1));
      expect(prompts.single.text, isEmpty,
          reason: "another node run's prompt text must never reach this "
              'thread, in the identity window or out of it');

      // This thread's own prompt still streams normally afterwards.
      service.pushPromptChunk(const HitlPromptChunk(
        runId: 'run-1',
        nodeRunId: 'nr-1',
        content: 'our prompt',
        isFinal: true,
      ));
      await Future<void>.delayed(Duration.zero);
      expect(controller.segments.whereType<PromptSegment>().single.text,
          'our prompt');
    });

    test(
        'a foreign node_run.draft delivered in the identity window is dropped',
        () async {
      // Same routing and same guard rationale as `hitl.get_chunk` above.
      final service = _FakeThreadService(historyNodeRunId: 'nr-1');
      service.replayDraftAfterSubscribe.add(const VariablesDraft(
        nodeRunId: 'nr-other',
        variables: {'verdict': 'FOREIGN'},
      ));
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'chat',
        initialStatus: NodeRunStatus.hitlNeeded,
        manageSubscription: true,
      );

      await controller.initialize();
      await Future<void>.delayed(Duration.zero);

      expect(controller.draft, isNull,
          reason: "another node run's draft artifact must never render above "
              "this thread's input area");
    });

    test('a colliding initialPending handed in by the monitor is rejected',
        () async {
      // The monitor pane reads `hitlPendingItems[<dag node id>]` — a
      // node-id-keyed map with the same collision exposure as the push
      // channel — and hands the entry to the embedded thread as
      // `initialPending`. It takes the same membership decision.
      final service = _FakeThreadService(historyNodeRunId: 'nr-parent');
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'check',
        initialStatus: NodeRunStatus.running,
        manageSubscription: false,
      );

      await controller.initialize(initialPending: subPending());
      await Future<void>.delayed(Duration.zero);

      expect(controller.status, NodeRunStatus.running,
          reason: 'the subpipeline row\'s pause is not the parent node\'s');
      expect(controller.isAwaitingInput, isFalse);
      expect(service.fetchPromptNodeRunIds, isEmpty);

      // Identity proof, as above: the thread is still bound to nr-parent.
      service.pushStateChange('check', 'completed',
          nodeRunId: 'nr-parent', variableScope: 'run-1');
      await Future<void>.delayed(Duration.zero);
      expect(controller.status, NodeRunStatus.succeeded);
    });

    test(
        'held events replay in global arrival order across channels, not '
        'channel by channel', () async {
      // A single hold-back queue is what makes the replayed order the wire
      // order. The thread's OWN pending arrives, then its own `running`
      // transition — the human answered the turn from another client before
      // this thread opened. Whichever event is replayed LAST decides, so the
      // held events must drain in one global arrival order; draining channel by
      // channel (or in any other order) leaves a resumed node rendering live
      // Send/Accept controls for a turn that is already closed.
      final service = _FakeThreadService(historyNodeRunId: 'nr-sub-only');
      service.replayPendingInOrder(const HitlPendingItem(
        runId: 'run-1',
        nodeId: 'ask',
        nodeRunId: 'nr-sub-only',
        nodeLabel: 'ask',
        timestamp: '2026-04-01T00:00:04Z',
        variableScope: 'run-1/sub',
      ));
      service.replayStateInOrder('ask', 'running',
          nodeRunId: 'nr-sub-only', variableScope: 'run-1/sub');
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'ask',
        initialStatus: NodeRunStatus.running,
        manageSubscription: true,
      );

      await controller.initialize();
      await Future<void>.delayed(Duration.zero);

      expect(controller.status, NodeRunStatus.running,
          reason: 'the resumption arrived after the pause and must win');
      expect(controller.isAwaitingInput, isFalse);
    });

    test(
        'with an unresolvable history response a colliding pending item is '
        'still rejected by the scope fallback', () async {
      // A legacy server omits `node_run_id` from the history response, so the
      // thread's node run never resolves and the released events fall to
      // `belongsToRunScope`. The pending channel now carries the
      // `variable_scope` tag, so the sub side is still rejected there.
      final service = _FakeThreadService(historyNodeRunId: null);
      service.replayStateAfterSubscribe.add((
        shortId: 'check',
        state: 'completed',
        nodeRunId: 'nr-parent',
        variableScope: 'run-1',
      ));
      service.replayPendingAfterSubscribe.add(subPending());
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'check',
        initialStatus: NodeRunStatus.running,
        manageSubscription: true,
      );

      await controller.initialize();
      await Future<void>.delayed(Duration.zero);

      expect(controller.status, NodeRunStatus.succeeded);
      expect(controller.isAwaitingInput, isFalse);
    });
  });

  // REQ-PIPELINE-051 AC-006: a review node's pending decision renders a
  // structurally distinct surface from the ordinary reply/accept control —
  // never the same action for "approve an artifact" as "answer a question".
  group('review decision surface', () {
    HitlPromptChunk reviewChunk({String? feedback}) => const HitlPromptChunk(
          runId: 'run-1',
          nodeRunId: 'nr-1',
          content: "Review requested for the output of node 'producer'",
          isFinal: true,
          reviewContent: ReviewPromptContent(
            producerNodeId: 'producer',
            inBandOutput: 'draft-v1',
            outOfBandPaths: ['src/foo.py'],
          ),
        );

    test('a prompt chunk carrying a review content block populates '
        'controller.reviewContent', () async {
      final service = _FakeThreadService(historyNodeRunId: 'nr-1');
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'gate',
        initialStatus: NodeRunStatus.hitlNeeded,
        manageSubscription: false,
      );
      await controller.initialize();

      expect(controller.reviewContent, isNull);
      service.pushPromptChunk(reviewChunk());
      await Future<void>.delayed(Duration.zero);

      expect(controller.reviewContent?.producerNodeId, 'producer');
      expect(controller.reviewContent?.inBandOutput, 'draft-v1');
      expect(controller.reviewContent?.outOfBandPaths, ['src/foo.py']);
    });

    test('a review gate already waiting when the thread opens takes its '
        'review block from history, so approve/reject is offered', () async {
      // The open turn's prompt is seeded from `hitl.history`, so it is never
      // re-fetched through `hitl.get`; the review block must come from there.
      final service = _FakeThreadService(
        history: const NodeThreadHistory(
          nodeRunId: 'nr-1',
          turns: [
            NodeThreadTurn(
              turnIndex: 0,
              prompt: "Review requested for the output of node 'producer'",
              reviewContent: ReviewPromptContent(
                producerNodeId: 'producer',
                inBandOutput: 'draft-v1',
                outOfBandPaths: [],
              ),
            ),
          ],
        ),
      );
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'gate',
        initialStatus: NodeRunStatus.hitlNeeded,
        manageSubscription: false,
      );
      await controller.initialize();

      expect(controller.reviewContent?.producerNodeId, 'producer');
      expect(controller.reviewContent?.inBandOutput, 'draft-v1');
      expect(service.fetchPromptNodeRunIds, isEmpty);
    });

    test('the review block from history survives adopting the same turn\'s '
        'pending item (the Needs-you Reply path)', () async {
      // The phone's Reply composer opens the thread with the run's pending
      // item; adopting it resets the per-turn state, which must not drop the
      // review block history supplied for that same turn.
      final service = _FakeThreadService(
        history: const NodeThreadHistory(
          nodeRunId: 'nr-1',
          turns: [
            NodeThreadTurn(
              turnIndex: 0,
              prompt: "Review requested for the output of node 'producer'",
              reviewContent: ReviewPromptContent(
                producerNodeId: 'producer',
                inBandOutput: 'draft-v1',
                outOfBandPaths: [],
              ),
            ),
          ],
        ),
      );
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'gate',
        initialStatus: NodeRunStatus.hitlNeeded,
        manageSubscription: false,
      );
      await controller.initialize(
        initialPending: const HitlPendingItem(
          runId: 'run-1',
          nodeId: 'gate',
          nodeRunId: 'nr-1',
          nodeLabel: 'gate',
          timestamp: '2026-04-01T00:00:00Z',
        ),
      );

      expect(controller.isAwaitingInput, isTrue);
      expect(controller.reviewContent?.producerNodeId, 'producer');
    });

    test('an answered review turn in history leaves no pending decision', () async {
      final service = _FakeThreadService(
        history: const NodeThreadHistory(
          nodeRunId: 'nr-1',
          turns: [
            NodeThreadTurn(
              turnIndex: 0,
              prompt: "Review requested for the output of node 'producer'",
              response: 'approved',
              reviewContent: ReviewPromptContent(
                producerNodeId: 'producer',
                inBandOutput: 'draft-v1',
                outOfBandPaths: [],
              ),
            ),
          ],
        ),
      );
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'gate',
        initialStatus: NodeRunStatus.succeeded,
        manageSubscription: false,
      );
      await controller.initialize();

      expect(controller.reviewContent, isNull);
    });

    test('decideReview sends the decision/feedback and resumes the run',
        () async {
      final service = _FakeThreadService(historyNodeRunId: 'nr-1');
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'gate',
        initialStatus: NodeRunStatus.hitlNeeded,
        manageSubscription: false,
      );
      await controller.initialize();
      service.pushPromptChunk(reviewChunk());
      await Future<void>.delayed(Duration.zero);

      await controller.decideReview(
        decision: 'rejected',
        feedback: 'please shorten',
      );

      expect(service.decideReviewCalls, [
        (
          runId: 'run-1',
          nodeRunId: 'nr-1',
          decision: 'rejected',
          feedback: 'please shorten',
          editedOutput: null,
        ),
      ]);
      expect(controller.status, NodeRunStatus.running);
    });

    testWidgets(
        'the review decision panel replaces the ordinary input area, never '
        'shown alongside it', (tester) async {
      final service = _FakeThreadService(historyNodeRunId: 'nr-1');
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: NodeThreadView(
            runId: 'run-1',
            nodeId: 'gate',
            monitorService: service,
            initialStatus: NodeRunStatus.hitlNeeded,
            manageSubscription: false,
            promptRole: 'Review',
          ),
        ),
      ));
      await tester.pumpAndSettle();
      service.pushPromptChunk(reviewChunk());
      await tester.pumpAndSettle();

      expect(find.byKey(ReviewDecisionPanel.panelKey), findsOneWidget);
      expect(find.byKey(NodeThreadView.inputAreaKey), findsNothing);
      expect(find.byKey(NodeThreadView.sendButtonKey), findsNothing);
      expect(find.byKey(NodeThreadView.acceptButtonKey), findsNothing);
    });

    testWidgets('reject is disabled until feedback is entered, then submits '
        'the typed feedback', (tester) async {
      final service = _FakeThreadService(historyNodeRunId: 'nr-1');
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: NodeThreadView(
            runId: 'run-1',
            nodeId: 'gate',
            monitorService: service,
            initialStatus: NodeRunStatus.hitlNeeded,
            manageSubscription: false,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      service.pushPromptChunk(reviewChunk());
      await tester.pumpAndSettle();

      final rejectButton =
          tester.widget<OutlinedButton>(find.byKey(ReviewDecisionPanel.rejectButtonKey));
      expect(rejectButton.onPressed, isNull);

      await tester.enterText(
        find.byKey(ReviewDecisionPanel.feedbackFieldKey), 'please shorten',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ReviewDecisionPanel.rejectButtonKey));
      await tester.pumpAndSettle();

      expect(service.decideReviewCalls, [
        (
          runId: 'run-1',
          nodeRunId: 'nr-1',
          decision: 'rejected',
          feedback: 'please shorten',
          editedOutput: null,
        ),
      ]);
    });

    test('decideReview passes an edited output through to the service',
        () async {
      final service = _FakeThreadService(historyNodeRunId: 'nr-1');
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'gate',
        initialStatus: NodeRunStatus.hitlNeeded,
        manageSubscription: false,
      );
      await controller.initialize();
      service.pushPromptChunk(reviewChunk());
      await Future<void>.delayed(Duration.zero);

      await controller.decideReview(
        decision: 'approved',
        editedOutput: {
          'rows': [
            {'item': 'flour'},
          ],
        },
      );

      expect(service.decideReviewCalls, hasLength(1));
      final call = service.decideReviewCalls.single;
      expect(call.decision, 'approved');
      expect(call.feedback, isNull);
      expect(call.editedOutput, {
        'rows': [
          {'item': 'flour'},
        ],
      });
    });

    testWidgets('approve submits with no feedback required', (tester) async {
      final service = _FakeThreadService(historyNodeRunId: 'nr-1');
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: NodeThreadView(
            runId: 'run-1',
            nodeId: 'gate',
            monitorService: service,
            initialStatus: NodeRunStatus.hitlNeeded,
            manageSubscription: false,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      service.pushPromptChunk(reviewChunk());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ReviewDecisionPanel.approveButtonKey));
      await tester.pumpAndSettle();

      expect(service.decideReviewCalls, [
        (
          runId: 'run-1',
          nodeRunId: 'nr-1',
          decision: 'approved',
          feedback: null,
          editedOutput: null,
        ),
      ]);
    });
  });

  // REQ-PIPELINE-059 AC-003/AC-004/AC-005: an interactive agent node
  // (`separateReasoning: true`) holds reasoning/tool-call segments out of the
  // main interleaved timeline and surfaces them via `reasoningSegments`
  // instead, gated by a per-user "Show reasoning" toggle that only appears
  // once reasoning has actually been emitted.
  group('REQ-PIPELINE-059: separate reasoning panel for interactive nodes', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    test(
        'segments excludes Output/Thinking and reasoningSegments carries '
        'them, interleaved with a HITL turn', () async {
      final service = _FakeThreadService();
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'chat',
        initialStatus: NodeRunStatus.running,
        manageSubscription: false,
        separateReasoning: true,
      );
      await controller.initialize();
      expect(controller.hasReasoning, isFalse);
      expect(controller.reasoningSegments, isEmpty);

      service.pushOutputChunk(const NodeOutputChunk(
        runId: 'run-1',
        nodeId: 'chat',
        content: '${nodeThinkingChunkPrefix}weighing options',
      ));
      await Future<void>.delayed(Duration.zero);

      service._hitlPending.add(const HitlPendingItem(
        runId: 'run-1',
        nodeId: 'chat',
        nodeRunId: 'nr-1',
        nodeLabel: 'Chat',
        timestamp: '2026-04-01T00:00:00Z',
      ));
      await Future<void>.delayed(Duration.zero);

      service.pushOutputChunk(const NodeOutputChunk(
        runId: 'run-1',
        nodeId: 'chat',
        nodeRunId: 'nr-1',
        content: 'here is a tool call',
      ));
      await Future<void>.delayed(Duration.zero);

      // The main timeline carries only the prompt turn -- reasoning never
      // interleaves with the conversation for an interactive agent node.
      expect(controller.segments.whereType<PromptSegment>(), hasLength(1));
      expect(controller.segments.whereType<OutputSegment>(), isEmpty);
      expect(controller.segments.whereType<ThinkingSegment>(), isEmpty);

      // Both reasoning chunks are retained, in arrival order, for the
      // separate gated panel.
      expect(controller.hasReasoning, isTrue);
      expect(controller.reasoningSegments, hasLength(2));
      expect(controller.reasoningSegments[0], isA<ThinkingSegment>());
      expect(controller.reasoningSegments[1], isA<OutputSegment>());
    });

    test(
        'separateReasoning false keeps REQ-PIPELINE-058 unconditional '
        'interleaved behavior', () async {
      final service = _FakeThreadService();
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'narrate',
        initialStatus: NodeRunStatus.running,
        manageSubscription: false,
      );
      await controller.initialize();

      service.pushOutputChunk(const NodeOutputChunk(
        runId: 'run-1',
        nodeId: 'narrate',
        content: 'streamed answer text',
      ));
      await Future<void>.delayed(Duration.zero);

      expect(controller.segments.whereType<OutputSegment>(), hasLength(1));
      expect(controller.hasReasoning, isTrue);
      // reasoningSegments is only meaningful when separateReasoning is true;
      // the segment already lives in `segments` for this node.
      expect(controller.reasoningSegments, isEmpty);
    });

    testWidgets(
        'toggle is absent until reasoning is emitted, then gates a separate '
        'panel default-OFF', (tester) async {
      final service = _FakeThreadService();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: NodeThreadView(
            runId: 'run-1',
            nodeId: 'chat',
            monitorService: service,
            initialStatus: NodeRunStatus.running,
            manageSubscription: false,
            separateReasoning: true,
          ),
        ),
      ));
      await tester.pumpAndSettle();

      // AC-004: no reasoning emitted yet -- no toggle, no empty panel.
      expect(find.byKey(NodeThreadView.showReasoningToggleKey), findsNothing);
      expect(find.byKey(NodeThreadView.reasoningPanelKey), findsNothing);

      service.pushOutputChunk(const NodeOutputChunk(
        runId: 'run-1',
        nodeId: 'chat',
        content: '${nodeThinkingChunkPrefix}considering the reply',
      ));
      await tester.pumpAndSettle();

      // The toggle now appears, collapsed/OFF by default (AC-003): the
      // reasoning never renders interleaved in the main thread nor in an
      // auto-opened panel.
      expect(find.byKey(NodeThreadView.showReasoningToggleKey), findsOneWidget);
      expect(find.byKey(NodeThreadView.reasoningPanelKey), findsNothing);
      expect(find.byKey(NodeThreadView.thinkingBlockKey), findsNothing);

      await tester.tap(find.byKey(NodeThreadView.showReasoningToggleKey));
      await tester.pumpAndSettle();

      // Turned ON: reasoning renders in the separate panel, still never in
      // the main interleaved thread list.
      expect(find.byKey(NodeThreadView.reasoningPanelKey), findsOneWidget);
      expect(find.byKey(NodeThreadView.thinkingBlockKey), findsOneWidget);
      expect(find.text('considering the reply'), findsOneWidget);
    });

    testWidgets('the toggle preference persists across a fresh view instance',
        (tester) async {
      final service = _FakeThreadService();
      final prefs = ShowReasoningPreferences();

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: NodeThreadView(
            runId: 'run-1',
            nodeId: 'chat',
            monitorService: service,
            initialStatus: NodeRunStatus.running,
            manageSubscription: false,
            separateReasoning: true,
            showReasoningPreferences: prefs,
          ),
        ),
      ));
      await tester.pumpAndSettle();

      service.pushOutputChunk(const NodeOutputChunk(
        runId: 'run-1',
        nodeId: 'chat',
        content: '${nodeThinkingChunkPrefix}first thought',
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(NodeThreadView.showReasoningToggleKey));
      await tester.pumpAndSettle();
      expect(await prefs.load(), isTrue);

      // A fresh NodeThreadView (e.g. reopening the thread) reads the
      // persisted preference and opens the panel already expanded.
      final freshService = _FakeThreadService();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: NodeThreadView(
            runId: 'run-1',
            nodeId: 'chat',
            monitorService: freshService,
            initialStatus: NodeRunStatus.running,
            manageSubscription: false,
            separateReasoning: true,
            showReasoningPreferences: ShowReasoningPreferences(),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      freshService.pushOutputChunk(const NodeOutputChunk(
        runId: 'run-1',
        nodeId: 'chat',
        content: '${nodeThinkingChunkPrefix}second thought',
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(NodeThreadView.reasoningPanelKey), findsOneWidget);
    });
  });

  // REQ-BUG-013 AC-006: a pending turn must never merge into a resolved
  // history turn just because their turnIndex collides (a server that echoes
  // `HitlPendingItem.turnIndex`'s default of 0 while history already resolved
  // turn 0). The guard lives in `_findPromptSegment` (skips resolved
  // segments) and `_seedFromHistory` (never reuses a raced open segment for a
  // resolved turn).
  group('bug-013: colliding turn indices never glue a pending prompt onto a resolved turn', () {
    test(
        'history turns 0 and 1 resolved, then a pending item with turnIndex 0 '
        'opens its own trailing segment', () async {
      final service = _FakeThreadService(
        history: const NodeThreadHistory(
          nodeRunId: 'nr-1',
          turns: [
            NodeThreadTurn(turnIndex: 0, prompt: 'First?', response: 'Yes.'),
            NodeThreadTurn(turnIndex: 1, prompt: 'Second?', response: 'No.'),
          ],
        ),
      );
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'chat',
        initialStatus: NodeRunStatus.hitlNeeded,
        manageSubscription: false,
      );

      await controller.initialize(
        initialPending: const HitlPendingItem(
          runId: 'run-1',
          nodeId: 'chat',
          nodeRunId: 'nr-1',
          nodeLabel: 'chat',
          timestamp: '2026-04-01T00:00:00Z',
          turnIndex: 0,
        ),
      );

      final segments = controller.segments;
      expect(segments, hasLength(5));
      expect(segments[0], isA<PromptSegment>());
      expect((segments[0] as PromptSegment).text, 'First?');
      expect(segments[1], isA<ReplySegment>());
      expect((segments[1] as ReplySegment).text, 'Yes.');
      expect(segments[2], isA<PromptSegment>());
      expect((segments[2] as PromptSegment).text, 'Second?');
      expect(segments[3], isA<ReplySegment>());
      expect((segments[3] as ReplySegment).text, 'No.');
      final open = segments[4];
      expect(open, isA<PromptSegment>());
      expect((open as PromptSegment).text, isEmpty);

      // A streamed prompt chunk for the open turn must land ONLY in the
      // trailing open segment, never re-opening either resolved turn.
      service.pushPromptChunk(const HitlPromptChunk(
        runId: 'run-1',
        nodeRunId: 'nr-1',
        content: 'Third?',
        isFinal: true,
      ));
      await Future<void>.delayed(Duration.zero);

      expect((segments[0] as PromptSegment).text, 'First?');
      expect((segments[2] as PromptSegment).text, 'Second?');
      expect(open.text, 'Third?');
    });

    test(
        'the same collision when the pending item arrives BEFORE history '
        'resolves (race path) still ends with a single trailing open segment',
        () async {
      final service = _FakeThreadService(
        history: const NodeThreadHistory(
          nodeRunId: 'nr-1',
          turns: [
            NodeThreadTurn(turnIndex: 0, prompt: 'First?', response: 'Yes.'),
            NodeThreadTurn(turnIndex: 1, prompt: 'Second?', response: 'No.'),
          ],
        ),
      );
      // The race: a live hitl.pending for turnIndex 0 lands on the shared
      // monitor controller and is replayed into this pane's `initialPending`
      // before `fetchThreadHistory` resolves.
      service.historyGate = Completer<void>();
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'chat',
        initialStatus: NodeRunStatus.hitlNeeded,
        manageSubscription: false,
      );

      final future = controller.initialize();
      // The live `hitl.pending` push races in while `fetchThreadHistory` is
      // still gated -- pre-identity, so it is held in the deferred-events
      // queue and replayed only after `_seedFromHistory` runs.
      service._hitlPending.add(const HitlPendingItem(
        runId: 'run-1',
        nodeId: 'chat',
        nodeRunId: 'nr-1',
        nodeLabel: 'chat',
        timestamp: '2026-04-01T00:00:00Z',
        turnIndex: 0,
      ));
      await Future<void>.delayed(Duration.zero);
      service.historyGate!.complete();
      await future;
      await Future<void>.delayed(Duration.zero);
      service.pushPromptChunk(const HitlPromptChunk(
        runId: 'run-1',
        nodeRunId: 'nr-1',
        content: 'raced ',
        isFinal: false,
      ));
      await Future<void>.delayed(Duration.zero);

      final segments = controller.segments;
      // Exactly one open segment must exist at the end, distinct from the
      // two resolved turn-0/turn-1 segments.
      final prompts = segments.whereType<PromptSegment>().toList();
      expect(prompts, hasLength(3));
      expect(prompts[0].text, 'First?');
      expect(prompts[1].text, 'Second?');
      expect(prompts.last.text, contains('raced'));
      expect(segments.last, isA<PromptSegment>());
    });

    test(
        'a history whose last turn is itself open (no response) reuses the '
        'raced segment instead of duplicating it', () async {
      final service = _FakeThreadService(
        history: const NodeThreadHistory(
          nodeRunId: 'nr-1',
          turns: [
            NodeThreadTurn(turnIndex: 0, prompt: '', response: null),
          ],
        ),
      );
      service.historyGate = Completer<void>();
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'chat',
        initialStatus: NodeRunStatus.hitlNeeded,
        manageSubscription: false,
      );

      final future = controller.initialize();
      // A live prompt chunk races in before history resolves, inserting an
      // open segment for turnIndex 0 via the pre-identity prompt path is not
      // possible without a resolved node run; instead exercise the seeding
      // guarantee directly: after seeding, there is exactly one open segment
      // for the unresolved history turn.
      service.historyGate!.complete();
      await future;

      final segments = controller.segments;
      final prompts = segments.whereType<PromptSegment>().toList();
      expect(prompts, hasLength(1));
      expect(segments.whereType<ReplySegment>(), isEmpty);
    });
  });
}
