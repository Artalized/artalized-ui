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

import '../models/dag_snapshot.dart';
import '../models/run_audit.dart';

// REQ-PIPELINE-107 / REQ-UI-138: the offline demo's audit target and the
// per-run audit recorded for its newest run. The per-run audit was removed from
// the server, so no launch starts one any more; this recorded one shows that
// old verdicts stay readable. It holds one finding per scope -- intent,
// correctness, efficiency, fit (with a proposal for the pipeline generator) and
// robustness (on a node an Agent Watchdog recovered) -- one of them inside a
// sub-run. The deep audit of the same nodes is in `demo_pipeline_audit.dart`.
//
// The pipeline mirrors `demo/pipelines/deep-audit-target.yaml` of the platform.

const demoAuditedPipelineId = 'demo-deep-audit-target';
const demoAuditedPipelineConfig = '.artalized/pipelines/deep-audit-target.yaml';

// The pipeline the "Open in pipeline generator" hand-off resolves through
// `PipelineApiService.listPipelines` (pack `artalized/artalized`).
const demoPipelineGeneratorPipelineId = 'demo-artalized-pipeline-generator';
const demoPipelineGeneratorPipelineConfig =
    'artalized:pipelines/artalized-pipeline-generator.yaml';

// An already-audited run, so the monitor and node history show verdicts
// without launching.
const demoSeededAuditedRunId = 'demo-run-audited01';

// The node that invokes `sub-validate`, and the key of its one sub-run.
const demoAuditedSubRunNodeId = 'check';

String demoAuditedSubRunScope(String runId) =>
    '$runId/$demoAuditedSubRunNodeId';

DagNode _node(
  String id,
  String label,
  DagNodeKind kind,
  DagNodeState state, {
  List<String> scopes = const [],
}) => DagNode(
  id: id,
  label: label,
  kind: kind,
  state: state,
  subRunScopes: scopes,
  singleSubRunScope: scopes.length == 1 ? scopes.first : null,
);

// The DAG of a run of the audit target.
// [finished] paints every node completed; otherwise the run is part-way
// through `draft`.
DagSnapshot demoAuditedDag(
  String runId, {
  String? variableScope,
  bool finished = true,
}) {
  if (variableScope == demoAuditedSubRunScope(runId)) {
    return DagSnapshot(
      runId: variableScope!,
      nodes: [
        _node('check', 'Validate', DagNodeKind.script, DagNodeState.completed),
      ],
      edges: const [],
    );
  }
  DagNodeState state(int index) {
    if (finished) return DagNodeState.completed;
    if (index < 2) return DagNodeState.completed;
    return index == 2 ? DagNodeState.running : DagNodeState.idle;
  }

  return DagSnapshot(
    runId: runId,
    nodes: [
      _node('main', 'Main', DagNodeKind.start, state(0)),
      _node('prepare', 'Prepare', DagNodeKind.script, state(1)),
      _node('draft', 'Draft', DagNodeKind.agent, state(2)),
      // The sub-run is always listed: the simulated run does not push the
      // node transitions that would otherwise reveal it once `check` starts.
      _node(
        demoAuditedSubRunNodeId,
        'Check',
        DagNodeKind.pipeline,
        state(3),
        scopes: [demoAuditedSubRunScope(runId)],
      ),
      _node('deploy', 'Deploy', DagNodeKind.script, state(4)),
      _node('announce', 'Announce', DagNodeKind.script, state(5)),
    ],
    edges: const [
      DagEdge(source: 'main', target: 'prepare'),
      DagEdge(source: 'prepare', target: 'draft'),
      DagEdge(source: 'draft', target: 'check'),
      DagEdge(source: 'check', target: 'deploy'),
      DagEdge(source: 'deploy', target: 'announce'),
    ],
  );
}

// -- the verdicts ---------------------------------------------------------

class _Finding {
  const _Finding(
    this.scope,
    this.severity,
    this.reason, {
    this.origin,
    this.handbookRule,
    this.proposal,
  });

  final AuditScope scope;
  final AuditSeverity severity;
  final String reason;
  final String? origin;
  final String? handbookRule;
  final String? proposal;
}

// One finding per scope, each on the node (and sub-run level) it belongs to.
const _findings = <String, _Finding>{
  'draft:intent': _Finding(
    AuditScope.intent,
    AuditSeverity.warn,
    'The summary does not state the one-sentence form the node was asked for.',
  ),
  'check:correctness': _Finding(
    AuditScope.correctness,
    AuditSeverity.fail,
    'The exit status of the validation command is ignored, so a failed '
    'check still reports success.',
  ),
  'draft:efficiency': _Finding(
    AuditScope.efficiency,
    AuditSeverity.warn,
    'The prefix carries 4.8k tokens of ambient context the node never reads, '
    'well above the baseline of its definition.',
    origin: 'workspace_or_framework_context',
    handbookRule: 'agent-session-context',
  ),
  'draft:fit': _Finding(
    AuditScope.fit,
    AuditSeverity.info,
    'The recorded work was a mechanical rewrite that needed no judgement.',
    origin: 'projection_or_topology',
    handbookRule: 'node-type-selection',
    proposal:
        'Replace the draft agent node with a script node and keep the agent '
        'only where a summary needs judgement; hand the change to the '
        'pipeline generator.',
  ),
  'deploy:robustness': _Finding(
    AuditScope.robustness,
    AuditSeverity.warn,
    'The node failed with a connection error and only completed because the '
    'Agent Watchdog recovered it.',
  ),
};

class _AuditedNode {
  const _AuditedNode(
    this.id,
    this.label,
    this.kind,
    this.subRunDepth,
    this.identity,
  );

  final String id;
  final String label;
  final String kind;
  final int subRunDepth;
  final String identity;
}

const _auditedNodes = <_AuditedNode>[
  _AuditedNode('main', 'Main', 'start', 0, 'demo:deep-audit-target/main'),
  _AuditedNode('prepare', 'Prepare', 'script', 0, 'demo:deep-audit-target/prepare'),
  _AuditedNode('draft', 'Draft', 'agent', 0, 'demo:deep-audit-target/draft'),
  _AuditedNode('check', 'Check', 'script', 1, 'demo:deep-audit-target/check/check'),
  _AuditedNode('deploy', 'Deploy', 'script', 0, 'demo:deep-audit-target/deploy'),
  _AuditedNode(
    'announce',
    'Announce',
    'script',
    0,
    'demo:deep-audit-target/announce',
  ),
];

String demoAuditNodeRunId(String runId, String nodeId) => 'nr-audit-$runId-$nodeId';

AuditVerdict _verdictFor(String runId, _AuditedNode node, AuditScope scope) {
  final nodeRunId = demoAuditNodeRunId(runId, node.id);
  final common = (
    nodeRunId: nodeRunId,
    nodeId: node.id,
    shortId: node.id,
    subRunDepth: node.subRunDepth,
    scope: scope,
    scopeVersion: 1,
  );
  final finding = _findings['${node.id}:${scope.wireName}'];
  if (finding != null) {
    return AuditVerdict(
      nodeRunId: common.nodeRunId,
      nodeId: common.nodeId,
      shortId: common.shortId,
      subRunDepth: common.subRunDepth,
      scope: common.scope,
      scopeVersion: common.scopeVersion,
      verdict: AuditVerdictKind.finding,
      severity: finding.severity,
      reason: finding.reason,
      origin: finding.origin,
      handbookRule: finding.handbookRule,
      proposal: finding.proposal,
      evidence: [
        {
          'kind': 'node_run',
          'id': nodeRunId,
          'fields': ['inputs', 'output', 'duration', 'status'],
        },
      ],
    );
  }
  // A definition that ran too few times to judge its cost is not guessed at.
  if (scope == AuditScope.efficiency && node.id == 'check') {
    return AuditVerdict(
      nodeRunId: common.nodeRunId,
      nodeId: common.nodeId,
      shortId: common.shortId,
      subRunDepth: common.subRunDepth,
      scope: common.scope,
      scopeVersion: common.scopeVersion,
      verdict: AuditVerdictKind.unauditable,
      reason:
          'insufficient history: 1 execution of this definition '
          'recorded, 5 needed',
    );
  }
  // A deterministic definition judged on an earlier run is reused.
  if (scope == AuditScope.efficiency && node.id == 'announce') {
    return AuditVerdict(
      nodeRunId: common.nodeRunId,
      nodeId: common.nodeId,
      shortId: common.shortId,
      subRunDepth: common.subRunDepth,
      scope: common.scope,
      scopeVersion: common.scopeVersion,
      verdict: AuditVerdictKind.cached,
      reason: 'meets the scope (reused from an earlier execution)',
      cachedFromNodeRunId: 'nr-audit-earlier-announce',
      cachedVerdict: AuditVerdictKind.pass,
    );
  }
  return AuditVerdict(
    nodeRunId: common.nodeRunId,
    nodeId: common.nodeId,
    shortId: common.shortId,
    subRunDepth: common.subRunDepth,
    scope: common.scope,
    scopeVersion: common.scopeVersion,
    verdict: AuditVerdictKind.pass,
    reason: 'The recorded evidence satisfies the scope.',
    evidence: [
      {'kind': 'node_run', 'id': nodeRunId},
    ],
  );
}

// The audit's verdicts for [scopes], ordered by node start and then scope, as
// the server orders them.
List<AuditVerdict> demoAuditVerdicts(String runId, List<AuditScope> scopes) {
  final ordered = AuditScope.values.where(scopes.contains);
  return [
    for (final node in _auditedNodes)
      for (final scope in ordered) _verdictFor(runId, node, scope),
  ];
}

bool _needsJudgement(AuditVerdict verdict) =>
    verdict.verdict == AuditVerdictKind.pass ||
    verdict.verdict == AuditVerdictKind.finding;

// The demo auditor's cost of one execution: one session judged every scope
// the execution needed, so the cost is the execution's, never a verdict's. An
// execution whose verdicts all came without a session (cached, or settled as
// unauditable before dispatch) has none. Offline figures, standing in for what
// a real binding measures; the live mock binding measures none.
AuditTokens? _executionCost(List<AuditVerdict> verdicts, String nodeRunId) {
  final judged = verdicts.any(
    (verdict) => verdict.nodeRunId == nodeRunId && _needsJudgement(verdict),
  );
  if (!judged) return null;
  final agent = verdicts.any(
    (verdict) => verdict.nodeRunId == nodeRunId && verdict.nodeId == 'draft',
  );
  return agent
      ? const AuditTokens(input: 184, output: 62, total: 246)
      : const AuditTokens(input: 96, output: 28, total: 124);
}

AuditTokens _sumTokens(List<AuditVerdict> verdicts) {
  var input = 0;
  var output = 0;
  var total = 0;
  var any = false;
  for (final nodeRunId in {for (final v in verdicts) v.nodeRunId}) {
    final cost = _executionCost(verdicts, nodeRunId);
    if (cost == null) continue;
    any = true;
    input += cost.input ?? 0;
    output += cost.output ?? 0;
    total += cost.total!;
  }
  return any
      ? AuditTokens(input: input, output: output, total: total)
      : const AuditTokens();
}

// -- the recorded audit ---------------------------------------------------

final List<AuditVerdict> _recordedVerdicts = demoAuditVerdicts(
  demoSeededAuditedRunId,
  AuditScope.values,
);

final RunAudit _recordedAudit = () {
  final judged = _recordedVerdicts.where(_needsJudgement).length;
  return RunAudit(
    scopes: AuditScope.values,
    agentSample: 3,
    status: RunAuditStatus.completed,
    auditRunId: 'demo-audit-$demoSeededAuditedRunId',
    done: judged,
    total: judged,
    tokenCost: _sumTokens(_recordedVerdicts),
    verdicts: _recordedVerdicts,
  );
}();

/// What `runs.get` says about audits of [runId]. [isAuditTarget] tells a run of
/// the audit target pipeline, whose nodes the graph's badges are looked up for.
RunAuditSnapshot demoRunAuditSnapshot(
  String runId, {
  required bool isAuditTarget,
}) => RunAuditSnapshot(
  audit: runId == demoSeededAuditedRunId ? _recordedAudit : null,
  identitiesByScope: {
    if (isAuditTarget) ...{
      runId: {
        for (final node in _auditedNodes)
          if (node.subRunDepth == 0) node.id: node.identity,
      },
      demoAuditedSubRunScope(runId): {
        for (final node in _auditedNodes)
          if (node.subRunDepth > 0) node.id: node.identity,
      },
    },
  },
);

/// The per-run verdicts recorded for one execution, and their cost.
({List<AuditVerdict> verdicts, AuditTokens? cost}) demoRecordedVerdicts(
  String nodeRunId,
) => (
  verdicts: [
    for (final verdict in _recordedVerdicts)
      if (verdict.nodeRunId == nodeRunId) verdict,
  ],
  cost: _executionCost(_recordedVerdicts, nodeRunId),
);

/// What the demo auditor finds on [nodeKey] in [scope], in the wire's fields;
/// null where it finds nothing.
Map<String, dynamic>? demoFindingFields(String nodeKey, AuditScope scope) {
  final finding = _findings['$nodeKey:${scope.wireName}'];
  return finding == null
      ? null
      : {
          'verdict': 'finding',
          'severity': finding.severity.wireName,
          'reason': finding.reason,
          'origin': finding.origin,
          'handbook_rule': finding.handbookRule,
          'proposal': finding.proposal,
        };
}
