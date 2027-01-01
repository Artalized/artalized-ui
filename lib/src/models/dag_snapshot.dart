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

import 'node_overlay.dart';
import 'node_usage.dart';
import 'run_audit.dart';

// Returns the first non-null, non-empty (after trimming) candidate, or an empty
// string when every candidate is null/blank. Used for node label resolution so
// an empty-string field never masks a later, meaningful fallback.
String _firstNonEmpty(List<String?> candidates) {
  for (final candidate in candidates) {
    if (candidate != null && candidate.trim().isNotEmpty) {
      return candidate;
    }
  }
  return '';
}

// REQ-UI-131: a group name as the engine reads it: trimmed, and null (no group)
// for a value that is not a string or is blank.
String? _groupNameOrNull(Object? raw) {
  final name = raw is String ? raw.trim() : '';
  return name.isEmpty ? null : name;
}

// REQ-UI-131: the `groups` object of a `runs.dag` reply,
// `{<name>: {"parent": <name or null>}}`, as group name to parent name. An
// entry with a blank name or without an object value is left out.
Map<String, String?> _parseGroupParents(Object? raw) {
  final parents = <String, String?>{};
  if (raw is Map) {
    for (final MapEntry(:key, :value) in raw.entries) {
      final name = _groupNameOrNull(key);
      if (name != null && value is Map) {
        parents[name] = _groupNameOrNull(value['parent']);
      }
    }
  }
  return parents;
}

enum DagNodeKind {
  start,
  watch,
  agent,
  script,
  agentRouter,
  hitl,
  // Topology constructs (REQ-PIPELINE-012, REQ-PIPELINE-017, REQ-PIPELINE-010).
  // These were previously silently collapsed onto DagNodeKind.agent via the
  // parser fallback, which caused pipelines with fan-out, merge, or nested
  // pipeline nodes to render in the canvas as ordinary agent boxes.
  fanOut,
  merge,
  pipeline,
  // A dedicated human approve/reject gate on a referenced producer node's
  // output (REQ-PIPELINE-051). Distinct from `hitl`: `hitl` collects a
  // launcher-time value, `review` gates a post-execution decision as a
  // visible DAG step, resolved via `hitl.review.decide` rather than
  // `hitl.respond.accept`.
  review,
}

// REQ-UI-033 AC-001: node kinds offered when creating a new node. `hitl` was
// collapsed into `script`/`agent` + `interactive: true` (REQ-PIPELINE-027)
// and must never appear as a creatable kind again, though it remains a valid
// DagNodeKind for rendering legacy runs/pipelines that predate the collapse.
// All new-node entry points (the editor canvas empty-space right-click menu,
// the connected quick-add menu, and the AppBar "+" dialog) share this list so
// they cannot drift out of sync. Lives beside DagNodeKind (not EditorNodeStyle)
// because it is a business rule about which kinds a user may create, not a
// visual-treatment constant.
//
// Order is fixed: agent, script, agent_router, watch, fan_out, merge, pipeline, start.
// The connected quick-add menu presents the kinds in exactly this order.
const creatableDagNodeKinds = [
  DagNodeKind.agent,
  DagNodeKind.script,
  DagNodeKind.agentRouter,
  DagNodeKind.watch,
  DagNodeKind.fanOut,
  DagNodeKind.merge,
  DagNodeKind.pipeline,
  DagNodeKind.start,
  DagNodeKind.review,
];

enum DagNodeState {
  idle,
  running,
  hitlNeeded,
  completed,
  failed,
  paused,
  cancelled,
  // A node that was not executed. Two origins converge on this state:
  //   * REQ-UI-058 bug-009: a logic branch that was not taken — derived
  //     CLIENT-SIDE by the monitor controller for a terminated run's
  //     never-executed nodes.
  //   * REQ-PIPELINE-021: a node pruned by a falsy `when` gate (or a descendant
  //     of one). The engine now emits a real `skipped` node-run status, so this
  //     value DOES arrive from the server and `fromJson` maps it.
  // Rendered as a distinct grayed-out card, not a generic "pending", so a
  // finished run's un-taken branches do not read as stuck.
  skipped,
  // REQ-PIPELINE-112: a RUN-level terminal state, never a node-run state. Every
  // node ran without an error, but the node the pipeline declares as deciding
  // delivery reported that the work did not meet its bar. It rides this enum
  // only because run statuses render through [DagNodeState] (see
  // `runStatusToState`), so run rows, banners and text share one palette.
  incomplete,
  // REQ-UI-114: the node already failed and an Agent Watchdog recovery cycle
  // is working on it (engine node-run status `recovering`). Non-terminal: it is
  // replaced by `completed` (recovered), `failed` or `cancelled`. The attempt
  // counter rides [DagNode.recovery].
  recovering;

  static DagNodeState fromJson(String value) => switch (value) {
        'idle' => DagNodeState.idle,
        'running' => DagNodeState.running,
        // REQ-UI-131: the node's work goes on in a provider batch.
        'waiting_for_batch' => DagNodeState.running,
        'hitl_needed' => DagNodeState.hitlNeeded,
        'completed' => DagNodeState.completed,
        'failed' => DagNodeState.failed,
        'cancelled' => DagNodeState.cancelled,
        'paused' => DagNodeState.paused,
        'skipped' => DagNodeState.skipped,
        'incomplete' => DagNodeState.incomplete,
        'recovering' => DagNodeState.recovering,
        _ => DagNodeState.idle,
      };

  // A terminal node has stopped producing output: its transcript is complete
  // and immutable, so a replayed `node.output_chunk` frame is redundant with
  // the folded `nodeOutputs` transcript and may be dropped. A non-terminal
  // node (idle/running/hitlNeeded/paused) may still stream genuinely-new
  // chunks, which must never be dropped even if a partial transcript exists.
  //
  // This set MUST stay aligned with the server's terminal node-run status set,
  // `_TERMINAL_NODE_RUN_STATUSES` in server/src/run_monitor.py (completed,
  // failed, cancelled, skipped): the server folds output_chunks into the
  // runs.get transcript exactly for those statuses, so the UI must treat
  // exactly those as terminal for the fold/drop invariant to hold. `cancelled`
  // and `skipped` are included here for that reason (the two sets are pinned
  // equivalent by cross-layer regression tests).
  bool get isTerminal =>
      this == DagNodeState.completed ||
      this == DagNodeState.failed ||
      this == DagNodeState.cancelled ||
      this == DagNodeState.skipped;
}

// REQ-UI-114: the Agent Watchdog recovery counter of a node whose state is
// [DagNodeState.recovering], read from the public `recovery` object the server
// puts on `runs.get`, `runs.dag` and `node_run_state_changed`
// (`{"attempt", "max_attempts", "binding"}`). The server keeps the counter after
// recovery ends, so a renderer keys "recovery in progress" on the node's state,
// never on this object alone. Not the REQ-EXTENSION-026 retry attempt.
@immutable
class NodeRecovery {
  const NodeRecovery({
    required this.attempt,
    required this.maxAttempts,
    required this.binding,
  });

  // 1-based recovery attempt now running.
  final int attempt;
  // The pipeline's `watchdog.max_attempts`.
  final int maxAttempts;
  // `skill` or `pipeline`: what the recovery cycle runs.
  final String binding;

  // Null for an absent or non-object value (a node that never entered
  // recovery, or a server build that predates the field).
  static NodeRecovery? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    final attempt = json['attempt'];
    final maxAttempts = json['max_attempts'];
    if (attempt is! num || maxAttempts is! num) {
      return null;
    }
    return NodeRecovery(
      attempt: attempt.toInt(),
      maxAttempts: maxAttempts.toInt(),
      binding: json['binding'] as String? ?? 'skill',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is NodeRecovery &&
      other.attempt == attempt &&
      other.maxAttempts == maxAttempts &&
      other.binding == binding;

  @override
  int get hashCode => Object.hash(attempt, maxAttempts, binding);
}

// REQ-UI-114: the one wording of the recovery counter, shared by the card's
// watchdog marker and the detail panel so the two cannot drift.
String recoveryAttemptText(NodeRecovery recovery) =>
    'attempt ${recovery.attempt} of ${recovery.maxAttempts}';

// REQ-UI-036: type-specific node configuration surfaced by the detail panel's
// Configuration and Source sub-sections. Populated server-side into the DAG
// snapshot node (`config` field). Every field is optional so a node type that
// does not carry a given key simply omits it from the rendered section.
@immutable
class NodeConfig {
  const NodeConfig({
    this.model,
    this.condition,
    this.inputs,
    this.outputs,
    this.contract,
    this.script,
    this.promptFile,
    this.pipelineRef,
    this.hasInlinePrompt = false,
    this.prompt,
  });

  // Agent model (e.g. "sonnet").
  final String? model;
  // Watch-node condition map; the panel reads `condition['type']`.
  final Map<String, dynamic>? condition;
  // Declared `input:` map (param -> ${...} expression).
  final Map<String, dynamic>? inputs;
  // Output routing config (REQ-PIPELINE-020) or typed output schema
  // (REQ-PIPELINE-032); rendered as pretty JSON.
  final Object? outputs;
  // Agent contract / skill file path (Source sub-section link).
  final String? contract;
  // Script file path (Source sub-section link).
  final String? script;
  // REQ-UI-139: an agent's `prompt_file:` address (Source sub-section
  // link). Null when the agent's prompt is inline or contract-bound.
  final String? promptFile;
  // Referenced sub-pipeline name.
  final String? pipelineRef;
  // REQ-PIPELINE-036: agent node with an inline `prompt:` and no contract file.
  final bool hasInlinePrompt;
  // REQ-UI-037: the full inline prompt text, rendered read-only in the
  // detail panel's Configuration section. Null when the node is not an
  // inline-prompt agent (or the payload predates the field).
  final String? prompt;

  bool get isEmpty =>
      model == null &&
      condition == null &&
      inputs == null &&
      outputs == null &&
      contract == null &&
      script == null &&
      promptFile == null &&
      pipelineRef == null &&
      !hasInlinePrompt &&
      prompt == null;

  static const empty = NodeConfig();

  factory NodeConfig.fromJson(Map<String, dynamic> json) {
    final condition = json['condition'];
    final inputs = json['inputs'];
    return NodeConfig(
      model: json['model'] as String?,
      condition: condition is Map<String, dynamic> ? condition : null,
      inputs: inputs is Map<String, dynamic> ? inputs : null,
      outputs: json['outputs'],
      contract: json['contract'] as String?,
      script: json['script'] as String?,
      promptFile: json['prompt_file'] as String?,
      pipelineRef: json['pipeline'] as String?,
      hasInlinePrompt: json['has_inline_prompt'] == true,
      prompt: json['prompt'] as String?,
    );
  }
}

// REQ-BUG-021: one execution of a node inside a fan-out branch -- a `runs.dag`
// node's `item_runs[]` entry. [itemKey] is the branch's index path (for example
// `by_language/1`); [nodeId] is the branch-qualified storage key, the id
// `runs.get` indexes this execution's output and timing by.
@immutable
class DagItemRun {
  const DagItemRun({
    required this.nodeRunId,
    required this.nodeId,
    required this.itemKey,
    required this.state,
    this.failureReason,
    this.elapsedSeconds,
  });

  final String nodeRunId;
  final String nodeId;
  final String itemKey;
  final DagNodeState state;
  final String? failureReason;
  final double? elapsedSeconds;

  factory DagItemRun.fromJson(Map<String, dynamic> json) {
    final rawElapsed = json['elapsed_seconds'];
    return DagItemRun(
      nodeRunId: json['node_run_id'] as String,
      nodeId: (json['node_id'] ?? json['node_run_id']) as String,
      itemKey: json['item_key'] as String,
      state: DagNodeState.fromJson((json['status'] ?? 'idle') as String),
      failureReason: json['failure_reason'] as String?,
      elapsedSeconds: rawElapsed is num ? rawElapsed.toDouble() : null,
    );
  }

  // Most significant first; mirrors the server's `aggregate_item_status` so a
  // live transition and a re-fetched `runs.dag` agree on a node's status.
  static const _aggregatePrecedence = [
    DagNodeState.failed,
    DagNodeState.hitlNeeded,
    DagNodeState.recovering,
    DagNodeState.paused,
    DagNodeState.running,
    DagNodeState.cancelled,
    DagNodeState.completed,
    DagNodeState.skipped,
  ];

  // The run-view status of a node across its items: failed if any item failed,
  // running if any item is running, completed if every executed item
  // completed, skipped only when every item skipped it.
  static DagNodeState aggregateState(List<DagItemRun> runs) {
    final present = {for (final run in runs) run.state};
    for (final state in _aggregatePrecedence) {
      if (present.contains(state)) return state;
    }
    return DagNodeState.idle;
  }

  // Total wall-clock seconds across the executed (non-skipped) items, or null
  // when none carries timing.
  static double? totalElapsedSeconds(List<DagItemRun> runs) {
    double? total;
    for (final run in runs) {
      final elapsed = run.elapsedSeconds;
      if (run.state == DagNodeState.skipped || elapsed == null) continue;
      total = (total ?? 0) + elapsed;
    }
    return total;
  }
}

@immutable
class DagNode {
  const DagNode({
    required this.id,
    required this.label,
    required this.kind,
    required this.state,
    this.config = NodeConfig.empty,
    this.failureReason,
    // REQ-UI-035: Line 2 resource string derived server-side per node type
    // (e.g. script path, contract name, condition type). Null means Line 2
    // renders only the type label without a resource suffix.
    this.resource,
    // REQ-UI-035: elapsed wall-clock seconds for Line 3 runtime status
    // (e.g. "running · 3.1s", "succeeded · 0.8s"). Null when not yet
    // known or not applicable for the current state.
    this.elapsedSeconds,
    // REQ-UI-035: process exit code for failed script nodes; surfaces as
    // "failed · exit <code> · <time>s" on Line 3. Null for non-script
    // nodes and when the exit code was not recorded.
    this.exitCode,
    // Identity of the `node_runs` attempt the three attempt-scoped fields
    // above ([failureReason], [elapsedSeconds], [exitCode]) describe,
    // adopted from the transition that carried it. Null until a transition
    // supplies one: the `runs.dag` snapshot does not carry it, so a freshly
    // fetched node's attempt identity is unknown and `DagSnapshot.withNodeState`
    // falls back to state polarity to detect a new attempt.
    this.nodeRunId,
    // REQ-EXTENSION-026 AC-001: 1-based attempt number of the `node_runs`
    // row this snapshot describes, and the node's declared `retry.max_attempts`
    // (null for a node with no retry). Together they let the monitor render
    // "attempt N of M" instead of collapsing a retried node's history down
    // to its latest attempt. Learned the same way as [nodeRunId]: null until
    // a transition or snapshot supplies one.
    this.attempt,
    this.maxRetries,
    // REQ-UI-053: true when the node is `interactive: true` in the pipeline
    // YAML (type: script or type: agent). Interactive nodes drive dialogue via
    // the engine `human_input` MCP tool and never produce an upstream draft;
    // the UI must suppress the draft panel and remove draft-gated Accept for
    // these nodes.
    this.interactive = false,
    // REQ-PIPELINE-076: attempt-scoped per-node usage/cost and served model,
    // updated live as `node_run_state_changed` frames ride the fields (AC-004)
    // so the compact card indicator ticks up without waiting for completion.
    // Defaults to [NodeUsage.empty] / null for a node that has not started or
    // whose current attempt reported nothing yet.
    this.usage = NodeUsage.empty,
    this.servedModel,
    // REQ-PIPELINE-082 AC-004: number of `node_run_usage` ledger rows
    // appended for this node run so far, and the rows themselves --
    // oldest first -- for the per-attempt breakdown. Both default to "no
    // ledger rows yet" for a node that has not started or whose payload
    // predates the fields.
    this.invocationCount,
    this.invocations = const [],
    // REQ-UI-113: pipeline nodes only. [subRunScopes] lists the
    // `variable_scope` of each sub-run the node started (none before it
    // starts, one when it ran once, one per fan-out branch); [singleSubRunScope]
    // is the single scope when exactly one exists. [subRunUrgency] is the
    // server-computed roll-up over the whole descendant subtree
    // (`waiting_for_input` > `failed` > `running`), null when idle.
    this.subRunScopes = const [],
    this.singleSubRunScope,
    this.subRunUrgency,
    // REQ-UI-138: the latest deep audit verdicts for this node's current
    // definition. Empty for a node no deep audit judged, and once its
    // definition changed.
    this.auditVerdicts = const [],
    // REQ-UI-114: the Agent Watchdog recovery counter; see [NodeRecovery].
    this.recovery,
    // REQ-BUG-021: a node inside a fan-out branch executes once per item; each
    // execution is listed here, and [state] is their aggregate.
    this.itemRuns = const [],
    // REQ-UI-116: the Agent Watchdog repair runs of this node, one per
    // attempt, ordered by attempt. Separate from [subRunScopes].
    this.repairRuns = const [],
    // REQ-UI-119: the project-overlay marker; see [NodeOverlay].
    this.overlay,
    // REQ-UI-131: the name of the group the node belongs to, null for none.
    this.group,
  });

  final String id;
  final String label;
  final DagNodeKind kind;
  final DagNodeState state;
  // REQ-UI-036: type-specific configuration for the detail-panel Configuration
  // and Source sub-sections. Defaults to an empty config for nodes parsed from
  // a payload that predates the `config` field.
  final NodeConfig config;
  // Populated for nodes whose state is `failed`. The engine writes a
  // captured stderr / exception message; surfaces in the monitor detail pane
  // in place of the "No output recorded" empty state. Scoped to the node's
  // CURRENT attempt: `DagSnapshot.withNodeState` replaces it on every
  // transition, so it is never carried over from an earlier attempt.
  final String? failureReason;
  // Node-scoped, NOT attempt-scoped: the Line 2 resource is derived from the
  // pipeline definition (script path, contract name, condition type), so it
  // is identical across attempts and `withNodeState` deliberately leaves it
  // alone.
  final String? resource;
  // Attempt-scoped like [failureReason] -- all three describe the node's
  // CURRENT attempt -- but they do NOT clear together. [failureReason] rides
  // the wire on every transition, so `DagSnapshot.withNodeState` replaces it
  // on every transition. No frame carries these two on every transition
  // today, so they are cleared only by a transition that starts a new
  // attempt or that supplies a value itself; otherwise a replayed
  // transition would wipe the `elapsed_seconds` a `runs.dag` snapshot (or an
  // earlier live transition) already supplied.
  final double? elapsedSeconds;
  // Parsed from `exit_code` on a DAG node and rendered by the node card and
  // the detail pane, but no server path emits the field today, so it is
  // null on every production path. It is kept on the model, and inside the
  // attempt-scoped clearing rule, so those surfaces stay correct once a
  // producer does supply it.
  final int? exitCode;
  final String? nodeRunId;
  // REQ-EXTENSION-026: current attempt number (1-based) and the node's
  // declared retry ceiling. Both null for a node with no `retry:` block.
  //
  // [maxRetries] mirrors the engine's `retry.max_attempts`, which counts
  // ADDITIONAL attempts beyond the first (`artalized_pipeline/models.py`
  // RetryConfig): `max_attempts: 0` is legal and means "run once, never
  // retry". The field is named for that semantics rather than for the wire
  // key, so the total number of attempts a node may make is `maxRetries + 1`.
  final int? attempt;
  final int? maxRetries;
  // REQ-UI-053: true when the pipeline YAML marks this node as
  // `interactive: true`. Interactive nodes never produce a draft.
  final bool interactive;
  // REQ-PIPELINE-076: current-attempt usage/cost and served model. See the
  // constructor doc comment for the attempt-scoping/live-update contract.
  final NodeUsage usage;
  final String? servedModel;
  // REQ-PIPELINE-082 AC-004: see the constructor doc comment.
  final int? invocationCount;
  final List<NodeInvocationUsage> invocations;
  // REQ-UI-113: see the constructor doc comment.
  final List<String> subRunScopes;
  final String? singleSubRunScope;
  final String? subRunUrgency;
  // REQ-UI-138: see the constructor doc comment.
  final List<AuditVerdictMark> auditVerdicts;

  // REQ-UI-138: the badge level of this node -- the worst of its
  // verdicts -- or null when it was not audited.
  AuditBadgeLevel? get auditBadgeLevel =>
      AuditVerdictMark.worstLevel(auditVerdicts);

  // REQ-UI-114: see [NodeRecovery]. Replaced by every live transition.
  final NodeRecovery? recovery;

  // REQ-BUG-021: see the constructor doc comment.
  final List<DagItemRun> itemRuns;

  // REQ-UI-116: see the constructor doc comment.
  final List<DagRepairRun> repairRuns;

  // REQ-UI-119: set when the overlay the run applied changed this node's
  // `mcp_servers`, `instruction_files`, `context_sources` or `tools`; null for
  // every other node. Read-only display data, carried through every copy.
  final NodeOverlay? overlay;

  // REQ-UI-131: the node's group as the pipeline declares it, trimmed. Fixed
  // for the run, so every copy carries it. Its parent, when it has one, is in
  // [DagSnapshot.groups].
  final String? group;

  // REQ-UI-114: true while an Agent Watchdog recovery cycle works on the node.
  bool get isRecovering => state == DagNodeState.recovering;

  // REQ-UI-113: a pipeline node can be stepped into once it has started a
  // sub-run; before that there is no scope to open.
  bool get canOpenSubPipeline =>
      kind == DagNodeKind.pipeline && subRunScopes.isNotEmpty;

  bool get requiresHitl => state == DagNodeState.hitlNeeded;

  // REQ-UI-033 AC-004: only an interactive **agent** node's own output is a
  // transcript worth showing above the prompt. An interactive **script**
  // node's stdout (e.g. its JSON prompt-request line) and a dedicated
  // `hitl`-kind approval gate (no execution of its own) show only the
  // prompt/response turns. Shared by the monitor's inline detail pane
  // (pipeline_monitor_screen.dart) and the thread-list drawer's node-detail
  // navigation (thread_list_drawer.dart) so the two surfaces cannot drift.
  bool get showsTranscript => kind == DagNodeKind.agent;

  // REQ-PIPELINE-059 AC-003: true only for an interactive agent node -- the
  // one case where reasoning/tool-call output must be moved OUT of the
  // interleaved HITL conversation timeline into a separate, gated,
  // de-emphasized panel instead of rendering inline with the prompt/reply
  // bubbles. [showsTranscript] alone would otherwise keep rendering it
  // interleaved for this node (REQ-PIPELINE-058's unconditional behavior);
  // this flag narrows that specifically for the interactive case. A
  // non-interactive agent node keeps the unconditional interleaved log (there
  // is no HITL conversation to separate it from); an interactive **script**
  // node never shows a transcript at all ([showsTranscript] is false), so
  // this is also false there.
  bool get separatesReasoning => kind == DagNodeKind.agent && interactive;

  // The ATTEMPT-SCOPED fields ([failureReason], [elapsedSeconds], [exitCode])
  // are tri-state, following the convention used elsewhere in this package
  // for a nullable field that must be independently clearable: omitting the
  // parameter keeps the current value, while passing a closure applies its
  // result -- including `() => null`, which CLEARS it. A plain nullable
  // parameter cannot express "clear" (it is indistinguishable from "keep"),
  // which would make these fields write-once and let a first attempt's
  // error, exit code or duration survive onto a re-run. [resource] stays a
  // plain nullable parameter because it is node-scoped and never needs
  // clearing.
  DagNode copyWith({
    DagNodeState? state,
    String? Function()? failureReason,
    String? resource,
    double? Function()? elapsedSeconds,
    int? Function()? exitCode,
    // Plain nullable, like [resource]: an attempt identity is only ever
    // learned, never unlearned, so it has no "clear" case. Omitting it (or
    // applying a transition from a server build that does not send one)
    // keeps the last identity the node was told about.
    String? nodeRunId,
    // REQ-EXTENSION-026: plain nullable, like [nodeRunId] -- an attempt
    // number only ever advances, never regresses, within a run.
    int? attempt,
    int? maxRetries,
    // REQ-UI-053: `interactive` is a structural property of the node type
    // and is not expected to change during a run, but is exposed here for
    // API consistency with all other overridable fields.
    bool? interactive,
    NodeConfig? config,
    // REQ-PIPELINE-076: plain nullable, like [nodeRunId] -- usage rides every
    // `node_run_state_changed` frame the server sends for an in-progress or
    // completed attempt (AC-004), so "no new value on this transition" is
    // rare, and this model does not attempt the tri-state
    // clear-on-new-attempt dance [elapsedSeconds]/[exitCode] use: a retried
    // node's card usage is a minor cosmetic carry-over, not a source of the
    // false-completion bugs those two fields guard against.
    NodeUsage? usage,
    String? servedModel,
    // REQ-PIPELINE-082: plain nullable, like [usage] -- a new value only
    // ever arrives when a frame actually carries one (a new ledger row was
    // appended); omitting it keeps the node's current count/list.
    int? invocationCount,
    List<NodeInvocationUsage>? invocations,
    List<String>? subRunScopes,
    String? subRunUrgency,
    // True drops the urgency roll-up (a null [subRunUrgency] means keep).
    bool clearSubRunUrgency = false,
    // REQ-UI-138: replaces the node's deep audit verdicts (an empty list
    // clears them, so a changed definition shows no badge).
    List<AuditVerdictMark>? auditVerdicts,
    // REQ-UI-114: tri-state like [failureReason] -- omitted keeps, a closure
    // replaces (including clearing to null).
    NodeRecovery? Function()? recovery,
    // REQ-BUG-021: replaces the node's per-item executions.
    List<DagItemRun>? itemRuns,
    // REQ-UI-116: replaces the node's repair runs.
    List<DagRepairRun>? repairRuns,
  }) {
    return DagNode(
      id: id,
      label: label,
      kind: kind,
      state: state ?? this.state,
      config: config ?? this.config,
      failureReason:
          failureReason != null ? failureReason() : this.failureReason,
      resource: resource ?? this.resource,
      elapsedSeconds:
          elapsedSeconds != null ? elapsedSeconds() : this.elapsedSeconds,
      exitCode: exitCode != null ? exitCode() : this.exitCode,
      nodeRunId: nodeRunId ?? this.nodeRunId,
      attempt: attempt ?? this.attempt,
      maxRetries: maxRetries ?? this.maxRetries,
      interactive: interactive ?? this.interactive,
      usage: usage ?? this.usage,
      servedModel: servedModel ?? this.servedModel,
      invocationCount: invocationCount ?? this.invocationCount,
      invocations: invocations ?? this.invocations,
      subRunScopes: subRunScopes ?? this.subRunScopes,
      singleSubRunScope: singleSubRunScope,
      subRunUrgency:
          clearSubRunUrgency ? null : (subRunUrgency ?? this.subRunUrgency),
      auditVerdicts: auditVerdicts ?? this.auditVerdicts,
      recovery: recovery != null ? recovery() : this.recovery,
      itemRuns: itemRuns ?? this.itemRuns,
      repairRuns: repairRuns ?? this.repairRuns,
      overlay: overlay,
      group: group,
    );
  }

  factory DagNode.fromJson(Map<String, dynamic> json) {
    final kindStr = (json['kind'] ?? json['type']) as String? ?? 'agent';
    final kind = switch (kindStr) {
      'start' => DagNodeKind.start,
      'watch' => DagNodeKind.watch,
      'agent' => DagNodeKind.agent,
      'script' => DagNodeKind.script,
      // Runs recorded before artalized REQ-PIPELINE-074 removed this type stay readable:
      // it was an LLM call, so it shows as an agent node.
      'script_with_context' => DagNodeKind.agent,
      'agent_router' => DagNodeKind.agentRouter,
      // The name this type had before artalized REQ-PIPELINE-132. Runs
      // recorded under it stay readable, also on a server without the rename.
      'logic' => DagNodeKind.agentRouter,
      'hitl' => DagNodeKind.hitl,
      'fan-out' => DagNodeKind.fanOut,
      'merge' => DagNodeKind.merge,
      'pipeline' => DagNodeKind.pipeline,
      'review' => DagNodeKind.review,
      _ => DagNodeKind.agent,
    };
    final rawElapsed = json['elapsed_seconds'];
    return DagNode(
      id: json['id'] as String,
      // Prefer the configured `label:` for the card title. An empty-string
      // label must not win over `name` (a bare `??` keeps the empty string),
      // so coalesce through the first non-empty candidate before the id
      // fallback — otherwise a node with an empty label renders blank or drops
      // to the id/name generic (REQ-UI-058 AC-004).
      label: _firstNonEmpty([
        json['label'] as String?,
        json['name'] as String?,
        json['id'] as String?,
      ]),
      kind: kind,
      state: DagNodeState.fromJson(
          (json['state'] ?? json['run_state']) as String? ?? 'idle'),
      config: json['config'] is Map<String, dynamic>
          ? NodeConfig.fromJson(json['config'] as Map<String, dynamic>)
          : NodeConfig.empty,
      failureReason: json['failure_reason'] as String?,
      resource: json['resource'] as String?,
      elapsedSeconds: rawElapsed is num ? rawElapsed.toDouble() : null,
      exitCode: json['exit_code'] as int?,
      attempt: json['attempt'] as int?,
      maxRetries: json['max_attempts'] as int?,
      interactive: (json['interactive'] as bool?) ?? false,
      // REQ-PIPELINE-076: `runs.dag` does not carry usage today (it is
      // populated from `runs.get` / live state-change frames instead), but
      // parsing it defensively here means a future producer that does
      // populate it needs no change to this factory.
      usage: NodeUsage.fromJson(json['usage'] as Map<String, dynamic>?),
      servedModel: json['served_model'] as String?,
      // REQ-PIPELINE-082 AC-004: same defensive-parse rationale as `usage`
      // above -- `runs.dag` does not carry these today either.
      invocationCount: (json['invocation_count'] as num?)?.toInt(),
      invocations: parseNodeInvocations(json['invocations']),
      subRunScopes: ((json['sub_run_scopes'] as List<dynamic>?) ?? const [])
          .whereType<String>()
          .toList(growable: false),
      singleSubRunScope: json['variable_scope'] as String?,
      subRunUrgency: json['sub_run_urgency'] as String?,
      recovery: NodeRecovery.fromJson(json['recovery']),
      itemRuns: ((json['item_runs'] as List<dynamic>?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(DagItemRun.fromJson)
          .toList(growable: false),
      repairRuns: ((json['repair_runs'] as List<dynamic>?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(DagRepairRun.fromJson)
          .toList(growable: false),
      overlay: NodeOverlay.tryParse(json['overlay']),
      group: _groupNameOrNull(json['group']),
    );
  }
}

// REQ-UI-116: one Agent Watchdog repair run of a failed node -- a nested run of
// the watchdog's repair pipeline, one per recovery attempt. [scope] is the
// `variable_scope` that opens it; [itemKey] is set when the failed node ran
// inside a fan-out branch.
@immutable
class DagRepairRun {
  const DagRepairRun({
    required this.scope,
    required this.attempt,
    this.itemKey,
    this.urgency,
  });

  final String scope;
  final int attempt;
  final String? itemKey;
  final String? urgency;

  // The scope-bar and breadcrumb label of this repair run.
  String get label => 'Agent Watchdog repair, attempt $attempt';

  factory DagRepairRun.fromJson(Map<String, dynamic> json) {
    return DagRepairRun(
      scope: json['scope'] as String? ?? '',
      attempt: (json['attempt'] as num?)?.toInt() ?? 1,
      itemKey: json['item_key'] as String?,
      urgency: json['urgency'] as String?,
    );
  }
}

// Why the engine orders the target after the source, or, for [retry], sends the
// run back to it (REQ-BUG-041).
enum DagEdgeKind {
  data,
  conditional,
  retry;

  // A server that predates the field sends none, and a later one may add a
  // kind this client does not know: both read as a plain data edge.
  static DagEdgeKind parse(Object? raw) => switch (raw) {
    'conditional' => conditional,
    'retry' => retry,
    _ => data,
  };
}

// A `retry.max_attempts` taken from a pipeline setting: the setting's value for
// the run plus [offset].
@immutable
class RetryBudgetSetting {
  const RetryBudgetSetting({required this.setting, this.offset = 0});

  final String setting;
  final int offset;

  static RetryBudgetSetting? parse(Object? raw) {
    if (raw is! Map) return null;
    final setting = raw['setting'];
    if (setting is! String || setting.isEmpty) return null;
    final offset = raw['offset'];
    return RetryBudgetSetting(
      setting: setting,
      offset: offset is int ? offset : 0,
    );
  }
}

@immutable
class DagEdge {
  const DagEdge({
    required this.source,
    required this.target,
    this.kind = DagEdgeKind.data,
    this.when,
    this.maxAttempts,
    this.maxAttemptsSetting,
  });

  final String source;
  final String target;
  final DagEdgeKind kind;

  // The condition a [DagEdgeKind.conditional] edge fires on, null otherwise.
  final String? when;

  // A [DagEdgeKind.retry] edge's `retry.max_attempts` as declared: the attempts
  // allowed beyond the first, either a number ([maxAttempts]) or a setting
  // ([maxAttemptsSetting]). A budget from a setting has its resolved value for
  // the run on the source node ([DagNode.maxRetries]).
  final int? maxAttempts;
  final RetryBudgetSetting? maxAttemptsSetting;

  bool get isRetry => kind == DagEdgeKind.retry;

  factory DagEdge.fromJson(Map<String, dynamic> json) {
    final when = json['when'];
    final maxAttempts = json['max_attempts'];
    return DagEdge(
      source: json['source'] as String,
      target: json['target'] as String,
      kind: DagEdgeKind.parse(json['kind']),
      when: when is String && when.isNotEmpty ? when : null,
      maxAttempts: maxAttempts is int ? maxAttempts : null,
      maxAttemptsSetting: RetryBudgetSetting.parse(maxAttempts),
    );
  }
}

@immutable
class DagSnapshot {
  const DagSnapshot({
    required this.runId,
    required this.nodes,
    required this.edges,
    this.groups = const {},
  });

  final String runId;
  final List<DagNode> nodes;
  final List<DagEdge> edges;

  // REQ-UI-131: every group of the graph by name, with its parent group's name
  // or null for a top-level group. Empty for a graph without groups. The
  // parents are as declared: a run refused for a parent cycle still shows one.
  final Map<String, String?> groups;

  factory DagSnapshot.fromJson(Map<String, dynamic> json) {
    return DagSnapshot(
      runId: json['run_id'] as String,
      nodes: (json['nodes'] as List<dynamic>)
          .map((n) => DagNode.fromJson(n as Map<String, dynamic>))
          .toList(growable: false),
      edges: (json['edges'] as List<dynamic>)
          .map((e) => DagEdge.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
      groups: _parseGroupParents(json['groups']),
    );
  }

  // The same graph with other node states. Every rebuild of a snapshot goes
  // through here, so a live update cannot drop the edges or the groups.
  DagSnapshot copyWith({List<DagNode>? nodes}) => DagSnapshot(
        runId: runId,
        nodes: nodes ?? this.nodes,
        edges: edges,
        groups: groups,
      );

  // Returns the current state of [nodeId], or null when the snapshot has no
  // such node.
  DagNodeState? stateOf(String nodeId) {
    for (final node in nodes) {
      if (node.id == nodeId) {
        return node.state;
      }
    }
    return null;
  }

  // Applies a live node-state transition.
  //
  // SHARED ATTEMPT-SCOPING POLICY: a state change is authoritative for the
  // attempt it describes, so every attempt-scoped field it carries REPLACES
  // whatever the node currently holds — it is never merged with the previous
  // attempt's value. Without this the fields would be write-once for the life
  // of the snapshot and a re-run of a failed node would render its
  // predecessor's error, exit code and duration as its own — a running node
  // reporting the last attempt's "exit 1".
  //
  // Omitting a field CLEARS it only where the omission is itself meaningful.
  // [failureReason] rides on the wire (see [DagNodeStateChange.failureReason]),
  // so its absence on a transition is authoritative and clears. [exitCode] and
  // [elapsedSeconds] do not always ride the wire — no frame carries them on
  // most transitions — so they are cleared only when the transition starts a
  // NEW attempt (see the body); otherwise a replayed transition would wipe
  // values the `runs.dag` snapshot legitimately supplied. [resource] is exempt
  // entirely: it is node-scoped (derived from the pipeline definition) and
  // identical across attempts.
  //
  // `PipelineMonitorController._subscribeToRunStateChanges` applies the REASON
  // half of this policy to the RUN-level failure reason (a run carries no
  // process details of its own). The two reason sites are one policy expressed
  // twice; change them together or a cleared node reason will sit under a
  // retained run reason in the same detail pane.
  DagSnapshot withNodeState(
    String nodeId,
    DagNodeState newState, {
    String? failureReason,
    int? exitCode,
    double? elapsedSeconds,
    String? nodeRunId,
    int? attempt,
    int? maxRetries,
    // REQ-PIPELINE-076 AC-004: plain nullable -- absent means "this frame
    // reported nothing new", not "clear it". See [DagNode.copyWith].
    NodeUsage? usage,
    String? servedModel,
    // REQ-PIPELINE-082 AC-004: same plain-nullable "keep current value"
    // semantics as [usage].
    int? invocationCount,
    List<NodeInvocationUsage>? invocations,
    // REQ-UI-114: the frame's Agent Watchdog recovery counter. Replaced on
    // every transition, like [failureReason]: the frame is authoritative.
    NodeRecovery? recovery,
  }) {
    // Only a failed attempt has a cause to announce -- or a node under Agent
    // Watchdog recovery, which carries the original failure it is recovering
    // from (REQ-UI-114). A transition to any other state carries none.
    final carriesReason = newState == DagNodeState.failed ||
        newState == DagNodeState.recovering;
    final reasonForNewState = carriesReason ? failureReason : null;
    final updatedNodes = nodes.map((node) {
      if (node.id != nodeId) {
        return node;
      }
      // [exitCode] and [elapsedSeconds] describe a FINISHED attempt, and no
      // wire frame is guaranteed to carry them — a plain `node_run_state_changed`
      // transports run/node id, state, failure_reason and (when the server
      // supplies them) these two, so an unconditional replace on every
      // transition would wipe the `elapsed_seconds` a `runs.dag` snapshot
      // supplied moments earlier every time the run re-polls at the SAME
      // status. So the clear is scoped to an actual new attempt. A replay at
      // the same status, and any transition within one attempt, leaves the
      // fields alone unless the transition supplies its own value. Values the
      // transition DOES carry always win, new attempt or not.
      //
      // The attempt is identified by the `node_run_id` the frame carries, so a
      // second attempt seen only at its terminal status (it started and
      // finished inside one server poll window, with no `running` frame
      // between) still clears. The state-polarity test remains as the
      // fallback for transitions where an identity comparison is impossible:
      // the `runs.dag` snapshot carries no `node_run_id`, so the first live
      // frame after a fetch has nothing to compare against, and older server
      // builds send none at all.
      //
      // The identity rule assumes a frame always describes the node's CURRENT
      // attempt — a frame announcing a superseded one would teach the node a
      // stale identity and make the next frame look like a new attempt,
      // clearing values a later `runs.dag` fetch legitimately supplied for it.
      // The server guarantees this: it collapses a node's `node_runs` rows to
      // its newest attempt before broadcasting, so one node yields one frame
      // per observation, never its attempt history.
      final knownAttemptsDiffer = nodeRunId != null &&
          node.nodeRunId != null &&
          nodeRunId != node.nodeRunId;
      final leftTerminalState = node.state.isTerminal && !newState.isTerminal;
      final startsNewAttempt = knownAttemptsDiffer || leftTerminalState;
      return node.copyWith(
        state: newState,
        failureReason: () => reasonForNewState,
        exitCode: startsNewAttempt || exitCode != null ? () => exitCode : null,
        elapsedSeconds: startsNewAttempt || elapsedSeconds != null
            ? () => elapsedSeconds
            : null,
        nodeRunId: nodeRunId,
        // REQ-EXTENSION-026: the attempt number and the retry ceiling ride
        // the wire like [nodeRunId] (learned, never cleared) -- absence just
        // means this transition's frame predates the fields or the node has
        // no retry.
        attempt: attempt,
        maxRetries: maxRetries,
        usage: usage,
        servedModel: servedModel,
        invocationCount: invocationCount,
        invocations: invocations,
        recovery: () => recovery,
      );
    }).toList(growable: false);
    return copyWith(nodes: updatedNodes);
  }

  // REQ-BUG-021: applies a live transition of ONE fan-out item's execution.
  // A fan-out interior node has a node run per item, so the transition replaces
  // (or adds) that item's entry by node run id and the node's own state,
  // failure reason and elapsed time are re-derived from all of its items --
  // never overwritten by whichever item transitioned last.
  DagSnapshot withItemRun(String nodeId, DagItemRun itemRun) {
    final updatedNodes = nodes
        .map((node) {
          if (node.id != nodeId) {
            return node;
          }
          final known = node.itemRuns.any(
            (r) => r.nodeRunId == itemRun.nodeRunId,
          );
          final itemRuns = known
              ? [
                  for (final existing in node.itemRuns)
                    existing.nodeRunId == itemRun.nodeRunId
                        ? itemRun
                        : existing,
                ]
              : [...node.itemRuns, itemRun];
          final state = DagItemRun.aggregateState(itemRuns);
          final failed = itemRuns
              .where((r) => r.state == DagNodeState.failed)
              .map((r) => r.failureReason)
              .firstOrNull;
          final totalElapsed = DagItemRun.totalElapsedSeconds(itemRuns);
          return node.copyWith(
            state: state,
            failureReason: () => state == DagNodeState.failed ? failed : null,
            elapsedSeconds: () => totalElapsed,
            itemRuns: itemRuns,
          );
        })
        .toList(growable: false);
    return copyWith(nodes: updatedNodes);
  }
}

@immutable
class DagNodeStateChange {
  const DagNodeStateChange({
    required this.runId,
    required this.nodeId,
    required this.state,
    this.nodeRunId,
    this.variableScope,
    this.failureReason,
    this.elapsedSeconds,
    this.exitCode,
    this.attempt,
    this.maxRetries,
    this.usage,
    this.servedModel,
    this.invocationCount,
    this.invocations,
    this.recovery,
    this.itemKey,
    this.storageNodeId,
  });

  final String runId;
  final String nodeId;
  final DagNodeState state;

  // REQ-BUG-021: the fan-out branch the transitioning node run executed for
  // (for example `by_language/1`); null for a node outside any fan-out branch
  // and on a server build that predates the field.
  final String? itemKey;

  // The engine's storage key for the transitioning node run (`node_id` on the
  // wire) -- for a fan-out interior execution the branch-qualified key, which
  // `runs.get` indexes that execution's output and timing by. [nodeId] is the
  // YAML short id instead.
  final String? storageNodeId;

  // REQ-UI-114: the transitioning node run's Agent Watchdog recovery counter,
  // null when it never entered recovery or on a server build without the field.
  final NodeRecovery? recovery;

  // The transitioning node run's id. Lets a consumer that has already resolved
  // which node run it displays (the thread view) match exactly, rather than by
  // the ambiguous DAG node id. Also the attempt identity `DagSnapshot.withNodeState`
  // compares against the node's current identity to tell a new attempt from a
  // replay of the current one.
  final String? nodeRunId;

  // REQ-PIPELINE-030 AC-010: the transitioning node run's variable scope — the
  // boundary-membership discriminator. The server broadcasts state changes for
  // EVERY node run of the run, including those inside a subpipeline (the thread
  // view, the running/overview "current node" rows and `art run` all need
  // them), so `nodeId` alone is ambiguous: a node id may legitimately appear on
  // both sides of the boundary. A consumer that maps this node id back onto a
  // DAG node must gate on `belongsToRunScope`. Null on frames from a server
  // build that predates the tag — treated as the invoking pipeline's own node.
  final String? variableScope;

  // The node run's own failure reason, broadcast with the transition that
  // announces it. Scoped to the attempt [nodeRunId] identifies: absent on a
  // non-`failed` transition, and on the `node.output_chunk`/replay siblings
  // it is null rather than omitted, so `DagSnapshot.withNodeState` always
  // sees an explicit value (or explicit absence) rather than an ambiguous
  // "unspecified".
  final String? failureReason;

  // Attempt-scoped process fields no wire frame carried until this
  // transition began riding them. Null on a server build that predates the
  // fields, or on a transition that has nothing new to report (`withNodeState`
  // then leaves the node's current value alone unless a new attempt begins).
  final double? elapsedSeconds;
  final int? exitCode;
  // REQ-EXTENSION-026: 1-based attempt number this transition describes,
  // and the declaring node's retry ceiling (ADDITIONAL attempts; see
  // [DagNode.maxRetries]). Both null on a server build that predates the
  // fields. The ceiling rides the frame so a monitor attached mid-run can
  // render "attempt N of M" from the first transition it sees instead of
  // waiting for a full `runs.dag` snapshot; when only [attempt] arrives the
  // snapshot remains the ceiling's source and the suffix stays empty until
  // it lands.
  final int? attempt;
  final int? maxRetries;

  // REQ-PIPELINE-076 AC-004: the transitioning attempt's usage/cost and
  // served model. The server broadcasts these on both the running and
  // terminal transitions (its poll-loop dedup cache re-broadcasts a
  // usage-only change on a still-running node), so a running node's usage
  // ticks up here without waiting for completion. Null on a server build
  // that predates the fields, or -- for [usage] -- read as [NodeUsage.empty]
  // by [DagSnapshot.withNodeState] via [DagNode.copyWith]'s "keep current
  // value" semantics when this is itself null.
  final NodeUsage? usage;
  final String? servedModel;

  // REQ-PIPELINE-082 AC-004: the transitioning node run's ledger row count
  // and rows-so-far, riding the same broadcast trigger as [usage] (the
  // server's poll-loop dedup cache re-broadcasts on a new ledger row even
  // without a status change). Null on a server build that predates the
  // fields, or on a transition with no new ledger row -- [DagSnapshot.withNodeState]
  // then leaves the node's current count/list alone.
  final int? invocationCount;
  final List<NodeInvocationUsage>? invocations;

  factory DagNodeStateChange.fromJson(Map<String, dynamic> json) {
    // REQ-PIPELINE-029: the server broadcasts both `node_id` (engine storage
    // key — UUID for nodes with a `uuid:` sibling) and `short_id` (the
    // author-facing alias from the YAML key). The `runs.dag` snapshot keys
    // nodes by short_id, so prefer it for the match in `withNodeState`. Falls
    // back to `node_id` for legacy server builds that omit `short_id` and for
    // nodes whose storage key already IS the short id.
    final rawElapsed = json['elapsed_seconds'];
    return DagNodeStateChange(
      runId: json['run_id'] as String,
      nodeId: (json['short_id'] ?? json['node_id']) as String,
      state: DagNodeState.fromJson(
          (json['state'] ?? json['status'] ?? 'idle') as String),
      nodeRunId: json['node_run_id'] as String?,
      variableScope: json['variable_scope'] as String?,
      failureReason: json['failure_reason'] as String?,
      elapsedSeconds: rawElapsed is num ? rawElapsed.toDouble() : null,
      exitCode: json['exit_code'] as int?,
      attempt: json['attempt'] as int?,
      maxRetries: json['max_attempts'] as int?,
      // A `usage` key present-but-null (server has nothing new) and a key
      // absent entirely (legacy server build) both read as null here --
      // `withNodeState` treats either as "keep the node's current usage".
      // Only an explicit object replaces it.
      usage: json['usage'] is Map<String, dynamic>
          ? NodeUsage.fromJson(json['usage'] as Map<String, dynamic>)
          : null,
      servedModel: json['served_model'] as String?,
      invocationCount: (json['invocation_count'] as num?)?.toInt(),
      // A present-but-non-list value (nothing new) and an absent key
      // (legacy server build) both read as null here, matching `usage`'s
      // "keep current value" contract in `withNodeState`; only a genuine
      // list replaces it.
      invocations: json['invocations'] is List
          ? parseNodeInvocations(json['invocations'])
          : null,
      recovery: NodeRecovery.fromJson(json['recovery']),
      itemKey: json['item_key'] as String?,
      storageNodeId: json['node_id'] as String?,
    );
  }
}

@immutable
class NodeOutputChunk {
  const NodeOutputChunk({
    required this.runId,
    required this.nodeId,
    required this.content,
    this.nodeRunId,
    this.seq,
    this.variableScope,
    this.stream = 'stdout',
  });

  final String runId;
  final String nodeId;
  final String content;

  // The chunk channel's stream discriminator: 'stdout' / 'stderr' carry raw
  // subprocess output, 'headline' carries concise per-node progress lines
  // (not transcript text — the thread controller drops those). Defaults to
  // 'stdout' against server builds that predate the field.
  final String stream;

  // REQ-PIPELINE-030 AC-010: the emitting node run's variable scope — the
  // boundary-membership discriminator. The server broadcasts chunks for EVERY
  // node run of the run, including those inside a subpipeline (a
  // subpipeline-aware view needs that stream), so `nodeId` alone is ambiguous
  // whenever a node id appears on both sides of the boundary. A consumer keying
  // by node id must check this before accumulating (bug-015). Null against a
  // server build predating the tag.
  final String? variableScope;

  // Persistence identity of the chunk (REQ-PIPELINE-058): the executing node
  // run and the per-node-run stream position the engine assigned. The thread
  // controller uses the pair to recognise a live broadcast of a chunk it has
  // already seeded from the persisted `hitl.history` replay and skip it.
  // Null against server builds that predate the tags.
  final String? nodeRunId;
  final int? seq;

  factory NodeOutputChunk.fromJson(Map<String, dynamic> json) {
    return NodeOutputChunk(
      runId: json['run_id'] as String,
      nodeId: json['node_id'] as String,
      content: json['content'] as String,
      nodeRunId: json['node_run_id'] as String?,
      seq: (json['seq'] as num?)?.toInt(),
      variableScope: json['variable_scope'] as String?,
      stream: json['stream'] as String? ?? 'stdout',
    );
  }
}
