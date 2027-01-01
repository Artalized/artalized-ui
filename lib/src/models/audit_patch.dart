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

import 'deep_audit.dart';
import 'node_analytics.dart';
import 'run_audit.dart';

// REQ-PIPELINE-109: findings of a deep audit turned into patches. A patch plan
// spends nothing until a person approves it; then each patch is written,
// replayed against the original and decided. Field names follow
// doc/server-websocket-api.md of the platform ("Audit patches"). A figure that
// was not measured is null, never zero.

int? _intOrNull(Object? raw) => raw is num ? raw.toInt() : null;

Map<String, dynamic> _map(Object? raw) =>
    raw is Map ? Map<String, dynamic>.from(raw) : const {};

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

/// The scope a finding was judged in, in words.
String _scopeLabel(Object? wireName) {
  final name = wireName is String ? wireName : '';
  return AuditScope.fromWireName(name)?.label ?? name.replaceAll('_', ' ');
}

enum AuditPatchPlanStatus {
  proposed('proposed', 'Waiting for your approval'),
  approved('approved', 'Starting'),
  running('running', 'Running'),
  completed('completed', 'Completed'),
  failed('failed', 'Failed'),

  /// A status this client does not know. It is never offered for approval.
  unknown('', 'Unknown status');

  const AuditPatchPlanStatus(this.wireName, this.label);

  final String wireName;
  final String label;

  /// Approved and not ended yet.
  bool get isActive => this == approved || this == running;

  static AuditPatchPlanStatus fromWireName(String? name) => values.firstWhere(
    (status) => status != unknown && status.wireName == name,
    orElse: () => unknown,
  );
}

enum AuditPatchStatus {
  authoring('authoring', 'Writing the patch'),
  replaying('replaying', 'Replaying'),
  judging('judging', 'Judging the result'),
  proven('proven', 'Proven'),
  unproven('unproven', 'Unproven'),
  notPatched('not_patched', 'Not patched'),
  unknown('', 'Unknown status');

  const AuditPatchStatus(this.wireName, this.label);

  final String wireName;
  final String label;

  /// Not settled yet.
  bool get isActive =>
      this == authoring || this == replaying || this == judging;

  static AuditPatchStatus fromWireName(String? name) => values.firstWhere(
    (status) => status != unknown && status.wireName == name,
    orElse: () => unknown,
  );
}

/// Where a step's estimate comes from, in words.
String auditPatchBasisLabel(String basis) => switch (basis) {
  'no_model' => 'no model is used',
  'definition_mean' => 'average measured tokens of earlier executions',
  _ => deepAuditBasisLabel(basis),
};

/// The estimate of one step of a patch.
@immutable
class AuditPatchStepEstimate {
  const AuditPatchStepEstimate({
    required this.label,
    required this.tokens,
    required this.basis,
  });

  final String label;
  final int tokens;
  final String basis;

  static const _labels = {
    'authoring': 'Write the patch',
    'replay': 'Replay',
    'judging': 'Judge the result',
  };

  static List<AuditPatchStepEstimate> parseAll(Object? raw) {
    final estimate = _map(raw);
    return [
      for (final MapEntry(key: step, value: label) in _labels.entries)
        if (_intOrNull(estimate['${step}_tokens']) case final int tokens)
          AuditPatchStepEstimate(
            label: label,
            tokens: tokens,
            basis: estimate['${step}_basis'] as String? ?? '',
          ),
    ];
  }
}

/// One execution a planned patch is replayed on.
@immutable
class AuditPatchExecution {
  const AuditPatchExecution({
    required this.nodeRunId,
    required this.status,
    this.replayProblem,
  });

  final String nodeRunId;
  final String status;

  /// Why a replay of it cannot prove the patch; null when it can.
  final String? replayProblem;

  factory AuditPatchExecution.fromJson(Map<String, dynamic> json) {
    final preflight = _map(json['preflight']);
    return AuditPatchExecution(
      nodeRunId: json['node_run_id'] as String? ?? '',
      status: json['status'] as String? ?? 'unknown',
      replayProblem: _problem(
        preflight['outcome'] as String?,
        preflight['message'] as String?,
      ),
    );
  }

  static String? _problem(String? outcome, String? detail) {
    final problem = switch (outcome) {
      null || 'ready' => null,
      'refused' => 'It cannot be replayed',
      'mock_substitute' => 'Its replay would use mock answers, not recorded ones',
      'definition_differs' => 'Its replay would not run the judged version',
      _ => 'Its replay cannot prove a patch',
    };
    return problem == null ? null : [problem, ?detail].join(': ');
  }
}

/// A finding of the plan that can be patched.
@immutable
class PlannedAuditPatch {
  const PlannedAuditPatch({
    required this.verdictId,
    required this.nodeIdentity,
    required this.scopeLabel,
    required this.finding,
    required this.estimateTokens,
    required this.canBeProven,
    this.proposal,
    this.patchableFiles = const [],
    this.samplesPerSide = 1,
    this.executions = const [],
    this.steps = const [],
  });

  final String verdictId;
  final String nodeIdentity;
  final String scopeLabel;
  final String finding;
  final String? proposal;
  final List<String> patchableFiles;
  final int samplesPerSide;
  final List<AuditPatchExecution> executions;
  final List<AuditPatchStepEstimate> steps;
  final int estimateTokens;

  /// False when its patch can only end unproven, whatever is written.
  final bool canBeProven;

  factory PlannedAuditPatch.fromJson(Map<String, dynamic> json) =>
      PlannedAuditPatch(
        verdictId: json['verdict_id'] as String? ?? '',
        nodeIdentity: json['node_identity'] as String? ?? '',
        scopeLabel: _scopeLabel(json['scope']),
        finding: json['finding'] as String? ?? '',
        proposal: json['proposal'] as String?,
        patchableFiles: _strings(json['patchable_files']),
        samplesPerSide: _intOrNull(json['samples_per_side']) ?? 1,
        executions: _maps(
          json['executions'],
        ).map(AuditPatchExecution.fromJson).toList(),
        steps: AuditPatchStepEstimate.parseAll(json['estimate']),
        estimateTokens: _intOrNull(json['estimate_tokens']) ?? 0,
        canBeProven: json['can_be_proven'] as bool? ?? true,
      );
}

/// A finding of the plan that cannot be patched, with the server's reason.
@immutable
class UnpatchableFinding {
  const UnpatchableFinding({
    required this.nodeIdentity,
    required this.scopeLabel,
    required this.reason,
  });

  final String nodeIdentity;
  final String scopeLabel;
  final String reason;

  factory UnpatchableFinding.fromJson(Map<String, dynamic> json) =>
      UnpatchableFinding(
        nodeIdentity: json['node_identity'] as String? ?? '',
        scopeLabel: _scopeLabel(json['scope']),
        reason: json['reason'] as String? ?? '',
      );
}

/// What one side of a replayed execution did.
@immutable
class AuditPatchSide {
  const AuditPatchSide({
    this.samples = 0,
    this.completed = 0,
    this.medianTokens,
    this.verdict,
    this.severity,
  });

  final int samples;
  final int completed;

  /// Null when the tokens were not measured.
  final int? medianTokens;

  /// Null when the auditor did not judge this side.
  final AuditVerdictKind? verdict;
  final AuditSeverity? severity;

  factory AuditPatchSide.fromJson(Map<String, dynamic> json) {
    final verdict = _map(json['verdict']);
    return AuditPatchSide(
      samples: _intOrNull(json['samples']) ?? 0,
      completed: _intOrNull(json['completed']) ?? 0,
      medianTokens: _intOrNull(json['median_tokens']),
      verdict: AuditVerdictKind.fromWireName(verdict['verdict'] as String?),
      severity: AuditSeverity.fromWireName(verdict['severity'] as String?),
    );
  }
}

/// One execution replayed on the original and on the patched node.
@immutable
class AuditPatchEvidence {
  const AuditPatchEvidence({
    required this.nodeRunId,
    required this.original,
    required this.patched,
    this.comparisonId,
  });

  final String nodeRunId;
  final String? comparisonId;
  final AuditPatchSide original;
  final AuditPatchSide patched;

  factory AuditPatchEvidence.fromJson(Map<String, dynamic> json) =>
      AuditPatchEvidence(
        nodeRunId: json['node_run_id'] as String? ?? '',
        comparisonId: json['comparison_id'] as String?,
        original: AuditPatchSide.fromJson(_map(json['original'])),
        patched: AuditPatchSide.fromJson(_map(json['patched'])),
      );
}

/// How the regression test of a patch ended on both versions of the files.
@immutable
class AuditPatchTest {
  const AuditPatchTest({
    required this.passedOnInstalled,
    required this.passedOnPatched,
  });

  final bool passedOnInstalled;
  final bool passedOnPatched;

  static AuditPatchTest? tryParse(Object? raw) => raw is Map
      ? AuditPatchTest(
          passedOnInstalled: raw['passed_on_installed'] == true,
          passedOnPatched: raw['passed_on_patched'] == true,
        )
      : null;
}

/// How far the merge of a proven patch got.
@immutable
class AuditPatchIntegration {
  const AuditPatchIntegration({
    required this.status,
    this.reason,
    this.runId,
    this.runStatus,
    this.commit,
    this.mergedAt,
  });

  final String status;
  final String? reason;
  final String? runId;
  final String? runStatus;
  final String? commit;
  final String? mergedAt;

  bool get isMerged => status == 'merged';

  String get label => switch (status) {
    'merged' => 'Merged',
    'starting' => 'Patch integration is starting',
    'started' => 'Patch integration has started',
    'not_started' => 'Not merged',
    _ => status.replaceAll('_', ' '),
  };

  static AuditPatchIntegration? tryParse(Object? raw) {
    if (raw is! Map) return null;
    return AuditPatchIntegration(
      status: raw['status'] as String? ?? '',
      reason: raw['reason'] as String?,
      runId: raw['run_id'] as String?,
      runStatus: raw['run_status'] as String?,
      commit: raw['commit'] as String?,
      mergedAt: raw['merged_at'] as String?,
    );
  }
}

/// The node's metrics under the judged definition and under the one it runs
/// since the merge.
@immutable
class AuditPatchMetrics {
  const AuditPatchMetrics({
    required this.beforeHash,
    this.afterHash,
    this.before,
    this.after,
    this.delta,
    this.reason,
  });

  final String beforeHash;

  /// Null until the node ran under a new definition.
  final String? afterHash;
  final NodeAggregates? before;
  final NodeAggregates? after;

  /// Null, with the [reason], until both sides have enough executions.
  final Map<String, MetricDelta>? delta;
  final String? reason;

  static AuditPatchMetrics? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final delta = raw['delta'];
    return AuditPatchMetrics(
      beforeHash: raw['before_hash'] as String? ?? '',
      afterHash: raw['after_hash'] as String?,
      before: _aggregates(raw['before']),
      after: _aggregates(raw['after']),
      delta: delta is Map
          ? {
              for (final entry in delta.entries)
                '${entry.key}': MetricDelta.fromJson(_map(entry.value)),
            }
          : null,
      reason: raw['reason'] as String?,
    );
  }

  static NodeAggregates? _aggregates(Object? raw) =>
      raw is Map && raw.isNotEmpty ? NodeAggregates.fromJson(_map(raw)) : null;
}

/// One paid step of a patch: what it was estimated at and what it counted for.
@immutable
class AuditPatchCost {
  const AuditPatchCost({
    required this.label,
    required this.estimateTokens,
    this.measuredTokens,
    this.chargedTokens,
  });

  final String label;
  final int estimateTokens;
  final int? measuredTokens;

  /// What counts toward the cap; at least the estimate of a step whose usage
  /// was not fully reported.
  final int? chargedTokens;

  factory AuditPatchCost.fromJson(Map<String, dynamic> json) => AuditPatchCost(
    label: switch (json['kind']) {
      'author' => 'Write the patch',
      'replay' => 'Replay',
      'judge' => 'Judge the result',
      final kind => '$kind',
    },
    estimateTokens: _intOrNull(json['estimate_tokens']) ?? 0,
    measuredTokens: _intOrNull(json['measured_tokens']),
    chargedTokens: _intOrNull(json['charged_tokens']),
  );
}

/// The patch of one finding, and what became of it.
@immutable
class AuditPatch {
  const AuditPatch({
    required this.id,
    required this.planId,
    required this.deepAuditId,
    required this.verdictId,
    required this.nodeIdentity,
    required this.scopeLabel,
    required this.status,
    this.reason,
    this.comparisonIds = const [],
    this.evidence = const [],
    this.test,
    this.findingPath,
    this.executionNodeRunIds = const [],
    this.integration,
    this.metrics,
    this.changedFiles = const [],
    this.changeSummary,
    this.costs = const [],
  });

  final String id;
  final String planId;
  final String deepAuditId;
  final String verdictId;
  final String nodeIdentity;
  final String scopeLabel;
  final AuditPatchStatus status;
  final String? reason;
  final List<String> comparisonIds;

  /// The replays the decision compared; empty for a patch without a decision.
  final List<AuditPatchEvidence> evidence;
  final AuditPatchTest? test;

  /// Where the server wrote the repair finding of a proven patch.
  final String? findingPath;
  final List<String> executionNodeRunIds;
  final AuditPatchIntegration? integration;

  /// Null until the patch is merged.
  final AuditPatchMetrics? metrics;

  /// Only a plan serves these three; the listing leaves them out.
  final List<String> changedFiles;
  final String? changeSummary;
  final List<AuditPatchCost> costs;

  /// Whether the server refuses another patch of the same finding.
  bool get blocksAnother => status == AuditPatchStatus.proven || status.isActive;

  factory AuditPatch.fromJson(Map<String, dynamic> json) {
    final decision = _map(json['decision']);
    final patch = _map(json['patch']);
    return AuditPatch(
      id: json['patch_id'] as String? ?? '',
      planId: json['plan_id'] as String? ?? '',
      deepAuditId: json['deep_audit_id'] as String? ?? '',
      verdictId: json['verdict_id'] as String? ?? '',
      nodeIdentity: json['node_identity'] as String? ?? '',
      scopeLabel: _scopeLabel(json['scope']),
      status: AuditPatchStatus.fromWireName(json['status'] as String?),
      reason: json['reason'] as String?,
      comparisonIds: _strings(json['comparison_ids']),
      evidence: _maps(
        decision['executions'],
      ).map(AuditPatchEvidence.fromJson).toList(),
      test: AuditPatchTest.tryParse(decision['regression_test']),
      findingPath: json['finding_path'] as String?,
      executionNodeRunIds: _strings(json['execution_node_run_ids']),
      integration: AuditPatchIntegration.tryParse(json['integration']),
      metrics: AuditPatchMetrics.tryParse(json['definitions']),
      changedFiles: _map(patch['assets']).keys.toList(),
      changeSummary: patch['reason'] as String?,
      costs: _maps(json['costs']).map(AuditPatchCost.fromJson).toList(),
    );
  }

  static List<AuditPatch> parseList(Object? raw) =>
      _maps(raw).map(AuditPatch.fromJson).toList();
}

/// A stored patch plan: the proposal, and once approved its patches.
@immutable
class AuditPatchPlan {
  const AuditPatchPlan({
    required this.id,
    required this.deepAuditId,
    required this.status,
    this.statusReason,
    this.approvedCapTokens,
    this.findings = const [],
    this.notPatched = const [],
    this.dropped = const [],
    this.patches = const [],
  });

  final String id;
  final String deepAuditId;
  final AuditPatchPlanStatus status;
  final String? statusReason;

  /// Null until the plan is approved.
  final int? approvedCapTokens;
  final List<PlannedAuditPatch> findings;
  final List<UnpatchableFinding> notPatched;

  /// The verdict ids left out at approval.
  final List<String> dropped;

  /// Served by a read of the plan, not by the replies to planning and approval.
  final List<AuditPatch> patches;

  bool get isActive => status.isActive;

  /// The tokens counted toward the cap, or null before any step counted.
  int? get chargedTokens {
    final charged = [
      for (final patch in patches)
        for (final cost in patch.costs) ?cost.chargedTokens,
    ];
    return charged.isEmpty
        ? null
        : charged.reduce((sum, tokens) => sum + tokens);
  }

  factory AuditPatchPlan.fromJson(Map<String, dynamic> json) {
    final plan = _map(json['plan']);
    return AuditPatchPlan(
      id: json['id'] as String? ?? '',
      deepAuditId: json['deep_audit_id'] as String? ?? '',
      status: AuditPatchPlanStatus.fromWireName(json['status'] as String?),
      statusReason: json['status_reason'] as String?,
      approvedCapTokens: _intOrNull(json['approved_cap_tokens']),
      findings: _maps(
        plan['findings'],
      ).map(PlannedAuditPatch.fromJson).toList(),
      notPatched: _maps(
        plan['not_patched'],
      ).map(UnpatchableFinding.fromJson).toList(),
      dropped: _strings(json['dropped']),
      patches: AuditPatch.parseList(json['patches']),
    );
  }
}
