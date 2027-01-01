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

import 'run_audit.dart';

// REQ-UI-138: the deep audit as the server serves it (platform
// REQ-PIPELINE-152): a stored plan that spends nothing until a person approves
// it, then its measured spend, its verdicts and what it did not cover. Field
// names follow doc/server-websocket-api.md of the platform ("Deep audit").
// Every estimate, cap and cost is in measured tokens; an unmeasured cost is
// null, never zero.

int? _intOrNull(Object? raw) => raw is num ? raw.toInt() : null;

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

enum DeepAuditStatus {
  proposed('proposed', 'Waiting for your approval'),
  approved('approved', 'Starting'),
  running('running', 'Running'),
  completed('completed', 'Completed'),
  failed('failed', 'Failed'),
  superseded('superseded', 'Replaced by a newer plan'),

  /// A status this client does not know. It is never offered for approval.
  unknown('', 'Unknown status');

  const DeepAuditStatus(this.wireName, this.label);

  final String wireName;
  final String label;

  /// Approved and not ended yet.
  bool get isActive => this == approved || this == running;

  static DeepAuditStatus fromWireName(String? name) => values.firstWhere(
    (status) => status != unknown && status.wireName == name,
    orElse: () => unknown,
  );
}

/// Where a node's estimate comes from, in words.
String deepAuditBasisLabel(String basis) => switch (basis) {
  'deep_audit_costs' => 'average measured cost of earlier deep audit sessions',
  'node_run_audit_costs' =>
    'measured cost of the former per-run audit, per execution',
  'evidence_size' =>
    'size of the evidence, because no audit session was measured yet',
  _ => basis.replaceAll('_', ' '),
};

/// Why an execution was chosen as evidence, in words.
String deepAuditReasonLabel(String reason) => switch (reason) {
  'diverging' => 'one of a diverging pair',
  'cheapest' => 'the cheapest',
  'most_expensive' => 'the most expensive',
  'failed' => 'a failed one',
  _ => reason.replaceAll('_', ' '),
};

/// What an evidence source is, in words.
String deepAuditSourceLabel(String kind) => switch (kind) {
  'prompt_file' => 'Prompt file',
  'inline_prompt' => 'Inline prompt',
  'script' => 'Script',
  'inline_script' => 'Inline script',
  'workspace_contract' || 'contract_context' || 'contract_contract' =>
    'Contract',
  'instruction_file' => 'Instruction file',
  _ => kind.replaceAll('_', ' '),
};

/// The origin a finding attributes its cause to, in words.
String auditOriginLabel(String origin) => switch (origin) {
  'assistant_base' => 'Assistant base prompt and tools',
  'workspace_or_framework_context' => 'Workspace or framework context',
  'projection_or_topology' => 'Pipeline shape',
  'engine' => 'Engine',
  _ => origin.replaceAll('_', ' '),
};

/// One text the auditor reads as the node's definition.
@immutable
class DeepAuditSource {
  const DeepAuditSource({
    required this.kind,
    required this.size,
    this.path,
    this.fullSize,
    this.changedSinceRun,
  });

  final String kind;
  final String? path;

  /// Characters the auditor reads; less than [fullSize] when it is cut.
  final int size;
  final int? fullSize;

  /// Null when the server could not tell.
  final bool? changedSinceRun;

  bool get isCut => fullSize != null && fullSize! > size;

  factory DeepAuditSource.fromJson(Map<String, dynamic> json) =>
      DeepAuditSource(
        kind: json['kind'] as String? ?? '',
        path: json['path'] as String?,
        size: _intOrNull(json['size']) ?? 0,
        fullSize: _intOrNull(json['full_size']),
        changedSinceRun: json['changed_since_run'] as bool?,
      );
}

/// One recorded execution the auditor reads.
@immutable
class DeepAuditExecution {
  const DeepAuditExecution({
    required this.nodeRunId,
    required this.runId,
    required this.status,
    required this.reason,
    this.evidenceSize = 0,
    this.missingEvidence = const [],
  });

  final String nodeRunId;
  final String runId;
  final String status;
  final String reason;

  /// Characters of recorded evidence the auditor reads for it.
  final int evidenceSize;
  final List<String> missingEvidence;

  factory DeepAuditExecution.fromJson(Map<String, dynamic> json) =>
      DeepAuditExecution(
        nodeRunId: json['node_run_id'] as String? ?? '',
        runId: json['run_id'] as String? ?? '',
        status: json['status'] as String? ?? 'unknown',
        reason: json['reason'] as String? ?? '',
        evidenceSize: _intOrNull(json['evidence_size']) ?? 0,
        missingEvidence: _strings(json['missing_evidence']),
      );
}

@immutable
class DeepAuditPlanNode {
  const DeepAuditPlanNode({
    required this.nodeIdentity,
    required this.sessions,
    required this.modelTier,
    required this.estimateTokens,
    required this.estimateBasis,
    this.nodeType,
    this.definitionHash,
    this.sources = const [],
    this.executions = const [],
  });

  final String nodeIdentity;
  final String? nodeType;

  /// The definition the verdicts of this audit are about.
  final String? definitionHash;
  final List<DeepAuditSource> sources;
  final List<DeepAuditExecution> executions;
  final int sessions;
  final String modelTier;
  final int estimateTokens;
  final String estimateBasis;

  factory DeepAuditPlanNode.fromJson(Map<String, dynamic> json) =>
      DeepAuditPlanNode(
        nodeIdentity: json['node_identity'] as String? ?? '',
        nodeType: json['node_type'] as String?,
        definitionHash: json['definition_hash'] as String?,
        sources: _maps(json['sources']).map(DeepAuditSource.fromJson).toList(),
        executions: _maps(
          json['executions'],
        ).map(DeepAuditExecution.fromJson).toList(),
        sessions: _intOrNull(json['sessions']) ?? 0,
        modelTier: json['model_tier'] as String? ?? '',
        estimateTokens: _intOrNull(json['estimate_tokens']) ?? 0,
        estimateBasis: json['estimate_basis'] as String? ?? '',
      );
}

/// A scope the server cannot judge yet, with its reason (too little history).
@immutable
class DeepAuditWithheldScope {
  const DeepAuditWithheldScope({required this.scope, required this.reason});

  final AuditScope scope;
  final String reason;

  static List<DeepAuditWithheldScope> parseList(Object? raw) => [
    for (final entry in _maps(raw))
      if (AuditScope.fromWireName(entry['scope'] as String?)
          case final AuditScope scope)
        DeepAuditWithheldScope(
          scope: scope,
          reason: entry['reason'] as String? ?? '',
        ),
  ];
}

/// A node the audit did not judge, with the server's reason.
@immutable
class DeepAuditNotCovered {
  const DeepAuditNotCovered({required this.nodeIdentity, required this.reason});

  final String nodeIdentity;
  final String reason;

  factory DeepAuditNotCovered.fromJson(Map<String, dynamic> json) =>
      DeepAuditNotCovered(
        nodeIdentity: json['node_identity'] as String? ?? '',
        reason: json['reason'] as String? ?? '',
      );
}

/// A verdict of a deep audit: the verdict itself, the node it is about and
/// every execution it rests on.
@immutable
class DeepVerdict {
  const DeepVerdict({
    required this.verdict,
    required this.deepAuditId,
    required this.nodeIdentity,
    this.id,
    this.executionNodeRunIds = const [],
  });

  /// REQ-PIPELINE-109: names the finding in a patch plan. Null from a server
  /// that cannot patch findings.
  final String? id;
  final AuditVerdict verdict;
  final String deepAuditId;
  final String nodeIdentity;
  final List<String> executionNodeRunIds;

  static DeepVerdict? tryParse(Object? raw) {
    final verdict = AuditVerdict.tryParse(raw);
    if (verdict == null || raw is! Map) return null;
    return DeepVerdict(
      id: raw['verdict_id'] as String?,
      verdict: verdict,
      deepAuditId: raw['deep_audit_id'] as String? ?? '',
      nodeIdentity: raw['node_identity'] as String? ?? '',
      executionNodeRunIds: _strings(raw['execution_node_run_ids']),
    );
  }

  static List<DeepVerdict> parseList(Object? raw) => [
    if (raw is List)
      for (final entry in raw) ?DeepVerdict.tryParse(entry),
  ];
}

/// A stored deep audit: the plan, and once approved its spend and verdicts.
@immutable
class DeepAudit {
  const DeepAudit({
    required this.id,
    required this.status,
    required this.estimateTokens,
    this.pipelineId = '',
    this.approvedCapTokens,
    this.nodes = const [],
    this.alreadyJudged = const [],
    this.beingJudged = const {},
    this.withheldScopes = const {},
    this.notCovered = const [],
    this.droppedNodes = const [],
    this.requestedNodes = const [],
    this.requestedRejudge = const [],
    this.requestedLastRuns,
    this.auditedRunCount = 0,
    this.statusReason,
    this.supersededBy,
    this.createdAt,
    this.measuredTokens,
    this.measuredByNode = const {},
    this.verdicts = const [],
  });

  final String id;
  final String pipelineId;
  final DeepAuditStatus status;
  final String? statusReason;
  final String? supersededBy;
  final String? createdAt;

  /// The sum of the nodes' estimates, the highest cap an approval may set.
  final int estimateTokens;

  /// Null until the plan is approved.
  final int? approvedCapTokens;
  final List<DeepAuditPlanNode> nodes;

  /// Nodes whose current definition has a verdict in every scope that can be
  /// judged now.
  final List<String> alreadyJudged;

  /// The nodes of [alreadyJudged] that an approved deep audit is still judging.
  final Set<String> beingJudged;

  /// The scopes a node is not judged in yet, by node identity, for planned
  /// and already judged nodes alike.
  final Map<String, List<DeepAuditWithheldScope>> withheldScopes;
  final List<DeepAuditNotCovered> notCovered;
  final List<String> droppedNodes;

  /// What the plan was asked for, so it can be asked for again. Empty nodes
  /// mean the plan was asked for the ranked suspects.
  final List<String> requestedNodes;
  final List<String> requestedRejudge;
  final int? requestedLastRuns;
  final int auditedRunCount;

  /// The tokens of every measured session, or null when none was measured.
  final int? measuredTokens;
  final Map<String, int> measuredByNode;
  final List<DeepVerdict> verdicts;

  bool get canBeApproved =>
      status == DeepAuditStatus.proposed && nodes.isNotEmpty;

  bool get isActive => status.isActive;

  bool get hasEnded =>
      status == DeepAuditStatus.completed || status == DeepAuditStatus.failed;

  /// Every node without a verdict that the server explained, plus the nodes
  /// dropped at approval, which it adds only once the audit ends.
  List<DeepAuditNotCovered> get allNotCovered {
    final listed = {for (final entry in notCovered) entry.nodeIdentity};
    return [
      ...notCovered,
      for (final identity in droppedNodes)
        if (!listed.contains(identity))
          DeepAuditNotCovered(
            nodeIdentity: identity,
            reason: 'dropped at approval',
          ),
    ];
  }

  List<DeepVerdict> verdictsOf(String nodeIdentity) => [
    for (final verdict in verdicts)
      if (verdict.nodeIdentity == nodeIdentity) verdict,
  ];

  factory DeepAudit.fromJson(Map<String, dynamic> json) {
    final rawPlan = json['plan'];
    final plan = rawPlan is Map
        ? Map<String, dynamic>.from(rawPlan)
        : const <String, dynamic>{};
    final rawRequest = plan['request'];
    final request = rawRequest is Map ? rawRequest : const {};
    final measuredByNode = <String, int>{};
    for (final cost in _maps(json['costs'])) {
      final tokens = _sessionTokens(cost);
      final identity = cost['node_identity'];
      if (tokens != null && identity is String) {
        measuredByNode.update(
          identity,
          (sum) => sum + tokens,
          ifAbsent: () => tokens,
        );
      }
    }
    return DeepAudit(
      id: json['id'] as String? ?? '',
      pipelineId: json['pipeline_id'] as String? ?? '',
      status: DeepAuditStatus.fromWireName(json['status'] as String?),
      statusReason: json['status_reason'] as String?,
      supersededBy: json['superseded_by'] as String?,
      createdAt: json['created_at'] as String?,
      estimateTokens: _intOrNull(json['cap_tokens']) ?? 0,
      approvedCapTokens: _intOrNull(json['approved_cap_tokens']),
      nodes: _maps(plan['nodes']).map(DeepAuditPlanNode.fromJson).toList(),
      alreadyJudged: [
        for (final entry in _maps(plan['already_judged']))
          if (entry['node_identity'] case final String identity) identity,
      ],
      beingJudged: {
        for (final entry in _maps(plan['already_judged']))
          if (entry['node_identity'] case final String identity
              when _strings(entry['in_progress_deep_audit_ids']).isNotEmpty)
            identity,
      },
      withheldScopes: {
        for (final entry in [
          ..._maps(plan['nodes']),
          ..._maps(plan['already_judged']),
        ])
          if (entry['node_identity'] case final String identity)
            identity: DeepAuditWithheldScope.parseList(
              entry['withheld_scopes'],
            ),
      },
      notCovered: _maps(
        json['not_covered'],
      ).map(DeepAuditNotCovered.fromJson).toList(),
      droppedNodes: _strings(json['dropped_nodes']),
      requestedNodes: _strings(request['nodes']),
      requestedRejudge: _strings(request['rejudge']),
      requestedLastRuns: _intOrNull(request['last_runs']),
      auditedRunCount: _strings(plan['audited_run_ids']).length,
      measuredTokens: _intOrNull(json['measured_tokens']),
      measuredByNode: measuredByNode,
      verdicts: DeepVerdict.parseList(json['verdicts']),
    );
  }

  static int? _sessionTokens(Map<String, dynamic> cost) {
    final measured = [
      for (final kind in const [
        'input_tokens',
        'output_tokens',
        'cache_creation_tokens',
        'cache_read_tokens',
        'thinking_tokens',
      ])
        ?_intOrNull(cost[kind]),
    ];
    return measured.isEmpty
        ? null
        : measured.reduce((sum, tokens) => sum + tokens);
  }
}

/// A deep audit as the listing serves it: without its plan and verdicts, which
/// are read by its [id].
@immutable
class DeepAuditSummary {
  const DeepAuditSummary({
    required this.id,
    required this.status,
    this.nodeCount = 0,
    this.createdAt,
    this.measuredTokens,
  });

  final String id;
  final DeepAuditStatus status;

  /// The planned nodes, also those dropped at approval.
  final int nodeCount;
  final String? createdAt;

  /// Null when no session was measured.
  final int? measuredTokens;

  factory DeepAuditSummary.of(DeepAudit audit) => DeepAuditSummary(
    id: audit.id,
    status: audit.status,
    nodeCount: audit.nodes.length,
    createdAt: audit.createdAt,
    measuredTokens: audit.measuredTokens,
  );

  factory DeepAuditSummary.fromJson(Map<String, dynamic> json) =>
      DeepAuditSummary(
        id: json['id'] as String? ?? '',
        status: DeepAuditStatus.fromWireName(json['status'] as String?),
        nodeCount: _intOrNull(json['node_count']) ?? 0,
        createdAt: json['created_at'] as String?,
        measuredTokens: _intOrNull(json['measured_tokens']),
      );
}

/// A pipeline's newest deep audits and the verdicts that stand for its nodes
/// now, whichever client started the audit.
@immutable
class DeepAuditList {
  const DeepAuditList({
    this.audits = const [],
    this.standingVerdicts = const {},
  });

  /// Newest first.
  final List<DeepAuditSummary> audits;

  /// By node identity, for the definition the server takes as the node's
  /// current one. A node without a deep verdict for it is not in here.
  final Map<String, List<AuditVerdictMark>> standingVerdicts;

  factory DeepAuditList.fromJson(Map<String, dynamic> json) => DeepAuditList(
    audits: _maps(
      json['deep_audits'],
    ).map(DeepAuditSummary.fromJson).toList(),
    standingVerdicts: {
      for (final node in _maps(json['standing_verdicts']))
        if (node['node_identity'] case final String identity)
          identity: [
            for (final verdict in _maps(node['verdicts']))
              ?AuditVerdictMark.tryParse(verdict),
          ],
    },
  );
}

/// The reply to an approval: the audit that now runs, or the rebuilt plan that
/// replaced it because its evidence changed. A rebuilt plan is a new proposal;
/// nothing was started.
@immutable
class DeepAuditApproval {
  const DeepAuditApproval({required this.wasSuperseded, required this.audit});

  final bool wasSuperseded;
  final DeepAudit audit;

  factory DeepAuditApproval.fromJson(Map<String, dynamic> json) {
    final plan = json['plan'];
    return DeepAuditApproval(
      wasSuperseded: json['status'] == 'superseded',
      audit: DeepAudit.fromJson(
        plan is Map ? Map<String, dynamic>.from(plan) : const {},
      ),
    );
  }
}
