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

// REQ-SERVER-028: a persisted failure incident from the server's native
// incident store. Mirrors the wire object returned by `incidents.list` /
// `incidents.resolve` and pushed via `incident_created`.
@immutable
class Incident {
  const Incident({
    required this.id,
    required this.runId,
    required this.pipelineId,
    this.runPipelineId,
    this.nodeId,
    this.nodeType,
    required this.failureReason,
    this.outputDetail,
    required this.severity,
    required this.resolved,
    this.suggestedFix,
    this.attempts,
    this.watchdogNotAttempted,
    this.budgetConsumed,
    required this.occurrenceCount,
    required this.createdAt,
    required this.lastOccurredAt,
  });

  final int id;
  final String runId;
  // The producing engine config's id, which is never a registry pipeline id.
  final String pipelineId;
  // REQ-BUG-016: the registry id of the pipeline the incident's run belongs to,
  // the id `list_pipelines` returns. Null when it is not known.
  final String? runPipelineId;
  // Null for run-level incidents that are not attributed to a single node.
  final String? nodeId;
  final String? nodeType;
  final String failureReason;
  final String? outputDetail;
  final String severity;
  final bool resolved;
  final String? suggestedFix;
  // REQ-UI-115: the Agent Watchdog recovery attempts the engine recorded for
  // this failure; null when no watchdog was involved or the incident predates
  // the field.
  final int? attempts;
  // REQ-UI-115: why an enabled Agent Watchdog did not attempt recovery, derived
  // once on the server; null when it attempted one, when the pipeline has no
  // enabled watchdog, or when the server does not report it.
  final WatchdogNotAttempted? watchdogNotAttempted;
  // REQ-CLI-035: the tokens the Agent Watchdog's recovery attempts measured for
  // this failure; null when it ran no attempt or the spend was not measured, so
  // read it beside `attempts` (two attempts with a null budget is unmeasured
  // spend, not zero spend).
  final int? budgetConsumed;
  // The server deduplicates recurring identical failures into one incident
  // and bumps this counter instead of inserting a new row.
  final int occurrenceCount;
  final String createdAt;
  final String lastOccurredAt;

  /// The id of the run row the incident belongs to. A sub-pipeline's incident is
  /// stored under `<run id>/<scope>`, which names no run of its own.
  String get rootRunId => runId.split('/').first;

  /// The registry id to open the incident's run with.
  String get openPipelineId => runPipelineId ?? pipelineId;

  /// The node to select in [rootRunId]'s own graph, which a sub-pipeline's node
  /// is not part of.
  String? get openNodeId => runId == rootRunId ? nodeId : null;

  factory Incident.fromJson(Map<String, dynamic> json) {
    return Incident(
      id: (json['id'] as num).toInt(),
      runId: json['run_id'] as String,
      pipelineId: json['pipeline_id'] as String,
      runPipelineId: json['run_pipeline_id'] as String?,
      nodeId: json['node_id'] as String?,
      nodeType: json['node_type'] as String?,
      failureReason: json['failure_reason'] as String,
      outputDetail: json['output_detail'] as String?,
      severity: json['severity'] as String,
      resolved: json['resolved'] as bool,
      suggestedFix: json['suggested_fix'] as String?,
      attempts: (json['attempts'] as num?)?.toInt(),
      watchdogNotAttempted: WatchdogNotAttempted.fromJson(
        json['watchdog_not_attempted'],
      ),
      budgetConsumed: (json['budget_consumed'] as num?)?.toInt(),
      occurrenceCount: (json['occurrence_count'] as num?)?.toInt() ?? 1,
      createdAt: json['created_at'] as String? ?? '',
      lastOccurredAt: json['last_occurred_at'] as String? ?? '',
    );
  }

  Incident copyWith({bool? resolved, String? runPipelineId}) {
    return Incident(
      id: id,
      runId: runId,
      pipelineId: pipelineId,
      runPipelineId: runPipelineId ?? this.runPipelineId,
      nodeId: nodeId,
      nodeType: nodeType,
      failureReason: failureReason,
      outputDetail: outputDetail,
      severity: severity,
      resolved: resolved ?? this.resolved,
      suggestedFix: suggestedFix,
      attempts: attempts,
      watchdogNotAttempted: watchdogNotAttempted,
      budgetConsumed: budgetConsumed,
      occurrenceCount: occurrenceCount,
      createdAt: createdAt,
      lastOccurredAt: lastOccurredAt,
    );
  }

  // REQ-UI-078 AC-003 / REQ-UI-115 AC-001: the Agent Watchdog's diagnosis and
  // action when it genuinely attempted recovery of this incident's node. A
  // recorded attempt count of zero is never an attempt, whatever the note
  // says: a run budget cap reached before the first attempt still writes a
  // "diagnosis: ..." note, with `attempts: 0`.
  WatchdogIncidentNote? get attemptedRecoveryNote {
    if (attempts != null && attempts! < 1) {
      return null;
    }
    return parseWatchdogIncidentNote(suggestedFix);
  }
}

// REQ-UI-115: why an enabled Agent Watchdog did not attempt to recover a
// failed node. Mirrors the server's `watchdog_not_attempted` wire object, so
// the card marker, the incident detail and `art` state one reason.
@immutable
class WatchdogNotAttempted {
  const WatchdogNotAttempted({
    required this.reason,
    required this.summary,
    this.failureClass,
    this.detail,
  });

  static const reasonBudgetCap = 'budget_cap';
  static const reasonEnvironmentalClass = 'environmental_class';
  static const reasonConfigurationFinding = 'configuration_finding';

  // One of the `reason*` tokens above.
  final String reason;
  // The sentence the incident detail shows verbatim.
  final String summary;
  final String? failureClass;
  final String? detail;

  // The short label the node card's marker shows.
  String get label => switch (reason) {
        reasonBudgetCap => 'Budget cap',
        reasonEnvironmentalClass => 'Environmental',
        _ => 'Config finding',
      };

  static WatchdogNotAttempted? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    final reason = json['reason'];
    final summary = json['summary'];
    if (reason is! String || summary is! String) {
      return null;
    }
    return WatchdogNotAttempted(
      reason: reason,
      summary: summary,
      failureClass: json['failure_class'] as String?,
      detail: json['detail'] as String?,
    );
  }
}

// REQ-UI-078 AC-003: the Agent Watchdog's diagnosis and attempted action, when
// it genuinely attempted to recover this incident's node before the run
// failed terminally.
@immutable
class WatchdogIncidentNote {
  const WatchdogIncidentNote({required this.diagnosis, required this.action});

  final String diagnosis;
  final String action;
}

// `_fail_node_terminal` (engine.py) writes a `suggested_fix` of the form
// "agent watchdog diagnosis: <diagnosis>; action attempted: <action>;
// outcome: failed" for EVERY terminal failure reached through a call site
// that supplies a watchdog invocation context -- including a pipeline with no
// `watchdog:` block at all, or one that declares it `enabled: false`. In that
// degenerate case `<diagnosis>` and `<action>` are both the literal string
// "None" (no recovery was actually attempted), so a bare non-null check on
// `suggestedFix` cannot distinguish a genuine attempt from an ordinary
// unhandled failure. Matching the exact wire format and rejecting the
// degenerate "None" diagnosis is the implementation-detail correlation
// strategy REQ-UI-078's Notes leave to implement's judgment.
//
// REQ-PIPELINE-063 AC-003 (bug-001): every note now carries a trailing
// "; attempts: <n>; budget_consumed: <label>" suffix appended after
// "outcome: failed", so "outcome: failed" is no longer necessarily the end
// of the string. The suffix is matched as optional (rather than required)
// because incidents recorded before this change persisted the note without
// it, and this parser must keep recognizing those historical notes too.
// Neither field is surfaced by this parser -- only diagnosis/action drive
// the REQ-UI-078 badge -- so the suffix is consumed and discarded, not
// captured into a group.
final RegExp _watchdogNotePattern = RegExp(
  r'^agent watchdog diagnosis: (.*); action attempted: (.*); outcome: failed'
  r'(?:; attempts: .*; budget_consumed: .*)?$',
);

// Parses [suggestedFix] for a genuine Agent Watchdog recovery attempt.
// Returns null when the incident carries no watchdog note at all, or when it
// carries only the degenerate "diagnosis: None" note a disabled/unconfigured
// watchdog leaves behind.
WatchdogIncidentNote? parseWatchdogIncidentNote(String? suggestedFix) {
  if (suggestedFix == null) {
    return null;
  }
  final match = _watchdogNotePattern.firstMatch(suggestedFix);
  if (match == null) {
    return null;
  }
  final diagnosis = match.group(1)!.trim();
  final action = match.group(2)!.trim();
  if (diagnosis.isEmpty || diagnosis == 'None') {
    return null;
  }
  return WatchdogIncidentNote(diagnosis: diagnosis, action: action);
}
