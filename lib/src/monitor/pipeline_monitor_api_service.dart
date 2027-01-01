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

import 'package:flutter/foundation.dart';

import '../models/chat_message.dart';
import '../models/chat_thread.dart';
import '../models/dag_snapshot.dart';
import '../models/audit_patch.dart';
import '../models/deep_audit.dart';
import '../models/hitl.dart';
import '../models/hitl_draft.dart';
import '../models/incident.dart';
import '../models/node_analytics.dart';
import '../models/node_history.dart';
import '../models/node_interaction_turn.dart';
import '../models/node_output.dart';
import '../models/node_replay.dart';
import '../models/node_run_detail.dart';
import '../models/node_usage.dart';
import '../models/pipeline_audit.dart';
import '../models/pipeline_run.dart';
import '../models/run_audit.dart';
import '../models/run_usage_ledger.dart';

// REQ-UI-036: capability mixin for services that can surface per-node-run
// runtime detail (status timeline + resolved inputs) from `runs.get`. Kept off
// the core [PipelineMonitorApiService] interface so existing lightweight fakes
// need not implement it; the monitor controller feature-detects it and simply
// omits the Resolved Inputs / Status Timeline sub-sections for services that do
// not provide it.
mixin MonitorNodeRunDetailSource {
  Future<Map<String, NodeRunDetail>> getNodeRunDetails(String runId);

  // REQ-BUG-031: the node run id of each node of [scope] (a sub-run's
  // `variable_scope`), keyed by DAG node id. Node runs of a called pipeline are
  // not in [getNodeRunDetails], which takes only the run's own pipeline. A
  // service that cannot tell reports none, and the monitor offers no Open
  // skill for a drilled-in node it cannot name a node run for.
  Future<Map<String, String>> getScopedNodeRunIds(String runId, String scope) async =>
      const {};
}

// REQ-PIPELINE-076: capability mixin for services that can surface the
// server-computed run-level usage total (`usage_total` on `runs.get`). Kept
// off the core interface for the same reason as [MonitorNodeRunDetailSource]:
// the controller feature-detects it and simply omits the run-header usage
// total for services that do not provide it.
mixin MonitorRunUsageSource {
  // Returns the server's own summed usage across every node run of [runId],
  // or null when nothing was reported (or the run is not found).
  Future<NodeUsage?> getRunUsageTotal(String runId);
}

// REQ-PIPELINE-090: capability mixin for services that serve the token-economics
// views -- the run's `runs.usage` ledger (Tokens tab) and one node's
// `runs.interactions` timeline (inspector Interactions tab). Kept off the core
// interface for the same reason as [MonitorRunUsageSource]: the Tokens and
// Interactions surfaces feature-detect it and state that the data is
// unavailable for a service that omits it. Supervision only -- a run never
// depends on these calls.
mixin MonitorTokenEconomicsSource {
  Future<RunUsageLedger> getRunUsageLedger(String runId);

  // [attempt] defaults to the node's latest attempt on the server.
  Future<NodeInteractions> getNodeInteractions(String runId, String nodeId,
      {int? attempt});
}

// REQ-SERVER-039: capability mixin for services that serve the node-centred
// execution history (`node_history.list` / `.get` / `.storage`). Feature-
// detected like [MonitorTokenEconomicsSource]; supervision only.
mixin MonitorNodeHistorySource {
  // [filters] uses the server's filter names (e.g. `status`, `started_after`).
  Future<NodeHistoryPage> listNodeHistory(
    String identity, {
    Map<String, Object> filters = const {},
    String? cursor,
    int? limit,
  });

  Future<NodeExecutionDetail> getNodeExecution(String nodeRunId);

  Future<NodeHistoryStorage> getNodeHistoryStorage();
}

// REQ-UI-112: capability mixin for services that serve node analytics
// (`node_history.analytics` / `.compare`).
// Feature-detected like [MonitorNodeHistorySource]; supervision only.
mixin MonitorNodeAnalyticsSource {
  // [filters] uses the node-history filter names; the aggregate covers exactly
  // the executions the listing returns for the same filters.
  Future<NodeAnalytics> getNodeAnalytics(
    String identity, {
    Map<String, Object> filters = const {},
  });

  // [minSample] null lets the server apply its configured default.
  Future<NodeComparison> compareNodeDefinitions(
    String identity,
    String hashA,
    String hashB, {
    Map<String, Object> filters = const {},
    int? minSample,
  });
}

// REQ-UI-138: capability mixin for services that serve the free pipeline audit
// (`pipeline_audit.get`) of their own pipeline. It reads recorded runs and calls
// no model.
mixin MonitorPipelineAuditSource {
  // Without bounds the newest [lastRuns] finished runs are audited (the
  // server's default when null). With a bound the window selects the runs.
  Future<PipelineAudit> getPipelineAudit({
    int? lastRuns,
    String? startedAfter,
    String? startedBefore,
  });
}

// REQ-UI-138: capability mixin for services that serve the deep audit
// (`deep_audit.plan` / `.approve` / `.get` / `.list`). Planning and reading are
// free.
//
// [approveDeepAudit] is the one call that spends tokens. Only the plan view's
// approve button may call it; `test/deep_audit_approval_gate_test.dart` holds
// that.
mixin MonitorDeepAuditSource {
  // Builds and stores a proposal for [nodes] (node identities). [rejudge]
  // plans a node again although its definition already has verdicts.
  Future<DeepAudit> planDeepAudit({
    required List<String> nodes,
    List<String> rejudge = const [],
    int? lastRuns,
  });

  // Approves the proposal [deepAuditId] without the [drop] nodes, spending up
  // to [capTokens]. When the evidence changed since the plan was built nothing
  // starts and the reply holds a rebuilt proposal.
  Future<DeepAuditApproval> approveDeepAudit(
    String deepAuditId, {
    required List<String> drop,
    required int capTokens,
  });

  Future<DeepAudit> getDeepAudit(String deepAuditId);

  // The pipeline's newest deep audits and standing verdicts, or null when the
  // server has no such call. The caller then falls back on the audits this
  // device knows.
  Future<DeepAuditList?> listDeepAudits() async => null;
}

// REQ-PIPELINE-109: capability mixin for services that turn deep audit findings
// into patches (`audit_patches.plan` / `.approve` / `.get` / `.list`). Planning
// and reading are free.
//
// [approveAuditPatches] is the one call that spends tokens. Only the patch
// plan's approve button may call it; `test/deep_audit_approval_gate_test.dart`
// holds that.
mixin MonitorAuditPatchSource {
  // Builds and stores a proposal to patch the findings [verdictIds].
  Future<AuditPatchPlan> planAuditPatches(
    String deepAuditId, {
    required List<String> verdictIds,
  });

  // Approves the proposal [planId] without the [drop] findings, spending up to
  // [capTokens].
  Future<AuditPatchPlan> approveAuditPatches(
    String planId, {
    required List<String> drop,
    required int capTokens,
  });

  Future<AuditPatchPlan> getAuditPatchPlan(String planId);

  // The patches of a deep audit, or those whose finding rests on an execution
  // of a run, oldest first. Null when the server has no such call.
  Future<List<AuditPatch>?> listAuditPatches({
    String? deepAuditId,
    String? runId,
  });
}

// REQ-PIPELINE-108: capability mixin for services that serve node replay
// (`node_history.replay`, `.replay_comparison.get`, `.replay_comparisons.list`).
// Feature-detected like [MonitorNodeHistorySource] so an older server keeps
// working; the client never validates `samples`, the server owns the limits.
mixin MonitorNodeReplaySource {
  // Launches a replay of [nodeRunId]. [samples] null lets the server apply its
  // default; [patchPrompt] and [patchAssets] build the optional patch overlay.
  // A refusal or an input error throws a [PipelineMonitorApiException] whose
  // message is the server's text.
  Future<NodeReplayLaunch> launchNodeReplay(
    String nodeRunId, {
    int? samples,
    String? patchPrompt,
    Map<String, String>? patchAssets,
  });

  Future<NodeReplayComparison> getReplayComparison(String comparisonId);

  // [hashA] / [hashB] are optional exact filters.
  Future<NodeReplayComparisonList> listReplayComparisons(
    String identity, {
    String? hashA,
    String? hashB,
  });
}

// REQ-BUG-016: capability mixin for services that can look up one run of the
// monitored project. `listRuns` returns the pipeline's newest page only, so a
// run missing from it is either older or not the project's; this tells which.
// Without it the monitor takes the run list as complete.
mixin MonitorRunLookupSource {
  // The run [runId], or null when the project has no such run.
  Future<PipelineRun?> findRun(String runId);
}

// REQ-SERVER-028: capability mixin for services that can surface the server's
// native incident store (`incidents.list` / `incidents.resolve`). Kept off the
// core [PipelineMonitorApiService] interface — mirroring
// [MonitorNodeRunDetailSource] — so existing lightweight fakes need not
// implement it; the monitor controller feature-detects it and simply leaves
// the incident list empty for services that do not provide it.
mixin MonitorIncidentSource {
  // Sends `incidents.list` (optionally scoped to [runId]) and returns the
  // matching incidents.
  Future<List<Incident>> listIncidents({String? runId});

  // Sends `incidents.resolve` for [incidentId] and returns the updated
  // (resolved) incident echoed back by the server.
  Future<Incident> resolveIncident(int incidentId);

  // Server-initiated push emitted when the server first records an incident
  // row (`incident_created` broadcast to all authenticated connections).
  // Defaults to an inert stream so lightweight fakes and the offline demo
  // need not provide one; the WebSocket service overrides it with the live
  // broadcast feed so the monitor can surface incidents recorded after the
  // initial `incidents.list` fetch without a re-selection (bug-004).
  Stream<Incident> get incidentCreated => const Stream<Incident>.empty();
}

// REQ-UI-083 / REQ-SERVER-037: capability mixin for services that can drive a
// run's lifecycle via the server's `runs.cancel`, `runs.pause` and
// `runs.resume`. Restart still re-uses the existing `PipelineLauncherScreen`
// trigger path rather than a dedicated wire call. Kept off the core
// [PipelineMonitorApiService] interface -- mirroring
// [MonitorNodeRunDetailSource] and [MonitorIncidentSource] -- so existing
// lightweight fakes need not implement it; the monitor controller
// feature-detects it and disables the Stop/Pause/Resume controls for a
// service that omits it.
mixin MonitorRunControlSource {
  // Sends `runs.cancel` for [runId] and waits for the server's
  // `runs.cancel_ok` acknowledgement. A run already in a terminal state is a
  // no-op success on the server (it replies `runs.cancel_ok` with the
  // existing status), so callers must treat completion as success
  // regardless of the run's resulting status rather than assuming it is
  // always `cancelled`. On success the server also tears down the pipeline
  // subprocess, resolves every open HITL turn, and pushes
  // `node_run_state_changed` to run subscribers -- the monitor's existing
  // state-change subscriptions already refresh the DAG, so callers must NOT
  // follow this with a manual refetch.
  Future<void> cancelRun(String runId);

  // Sends `runs.pause` for [runId] and waits for `runs.pause_ok`. The server
  // suspends every running node's subprocess and transitions the run to
  // `paused`; the resulting `run_state_changed` push refreshes the monitor,
  // so callers must NOT follow this with a manual refetch.
  Future<void> pauseRun(String runId);

  // Sends `runs.resume` for [runId] and waits for `runs.resume_ok`. The
  // server continues every suspended node's subprocess and transitions the
  // run back to `running`; the resulting `run_state_changed` push refreshes
  // the monitor, so callers must NOT follow this with a manual refetch.
  Future<void> resumeRun(String runId);
}

// REQ-PIPELINE-107: capability mixin for services that surface the run audit.
// The audit rides the same `runs.get` `run` frame the node outputs come
// from, so [getRunAudit] answers from the most recent such frame (the monitor
// always awaits `getNodeOutputs` first), exactly like
// [MonitorNodeRunDetailSource]. [runAuditChanges] carries the
// `run_audit_changed` pushes; the verdicts themselves are re-read with
// `runs.get`. Lightweight fakes omit it and the monitor shows no audit UI.
mixin MonitorRunAuditSource {
  Future<RunAuditSnapshot> getRunAudit(String runId);

  Stream<RunAuditChange> get runAuditChanges => const Stream<RunAuditChange>.empty();
}

// REQ-PIPELINE-123: capability mixin for services that surface the
// `node_run.integration_changed` push. The server decides a recovered node's
// patch integration after the recovering run has ended, which no run-state
// change announces; each event carries the run id whose node outputs (and so
// the integration link) the monitor should re-read. Lightweight fakes omit it.
mixin MonitorIntegrationSource {
  Stream<String> get integrationChangedRunIds => const Stream<String>.empty();
}

// REQ-UI-113: capability mixin for services that can fetch the DAG of one
// sub-run (`runs.dag` with `variable_scope`). Kept off the core interface like
// the other capability mixins so lightweight fakes need not implement it; the
// monitor controller feature-detects it and refuses to step into a
// sub-pipeline for a service that omits it. An unknown scope surfaces as a
// [PipelineMonitorApiException] carrying the server's `scope_not_found` code.
mixin MonitorScopedDagSource {
  Future<DagSnapshot> getScopedDag(String runId, String variableScope);
}

// REQ-UI-113 AC-002: optional capability for resolving a node thread inside a
// sub-pipeline. `hitl.history` with `variable_scope` returns the thread of
// that exact scope's node run instead of the parent-preferred one. The node
// thread controller feature-detects it, as the monitor does for
// [MonitorScopedDagSource].
mixin MonitorScopedThreadSource {
  Future<NodeThreadHistory> fetchScopedThreadHistory(
    String runId,
    String nodeId,
    String variableScope,
  );
}

// Optional capability for knowing whether this account may answer the questions
// of a run (`can_answer` in the `runs_subscribed` reply, REQ-SERVER-013). True
// until the server says otherwise, as for a server that does not tell. It only
// decides which controls to show: the server checks every answer itself.
mixin RunAnswerPermission {
  bool mayAnswerRun(String runId);

  static bool of(PipelineMonitorApiService? service, String runId) =>
      service is! RunAnswerPermission ||
      (service as RunAnswerPermission).mayAnswerRun(runId);
}

// Optional capability for answering a `choice` question with one of its
// options (`hitl.respond.accept` with `selected_choice`, REQ-SERVER-009). The
// node thread offers the options only to a service that has it.
mixin HitlChoiceAnswering {
  Future<void> respondToHitlChoice(
    String runId,
    String nodeRunId,
    String choice, {
    int turnIndex = 0,
  });
}

@immutable
class RunStatusChange {
  const RunStatusChange({
    required this.runId,
    required this.status,
    this.failureReason,
    this.failureKind,
    this.endStatus,
    this.endMessage,
  });

  final String runId;
  final String status;
  // REQ-UI-023 FB-009: populated when the server transitions a run to a
  // terminal failure (`status == 'failed'`) with an explanatory reason —
  // e.g. `config_error: schema validation failed`. Subscribers render this
  // in the monitor view's failure banner so users can distinguish a failed
  // run from one that has not yet started.
  final String? failureReason;
  // REQ-PIPELINE-056: machine-readable classification accompanying
  // `failureReason` (`configuration_error`, `node_failure`, or
  // `subprocess_died`), so the banner can say which kind of failure this was
  // without parsing the message.
  final String? failureKind;
  // REQ-PIPELINE-126 AC-004: the status and message a node ended the run with,
  // present on every broadcast once a node has ended the run.
  final String? endStatus;
  final String? endMessage;
}

typedef MonitorServiceFactory = PipelineMonitorApiService Function(
  String projectId,
  String pipelineId,
);

abstract class PipelineMonitorApiService {
  Future<void> initialize(String projectId, String pipelineId);

  Future<List<PipelineRun>> listRuns();

  Future<DagSnapshot> getDag(String runId);

  Future<Map<String, NodeOutput>> getNodeOutputs(String runId);

  // Triggers a new pipeline run. Sends `trigger_pipeline` over the channel.
  // Stop, pause, and reset are not yet supported by the server.
  Future<void> triggerRun();

  Stream<DagNodeStateChange> get stateChanges;

  Stream<NodeOutputChunk> get outputChunks;

  // Push stream of run-level status transitions for the monitored pipeline.
  // Emits whenever the server broadcasts run_state_changed for any run; the
  // controller filters by selectedRun.id.
  Stream<RunStatusChange> get runStateChanges;

  // HITL bidirectional contract (REQ-SERVER-008).

  // Server-initiated push when the engine surfaces a HITL item.
  Stream<HitlPendingItem> get hitlPending;

  // Ordered chunks of prompt content delivered in response to [fetchPrompt].
  Stream<HitlPromptChunk> get hitlPromptChunks;

  // Sends `hitl.get`; server responds with ordered [HitlPromptChunk] events on
  // [hitlPromptChunks], ending with a chunk where [HitlPromptChunk.isFinal] is true.
  Future<void> fetchPrompt(String runId, String nodeRunId);

  // Sends `hitl.history` and returns the full HITL conversation for the node
  // identified by the DAG [nodeId] within [runId], oldest turn first
  // (REQ-UI-050 AC-016). This is the durable history source the unified thread
  // screen loads on open: it replays every resolved turn (prompt + the human's
  // reply) plus any open turn, so a thread opened on an already-running or
  // terminal node renders its complete conversation read-only. The returned
  // [NodeThreadHistory] also carries the server-resolved `node_run_id` so the
  // controller can drive the open turn's input controls without an out-of-band
  // pending push. Keyed on the DAG node id — not node_run_id — because a thread
  // opened from the drawer on a paused/terminal node has only the node id; the
  // server resolves the node run. The history is empty (and node_run_id null)
  // when the node never produced a HITL turn.
  Future<NodeThreadHistory> fetchThreadHistory(String runId, String nodeId);

  // Sends `hitl.respond.message` with [response] text and waits for the server
  // acknowledgement. The node stays paused; the server persists the message in
  // the node's single thread for the in-progress multi-turn dialogue.
  Future<void> respondToHitlMessage(String runId, String nodeRunId, String response, {int turnIndex = 0});

  // Sends `hitl.respond.accept` and waits for the server acknowledgement.
  // The server resolves the HITL item, transitions the node to running, and
  // broadcasts `node_run_state_changed` to run subscribers.
  Future<void> respondToHitlAccept(String runId, String nodeRunId, {int turnIndex = 0});

  // Sends `hitl.review.decide` and waits for the server acknowledgement
  // (REQ-PIPELINE-051 AC-005/AC-006). Distinct from [respondToHitlAccept]:
  // this drives a `type: review` node's closed approve/reject decision, not
  // a freeform agent-dialogue reply — the two are never the same wire call,
  // matching their distinct UI surfaces. [feedback] is required by the
  // server when [decision] is `'rejected'` (it becomes the input the engine
  // injects into the reviewed producer node's re-run); ignored otherwise.
  // [editedOutput] (REQ-PIPELINE-129) is the reviewer's edited typed output on
  // an approval, sent as `edited_output`; null is a plain approval.
  Future<void> respondToHitlReviewDecide(
    String runId,
    String nodeRunId, {
    required String decision,
    String? feedback,
    Object? editedOutput,
  });

  // Draft output contract (REQ-SERVER-022).

  // Push stream of draft updates for active HITL node runs. Emits both on
  // initial read (`node_run.draft` response to `node_run.draft.get`) and on
  // live agent revisions (`draft_updated` server push). The controller
  // filters by matching [HitlDraft.nodeRunId] to the active
  // [HitlPendingItem].
  Stream<HitlDraft> get draftUpdates;

  // Sends `node_run.draft.get`; server responds with a `node_run.draft` event
  // on [draftUpdates] carrying the current draft (or no event when no draft
  // has been published yet for this run — the placeholder is shown by default).
  Future<void> fetchDraft(String runId, String nodeRunId);

  // The unified node thread (REQ-UI-050) is sourced from the HITL and
  // output-chunk surfaces above: [fetchThreadHistory] (durable conversation
  // replay on open — AC-016), [hitlPending] + [fetchPrompt]/[hitlPromptChunks]
  // (new/open prompts), [outputChunks] (live agent output while the screen is
  // open), [stateChanges]/[runStateChanges] (mode transitions), and
  // [draftUpdates] (draft artifact). The former per-node two-thread protocol
  // (postSideChannelMessage, postAgentMessage, listNodeThreadMessages,
  // threadMessages) was removed with the side-channel concept.

  // Global run-level chat protocol (REQ-UI-039 / REQ-UI-040, contract surface for REQ-SERVER-020).

  // Returns all threads for [runId] with their current unread count for the
  // authenticated user. The global thread is always first; node threads follow
  // sorted by last_activity_at descending. Only threads with at least one
  // message are included.
  Future<List<ChatThread>> listChatThreads(String runId);



  // One-shot fetch of the global thread's message history for [runId].
  // Pass [cursor] > 0 to request only messages whose server id exceeds that
  // value (cursor-based pagination per the TRD chat.get_thread spec).
  // Returns messages in ascending chronological order.
  Future<List<ChatMessage>> getGlobalThread(String runId, {int cursor = 0});

  // Posts a free-form text message to the global thread. Returns the
  // server-assigned message id and creation timestamp on acknowledgement.
  Future<({int id, String createdAt})> postChatMessage(
      String runId, String body);

  // Advances the read marker for the global thread of [runId] to
  // [lastSeenMessageId]. Idempotent — lower values are silently ignored by
  // the server.
  Future<void> markChatRead(
      String runId, String threadKey, int lastSeenMessageId);

  // Push stream of chat_message_posted broadcasts routed over the
  // existing runs.subscribe channel. Subscribers filter by
  // [ChatMessagePosted.runId] and [ChatMessagePosted.threadKind].
  Stream<ChatMessagePosted> get chatMessagePosted;

  // Subscribes the connection to run-scoped events for [runId]. The server
  // only emits node_run_state_changed to run-scope subscribers, so the
  // monitor controller must call this for the selected run to receive
  // live node transitions (a project-scope subscription only delivers
  // run-level lifecycle events).
  Future<void> subscribeRun(String runId);

  // Cancels a prior run-scope subscription. Idempotent on the server.
  Future<void> unsubscribeRun(String runId);

  void dispose();
}

class PipelineMonitorApiException implements Exception {
  PipelineMonitorApiException(this.message, {this.code, this.field});

  final String message;

  // REQ-PIPELINE-108: the server's machine-readable error `code` and, for an
  // input error, the offending `field`; null when the frame carried none.
  final String? code;
  final String? field;

  // REQ-UI-138: the server predates the request type, so the feature is not
  // there rather than broken. The server sends no code for this.
  bool get isUnknownRequest => message.startsWith('Unknown message type');

  @override
  String toString() => 'PipelineMonitorApiException: $message';
}
