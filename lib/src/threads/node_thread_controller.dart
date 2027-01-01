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

import 'package:flutter/foundation.dart';

import '../models/dag_snapshot.dart';
import '../models/hitl.dart';
import '../models/hitl_draft.dart';
import '../models/node_run_scope.dart';
import '../monitor/pipeline_monitor_api_service.dart';

// Lifecycle status of the node run, as observed by the unified thread screen.
// Mirrors the server's node_run_status values relevant to the thread view
// (REQ-UI-050): the screen renders a read-only output log while `running`,
// shows the interactive HITL controls while `hitlNeeded`, and presents the
// full history read-only on a terminal state.
enum NodeRunStatus { running, hitlNeeded, succeeded, failed }

// One chronological entry in the single node thread. The thread interleaves the
// agent's output log with the HITL conversation turns so the whole node run is
// one scrollable timeline (REQ-UI-050 AC-005).
sealed class ThreadSegment {
  const ThreadSegment();
}

// Prefix marking a `node.output_chunk` that carries the agent's extended-thinking
// (reasoning) content rather than answer text or tool activity. Mirrors the
// engine constant `_THINKING_CHUNK_PREFIX` in pipeline/src/runner.py. Chunks
// bearing it are routed to a distinct [ThinkingSegment] so reasoning renders
// separately from the flat output log (arch-005).
const String nodeThinkingChunkPrefix = '[thinking] ';

// A block of read-only agent output streamed via `node.output_chunk`. Contiguous
// output chunks coalesce into a single block; a new block is started whenever a
// HITL turn is appended, so output that resumes after an accept renders below
// the completed exchange (AC-002, AC-005).
final class OutputSegment extends ThreadSegment {
  OutputSegment(this._buffer);

  final StringBuffer _buffer;

  String get text => _buffer.toString();
  bool get isEmpty => _buffer.isEmpty;

  void append(String chunk) => _buffer.write(chunk);
}

// A block of the agent's extended-thinking (reasoning) output, streamed via
// `node.output_chunk` chunks carrying [nodeThinkingChunkPrefix]. Kept distinct
// from [OutputSegment] so the thread view can render reasoning as a visually
// separate, subdued segment rather than folding it into the flat output log
// alongside answer text and tool activity (arch-005). Contiguous thinking chunks
// coalesce into one block, matching [OutputSegment]'s coalescing behavior.
final class ThinkingSegment extends ThreadSegment {
  ThinkingSegment(this._buffer);

  final StringBuffer _buffer;

  String get text => _buffer.toString();
  bool get isEmpty => _buffer.isEmpty;

  void append(String chunk) => _buffer.write(chunk);
}

// A HITL prompt turn surfaced by the agent (loaded via `hitl.get`). [text] grows
// as `hitl.get_chunk` events arrive for the open turn (AC-003).
final class PromptSegment extends ThreadSegment {
  PromptSegment({required this.turnIndex, String text = ''}) : _buffer = StringBuffer(text);

  final int turnIndex;
  final StringBuffer _buffer;

  String get text => _buffer.toString();

  void append(String chunk) => _buffer.write(chunk);
}

// The human's reply to a prompt, echoed into the thread immediately on send so
// the conversation history reflects what was sent (AC-004, AC-005).
final class ReplySegment extends ThreadSegment {
  const ReplySegment({required this.text, this.author});

  final String text;

  // The name of someone else who replied; null for the user's own reply.
  final String? author;
}

enum NodeThreadLoadState { idle, loading, ready, error }

// Drives the unified node thread screen for a single node run (REQ-UI-050).
//
// The screen is a pushed route that receives only the [PipelineMonitorApiService],
// so this controller owns its own subscriptions rather than reusing the live
// monitor controller. It sources the thread from the surfaces named in AC-009:
//   - `hitl.history` (durable thread replay on open — AC-016) via
//     [PipelineMonitorApiService.fetchThreadHistory]; seeds the full
//     chronological conversation (every resolved turn's prompt + reply) AND
//     the node run's persisted agent output stream (REQ-PIPELINE-058), so a
//     thread opened on an already-running or terminal node renders read-only
//   - `hitl.get` (the open turn's prompt) via [fetchPrompt] / hitlPromptChunks
//   - `node.output_chunk` (live agent output accumulated while open) via
//     outputChunks
//   - `hitl.pending` (new prompts) via hitlPending
// plus node-run state transitions (`node_run_state_changed`) so the view can
// switch between output-log and interactive modes.
class NodeThreadController extends ChangeNotifier {
  NodeThreadController({
    required PipelineMonitorApiService service,
    required this.runId,
    required this.nodeId,
    NodeRunStatus initialStatus = NodeRunStatus.running,
    bool manageSubscription = true,
    bool showTranscript = true,
    bool separateReasoning = false,
    this.variableScope,
  })  : _service = service,
        _status = initialStatus,
        _manageSubscription = manageSubscription,
        _showTranscript = showTranscript,
        _separateReasoning = separateReasoning;

  final PipelineMonitorApiService _service;
  final String runId;
  final String nodeId;

  // REQ-UI-113 AC-002: the sub-run scope this thread belongs to when the
  // monitor is drilled into a sub-pipeline; null for the top-level pipeline.
  // Scopes the history resolution and the membership fallback to that exact
  // scope, so a colliding node id in the parent or a sibling branch never
  // drives the thread.
  final String? variableScope;

  // REQ-UI-033 bug-008: whether NodeThreadView renders this node's
  // Output/Thinking segments at all (false for interactive **script**
  // nodes). The render/hide decision itself still lives in the view (per
  // bug-006) -- this flag only controls how much of the never-rendered data
  // is worth keeping around here. Retaining every chunk unboundedly for a
  // node whose transcript is permanently hidden serves no rendering need and
  // costs an unbounded buffer plus a rebuild-triggering notifyListeners() per
  // chunk; see _onOutputChunk.
  final bool _showTranscript;

  // REQ-PIPELINE-059 AC-003: true for an interactive agent node -- the
  // reasoning/tool-call chunks are still captured (subject to
  // [_showTranscript]) but excluded from [segments], the main interleaved
  // timeline, and surfaced separately via [reasoningSegments] instead. False
  // for every other node shape, where [segments] carries everything exactly
  // as before (REQ-PIPELINE-058's unconditional interleaved behavior is
  // unchanged for a non-interactive agent node).
  final bool _separateReasoning;

  // When false, the controller does not open/close its own run subscription —
  // it reuses an existing one owned by another controller on the same shared
  // service connection (the monitor controller, when this thread view is
  // embedded in the monitor pane). The event streams are broadcast on the
  // shared service, so listening is sufficient. When true (the drawer-pushed
  // standalone screen), the controller manages the subscription itself.
  final bool _manageSubscription;

  NodeThreadLoadState loadState = NodeThreadLoadState.idle;
  String? loadError;

  NodeRunStatus _status;
  NodeRunStatus get status => _status;

  // The chronological thread. Output and HITL turns are appended in arrival
  // order so the screen renders one scrollable timeline.
  final List<ThreadSegment> _segments = [];

  // REQ-PIPELINE-059 AC-003: when [_separateReasoning] is true, the main
  // timeline excludes Output/Thinking segments -- they render in a separate,
  // gated panel via [reasoningSegments] instead of interleaved with the HITL
  // conversation. Otherwise unchanged: every segment in arrival order.
  List<ThreadSegment> get segments => List.unmodifiable(_separateReasoning
      ? _segments.where(_isNotReasoningSegment)
      : _segments);

  // REQ-PIPELINE-059 AC-003/AC-005: the reasoning/tool-call segments held
  // back from [segments] for an interactive agent node, in arrival order --
  // the source for the "Show reasoning" panel. Empty when
  // [_separateReasoning] is false (those segments live in [segments]
  // instead, matching REQ-PIPELINE-058's unconditional behavior) or no
  // reasoning has been emitted for this node run yet.
  List<ThreadSegment> get reasoningSegments => _separateReasoning
      ? List.unmodifiable(_segments.where(_isReasoningSegment))
      : const [];

  // REQ-PIPELINE-059 AC-004: the "Show reasoning" affordance appears only
  // when a streaming-enabled binding actually emitted reasoning/tool-call
  // output for this node run -- never as an empty panel or placeholder.
  bool get hasReasoning => _segments.any(_isReasoningSegment);

  static bool _isReasoningSegment(ThreadSegment segment) =>
      segment is OutputSegment || segment is ThinkingSegment;

  static bool _isNotReasoningSegment(ThreadSegment segment) =>
      !_isReasoningSegment(segment);

  // The current draft artifact for the open HITL turn, or null when none has
  // been published. Rendered above the input area; hidden when null (AC-007).
  HitlDraft? _draft;
  HitlDraft? get draft => _draft;

  // The per-run execution id required by hitl.get / hitl.respond. Captured from
  // the hitl.pending push (or the initial pending item passed in). Deliberately
  // only set while a turn is OPEN — `isAwaitingInput` derives from it.
  String? _nodeRunId;

  // ==========================================================================
  // Inbound event routing (REQ-PIPELINE-030 AC-010)
  // ==========================================================================
  //
  // This controller is addressed by DAG NODE id, but a node id is NOT a unique
  // address within a run: a subpipeline's node runs are recorded under the
  // INVOKING run's id, so the same id legitimately names a row on either side
  // of the boundary. Every run-scope push is broadcast for every node run of
  // the run, the subpipeline's included. Matching an inbound event on
  // `(runId, nodeId)` alone therefore lets the other side of a collision drive
  // this thread.
  //
  // bug-015/017/018/022 were four instances of ONE defect: the membership rule
  // was re-derived per channel and per phase, so each fix closed the channel it
  // was reported on and left the next one open. There is now exactly one
  // decision and exactly one pre-identity behaviour, and every node-addressed
  // channel is routed through both, in this order:
  //
  //   1. [_addressesThisNode]  — is this event about this thread's (run, node)?
  //   2. [_holdUntilIdentityResolves] — the ONE pre-identity behaviour: hold
  //      the event, replay it in global arrival order once identity settles.
  //   3. [_belongsToThread]    — the ONE membership decision.
  //
  // Channel inventory — every inbound event this controller handles:
  //
  //   | wire event               | addressed by | routing                     |
  //   |--------------------------|--------------|-----------------------------|
  //   | `node_run_state_changed` | DAG node id  | gates 1-3 (_onStateChange)  |
  //   | `hitl.pending`           | DAG node id  | gates 1-3 (_onHitlPending)  |
  //   | `node.output_chunk`      | DAG node id  | gates 1-3 (_onOutputChunk)  |
  //   | `initialPending` arg     | DAG node id  | gates 1+3 (_pendingIsOurs)  |
  //   | `hitl.get_chunk`         | node_run_id  | exact match on [_nodeRunId] |
  //   | `node_run.draft`         | node_run_id  | exact match on [_nodeRunId] |
  //
  // The last two do NOT go through gates 1-3, and cannot: they are not keyed by
  // node id at all. They are unicast answers to a `hitl.get` / draft fetch THIS
  // controller issued, addressed by the exact per-run execution id — and
  // [_nodeRunId] is only ever assigned from an event that already passed the
  // membership decision (or from the server's own authoritative `hitl.history`
  // resolution), so an exact match against it IS membership, already decided.
  // In the pre-identity window [_nodeRunId] is null, so they are DROPPED rather
  // than held: no fetch of ours can be outstanding yet, so such an event is
  // another controller's answer on the shared connection, and replaying it
  // later would splice a foreign prompt into this thread. `runStateChanges` and
  // `chatMessagePosted` are run-scope, not node-addressed, and this controller
  // does not subscribe to them at all.

  // The node run this thread displays. Resolved from the `hitl.history`
  // response (the server applies the same parent-preferred, sub-fallback rule
  // every per-node action uses); a `hitl.pending` event may supply it
  // provisionally when history could not (see [_adoptPending]).
  //
  // Once known, an event's `node_run_id` identifies this thread's own row
  // exactly — the boundary predicate expressed against an id we hold. It is
  // correct for all three node shapes: a parent-only node, a node existing only
  // inside a subpipeline (its events are sub-scoped and are still ours —
  // bug-013's shape), and a node id colliding across the boundary (the other
  // side is rejected).
  String? _threadNodeRunId;

  // Events that arrived before [_threadNodeRunId] could be resolved, held back
  // in ONE queue so global arrival order across all channels is preserved
  // (bug-018/bug-022). Each entry re-invokes its own handler; by then the
  // window is closed, so the event falls straight through to [_belongsToThread]
  // and is decided exactly as a live event is.
  //
  // The window is not a race, it is the wire order of every standalone thread
  // open: the server sends `runs_subscribed` first and only then replays the
  // run's node-run states, output chunks and pending HITL items, so
  // `subscribeRun`'s continuation — which issues `hitl.history` — runs before a
  // single replayed frame lands. Deciding those events early is what produced
  // bug-018 (the `belongsToRunScope` fallback drops every sub-scoped one and
  // nothing re-reads them) and bug-022 (a colliding subpipeline's replayed
  // `hitl.pending` binds the thread to the wrong row before any status frame
  // has been applied). Holding them removes the window instead of moving it —
  // reordering the calls could not, since a live event broadcast during the
  // history round trip falls in it just the same and the embedded pane does not
  // own the subscription at all.
  final List<void Function()> _deferredEvents = [];

  // Closed by [_releaseDeferredEvents] once the identity round trip has
  // finished, whether or not it yielded an id: a legacy server that omits
  // `node_run_id` from the history response must release the events to the
  // `belongsToRunScope` fallback, not strand them in the queue.
  bool _identityResolutionSettled = false;

  // Defensive bound on the hold-back queue. The window spans one round trip,
  // so this is unreachable in practice; the oldest events are dropped first,
  // which for state changes keeps the newest (and therefore the effective)
  // transition.
  static const int _maxDeferredEvents = 512;

  // turn_index of the currently open HITL turn, echoed back on respond.
  int _turnIndex = 0;

  // Identity of the persisted output stream seeded from the `hitl.history`
  // replay: the node run it belongs to and the highest chunk seq seeded. A
  // live `node.output_chunk` for the same node run with a seq at or below the
  // high-water mark is a re-delivery of a chunk already on screen (the poll
  // loop can broadcast a chunk that the history response already carried) and
  // is dropped in [_onOutputChunk].
  String? _seededChunkNodeRunId;
  int _seededChunkMaxSeq = -1;

  // turn_index for which the open turn's prompt fetch (`hitl.get`) has already
  // been issued. Guards against issuing a second streaming fetch for the same
  // turn: two concurrent fetches interleave their chunks into one PromptSegment
  // and double the text (bug-007). Tracked by index (not a bool reset per turn)
  // so a redundant `_adoptPending` during initialize cannot clear it.
  int? _promptFetchedTurnIndex;

  bool _isSending = false;
  bool get isSending => _isSending;

  bool _isAccepting = false;
  bool get isAccepting => _isAccepting;

  // REQ-PIPELINE-051 AC-006: non-null exactly when the open turn is a
  // `review` node's decision, not a plain agent question — the discriminator
  // the view uses to render the distinct approve/reject surface instead of
  // the ordinary reply/accept controls.
  ReviewPromptContent? _reviewContent;
  ReviewPromptContent? get reviewContent => _reviewContent;

  // The review block `hitl.history` carried for the still-open turn, kept so
  // adopting that same turn's pending item (which resets the per-turn state)
  // restores it instead of dropping it.
  NodeThreadTurn? _historyOpenReviewTurn;

  // The options offered per turn index, from history or the live prompt. Keyed
  // by turn so a later turn never inherits an earlier question's options.
  final Map<int, List<HitlChoiceOption>> _choicesByTurn = {};

  // The open turn's options; empty when it is a free-text question or the
  // service cannot send a choice.
  List<HitlChoiceOption> get choices => _service is HitlChoiceAnswering
      ? _choicesByTurn[_turnIndex] ?? const []
      : const [];

  bool _isDecidingReview = false;
  bool get isDecidingReview => _isDecidingReview;

  // Whether this account may answer the agent in this run. A colleague usually
  // may only follow it; the view then shows no reply controls.
  bool get mayAnswer => RunAnswerPermission.of(_service, runId);

  // The user has sent at least one reply for the open turn. Used so a simple
  // gate (no agent draft) can still enable Accept after interaction.
  bool _hasSentMessage = false;
  bool get hasSentMessage => _hasSentMessage;

  String? _sendError;
  String? get sendError => _sendError;

  // True when the screen should show the interactive HITL controls (prompt is
  // open and we have the node-run id needed to respond).
  bool get isAwaitingInput =>
      _status == NodeRunStatus.hitlNeeded && _nodeRunId != null;

  bool get isTerminal =>
      _status == NodeRunStatus.succeeded || _status == NodeRunStatus.failed;

  StreamSubscription<NodeOutputChunk>? _outputSub;
  StreamSubscription<HitlPendingItem>? _hitlPendingSub;
  StreamSubscription<HitlPromptChunk>? _hitlPromptSub;
  StreamSubscription<DagNodeStateChange>? _stateSub;
  StreamSubscription<HitlDraft>? _draftSub;

  // Set by [dispose]. The async paths ([initialize], the send/accept calls)
  // suspend on service round trips; the owning widget can be unmounted while
  // one is in flight (bug-011: the monitor's detail pane is torn down on node
  // deselection or a forced subtree rebuild). Every post-await continuation
  // checks this flag so a controller disposed mid-flight becomes a silent
  // no-op instead of mutating dead state or notifying after dispose.
  bool _disposed = false;

  // Post-dispose notifications are silently dropped rather than tripping
  // ChangeNotifier's debug assertion ("used after being disposed"). The
  // explicit post-await guards below stop the work early; this override is the
  // backstop for any path that still reaches a notify after dispose.
  @override
  void notifyListeners() {
    if (_disposed) {
      return;
    }
    super.notifyListeners();
  }

  Future<void> initialize({HitlPendingItem? initialPending}) async {
    loadState = NodeThreadLoadState.loading;
    loadError = null;
    notifyListeners();

    try {
      _outputSub = _service.outputChunks.listen(_onOutputChunk);
      _hitlPendingSub = _service.hitlPending.listen(_onHitlPending);
      _hitlPromptSub = _service.hitlPromptChunks.listen(_onPromptChunk);
      _stateSub = _service.stateChanges.listen(_onStateChange);
      _draftSub = _service.draftUpdates.listen(_onDraft);

      if (_manageSubscription) {
        await _service.subscribeRun(runId);
        if (_disposed) {
          return;
        }
      }

      // AC-016: reconstruct the durable thread on open so an already-running
      // or terminal node renders its full chronological history read-only —
      // not just events that arrive after the screen opens. The history
      // carries the persisted HITL turns (prompt + the human's reply) AND the
      // node run's persisted agent output stream (REQ-PIPELINE-058 persists
      // every chunk precisely so a reopened run replays it) — see bug-010: an
      // embedded thread shares the monitor's run subscription, so the
      // subscribe-time chunk replay happened before this controller listened
      // and the stream must be seeded from the durable source instead.
      // The response also carries the resolved node_run_id, which
      // `_seedFromHistory` adopts so the controller can drive the open turn's
      // input controls regardless of entry path (bug-001).
      final history = await _fetchHistory();
      if (_disposed) {
        return;
      }
      _seedFromHistory(history);
      // The thread's node run is now as resolved as it will ever be, so the
      // events held back during the round trip can be decided (bug-018).
      // Runs after `_seedFromHistory` so the persisted transcript is in place
      // before the deferred chunks are replayed against its seq high-water
      // mark, and so the released state frames overwrite nothing seeded.
      _releaseDeferredEvents();
      if (_disposed) {
        return;
      }

      // If the node is already paused when the screen opens, adopt the open
      // turn so the input/draft controls appear (AC-003 / AC-007). The prompt
      // text is already present from history; only fetch the live prompt when
      // history did not supply it (e.g. a turn that opened after the snapshot).
      // A live pending push (the monitor path) supplies the open turn's
      // turn_index — but the history-seeded node_run_id already makes a
      // drawer-opened paused node self-sufficient. The item comes from a
      // node-id-keyed map on the shared monitor controller, so it carries the
      // same collision exposure as the push channel and takes the same
      // membership decision (bug-022); a rejected one falls through to the
      // history-driven branch below.
      final pending = initialPending != null && _pendingIsOurs(initialPending)
          ? initialPending
          : null;
      if (pending != null) {
        _adoptPending(pending);
        await _fetchOpenTurnIfMissingPrompt();
      } else if (_status == NodeRunStatus.hitlNeeded) {
        // No live/replayed `hitl.pending` had reached the shared monitor
        // controller yet when this pane mounted (the embedded case has no
        // `initialPending` to adopt), so `_adoptPending` never ran and no
        // PromptSegment container exists for the open turn. Without one,
        // `_onPromptChunk` has nowhere to append the streamed prompt and
        // silently drops every chunk, leaving the pane stuck on "Loading
        // prompt…" until the node is deselected and reselected (bug-007).
        // Create the empty container up front so the fetch below has
        // somewhere to land its chunks.
        _appendPromptTurn(_turnIndex);
        await _fetchOpenTurnIfMissingPrompt();
      }

      loadState = NodeThreadLoadState.ready;
    } catch (error) {
      if (_disposed) {
        return;
      }
      // A failed load never resolves the thread's node run, but the live
      // channels stay subscribed — release what was held back so the fallback
      // predicate can still drive the thread (bug-018).
      _releaseDeferredEvents();
      loadError = error.toString();
      loadState = NodeThreadLoadState.error;
    }
    if (_disposed) {
      return;
    }
    notifyListeners();
  }

  // Seeds the thread with the persisted conversation. Each resolved turn
  // contributes its prompt (agent) and the human's reply; the final turn may
  // still be open (no reply yet), in which case only its prompt is seeded and
  // the live input controls take over once the open turn is adopted.
  //
  // The resolved node_run_id is adopted from the history response so the
  // controller is self-sufficient: a node opened paused from the thread-list
  // drawer (no initialPending) still gets the per-run execution id needed to
  // make `isAwaitingInput` true and to drive `hitl.respond` — it no longer
  // depends on an out-of-band pending replay (bug-001).
  //
  // A live `hitl.pending` event may arrive before the history response resolves
  // (race condition). In that case `_adoptPending` already inserted an empty
  // PromptSegment for the open turn at the front of the list. History is the
  // authoritative chronological record, so the prompt/reply timeline is rebuilt
  // from it in `turn_index` order — guaranteeing historical turns render before
  // the open turn regardless of which path populated the list first (bug-006).
  // Any prompt segment added by the race is reused (preserving its identity and
  // any text) and re-placed in its correct chronological position.
  void _seedFromHistory(NodeThreadHistory history) {
    final turns = history.turns;
    if (turns.isNotEmpty) {
      final existingPrompts = <int, PromptSegment>{};
      // Both read-only agent-output kinds (answer output and reasoning) are
      // carried forward, preserving their relative order (arch-005).
      final carriedOutput = <ThreadSegment>[];
      for (final segment in _segments) {
        if (segment is PromptSegment) {
          existingPrompts[segment.turnIndex] = segment;
        } else if (segment is OutputSegment || segment is ThinkingSegment) {
          carriedOutput.add(segment);
        }
      }
      _segments.clear();
      // A race-inserted open segment (from a live `hitl.pending` that beat
      // this history response) is reused only for the history turn it
      // matches WHEN that turn is itself unresolved (no response) --
      // REQ-BUG-013 AC-006. A history turn that already has a response always
      // gets its own fresh segment: reusing the raced segment there would
      // mistake its still-open identity for a now-resolved turn, letting a
      // pending prompt glue onto an answered one. Any raced segment left over
      // once every turn is resolved is preserved and re-appended after the
      // whole reconstructed conversation.
      PromptSegment? carriedOpenSegment;
      for (final turn in turns) {
        _choicesByTurn[turn.turnIndex] = turn.choices;
        final response = turn.response;
        final hasResponse = response != null && response.isNotEmpty;
        final existing = existingPrompts.remove(turn.turnIndex);
        if (!hasResponse && existing != null) {
          if (existing.text.isEmpty && turn.prompt.isNotEmpty) {
            existing.append(turn.prompt);
          }
          _segments.add(existing);
        } else {
          _segments
              .add(PromptSegment(turnIndex: turn.turnIndex, text: turn.prompt));
          if (existing != null) {
            carriedOpenSegment = existing;
          }
        }
        if (hasResponse) {
          _segments.add(_replyFromHistory(turn, response));
        }
      }
      // An open review turn is answered with approve/reject. Its prompt is
      // already seeded here, so `_fetchOpenTurnIfMissingPrompt` will not
      // re-fetch it and the live chunk's review block would never arrive.
      final openTurn = turns.last;
      final openTurnResponse = openTurn.response;
      final openTurnIsUnanswered =
          openTurnResponse == null || openTurnResponse.isEmpty;
      if (openTurnIsUnanswered && openTurn.reviewContent != null) {
        _historyOpenReviewTurn = openTurn;
        _reviewContent = openTurn.reviewContent;
      }
      // Agent output that arrived live before seeding belongs after the
      // reconstructed conversation. When the history also replays the
      // persisted stream, `_seedPersistedOutput` below rebuilds the transcript
      // from that durable source instead.
      _segments.addAll(carriedOutput);
      if (carriedOpenSegment != null) {
        _segments.add(carriedOpenSegment);
      }
      _turnIndex = turns.last.turnIndex;
    }
    _seedPersistedOutput(history);
    // The thread's identity for event routing, adopted whatever the node-run
    // status is (bug-017) — a terminal node still streams replayed chunks and
    // still needs its own row distinguished from a colliding one.
    //
    // Assigned, not null-coalesced: the server resolved this id with the
    // parent-preferred, sub-fallback rule every per-node action uses, so it
    // OVERRIDES any provisional id a pending item supplied. In the normal flow
    // no event can have set one — the identity window holds them all until
    // after this runs — but the authority is stated here rather than left to
    // depend on that ordering (bug-022).
    final resolved = history.nodeRunId;
    if (resolved != null) {
      _threadNodeRunId = resolved;
    }
    // Only adopt the node_run_id while the node is still awaiting input. On a
    // terminal/running node the id is irrelevant to the (read-only) view, and
    // leaving _nodeRunId null keeps isAwaitingInput correctly false.
    if (_status == NodeRunStatus.hitlNeeded) {
      _nodeRunId ??= history.nodeRunId;
    }
  }

  ReplySegment _replyFromHistory(NodeThreadTurn turn, String response) =>
      ReplySegment(text: response, author: _authorName(turn.answeredBy));

  // Null means the user themselves. Without a recorded author, the answer is
  // theirs only if they may answer at all.
  String? _authorName(AnswerAuthor? author) {
    if (author == null) {
      return mayAnswer ? null : 'Someone else';
    }
    if (author.isYou) {
      return null;
    }
    return author.displayName ??
        (author.isOwner ? 'Server owner' : 'Someone else');
  }

  bool get _isAnswering => _isSending || _isAccepting || _isDecidingReview;

  // A turn that closed without a reply from this controller was answered by
  // someone else, or by the user on another device. The push that closes it
  // does not carry the answer, so read it from the history and put it below its
  // question. Existing segments stay as they are.
  Future<void> _showAnswerGivenElsewhere(int turnIndex) async {
    if (_findPromptSegment(turnIndex) == null) {
      return;
    }
    final NodeThreadHistory history;
    try {
      history = await _fetchHistory();
    } catch (_) {
      // The run goes on; the answer appears when the thread is opened again.
      return;
    }
    if (_disposed) {
      return;
    }
    final turn = history.turns
        .where((candidate) => candidate.turnIndex == turnIndex)
        .lastOrNull;
    final response = turn?.response;
    final prompt = _findPromptSegment(turnIndex);
    if (turn == null ||
        prompt == null ||
        response == null ||
        response.isEmpty ||
        (history.nodeRunId != null && history.nodeRunId != _threadNodeRunId)) {
      return;
    }
    _segments.insert(
      _segments.indexOf(prompt) + 1,
      _replyFromHistory(turn, response),
    );
    notifyListeners();
  }

  // Seeds the persisted agent output stream (REQ-PIPELINE-058) replayed by
  // `hitl.history` into Output/Thinking segments, in seq order, with the same
  // `[thinking] ` prefix routing the live path applies (bug-010).
  //
  // Replace, don't merge: any Output/Thinking segment already in the list came
  // from `node.output_chunk` events delivered before the history response —
  // the subscribe-time replay or early live chunks — and every one of those
  // chunks was persisted before the server built this response, so the fetched
  // list is the superset. Rebuilding from it renders each chunk exactly once.
  // Chunks broadcast after the response carry a higher seq and append live via
  // [_onOutputChunk] (stale re-deliveries are dropped by the seq high-water
  // mark recorded here).
  void _seedPersistedOutput(NodeThreadHistory history) {
    final chunks = history.outputChunks;
    if (!_showTranscript || chunks.isEmpty) {
      return;
    }
    _segments.removeWhere(
        (segment) => segment is OutputSegment || segment is ThinkingSegment);
    for (final chunk in chunks) {
      // Headline chunks are progress metadata, not transcript text — skip
      // them here exactly as the live path does, but still advance the seq
      // high-water mark so a live re-delivery is not double-processed.
      if (chunk.stream != 'headline') {
        _appendTranscriptChunk(chunk.content);
      }
      if (chunk.seq > _seededChunkMaxSeq) {
        _seededChunkMaxSeq = chunk.seq;
      }
    }
    _seededChunkNodeRunId = history.nodeRunId;
  }

  void _adoptPending(HitlPendingItem item) {
    // A node that has already reached a terminal state (succeeded/failed) is not
    // awaiting input. The server can replay a stale `hitl.pending` for a turn
    // that has since resolved (the run-scope subscribe replay races the node's
    // completion). Adopting it would flip a completed node back to `hitlNeeded`,
    // stranding its detail pane on a "Loading prompt…" placeholder with a
    // spurious Send box — the node is done, there is nothing to answer.
    if (isTerminal) {
      return;
    }
    // The server pushes the same open turn again and again. Only a new turn
    // starts clean; a repeat must not wipe the error or the state of an answer
    // that is on its way.
    final isSameOpenTurn = _status == NodeRunStatus.hitlNeeded &&
        _nodeRunId == item.nodeRunId &&
        _turnIndex == item.turnIndex;
    _nodeRunId = item.nodeRunId;
    // Provisional identity only. The item has already passed the membership
    // decision, so when the thread's node run is known this is that same id;
    // the assignment matters only when `hitl.history` could not resolve one (a
    // legacy server), where a pending item that satisfied the
    // `belongsToRunScope` fallback is the best identity available. Never
    // OVERWRITE a resolved id: the server's `hitl.history` resolution is the
    // authority, and bug-022 was exactly an unconditional write here winning
    // over it (which `_seedFromHistory`'s null-coalescing assignment could not
    // then undo).
    _threadNodeRunId ??= item.nodeRunId;
    _turnIndex = item.turnIndex;
    _status = NodeRunStatus.hitlNeeded;
    if (!isSameOpenTurn) {
      _resetTurnState();
    }
    final historyReviewTurn = _historyOpenReviewTurn;
    if (historyReviewTurn != null &&
        historyReviewTurn.turnIndex == item.turnIndex) {
      _reviewContent = historyReviewTurn.reviewContent;
    }
    _appendPromptTurn(item.turnIndex);
  }

  // On open, the prompt for the currently-open turn is usually already present
  // from the history replay, so fetching it again via `hitl.get` would
  // duplicate the text. Only issue the live prompt fetch when history left the
  // open turn's prompt empty; always refresh the draft (history carries no
  // draft artifact).
  Future<void> _fetchOpenTurnIfMissingPrompt() async {
    final nodeRunId = _nodeRunId;
    if (nodeRunId == null || _disposed) {
      return;
    }
    final openPrompt = _currentPromptSegment();
    final alreadyFetched = _promptFetchedTurnIndex == _turnIndex;
    if ((openPrompt == null || openPrompt.text.isEmpty) && !alreadyFetched) {
      _promptFetchedTurnIndex = _turnIndex;
      await _service.fetchPrompt(runId, nodeRunId);
      if (_disposed) {
        return;
      }
    }
    // The server gives the draft only to someone who may answer.
    if (mayAnswer) {
      await _service.fetchDraft(runId, nodeRunId);
    }
  }

  Future<NodeThreadHistory> _fetchHistory() {
    final scope = variableScope;
    final service = _service;
    if (scope != null && service is MonitorScopedThreadSource) {
      return (service as MonitorScopedThreadSource)
          .fetchScopedThreadHistory(runId, nodeId, scope);
    }
    return service.fetchThreadHistory(runId, nodeId);
  }

  // Gate 1 — addressing. Is this event about this thread's (run, node) pair at
  // all? Cheap, exact, and independent of identity resolution.
  bool _addressesThisNode(String eventRunId, String eventNodeId) =>
      eventRunId == runId && eventNodeId == nodeId;

  // Gate 2 — the ONE pre-identity behaviour. While this thread's own node run
  // is unresolved, a node-addressed event cannot be classified (see
  // [_belongsToThread]), so it is held rather than guessed at. [replay]
  // re-invokes the caller's own handler once the window closes; returns true
  // when the event was held and must not be processed yet.
  bool _holdUntilIdentityResolves(void Function() replay) {
    if (_identityResolutionSettled) {
      return false;
    }
    if (_deferredEvents.length >= _maxDeferredEvents) {
      _deferredEvents.removeAt(0);
    }
    _deferredEvents.add(replay);
    return true;
  }

  // Gate 3 — the ONE membership decision: does a node-id-addressed event belong
  // to THIS thread's node run?
  //
  // With the thread's node run resolved, the event's `node_run_id` decides —
  // exact, and correct for all three node shapes (see [_threadNodeRunId]).
  //
  // The `belongsToRunScope` fallback is reached only when the id is still
  // unknown AFTER the identity round trip settled — a legacy server that omits
  // `node_run_id` from the history response — or when the event itself carries
  // no `node_run_id`. It is the documented pre-boundary behaviour: correct for
  // the invoking pipeline's own nodes, and still rejecting the sub side of a
  // collision. It is never applied inside the identity window: gate 2 runs
  // first, which is the whole of bug-018's fix.
  bool _belongsToThread(String? eventNodeRunId, String? eventScope) {
    final threadNodeRunId = _threadNodeRunId;
    if (threadNodeRunId != null && eventNodeRunId != null) {
      return eventNodeRunId == threadNodeRunId;
    }
    final scope = variableScope;
    if (scope != null) {
      return belongsToExactScope(eventScope, scope, runId);
    }
    return belongsToRunScope(eventScope, runId);
  }

  // Gates 1 and 3 applied to a pending item handed in out of band (the monitor
  // pane's `initialPending`, taken from a node-id-keyed map that has the same
  // collision exposure as the push channel). It is offered after the identity
  // round trip, so gate 2 is already closed and does not apply.
  bool _pendingIsOurs(HitlPendingItem item) =>
      _addressesThisNode(item.runId, item.nodeId) &&
      _belongsToThread(item.nodeRunId, item.variableScope);

  // Closes the identity window and re-offers every held-back event to its own
  // handler, in the global arrival order in which the events reached this
  // controller. One queue across all channels is what makes the replayed order
  // the wire order: the server replays node-run states before pending HITL
  // items, so a node that finished before the subscribe lands is already
  // terminal by the time its stale `hitl.pending` is re-offered, and
  // `_adoptPending`'s stranding guard can actually fire (bug-022).
  void _releaseDeferredEvents() {
    if (_identityResolutionSettled) {
      return;
    }
    _identityResolutionSettled = true;
    final held = List<void Function()>.of(_deferredEvents);
    _deferredEvents.clear();
    for (final replay in held) {
      if (_disposed) {
        return;
      }
      replay();
    }
  }

  void _onOutputChunk(NodeOutputChunk chunk) {
    if (!_addressesThisNode(chunk.runId, chunk.nodeId)) {
      return;
    }
    if (_holdUntilIdentityResolves(() => _onOutputChunk(chunk))) {
      return;
    }
    if (!_belongsToThread(chunk.nodeRunId, chunk.variableScope)) {
      return;
    }
    // Headline chunks are per-node progress metadata, not transcript text —
    // rendering them would interleave progress one-liners with the agent's
    // reasoning stream. Clients that want them read the `stream` field; the
    // thread transcript ignores them.
    if (chunk.stream == 'headline') {
      return;
    }
    // bug-017: a non-transcript node (interactive script, AC-004) never
    // renders its Output/Thinking chunks, so drop them outright. Buffering
    // them into a capped hidden segment was write-only state with no consumer.
    if (!_showTranscript) {
      return;
    }
    // A chunk already seeded from the persisted `hitl.history` replay can be
    // re-delivered live (the poll loop broadcasts a persisted chunk it has not
    // seen yet, which the history response may already have carried). Its seq
    // sits at or below the seeded high-water mark for the same node run —
    // rendering it again would duplicate transcript content (bug-010).
    if (chunk.seq != null &&
        chunk.nodeRunId != null &&
        chunk.nodeRunId == _seededChunkNodeRunId &&
        chunk.seq! <= _seededChunkMaxSeq) {
      return;
    }
    _appendTranscriptChunk(chunk.content);
    notifyListeners();
  }

  // Appends one agent output chunk to the transcript. Reasoning chunks
  // (arch-005) carry a marker prefix; route them to a ThinkingSegment with the
  // prefix stripped so reasoning renders distinctly. Contiguous chunks of the
  // same kind coalesce into the trailing segment. Shared by the live
  // `node.output_chunk` path and the persisted-history seeding, so replayed
  // and live chunks render identically.
  void _appendTranscriptChunk(String content) {
    final last = _segments.isEmpty ? null : _segments.last;
    if (content.startsWith(nodeThinkingChunkPrefix)) {
      final reasoning = content.substring(nodeThinkingChunkPrefix.length);
      if (last is ThinkingSegment) {
        last.append(reasoning);
      } else {
        _segments.add(ThinkingSegment(StringBuffer(reasoning)));
      }
    } else if (last is OutputSegment) {
      last.append(content);
    } else {
      _segments.add(OutputSegment(StringBuffer(content)));
    }
  }

  void _onHitlPending(HitlPendingItem item) {
    if (!_addressesThisNode(item.runId, item.nodeId)) {
      return;
    }
    // bug-022: this channel is node-id-addressed exactly like the state and
    // output channels, so it takes the same two gates. Deciding it early let a
    // colliding subpipeline's replayed pending item bind the thread to the sub
    // row before any status frame had been applied — permanently, since
    // `_seedFromHistory` had already run and could not correct it.
    if (_holdUntilIdentityResolves(() => _onHitlPending(item))) {
      return;
    }
    if (!_belongsToThread(item.nodeRunId, item.variableScope)) {
      return;
    }
    final previousTurnIndex = _turnIndex;
    final previousTurnClosedElsewhere = loadState == NodeThreadLoadState.ready &&
        _status == NodeRunStatus.hitlNeeded &&
        previousTurnIndex != item.turnIndex &&
        !_isAnswering;
    _adoptPending(item);
    if (previousTurnClosedElsewhere) {
      unawaited(_showAnswerGivenElsewhere(previousTurnIndex));
    }
    // During the initial load window the post-history flow in `initialize`
    // owns the prompt fetch: it must run only AFTER `hitl.history` resolves so
    // a prompt already present in history is not re-streamed and doubled
    // (bug-006/007). A pending event replayed during `subscribeRun` therefore
    // only adopts here. For a live pause that arrives after load, history
    // cannot contain the brand-new turn, so fetch its prompt now.
    if (loadState == NodeThreadLoadState.ready) {
      unawaited(_fetchOpenTurnIfMissingPrompt());
    }
    notifyListeners();
  }

  // `hitl.get_chunk` — addressed by node_run_id, not node id, so it does not
  // take the node-addressed gates (see the channel inventory above). Matching
  // the exact per-run execution id this controller is driving IS the membership
  // decision: [_nodeRunId] only ever holds a row this thread accepted. Before
  // identity resolves it is null and every chunk is dropped, which is correct —
  // no `hitl.get` of ours can be outstanding, so the chunk answers another
  // controller's fetch on the shared connection and must not be held for later
  // replay into this thread's prompt.
  void _onPromptChunk(HitlPromptChunk chunk) {
    if (chunk.runId != runId || chunk.nodeRunId != _nodeRunId) {
      return;
    }
    final segment = _currentPromptSegment();
    if (segment == null) {
      return;
    }
    segment.append(chunk.content);
    if (chunk.isFinal) {
      _choicesByTurn[_turnIndex] = chunk.choices;
    }
    if (chunk.reviewContent != null) {
      _reviewContent = chunk.reviewContent;
    }
    notifyListeners();
  }

  void _onStateChange(DagNodeStateChange change) {
    if (!_addressesThisNode(change.runId, change.nodeId)) {
      return;
    }
    // The subscribe-time replay puts EVERY frame of an already-progressed node
    // in this window, and this is the thread's only status source, so a frame
    // dropped here is lost for good (bug-018).
    if (_holdUntilIdentityResolves(() => _onStateChange(change))) {
      return;
    }
    // A colliding subpipeline node's transition would otherwise drive the
    // parent thread's mode switch (bug-016/bug-017) — while a sub-only node's
    // transitions must reach the thread that owns them, or it never becomes
    // terminal and the `_adoptPending` stranding guard never fires.
    if (!_belongsToThread(change.nodeRunId, change.variableScope)) {
      return;
    }
    final mapped = _mapState(change.state);
    if (mapped == null) {
      return;
    }
    final turnClosedElsewhere = loadState == NodeThreadLoadState.ready &&
        _status == NodeRunStatus.hitlNeeded &&
        mapped != NodeRunStatus.hitlNeeded &&
        _reviewContent == null &&
        !_isAnswering;
    _applyStatus(mapped);
    if (turnClosedElsewhere) {
      unawaited(_showAnswerGivenElsewhere(_turnIndex));
    }
    notifyListeners();
  }

  // `node_run.draft` — node_run_id-addressed, routed exactly like
  // [_onPromptChunk] and for the same reasons.
  void _onDraft(HitlDraft draft) {
    if (draft.nodeRunId != _nodeRunId) {
      return;
    }
    _draft = draft;
    notifyListeners();
  }

  void _applyStatus(NodeRunStatus next) {
    if (next == _status) {
      return;
    }
    _status = next;
    if (next != NodeRunStatus.hitlNeeded) {
      // Leaving the HITL turn: drop the per-turn input/draft state so resumed
      // output renders read-only below the completed exchange (AC-005/AC-006).
      _draft = null;
      _resetTurnState();
    }
  }

  void _resetTurnState() {
    _isSending = false;
    _isAccepting = false;
    _isDecidingReview = false;
    _hasSentMessage = false;
    _sendError = null;
    _reviewContent = null;
  }

  // A prompt segment followed (skipping read-only output/thinking blocks) by
  // a ReplySegment is resolved -- it has already been answered. A resolved
  // segment must never be reused as the container for an open turn: doing so
  // is exactly how a pending item whose turnIndex collides with an answered
  // history turn (bug-013) glued its prompt chunks onto the wrong segment.
  bool _isResolved(int index) {
    for (var i = index + 1; i < _segments.length; i++) {
      final segment = _segments[i];
      if (segment is ReplySegment) {
        return true;
      }
      if (segment is PromptSegment) {
        return false;
      }
    }
    return false;
  }

  // Scans from the end so the newest matching segment wins when more than one
  // unresolved segment shares a turnIndex (a duplicate can only be the most
  // recently appended one -- see [_appendPromptTurn]). Only an UNRESOLVED
  // segment (see [_isResolved]) is returned; a resolved match is ignored so
  // callers fall through to appending a fresh segment instead.
  PromptSegment? _findPromptSegment(int turnIndex) {
    for (var i = _segments.length - 1; i >= 0; i--) {
      final segment = _segments[i];
      if (segment is PromptSegment && segment.turnIndex == turnIndex && !_isResolved(i)) {
        return segment;
      }
    }
    return null;
  }

  PromptSegment? _currentPromptSegment() => _findPromptSegment(_turnIndex);

  // Appends a fresh, unresolved prompt segment at the END of [_segments] when
  // no unresolved segment for [turnIndex] already exists. Appending at the
  // end (rather than at the colliding index) is what lets a pending turn
  // whose index matches an already-answered history turn still render last.
  void _appendPromptTurn(int turnIndex) {
    final existing = _currentPromptSegment();
    if (existing != null) {
      return;
    }
    _segments.add(PromptSegment(turnIndex: turnIndex));
  }

  // Submits the answer to a plain agent question and resumes the run in one
  // action (arch-006). Used for an input-request pause — a `human_input` turn
  // with no artifact under review (`draft == null`). The human is supplying
  // input the agent lacks; nothing of the agent's is being judged, so the only
  // sane action is submit-then-resume.
  //
  // The reply is first persisted (`hitl.respond.message`) and then the turn is
  // resolved (`hitl.respond.accept`): the accept reads the persisted reply back
  // to build the agent's response and transitions the node to `running`, so the
  // engine's `human_input` tool unblocks. A bare `hitl.respond.message` (the old
  // single "Send") only persisted the reply and left the node paused until the
  // HITL timeout failed the run — the conflation this resolves.
  //
  // The message-send is guarded by [_hasSentMessage] so a retry after a failed
  // accept resumes the already-persisted reply rather than persisting it twice.
  Future<void> submitInputAndResume(String content) async {
    final trimmed = content.trim();
    final nodeRunId = _nodeRunId;
    if (_isSending || _isAccepting || nodeRunId == null) {
      return;
    }
    // Require a non-empty answer on the first submit; on a retry the reply is
    // already persisted, so allow resuming with the field cleared.
    if (!_hasSentMessage && trimmed.isEmpty) {
      return;
    }
    _isSending = true;
    _sendError = null;
    notifyListeners();
    try {
      if (!_hasSentMessage) {
        await _service.respondToHitlMessage(
          runId,
          nodeRunId,
          trimmed,
          turnIndex: _turnIndex,
        );
        if (_disposed) {
          return;
        }
        _segments.add(ReplySegment(text: trimmed));
        _hasSentMessage = true;
      }
      await _service.respondToHitlAccept(runId, nodeRunId, turnIndex: _turnIndex);
      if (_disposed) {
        return;
      }
      // Optimistically leave the HITL turn; the broadcast confirms the new
      // running state. This collapses the input immediately on submit.
      _applyStatus(NodeRunStatus.running);
    } catch (error) {
      if (_disposed) {
        return;
      }
      _sendError = _stringifyError(error);
    } finally {
      if (!_disposed) {
        _isSending = false;
        notifyListeners();
      }
    }
  }

  // Sends a mid-dialogue reply (`hitl.respond.message`). The node stays paused;
  // the reply is echoed into the thread and the input remains active so the
  // user can iterate further. Used for an artifact-approval pause (a draft is
  // under review) where Send means "revise" and Accept means "approve and
  // proceed" (AC-004/AC-005).
  Future<void> sendReply(String content) async {
    final trimmed = content.trim();
    final nodeRunId = _nodeRunId;
    if (trimmed.isEmpty || _isSending || _isAccepting || nodeRunId == null) {
      return;
    }
    _isSending = true;
    _sendError = null;
    notifyListeners();
    try {
      await _service.respondToHitlMessage(
        runId,
        nodeRunId,
        trimmed,
        turnIndex: _turnIndex,
      );
      if (_disposed) {
        return;
      }
      _segments.add(ReplySegment(text: trimmed));
      _hasSentMessage = true;
      // A new draft may have been produced in response — refresh it.
      await _service.fetchDraft(runId, nodeRunId);
    } catch (error) {
      if (_disposed) {
        return;
      }
      _sendError = _stringifyError(error);
    } finally {
      if (!_disposed) {
        _isSending = false;
        notifyListeners();
      }
    }
  }

  // Sends the finalising accept (`hitl.respond.accept`). On success the server
  // resolves the item and transitions the node to `running`; the input controls
  // disappear once the resulting `node_run_state_changed` arrives (AC-004).
  Future<void> accept() async {
    final nodeRunId = _nodeRunId;
    if (_isSending || _isAccepting || nodeRunId == null) {
      return;
    }
    _isAccepting = true;
    _sendError = null;
    notifyListeners();
    try {
      await _service.respondToHitlAccept(runId, nodeRunId, turnIndex: _turnIndex);
      if (_disposed) {
        return;
      }
      // Optimistically leave the HITL turn; the broadcast confirms the new
      // running state. This makes the input collapse immediately on accept.
      _applyStatus(NodeRunStatus.running);
    } catch (error) {
      if (_disposed) {
        return;
      }
      _sendError = _stringifyError(error);
    } finally {
      if (!_disposed) {
        _isAccepting = false;
        notifyListeners();
      }
    }
  }

  // Answers a `choice` question with one of its options and resumes the run in
  // one step, as `artalized runs answer --choice` does.
  Future<void> answerWithChoice(HitlChoiceOption choice) async {
    final nodeRunId = _nodeRunId;
    final service = _service;
    if (service is! HitlChoiceAnswering ||
        _isSending ||
        _isAccepting ||
        nodeRunId == null) {
      return;
    }
    _isSending = true;
    _sendError = null;
    notifyListeners();
    try {
      await (service as HitlChoiceAnswering).respondToHitlChoice(
        runId,
        nodeRunId,
        choice.value,
        turnIndex: _turnIndex,
      );
      if (_disposed) {
        return;
      }
      _segments.add(ReplySegment(text: choice.label));
      _applyStatus(NodeRunStatus.running);
    } catch (error) {
      if (_disposed) {
        return;
      }
      _sendError = _stringifyError(error);
    } finally {
      if (!_disposed) {
        _isSending = false;
        notifyListeners();
      }
    }
  }

  // Submits a `type: review` node's approve/reject decision
  // (`hitl.review.decide`, REQ-PIPELINE-051 AC-005/AC-006). Distinct from
  // [accept]: this is a closed enum decision on someone else's produced
  // output/side-effects, never a freeform reply to the agent's own question,
  // so it drives a dedicated wire call rather than reusing accept/reply.
  // [feedback] is required by the server when [decision] is `'rejected'`.
  // [editedOutput] (REQ-PIPELINE-129) is the reviewer's edited typed output on
  // an approval; null sends a plain approval with no `edited_output`.
  Future<void> decideReview({
    required String decision,
    String? feedback,
    Object? editedOutput,
  }) async {
    final nodeRunId = _nodeRunId;
    if (_isDecidingReview || nodeRunId == null) {
      return;
    }
    _isDecidingReview = true;
    _sendError = null;
    notifyListeners();
    try {
      await _service.respondToHitlReviewDecide(
        runId,
        nodeRunId,
        decision: decision,
        feedback: feedback,
        editedOutput: editedOutput,
      );
      if (_disposed) {
        return;
      }
      // Optimistically leave the HITL turn; the broadcast confirms the new
      // running state — a rejection re-opens a fresh review turn once the
      // producer's re-run completes, which arrives as a new hitl.pending push.
      _applyStatus(NodeRunStatus.running);
    } catch (error) {
      if (_disposed) {
        return;
      }
      _sendError = _stringifyError(error);
    } finally {
      if (!_disposed) {
        _isDecidingReview = false;
        notifyListeners();
      }
    }
  }

  void clearSendError() {
    if (_sendError == null) {
      return;
    }
    _sendError = null;
    notifyListeners();
  }

  static NodeRunStatus? _mapState(DagNodeState state) => switch (state) {
        DagNodeState.running => NodeRunStatus.running,
        DagNodeState.hitlNeeded => NodeRunStatus.hitlNeeded,
        DagNodeState.completed => NodeRunStatus.succeeded,
        DagNodeState.failed => NodeRunStatus.failed,
        _ => null,
      };

  String _stringifyError(Object error) =>
      error is PipelineMonitorApiException ? error.message : error.toString();

  @override
  void dispose() {
    _disposed = true;
    _outputSub?.cancel();
    _hitlPendingSub?.cancel();
    _hitlPromptSub?.cancel();
    _stateSub?.cancel();
    _draftSub?.cancel();
    _deferredEvents.clear();
    if (_manageSubscription) {
      unawaited(_service.unsubscribeRun(runId));
    }
    super.dispose();
  }
}
