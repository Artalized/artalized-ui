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
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/pump_helpers.dart';

// REQ-UI-050 — Unified node thread screen.
//
// The two-panel (side-channel | agent) NodeDetailScreen and the REQ-UI-047
// interleaved toggle are gone. These tests drive the single state-aware thread
// screen directly with a controllable fake [PipelineMonitorApiService],
// pushing node-run state transitions, output chunks, HITL prompts, and drafts
// at the service boundary (the same surface the WebSocket implementation feeds).

const _runId = 'run-1';
const _nodeId = 'generate_spec';
const _nodeRunId = 'nrn-1';

const _pendingItem = HitlPendingItem(
  runId: _runId,
  nodeId: _nodeId,
  nodeRunId: _nodeRunId,
  nodeLabel: _nodeId,
  timestamp: '2026-01-01T00:00:00Z',
);

// ---------------------------------------------------------------------------
// Controllable fake monitor service
// ---------------------------------------------------------------------------

class _FakeMonitorService implements PipelineMonitorApiService {
  final _stateChanges = StreamController<DagNodeStateChange>.broadcast();
  final _outputChunks = StreamController<NodeOutputChunk>.broadcast();
  final _hitlPending = StreamController<HitlPendingItem>.broadcast();
  final _hitlPromptChunks = StreamController<HitlPromptChunk>.broadcast();
  final _runStateChanges = StreamController<RunStatusChange>.broadcast();
  final _draftUpdates = StreamController<HitlDraft>.broadcast();
  final _chatPosted = StreamController<ChatMessagePosted>.broadcast();

  // Configurable durable history returned by `hitl.history` on open (AC-016).
  List<NodeThreadTurn> history = const [];

  // The node_run_id the server resolves for the DAG node id and echoes back in
  // the `hitl.history` response. The controller adopts it on a paused node so a
  // drawer-opened thread (no initialPending) can drive its input controls
  // (bug-001). Defaults to the canonical run's node_run_id.
  String? historyNodeRunId = _nodeRunId;

  // When set, `subscribeRun` replays a `hitl.pending` for this turn index —
  // mirroring the server replaying the open turn during run-scope subscribe,
  // which lands before the `hitl.history` response resolves (the bug-006/007
  // race). Left null by default so existing tests are unaffected.
  int? replayPendingTurnIndexOnSubscribe;

  // Recorded calls for assertions.
  final List<({String runId, String nodeId})> fetchThreadHistoryCalls = [];
  final List<({String runId, String nodeRunId})> fetchPromptCalls = [];
  final List<({String runId, String nodeRunId})> fetchDraftCalls = [];
  final List<({String runId, String nodeRunId, String response, int turnIndex})>
      messageCalls = [];
  final List<({String runId, String nodeRunId, int turnIndex})> acceptCalls = [];
  final List<String> subscribedRuns = [];

  // Test-facing push helpers.
  void pushState(DagNodeState state) => _stateChanges.add(
        DagNodeStateChange(runId: _runId, nodeId: _nodeId, state: state),
      );
  void pushOutput(String content) => _outputChunks.add(
        NodeOutputChunk(runId: _runId, nodeId: _nodeId, content: content),
      );
  void pushPending(int turnIndex) => _hitlPending.add(HitlPendingItem(
        runId: _runId,
        nodeId: _nodeId,
        nodeRunId: _nodeRunId,
        nodeLabel: _nodeId,
        timestamp: '2026-01-01T00:00:00Z',
        turnIndex: turnIndex,
      ));
  void pushPromptChunk(String content, {bool isFinal = true}) =>
      _hitlPromptChunks.add(HitlPromptChunk(
        runId: _runId,
        nodeRunId: _nodeRunId,
        content: content,
        isFinal: isFinal,
      ));
  void pushDraft() => _draftUpdates.add(const VariablesDraft(
        nodeRunId: _nodeRunId,
        variables: {'summary': 'draft body'},
      ));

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
  Future<List<PipelineRun>> listRuns() async => const [];
  @override
  Future<DagSnapshot> getDag(String runId) async =>
      const DagSnapshot(runId: _runId, nodes: [], edges: []);
  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async => const {};
  @override
  Future<void> triggerRun() async {}

  @override
  Future<NodeThreadHistory> fetchThreadHistory(
      String runId, String nodeId) async {
    fetchThreadHistoryCalls.add((runId: runId, nodeId: nodeId));
    return NodeThreadHistory(nodeRunId: historyNodeRunId, turns: history);
  }

  @override
  Future<void> fetchPrompt(String runId, String nodeRunId) async {
    fetchPromptCalls.add((runId: runId, nodeRunId: nodeRunId));
  }

  @override
  Future<void> respondToHitlMessage(
    String runId,
    String nodeRunId,
    String response, {
    int turnIndex = 0,
  }) async {
    messageCalls.add((
      runId: runId,
      nodeRunId: nodeRunId,
      response: response,
      turnIndex: turnIndex,
    ));
  }

  @override
  Future<void> respondToHitlAccept(String runId, String nodeRunId,
      {int turnIndex = 0}) async {
    acceptCalls.add((runId: runId, nodeRunId: nodeRunId, turnIndex: turnIndex));
  }

  @override
  Future<void> respondToHitlReviewDecide(String runId, String nodeRunId,
      {required String decision,
          String? feedback,
          Object? editedOutput}) async {}

  @override
  Future<void> fetchDraft(String runId, String nodeRunId) async {
    fetchDraftCalls.add((runId: runId, nodeRunId: nodeRunId));
  }

  @override
  Future<void> subscribeRun(String runId) async {
    subscribedRuns.add(runId);
    final replayTurn = replayPendingTurnIndexOnSubscribe;
    if (replayTurn != null) {
      pushPending(replayTurn);
    }
  }
  @override
  Future<void> unsubscribeRun(String runId) async {}

  @override
  Future<List<ChatMessage>> getGlobalThread(String runId,
          {int cursor = 0}) async =>
      const [];
  @override
  Future<({int id, String createdAt})> postChatMessage(
          String runId, String body) =>
      throw UnimplementedError();
  @override
  Future<void> markChatRead(
      String runId, String threadKey, int lastSeenMessageId) async {}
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

// ---------------------------------------------------------------------------
// Harness
// ---------------------------------------------------------------------------

Future<_FakeMonitorService> _pumpScreen(
  WidgetTester tester, {
  NodeRunStatus initialStatus = NodeRunStatus.running,
  HitlPendingItem? initialPending,
  List<NodeThreadTurn> history = const [],
  String? historyNodeRunId = _nodeRunId,
  int? replayPendingOnSubscribe,
  bool showTranscript = true,
}) async {
  final service = _FakeMonitorService();
  service.history = history;
  service.historyNodeRunId = historyNodeRunId;
  service.replayPendingTurnIndexOnSubscribe = replayPendingOnSubscribe;
  addTearDown(service.dispose);
  // REQ-UI-091 AC 6: `NodeDetailScreen` (a thin `Scaffold`/`AppBar` wrapper
  // that drew the automatic back arrow the milestone disallows) is gone --
  // these tests now mount the embeddable `NodeThreadView` directly, in a
  // plain `Scaffold` with no `AppBar`, the same shape the All threads pane
  // (`RunThreadsPane`) hosts it in.
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: NodeThreadView(
        runId: _runId,
        nodeId: _nodeId,
        monitorService: service,
        initialStatus: initialStatus,
        initialPending: initialPending,
        showTranscript: showTranscript,
      ),
    ),
  ));
  await pumpUntil(
    tester,
    () => find.byKey(NodeThreadView.loadingKey).evaluate().isEmpty,
    description: 'node detail screen loaded',
  );
  return service;
}

bool _inputVisible() =>
    find.byKey(NodeThreadView.inputAreaKey).evaluate().isNotEmpty;

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('REQ-UI-050 unified node thread screen', () {
    testWidgets(
      'TC-001: single-column thread; no two-panel split or interleaved toggle '
      '(AC-001)',
      (tester) async {
        await _pumpScreen(tester);
        // No input controls while running.
        expect(_inputVisible(), isFalse);
        // REQ-UI-091 AC 6: no pushed-route `AppBar` means no automatic back
        // arrow, mirroring the milestone's no-back-arrow exit criterion.
        expect(find.byType(BackButton), findsNothing);
      },
    );

    testWidgets(
      'TC-002: read-only output log while running; chunks append live (AC-002)',
      (tester) async {
        final service = await _pumpScreen(tester);

        service.pushOutput('line one\n');
        await tester.pump();
        service.pushOutput('line two\n');
        await tester.pump();

        expect(find.byKey(NodeThreadView.outputBlockKey), findsOneWidget);
        expect(find.textContaining('line one'), findsOneWidget);
        expect(find.textContaining('line two'), findsOneWidget);
        expect(_inputVisible(), isFalse);
      },
    );

    testWidgets(
      'TC-003: hitl_needed transition loads prompt and shows a single '
      'submit-and-resume control for a plain question — no Accept (AC-003, '
      'AC-021, arch-006)',
      (tester) async {
        final service = await _pumpScreen(tester);
        service.pushOutput('working...\n');
        await tester.pump();

        service.pushPending(0);
        service.pushState(DagNodeState.hitlNeeded);
        await tester.pump();
        service.pushPromptChunk('Please confirm the plan.');
        await tester.pump();

        expect(service.fetchPromptCalls, isNotEmpty);
        expect(find.byKey(NodeThreadView.promptBlockKey), findsOneWidget);
        expect(find.textContaining('Please confirm the plan.'), findsOneWidget);
        expect(find.textContaining('working...'), findsOneWidget);
        expect(_inputVisible(), isTrue);
        expect(find.byKey(NodeThreadView.inputFieldKey), findsOneWidget);
        // Input request (no draft under review): a single submit control, never
        // the artifact-approval Accept — pressing it must resume, not dead-end.
        expect(find.byKey(NodeThreadView.sendButtonKey), findsOneWidget);
        expect(find.byKey(NodeThreadView.acceptButtonKey), findsNothing);
      },
    );

    testWidgets(
      'TC-004: for a plain question, a single Send persists the reply '
      '(hitl.respond.message) and resolves the turn (hitl.respond.accept) in '
      'one action; controls hide as the run resumes (AC-021, arch-006)',
      (tester) async {
        final service = await _pumpScreen(
          tester,
          initialStatus: NodeRunStatus.hitlNeeded,
          initialPending: _pendingItem,
        );
        service.pushPromptChunk('Reply please.');
        await tester.pump();

        // No draft → input-request mode: only the single submit control.
        expect(find.byKey(NodeThreadView.acceptButtonKey), findsNothing);

        await tester.enterText(
            find.byKey(NodeThreadView.inputFieldKey), 'egypt');
        await tester.tap(find.byKey(NodeThreadView.sendButtonKey));
        await tester.pump();
        await tester.pump();

        // One submit drives both server calls so the engine reads the reply
        // back and the agent resumes — the dead-end this fix removes.
        expect(service.messageCalls, hasLength(1));
        expect(service.messageCalls.single.response, 'egypt');
        expect(service.acceptCalls, hasLength(1));
        expect(find.byKey(NodeThreadView.replyBlockKey), findsOneWidget);
        expect(_inputVisible(), isFalse);
      },
    );

    testWidgets(
      'TC-004b: Ctrl+Enter triggers the active submit control — for a plain '
      'question it submits-and-resumes exactly like tapping Send (AC-022)',
      (tester) async {
        final service = await _pumpScreen(
          tester,
          initialStatus: NodeRunStatus.hitlNeeded,
          initialPending: _pendingItem,
        );
        service.pushPromptChunk('Reply please.');
        await tester.pump();

        await tester.enterText(
            find.byKey(NodeThreadView.inputFieldKey), 'egypt');
        // Ctrl+Enter while the reply field is focused — no button tap.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        await tester.pump();

        // Same submit-and-resume path as the button: persist then resolve.
        expect(service.messageCalls, hasLength(1));
        expect(service.messageCalls.single.response, 'egypt');
        expect(service.acceptCalls, hasLength(1));
        expect(find.byKey(NodeThreadView.replyBlockKey), findsOneWidget);
        expect(_inputVisible(), isFalse);
      },
    );

    testWidgets(
      'TC-005: multi-turn — output resumes with history; a second pause appends '
      '(AC-005)',
      (tester) async {
        final service = await _pumpScreen(
          tester,
          initialStatus: NodeRunStatus.hitlNeeded,
          initialPending: _pendingItem,
        );
        service.pushPromptChunk('First turn?');
        await tester.pump();

        // Each plain question is one submit-and-resume turn (arch-006).
        await tester.enterText(
            find.byKey(NodeThreadView.inputFieldKey), 'turn one reply');
        await tester.tap(find.byKey(NodeThreadView.sendButtonKey));
        await tester.pump();
        await tester.pump();

        expect(service.messageCalls, hasLength(1));
        expect(service.acceptCalls, hasLength(1));

        service.pushState(DagNodeState.running);
        await tester.pump();
        service.pushOutput('resumed output\n');
        await tester.pump();

        expect(find.textContaining('First turn?'), findsOneWidget);
        expect(find.byKey(NodeThreadView.replyBlockKey), findsOneWidget);
        expect(find.textContaining('resumed output'), findsOneWidget);
        expect(_inputVisible(), isFalse);

        // Second pause appends a new prompt + input below the resumed output.
        service.pushPending(1);
        service.pushState(DagNodeState.hitlNeeded);
        await tester.pump();
        service.pushPromptChunk('Second turn?');
        await tester.pump();

        expect(find.textContaining('Second turn?'), findsOneWidget);
        expect(find.byKey(NodeThreadView.promptBlockKey), findsNWidgets(2));
        expect(_inputVisible(), isTrue);
      },
    );

    testWidgets(
      'TC-006: terminal state renders read-only history (AC-006)',
      (tester) async {
        final service = await _pumpScreen(
          tester,
          initialStatus: NodeRunStatus.hitlNeeded,
          initialPending: _pendingItem,
        );
        service.pushPromptChunk('Decide.');
        await tester.pump();
        expect(_inputVisible(), isTrue);

        service.pushState(DagNodeState.completed);
        await tester.pump();

        expect(_inputVisible(), isFalse);
        expect(find.textContaining('Decide.'), findsOneWidget);
      },
    );

    testWidgets(
      'TC-007: draft widget shows when a draft is present, hidden when absent '
      '(AC-007)',
      (tester) async {
        final service = await _pumpScreen(
          tester,
          initialStatus: NodeRunStatus.hitlNeeded,
          initialPending: _pendingItem,
        );
        service.pushPromptChunk('Review the draft.');
        await tester.pump();

        // fetchDraft issued on open; no draft pushed yet → widget hidden.
        expect(service.fetchDraftCalls, isNotEmpty);
        expect(find.byKey(NodeThreadView.draftPanelKey), findsNothing);

        // Draft arrives → widget renders above the input.
        service.pushDraft();
        await tester.pump();
        expect(find.byKey(NodeThreadView.draftPanelKey), findsOneWidget);
      },
    );

    testWidgets(
      'TC-016: opening fresh on a terminal node replays the full conversation '
      'read-only via hitl.history (AC-006 / AC-016)',
      (tester) async {
        // Drawer/monitor open a terminal node with no live pending item and no
        // node_run_id — only the DAG node id and a terminal status. The thread
        // must still render its complete persisted conversation read-only.
        final service = await _pumpScreen(
          tester,
          initialStatus: NodeRunStatus.succeeded,
          history: const [
            NodeThreadTurn(
              turnIndex: 0,
              prompt: 'Confirm the plan?',
              response: 'Approved.',
            ),
            NodeThreadTurn(
              turnIndex: 1,
              prompt: 'Ready to finalise?',
              response: 'Yes, accept.',
            ),
          ],
        );

        // History was requested keyed on the DAG node id.
        expect(service.fetchThreadHistoryCalls, isNotEmpty);
        expect(service.fetchThreadHistoryCalls.single.nodeId, _nodeId);
        // No open turn → no live prompt fetch.
        expect(service.fetchPromptCalls, isEmpty);

        // Both prompts and both replies are present chronologically.
        expect(find.textContaining('Confirm the plan?'), findsOneWidget);
        expect(find.textContaining('Approved.'), findsOneWidget);
        expect(find.textContaining('Ready to finalise?'), findsOneWidget);
        expect(find.textContaining('Yes, accept.'), findsOneWidget);
        expect(find.byKey(NodeThreadView.promptBlockKey), findsNWidgets(2));
        expect(find.byKey(NodeThreadView.replyBlockKey), findsNWidgets(2));

        // Terminal → read-only, no input controls.
        expect(_inputVisible(), isFalse);
      },
    );

    testWidgets(
      'TC-017: opening fresh mid-run replays resolved turns, then live output '
      'appends below the history (AC-016 / AC-005)',
      (tester) async {
        final service = await _pumpScreen(
          tester,
          initialStatus: NodeRunStatus.running,
          history: const [
            NodeThreadTurn(
              turnIndex: 0,
              prompt: 'First gate?',
              response: 'Go ahead.',
            ),
          ],
        );

        // Prior resolved turn rendered read-only on open.
        expect(find.textContaining('First gate?'), findsOneWidget);
        expect(find.textContaining('Go ahead.'), findsOneWidget);
        expect(_inputVisible(), isFalse);

        // Live output that arrives after open appends below the history.
        service.pushOutput('resumed work...\n');
        await tester.pump();
        expect(find.textContaining('resumed work...'), findsOneWidget);
        expect(_inputVisible(), isFalse);
      },
    );

    testWidgets(
      'TC-018: opening fresh on a paused node seeds the open turn prompt from '
      'history without a duplicate hitl.get (AC-016 / AC-003)',
      (tester) async {
        final service = await _pumpScreen(
          tester,
          initialStatus: NodeRunStatus.hitlNeeded,
          initialPending: _pendingItem,
          history: const [
            NodeThreadTurn(
              turnIndex: 0,
              prompt: 'Awaiting your input.',
              response: null,
            ),
          ],
        );

        // Open-turn prompt already present from history → no live prompt fetch,
        // but input controls are active for the open turn.
        expect(find.textContaining('Awaiting your input.'), findsOneWidget);
        expect(service.fetchPromptCalls, isEmpty);
        expect(find.byKey(NodeThreadView.promptBlockKey), findsOneWidget);
        expect(_inputVisible(), isTrue);
      },
    );

    testWidgets(
      'TC-019: drawer-opened paused node (no initialPending) adopts the '
      'node_run_id from history and shows the submit-and-resume control '
      '(AC-003 / AC-021 / AC-016, bug-001, arch-006)',
      (tester) async {
        // The thread-list drawer — the spec\'s primary entry point — opens the
        // unified screen with only initialStatus, never initialPending. A node
        // that is paused when opened this way must still show its input/Accept
        // controls: the controller adopts the server-resolved node_run_id from
        // the hitl.history response rather than waiting for an out-of-band
        // pending push.
        final service = await _pumpScreen(
          tester,
          initialStatus: NodeRunStatus.hitlNeeded,
          initialPending: null,
          historyNodeRunId: _nodeRunId,
          history: const [
            NodeThreadTurn(
              turnIndex: 0,
              prompt: 'Resolved earlier?',
              response: 'Yes.',
            ),
            NodeThreadTurn(
              turnIndex: 1,
              prompt: 'Awaiting your input on the open turn.',
              response: null,
            ),
          ],
        );

        // Open-turn prompt present from history; no duplicate hitl.get fetch.
        expect(find.textContaining('Awaiting your input on the open turn.'),
            findsOneWidget);
        expect(service.fetchPromptCalls, isEmpty);
        // Input controls appear despite initialPending being null — the
        // node_run_id came from history (bug-001 fix). The open turn carries no
        // draft, so it is an input request: a single submit control, no Accept.
        expect(_inputVisible(), isTrue);
        expect(find.byKey(NodeThreadView.inputFieldKey), findsOneWidget);
        expect(find.byKey(NodeThreadView.sendButtonKey), findsOneWidget);
        expect(find.byKey(NodeThreadView.acceptButtonKey), findsNothing);

        // The submit uses the resolved node_run_id and the open turn_index, and
        // both persists the reply and resolves the turn so the run resumes.
        await tester.enterText(
            find.byKey(NodeThreadView.inputFieldKey), 'my reply');
        await tester.tap(find.byKey(NodeThreadView.sendButtonKey));
        await tester.pump();
        await tester.pump();

        expect(service.messageCalls, hasLength(1));
        expect(service.messageCalls.single.nodeRunId, _nodeRunId);
        expect(service.messageCalls.single.turnIndex, 1);
        expect(service.acceptCalls, hasLength(1));
        expect(service.acceptCalls.single.turnIndex, 1);
      },
    );

    testWidgets(
      'TC-020: drawer-opened paused node with no resolvable node_run_id keeps '
      'input hidden (AC-003 negative, bug-001)',
      (tester) async {
        // If the server resolves no node run (history.node_run_id null) the
        // controller must not pretend it can respond — input stays hidden.
        await _pumpScreen(
          tester,
          initialStatus: NodeRunStatus.hitlNeeded,
          initialPending: null,
          historyNodeRunId: null,
          history: const [
            NodeThreadTurn(
              turnIndex: 0,
              prompt: 'Awaiting your input.',
              response: null,
            ),
          ],
        );

        expect(find.textContaining('Awaiting your input.'), findsOneWidget);
        expect(_inputVisible(), isFalse);
      },
    );

    testWidgets(
      'TC-021: a hitl.pending replayed during subscribeRun (before history '
      'resolves) still renders turns in chronological order — history above '
      'the open turn (AC-017, bug-006)',
      (tester) async {
        // Mirrors the reported failure: opening the thread on a paused node
        // replays the open turn during subscribeRun, which lands before the
        // hitl.history response. History must still anchor chronological order.
        const openPending = HitlPendingItem(
          runId: _runId,
          nodeId: _nodeId,
          nodeRunId: _nodeRunId,
          nodeLabel: _nodeId,
          timestamp: '2026-01-01T00:00:00Z',
          turnIndex: 1,
        );
        await _pumpScreen(
          tester,
          initialStatus: NodeRunStatus.hitlNeeded,
          initialPending: openPending,
          replayPendingOnSubscribe: 1,
          history: const [
            NodeThreadTurn(
              turnIndex: 0,
              prompt: 'Where would you like to travel?',
              response: 'Benidorm',
            ),
            NodeThreadTurn(
              turnIndex: 1,
              prompt: 'Great choice, what dates are you thinking of?',
              response: null,
            ),
          ],
        );

        final firstPromptDy =
            tester.getTopLeft(find.textContaining('Where would you')).dy;
        final replyDy =
            tester.getTopLeft(find.textContaining('Benidorm')).dy;
        final openPromptDy =
            tester.getTopLeft(find.textContaining('Great choice')).dy;

        // Chronological: historical prompt, then its reply, then the open turn.
        expect(firstPromptDy, lessThan(replyDy));
        expect(replyDy, lessThan(openPromptDy));
      },
    );

    testWidgets(
      'TC-022: the open turn prompt is fetched via hitl.get exactly once even '
      'when both the initialPending path and a subscribeRun replay fire '
      '(AC-018, bug-007)',
      (tester) async {
        // Both the navigation-supplied initialPending and the replayed pending
        // target the open turn whose history prompt is empty (not yet
        // persisted). Only one hitl.get must be issued — two would interleave
        // chunks into one segment and double the streamed prompt text.
        const openPending = HitlPendingItem(
          runId: _runId,
          nodeId: _nodeId,
          nodeRunId: _nodeRunId,
          nodeLabel: _nodeId,
          timestamp: '2026-01-01T00:00:00Z',
          turnIndex: 1,
        );
        final service = await _pumpScreen(
          tester,
          initialStatus: NodeRunStatus.hitlNeeded,
          initialPending: openPending,
          replayPendingOnSubscribe: 1,
          history: const [
            NodeThreadTurn(
              turnIndex: 0,
              prompt: 'Earlier question?',
              response: 'Earlier answer.',
            ),
            NodeThreadTurn(
              turnIndex: 1,
              prompt: '',
              response: null,
            ),
          ],
        );

        // Exactly one hitl.get for the open turn — the double-fetch guard holds.
        expect(service.fetchPromptCalls, hasLength(1));
        expect(service.fetchPromptCalls.single.nodeRunId, _nodeRunId);

        // The streamed prompt renders a single time (no doubling).
        service.pushPromptChunk('Great choice, what dates?');
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.textContaining('Great choice, what dates?'), findsOneWidget);
      },
    );

    testWidgets(
      'TC-023: an artifact-approval pause (draft present) keeps Send=iterate and '
      'Accept=approve — Send persists a message without resuming, Accept '
      'resolves the turn (AC-021, arch-006)',
      (tester) async {
        final service = await _pumpScreen(
          tester,
          initialStatus: NodeRunStatus.hitlNeeded,
          initialPending: _pendingItem,
        );
        service.pushPromptChunk('Review the draft.');
        await tester.pump();

        // A draft under review switches the bar to the two-control approval mode.
        service.pushDraft();
        await tester.pump();
        expect(find.byKey(NodeThreadView.draftPanelKey), findsOneWidget);
        expect(find.byKey(NodeThreadView.sendButtonKey), findsOneWidget);
        expect(find.byKey(NodeThreadView.acceptButtonKey), findsOneWidget);

        // Send iterates: the revision request is persisted and the node stays
        // paused (no resume) so the agent can rework the draft.
        await tester.enterText(
            find.byKey(NodeThreadView.inputFieldKey), 'tighten the summary');
        await tester.tap(find.byKey(NodeThreadView.sendButtonKey));
        await tester.pump();
        await tester.pump();

        expect(service.messageCalls, hasLength(1));
        expect(service.messageCalls.single.response, 'tighten the summary');
        expect(service.acceptCalls, isEmpty);
        expect(find.byKey(NodeThreadView.replyBlockKey), findsOneWidget);
        expect(_inputVisible(), isTrue);

        // Accept approves and proceeds: the turn resolves and controls collapse.
        await tester.tap(find.byKey(NodeThreadView.acceptButtonKey));
        await tester.pump();
        await tester.pump();

        expect(service.acceptCalls, hasLength(1));
        expect(_inputVisible(), isFalse);
      },
    );
  });

  // REQ-UI-033 AC-004: the thread's transcript (Output/Thinking segments) is
  // suppressed for interactive **script** nodes -- only the prompt and
  // response controls render. This group exercises the `showTranscript` axis
  // alone (`separateReasoning` left at its default `false` throughout, via
  // `_pumpScreen`'s harness). An actual interactive **agent** node no longer
  // keeps the transcript unconditionally interleaved above the prompt --
  // REQ-PIPELINE-059 AC-003 moved that node shape's reasoning/tool-call
  // output into a separate, toggle-gated panel instead; that behavior is
  // covered in req_ui_033_test.dart's REQ-PIPELINE-059 AC-003 sub-flow and in
  // node_thread_controller_test.dart's "REQ-PIPELINE-059: separate reasoning
  // panel" group.
  group('REQ-UI-033 AC-004: transcript gating by node kind', () {
    testWidgets(
      'showTranscript: true, separateReasoning: false (default): output '
      'renders above the prompt',
      (tester) async {
        final service = await _pumpScreen(tester);
        service.pushOutput('reasoning about the plan...\n');
        await tester.pump();

        service.pushPending(0);
        service.pushState(DagNodeState.hitlNeeded);
        await tester.pump();
        service.pushPromptChunk('Please confirm the plan.');
        await tester.pump();

        expect(find.byKey(NodeThreadView.outputBlockKey), findsOneWidget);
        expect(find.textContaining('reasoning about the plan'), findsOneWidget);
        expect(find.byKey(NodeThreadView.promptBlockKey), findsOneWidget);
        expect(_inputVisible(), isTrue);
      },
    );

    testWidgets(
      'script node (showTranscript: false): output is dropped, prompt and '
      'response controls still render',
      (tester) async {
        final service = await _pumpScreen(tester, showTranscript: false);
        // The interactive script's own stdout (e.g. the JSON prompt-request
        // line it wrote before pausing) must never surface as a transcript.
        service.pushOutput('{"prompt": "Where would you like to go?"}\n');
        await tester.pump();

        service.pushPending(0);
        service.pushState(DagNodeState.hitlNeeded);
        await tester.pump();
        service.pushPromptChunk('Where would you like to go?');
        await tester.pump();

        expect(find.byKey(NodeThreadView.outputBlockKey), findsNothing);
        expect(find.byKey(NodeThreadView.thinkingBlockKey), findsNothing);
        expect(find.textContaining('"prompt":'), findsNothing);
        expect(find.byKey(NodeThreadView.promptBlockKey), findsOneWidget);
        expect(find.textContaining('Where would you like to go?'),
            findsOneWidget);
        expect(_inputVisible(), isTrue);
        expect(find.byKey(NodeThreadView.inputFieldKey), findsOneWidget);
      },
    );
  });
}
