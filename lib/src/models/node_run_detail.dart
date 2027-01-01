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

import 'failure_diagnostic.dart';
import 'node_run_scope.dart';
import 'node_usage.dart';

// REQ-UI-036: per-node-run runtime detail surfaced by the monitor detail
// panel's Status Timeline (AC-004) and Resolved Inputs (AC-003) sub-sections.
// Parsed from a `runs.get` node_run entry, which carries the run lifecycle
// timestamps and (folded in server-side) the resolved input values persisted
// under `nodes.<storage_key>.input`.
//
// This model supplies only what the DAG-with-states overlay lacks: the raw
// ISO timestamps (so the timeline can show a full string on hover) and the
// resolved input values. Node-run *duration* and the started/not-started gate
// are sourced from the overlay's server-computed `elapsed_seconds` and
// `node.state` respectively (single source of truth), so this model
// deliberately does NOT re-derive them.
@immutable
class NodeRunDetail {
  const NodeRunDetail({
    required this.status,
    this.startedAt,
    this.endedAt,
    this.resolvedInputs = const {},
    this.failureDiagnostic,
    this.usage = NodeUsage.empty,
    this.servedModel,
    this.invocationCount,
    this.invocations = const [],
    this.nodeIdentity,
    this.nodeRunId,
    this.recoveryOutputs = const [],
  });

  // Node-run status string as recorded server-side (e.g. running / completed /
  // failed). May be null for a node that has not started.
  final String? status;
  // ISO 8601 start / end timestamps (raw, so the UI can show the full string
  // on hover and a human-readable form inline).
  final String? startedAt;
  final String? endedAt;
  // Resolved input parameter values at runtime (param name -> value). Empty
  // when the node has not started or declared no inputs.
  final Map<String, String> resolvedInputs;
  // REQ-PIPELINE-072: the composed failed-node diagnostic (declared
  // input/output contract beside observed values, granted capabilities).
  // Null for a node that has not failed, or a row predating this field.
  final FailureDiagnostic? failureDiagnostic;
  // REQ-PIPELINE-076: per-node-run token usage and reported cost, and the
  // model the node's tool actually served the run with. Both are attempt-
  // scoped like [status]/[failureDiagnostic] -- the server re-emits the full
  // `usage` object (with explicit nulls) on every `runs.get`, so this is
  // never merged across attempts, only replaced. Absent (empty/null) for a
  // node that has not started, has no usage-reporting tool, or predates the
  // fields.
  final NodeUsage usage;
  final String? servedModel;
  // REQ-PIPELINE-082 AC-004: number of `node_run_usage` ledger rows for
  // this node run, and the rows themselves (oldest first) -- lets the
  // detail panel render a per-attempt breakdown alongside the summed
  // [usage] above. Null/empty for a node that has not started, or a row
  // predating these fields.
  final int? invocationCount;
  final List<NodeInvocationUsage> invocations;
  // REQ-SERVER-039: `<pack>:<pipeline>/<node_id>`, the key `node_history.*`
  // queries by. Null for a row predating the column.
  final String? nodeIdentity;
  // REQ-BUG-031: the `node_runs` row's id, which `skill.read` takes with the run
  // id to resolve the node's contract through the pipeline the run recorded.
  final String? nodeRunId;
  // REQ-UI-116: the final output of each Agent Watchdog recovery invocation
  // of a skill-bound watchdog, one per attempt, ordered by attempt. Kept
  // apart from the node's own output. Empty when none was recorded.
  final List<RecoveryOutput> recoveryOutputs;

  factory NodeRunDetail.fromJson(Map<String, dynamic> nodeRun) {
    final started = nodeRun['start_timestamp'] as String?;
    final ended = nodeRun['end_timestamp'] as String?;
    final rawInputs = nodeRun['resolved_inputs'];
    final resolved = <String, String>{};
    if (rawInputs is Map) {
      rawInputs.forEach((key, value) {
        resolved[key.toString()] = value?.toString() ?? '';
      });
    }
    return NodeRunDetail(
      status: nodeRun['status'] as String?,
      startedAt: started,
      endedAt: ended,
      resolvedInputs: Map.unmodifiable(resolved),
      failureDiagnostic: FailureDiagnostic.tryParse(
        nodeRun['failure_diagnostic'],
      ),
      usage: NodeUsage.fromJson(nodeRun['usage'] as Map<String, dynamic>?),
      servedModel: nodeRun['served_model'] as String?,
      invocationCount: (nodeRun['invocation_count'] as num?)?.toInt(),
      invocations: parseNodeInvocations(nodeRun['invocations']),
      nodeIdentity: nodeRun['node_identity'] as String?,
      nodeRunId: nodeRun['id'] as String?,
      recoveryOutputs: parseRecoveryOutputs(nodeRun['recovery_outputs']),
    );
  }
}

// REQ-UI-116: the final output of one watchdog recovery attempt.
@immutable
class RecoveryOutput {
  const RecoveryOutput({required this.attempt, required this.output});

  final int attempt;
  final String output;
}

List<RecoveryOutput> parseRecoveryOutputs(Object? raw) {
  if (raw is! List) {
    return const [];
  }
  return raw
      .whereType<Map<String, dynamic>>()
      .map(
        (entry) => RecoveryOutput(
          attempt: (entry['attempt'] as num?)?.toInt() ?? 1,
          output: entry['output']?.toString() ?? '',
        ),
      )
      .toList(growable: false);
}

// Parse a `runs.get` `run` payload into a map of node id -> NodeRunDetail,
// keyed by BOTH the node_run's short_id and node_id so the monitor (which
// addresses nodes by the DAG short id) resolves a hit regardless of which key
// the engine stored. Mirrors the keying of the node-output parse.
//
// REQ-PIPELINE-030 AC-010 / bug-015: `runs.get` deliberately returns the node
// runs from inside a subpipeline too (AC-008), so a node id present on both
// sides of the boundary appears twice. The payload is ordered by
// start_timestamp and a sub-run starts later, so without the `variable_scope`
// discriminator the sub-run's timeline and Resolved Inputs would overwrite —
// and render under — the invoking pipeline's node of the same id. This map is
// keyed by DAG node id, so it takes only the invoking pipeline's own rows.
Map<String, NodeRunDetail> parseNodeRunDetails(Map<String, dynamic> run) {
  final nodeRuns = run['node_runs'];
  final details = <String, NodeRunDetail>{};
  if (nodeRuns is! List) {
    return details;
  }
  final runId = run['id'] as String?;
  for (final entry in nodeRuns) {
    if (entry is! Map<String, dynamic>) {
      continue;
    }
    // A payload with no run id cannot classify; keep every row rather than
    // dropping nodes the detail pane needs.
    if (runId != null && !jsonBelongsToRunScope(entry, runId)) {
      continue;
    }
    final detail = NodeRunDetail.fromJson(entry);
    final shortId = entry['short_id'] as String?;
    final nodeId = entry['node_id'] as String?;
    if (shortId != null && shortId.isNotEmpty) {
      details[shortId] = detail;
    }
    if (nodeId != null && nodeId.isNotEmpty) {
      details[nodeId] = detail;
    }
  }
  return details;
}

// REQ-PIPELINE-076: the run-level `usage_total` sibling of `node_runs` on a
// `runs.get` `run` payload -- the server's own sum across every node run that
// reported usage, so the client renders it verbatim rather than re-summing
// (a client-side sum would double count a node's usage across replayed
// `runs.get` fetches and drift from the server's authoritative figure). Null
// when the server reports `usage_total: null` (nothing reported by any node,
// or a server build that predates the field) -- distinct from
// [NodeUsage.empty], which is a per-node "not reported" value, not a run-level
// "no total" value.
NodeUsage? parseRunUsageTotal(Map<String, dynamic> run) {
  final raw = run['usage_total'];
  if (raw is! Map<String, dynamic>) {
    return null;
  }
  return NodeUsage.fromJson(raw);
}

// REQ-BUG-031: the node run id of each node run of one `variable_scope` in a
// `runs.get` `run` payload, keyed by DAG node id (under both the short id and
// the storage node id, like [parseNodeRunDetails]). `runs.get` returns the
// node runs of every called pipeline under the invoking run's id, told apart
// only by `variable_scope`, so a drilled-in monitor takes the rows of its own
// scope. A node that ran more than once keeps its latest row (the payload is
// ordered by start time).
Map<String, String> parseNodeRunIdsForScope(
  Map<String, dynamic> run,
  String scope,
) {
  final ids = <String, String>{};
  final nodeRuns = run['node_runs'];
  final runId = run['id'] as String?;
  if (nodeRuns is! List || runId == null) {
    return ids;
  }
  for (final entry in nodeRuns) {
    if (entry is! Map<String, dynamic>) {
      continue;
    }
    final nodeRunId = entry['id'] as String?;
    if (nodeRunId == null ||
        !belongsToExactScope(entry['variable_scope'] as String?, scope, runId)) {
      continue;
    }
    final shortId = entry['short_id'] as String?;
    final nodeId = entry['node_id'] as String?;
    if (shortId != null && shortId.isNotEmpty) {
      ids[shortId] = nodeRunId;
    }
    if (nodeId != null && nodeId.isNotEmpty) {
      ids[nodeId] = nodeRunId;
    }
  }
  return ids;
}
