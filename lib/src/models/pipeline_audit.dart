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

import 'node_analytics.dart';

// REQ-UI-138: the server's `pipeline_audit` reply (platform REQ-PIPELINE-151),
// computed from recorded runs with no model call. Field names follow
// doc/server-websocket-api.md of the platform ("Pipeline audit"). A figure
// nobody reported is null, never zero.

int? _intOrNull(Object? raw) => raw is num ? raw.toInt() : null;

double? _doubleOrNull(Object? raw) => raw is num ? raw.toDouble() : null;

Map<String, dynamic> _mapOrEmpty(Object? raw) =>
    raw is Map ? Map<String, dynamic>.from(raw) : const <String, dynamic>{};

List<Map<String, dynamic>> _maps(Object? raw) => [
  if (raw is List)
    for (final entry in raw)
      if (entry is Map) Map<String, dynamic>.from(entry),
];

List<String> _strings(Object? raw) => [
  if (raw is List)
    for (final entry in raw)
      if (entry is String) entry,
];

final RegExp _attemptSuffix = RegExp(r'#attempt\d+');

/// A node identity as the audits key it: without the `#attempt<N>` suffix a
/// retried nested pipeline adds to its segments.
String stripAttemptSuffix(String identity) =>
    identity.replaceAll(_attemptSuffix, '');

/// The statuses that count as an execution of a node.
bool _isExecuted(String status) => status == 'completed' || status == 'failed';

@immutable
class AuditedRun {
  const AuditedRun({
    required this.runId,
    required this.status,
    this.runNumber,
    this.startedAt,
  });

  final String runId;
  final int? runNumber;
  final String? startedAt;
  final String status;

  factory AuditedRun.fromJson(Map<String, dynamic> json) => AuditedRun(
    runId: json['run_id'] as String? ?? '',
    runNumber: _intOrNull(json['run_number']),
    startedAt: json['start_timestamp'] as String?,
    status: json['status'] as String? ?? 'unknown',
  );
}

/// One point of a node's trend by time.
@immutable
class AuditTimePoint {
  const AuditTimePoint({
    required this.nodeRunId,
    required this.runId,
    required this.status,
    this.startedAt,
    this.cost,
    this.tokens,
    this.durationSeconds,
    this.attempt,
    this.watchdogRecoveries,
    this.packRevision,
  });

  final String nodeRunId;
  final String runId;
  final String status;
  final String? startedAt;
  final double? cost;
  final int? tokens;
  final double? durationSeconds;
  final int? attempt;
  final int? watchdogRecoveries;
  final String? packRevision;

  factory AuditTimePoint.fromJson(Map<String, dynamic> json) => AuditTimePoint(
    nodeRunId: json['node_run_id'] as String? ?? '',
    runId: json['run_id'] as String? ?? '',
    status: json['status'] as String? ?? 'unknown',
    startedAt: json['start_timestamp'] as String?,
    cost: _doubleOrNull(json['cost']),
    tokens: _intOrNull(json['tokens']),
    durationSeconds: _doubleOrNull(json['duration_seconds']),
    attempt: _intOrNull(json['attempt']),
    watchdogRecoveries: _intOrNull(json['watchdog_recoveries']),
    packRevision: json['pack_revision'] as String?,
  );
}

/// A node's figures over the executions of one pack revision.
@immutable
class AuditRevisionBlock {
  const AuditRevisionBlock({
    required this.executionCount,
    this.packRevision,
    this.cost,
    this.tokens,
    this.durationSeconds,
    this.failureRate,
    this.retryRate,
    this.watchdogRepairRate,
    this.skipRate,
  });

  /// Null for executions that recorded no pack revision.
  final String? packRevision;
  final int executionCount;
  final double? cost;
  final double? tokens;
  final double? durationSeconds;
  final double? failureRate;
  final double? retryRate;
  final double? watchdogRepairRate;
  final double? skipRate;

  factory AuditRevisionBlock.fromJson(Map<String, dynamic> json) =>
      AuditRevisionBlock(
        packRevision: json['pack_revision'] as String?,
        executionCount: _intOrNull(json['execution_count']) ?? 0,
        cost: _doubleOrNull(json['cost']),
        tokens: _doubleOrNull(json['tokens']),
        durationSeconds: _doubleOrNull(json['duration_seconds']),
        failureRate: _doubleOrNull(json['failure_rate']),
        retryRate: _doubleOrNull(json['retry_rate']),
        watchdogRepairRate: _doubleOrNull(json['watchdog_repair_rate']),
        skipRate: _doubleOrNull(json['skip_rate']),
      );
}

/// A metric that moved by more than the server's threshold between two
/// neighbouring pack revisions.
@immutable
class AuditShift {
  const AuditShift({
    required this.metric,
    required this.before,
    required this.after,
    this.fromPackRevision,
    this.toPackRevision,
    this.relativeChange,
  });

  final String metric;
  final String? fromPackRevision;
  final String? toPackRevision;
  final double before;
  final double after;

  /// Null when the value before the boundary was zero.
  final double? relativeChange;

  factory AuditShift.fromJson(Map<String, dynamic> json) => AuditShift(
    metric: json['metric'] as String? ?? '',
    fromPackRevision: json['from_pack_revision'] as String?,
    toPackRevision: json['to_pack_revision'] as String?,
    before: _doubleOrNull(json['before']) ?? 0,
    after: _doubleOrNull(json['after']) ?? 0,
    relativeChange: _doubleOrNull(json['relative_change']),
  );
}

/// One recorded execution of a node, oldest first in [AuditedNode.attempts].
@immutable
class AuditedAttempt {
  const AuditedAttempt({
    required this.nodeRunId,
    required this.runId,
    required this.status,
    this.definitionHash,
  });

  final String nodeRunId;
  final String runId;
  final String status;
  final String? definitionHash;

  factory AuditedAttempt.fromJson(Map<String, dynamic> json) => AuditedAttempt(
    nodeRunId: json['node_run_id'] as String? ?? '',
    runId: json['run_id'] as String? ?? '',
    status: json['status'] as String? ?? 'unknown',
    definitionHash: json['definition_hash'] as String?,
  );
}

@immutable
class AuditedNode {
  const AuditedNode({
    required this.nodeIdentity,
    required this.aggregates,
    this.subRunDepth = 0,
    this.nodeType,
    this.executionCount = 0,
    this.totalCost = 0,
    this.tooFewRuns = false,
    this.byTime = const [],
    this.byPackRevision = const [],
    this.shifts = const [],
    this.attempts = const [],
  });

  final String nodeIdentity;
  final int subRunDepth;
  final String? nodeType;
  final int executionCount;
  final double totalCost;

  /// The node ran less often than the server's minimum sample, so its trend
  /// shifts and consistency were not judged.
  final bool tooFewRuns;
  final NodeAggregates aggregates;
  final List<AuditTimePoint> byTime;
  final List<AuditRevisionBlock> byPackRevision;
  final List<AuditShift> shifts;
  final List<AuditedAttempt> attempts;

  /// The hash of the definition the node ran with last, which is what the
  /// server takes as its current definition. Null when nothing executed.
  String? get currentDefinitionHash => attempts
      .where((attempt) => _isExecuted(attempt.status))
      .lastOrNull
      ?.definitionHash;

  factory AuditedNode.fromJson(Map<String, dynamic> json) {
    final trend = _mapOrEmpty(json['trend']);
    return AuditedNode(
      nodeIdentity: json['node_identity'] as String? ?? '',
      subRunDepth: _intOrNull(json['sub_run_depth']) ?? 0,
      nodeType: json['node_type'] as String?,
      executionCount: _intOrNull(json['execution_count']) ?? 0,
      totalCost: _doubleOrNull(json['total_cost']) ?? 0,
      tooFewRuns: json['too_few_runs'] == true,
      aggregates: NodeAggregates.fromJson(_mapOrEmpty(json['aggregates'])),
      byTime: _maps(trend['by_time']).map(AuditTimePoint.fromJson).toList(),
      byPackRevision: _maps(
        trend['by_pack_revision'],
      ).map(AuditRevisionBlock.fromJson).toList(),
      shifts: _maps(trend['shifts']).map(AuditShift.fromJson).toList(),
      attempts: _maps(json['attempts']).map(AuditedAttempt.fromJson).toList(),
    );
  }
}

/// What a finding or suspect is about.
enum AuditFindingCategory {
  inconsistency('inconsistency', 'Inconsistency'),
  fit('no_earn_place', 'Fit');

  const AuditFindingCategory(this.wireName, this.label);

  final String wireName;
  final String label;

  /// Null for a category this client does not know, which is shown as sent.
  static AuditFindingCategory? fromWireName(String? name) =>
      values.where((category) => category.wireName == name).firstOrNull;
}

/// The words for a finding kind; an unknown kind reads as the server sent it.
String auditFindingKindLabel(String kind) => switch (kind) {
  'same_inputs_different_result' => 'Same inputs, different result',
  'failure_passed_on_retry' => 'Failure passed on retry',
  'overlap_failure_rate' => 'Fails more often when overlapped',
  'no_op_unread_output' => 'Changes nothing and nobody reads its output',
  'low_output_variation' => 'Output barely varies',
  'never_executed' => 'Never executed',
  _ => kind.replaceAll('_', ' '),
};

@immutable
class PipelineAuditFinding {
  const PipelineAuditFinding({
    required this.kind,
    required this.nodeIdentity,
    required this.summary,
    this.category,
    this.nodeRunIds = const [],
    this.runIds = const [],
  });

  final String kind;
  final AuditFindingCategory? category;
  final String nodeIdentity;
  final String summary;

  /// The executions and runs the finding rests on.
  final List<String> nodeRunIds;
  final List<String> runIds;

  factory PipelineAuditFinding.fromJson(Map<String, dynamic> json) =>
      PipelineAuditFinding(
        kind: json['kind'] as String? ?? '',
        category: AuditFindingCategory.fromWireName(
          json['category'] as String?,
        ),
        nodeIdentity: json['node_identity'] as String? ?? '',
        summary: json['summary'] as String? ?? '',
        nodeRunIds: _strings(json['node_run_ids']),
        runIds: _strings(json['run_ids']),
      );
}

@immutable
class PipelineAuditSuspect {
  const PipelineAuditSuspect({
    required this.rank,
    required this.kind,
    required this.nodeIdentity,
    this.category,
    this.nodeRunIds = const [],
    this.totalCost = 0,
  });

  final int rank;
  final String kind;
  final AuditFindingCategory? category;
  final String nodeIdentity;
  final List<String> nodeRunIds;
  final double totalCost;

  factory PipelineAuditSuspect.fromJson(Map<String, dynamic> json) =>
      PipelineAuditSuspect(
        rank: _intOrNull(json['rank']) ?? 0,
        kind: json['kind'] as String? ?? '',
        category: AuditFindingCategory.fromWireName(
          json['category'] as String?,
        ),
        nodeIdentity: json['node_identity'] as String? ?? '',
        nodeRunIds: _strings(json['node_run_ids']),
        totalCost: _doubleOrNull(json['total_cost']) ?? 0,
      );
}

@immutable
class PipelineAudit {
  const PipelineAudit({
    required this.pipelineId,
    required this.minSample,
    this.runs = const [],
    this.nodes = const [],
    this.findings = const [],
    this.suspects = const [],
  });

  final String pipelineId;

  /// How many executions a node needs before the server judges it.
  final int minSample;

  /// Newest first.
  final List<AuditedRun> runs;
  final List<AuditedNode> nodes;
  final List<PipelineAuditFinding> findings;
  final List<PipelineAuditSuspect> suspects;

  /// Too few runs for any node to reach the minimum sample through one
  /// execution a run.
  bool get hasTooFewRuns => runs.length < minSample;

  /// The suspects' nodes, best ranked first, each once.
  List<String> get suspectIdentities => {
    for (final suspect in suspects) suspect.nodeIdentity,
  }.toList();

  factory PipelineAudit.fromJson(Map<String, dynamic> json) => PipelineAudit(
    pipelineId: json['pipeline_id'] as String? ?? '',
    minSample: _intOrNull(json['min_sample']) ?? 0,
    runs: _maps(json['runs']).map(AuditedRun.fromJson).toList(),
    nodes: _maps(json['nodes']).map(AuditedNode.fromJson).toList(),
    findings: _maps(
      json['findings'],
    ).map(PipelineAuditFinding.fromJson).toList(),
    suspects: _maps(
      json['suspects'],
    ).map(PipelineAuditSuspect.fromJson).toList(),
  );
}
