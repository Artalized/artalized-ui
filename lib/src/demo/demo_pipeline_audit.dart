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

import '../models/deep_audit.dart';
import '../models/node_history.dart';
import '../models/pipeline_audit.dart';
import '../models/pipeline_run.dart';
import '../models/run_audit.dart';
import '../monitor/pipeline_monitor_api_service.dart';
import 'demo_node_analytics.dart';
import 'demo_run_audit.dart';

// REQ-UI-138: the offline demo's pipeline audit and deep audit. Both are built
// in the server's wire shape from generated executions and returned through the
// client's own parsers, so the screens render what a server sends. The audit
// target pipeline shows every kind of finding; any other pipeline is audited
// over its own finished runs and stands out nowhere.

const int _minSample = 5;
const int _defaultLastRuns = 20;
const double _shiftThreshold = 0.5;

/// How long an approved demo deep audit runs.
Duration demoDeepAuditDuration = const Duration(seconds: 6);

/// The pipeline a demo audit reads: its finished runs, newest first, and for a
/// pipeline other than the audit target the nodes of its graph.
class DemoAuditTarget {
  const DemoAuditTarget({
    required this.pipelineId,
    required this.runs,
    this.nodeIds = const [],
  });

  final String pipelineId;
  final List<PipelineRun> runs;
  final List<String> nodeIds;

  bool get _isAuditTarget => pipelineId == demoAuditedPipelineId;

  List<_NodeSpec> get _nodes => _isAuditTarget
      ? _auditTargetNodes
      : [
          for (final id in nodeIds)
            _NodeSpec(id, 'demo:$pipelineId/$id', 'script'),
        ];

  List<PipelineRun> _selected(int? lastRuns, String? after, String? before) {
    final inWindow = runs.where(
      (run) =>
          (after == null || run.startedAt.compareTo(after) >= 0) &&
          (before == null || run.startedAt.compareTo(before) <= 0),
    );
    final hasWindow = after != null || before != null;
    final limit = lastRuns ?? (hasWindow ? null : _defaultLastRuns);
    return (limit == null ? inWindow : inWindow.take(limit)).toList();
  }
}

class _NodeSpec {
  const _NodeSpec(
    this.key,
    this.identity,
    this.type, {
    this.depth = 0,
    this.firstRun = 1,
  });

  final String key;
  final String identity;
  final String type;
  final int depth;

  /// The run number the node was added in.
  final int firstRun;
}

const _checkIdentity = 'demo:deep-audit-target/check/check';
const _draftIdentity = 'demo:deep-audit-target/draft';
const _deployIdentity = 'demo:deep-audit-target/deploy';
const _announceIdentity = 'demo:deep-audit-target/announce';

const _auditTargetNodes = [
  _NodeSpec('prepare', 'demo:deep-audit-target/prepare', 'script'),
  _NodeSpec('draft', _draftIdentity, 'agent'),
  _NodeSpec('check', _checkIdentity, 'script', depth: 1),
  _NodeSpec('deploy', _deployIdentity, 'script'),
  _NodeSpec('announce', _announceIdentity, 'script', firstRun: 6),
];

/// The audit target's draft node got a new definition and pack revision here.
const int _revisionChangeRun = 5;

class _Execution {
  const _Execution(this.spec, this.runId, this.revision, this.figures);

  final _NodeSpec spec;
  final String runId;
  final String revision;
  final DemoExecution figures;

  String get nodeRunId => figures.nodeRunId;
}

/// Every execution of [spec] in [run]: one, or for the deploy node of the run
/// that needed it a failed attempt and its retry.
List<_Execution> _executionsIn(
  PipelineRun run,
  _NodeSpec spec, {
  required bool isAuditTarget,
}) {
  final number = run.runNumber;
  if (number < spec.firstRun) return const [];
  final isNewRevision = isAuditTarget && number >= _revisionChangeRun;
  final isAgent = spec.type == 'agent';
  final failsHere =
      spec.identity == _checkIdentity && (number == 3 || number == 6);
  final isRetried = spec.identity == _deployIdentity && number == 7;
  final startedAt = DateTime.parse(run.startedAt).toUtc();
  _Execution execution(String keySuffix, String status, int attempt) =>
      _Execution(
        spec,
        run.id,
        isNewRevision ? 'demo-rev-2' : 'demo-rev-1',
        DemoExecution(
          nodeRunId: demoAuditNodeRunId(run.id, '${spec.key}$keySuffix'),
          identity: spec.identity,
          status: status,
          startedAt: startedAt
              .add(Duration(seconds: attempt * 5))
              .toIso8601String(),
          durationSeconds: isAgent ? (isNewRevision ? 9.5 : 4.2) : 1.4,
          definitionHash: isAgent
              ? 'demo-hash-audit-draft-${isNewRevision ? 2 : 1}'
              : 'demo-hash-audit-${spec.key}',
          subRunDepth: spec.depth,
          attempt: attempt,
          usage: isAgent
              ? {'input': isNewRevision ? 4800 : 1900, 'output': 60 + number}
              : const {},
          reportedCost: isAgent ? (isNewRevision ? 0.031 : 0.012) : null,
          watchdogRecoveries: spec.identity == _deployIdentity ? 1 : 0,
        ),
      );
  return [
    if (isRetried) execution('-first', 'failed', 1),
    execution('', failsHere ? 'failed' : 'completed', isRetried ? 2 : 1),
  ];
}

/// The executions of [spec] over [runs], oldest first.
List<_Execution> _history(
  DemoAuditTarget target,
  _NodeSpec spec,
  List<PipelineRun> runs,
) => [
  for (final run in runs.reversed)
    ..._executionsIn(run, spec, isAuditTarget: target._isAuditTarget),
];

double? _mean(Iterable<num> values) =>
    values.isEmpty ? null : values.reduce((a, b) => a + b) / values.length;

Map<String, dynamic> _revisionBlock(
  String revision,
  List<_Execution> executions,
) {
  final figures = [for (final execution in executions) execution.figures];
  double rate(bool Function(DemoExecution) matches) =>
      figures.where(matches).length / figures.length;
  return {
    'pack_revision': revision,
    'first_start_timestamp': figures.first.startedAt,
    'execution_count': figures.length,
    'node_run_ids': [for (final e in executions) e.nodeRunId],
    'cost': _mean([for (final f in figures) ?f.reportedCost]),
    'tokens': _mean([for (final f in figures) ?f.totalTokens]),
    'duration_seconds': figures.first.durationSeconds,
    'failure_rate': rate((f) => f.status == 'failed'),
    'retry_rate': rate((f) => f.attempt > 1),
    'watchdog_repair_rate': rate((f) => f.watchdogRecoveries > 0),
    'skip_rate': 0.0,
  };
}

List<Map<String, dynamic>> _shifts(List<Map<String, dynamic>> blocks) => [
  for (var index = 1; index < blocks.length; index++)
    for (final metric in const ['cost', 'tokens', 'duration_seconds'])
      if ((blocks[index - 1][metric], blocks[index][metric]) case (
        final num before,
        final num after,
      ) when before != 0 && ((after - before) / before).abs() > _shiftThreshold)
        {
          'metric': metric,
          'from_pack_revision': blocks[index - 1]['pack_revision'],
          'to_pack_revision': blocks[index]['pack_revision'],
          'before': before,
          'after': after,
          'relative_change': (after - before) / before,
          'before_node_run_ids': blocks[index - 1]['node_run_ids'],
          'after_node_run_ids': blocks[index]['node_run_ids'],
        },
];

Map<String, dynamic> _nodeJson(_NodeSpec spec, List<_Execution> executions) {
  final byRevision = <String, List<_Execution>>{};
  for (final execution in executions) {
    byRevision.putIfAbsent(execution.revision, () => []).add(execution);
  }
  final blocks = [
    for (final entry in byRevision.entries)
      _revisionBlock(entry.key, entry.value),
  ];
  final isTooFew = executions.length < _minSample;
  return {
    'node_identity': spec.identity,
    'sub_run_depth': spec.depth,
    'node_type': spec.type,
    'execution_count': executions.length,
    'total_cost': executions.fold<double>(
      0,
      (sum, execution) => sum + (execution.figures.reportedCost ?? 0),
    ),
    'too_few_runs': isTooFew,
    'aggregates': demoAggregateJson([for (final e in executions) e.figures]),
    'trend': {
      'by_time': [
        for (final execution in executions)
          {
            'node_run_id': execution.nodeRunId,
            'run_id': execution.runId,
            'start_timestamp': execution.figures.startedAt,
            'cost': execution.figures.reportedCost,
            'tokens': execution.figures.totalTokens,
            'duration_seconds': execution.figures.durationSeconds,
            'status': execution.figures.status,
            'attempt': execution.figures.attempt,
            'watchdog_recoveries': execution.figures.watchdogRecoveries,
            'pack_revision': execution.revision,
          },
      ],
      'by_pack_revision': blocks,
      'shifts': isTooFew ? const [] : _shifts(blocks),
    },
    'attempts': [
      for (final execution in executions)
        {
          'node_run_id': execution.nodeRunId,
          'run_id': execution.runId,
          'attempt': execution.figures.attempt,
          'status': execution.figures.status,
          'definition_hash': execution.figures.definitionHash,
          'pack_revision': execution.revision,
        },
    ],
  };
}

Map<String, dynamic> _findingJson(
  String kind,
  String category,
  _NodeSpec spec,
  String summary,
  List<_Execution> executions,
) => {
  'kind': kind,
  'category': category,
  'node_identity': spec.identity,
  'summary': summary,
  'figures': const <String, dynamic>{},
  'node_run_ids': [for (final e in executions) e.nodeRunId],
  'run_ids': {for (final e in executions) e.runId}.toList(),
};

/// The findings of one node, by the server's rules: executions of the audit
/// target share their inputs, so two statuses are an inconsistency.
List<Map<String, dynamic>> _findingsOf(
  _NodeSpec spec,
  List<_Execution> executions,
) {
  if (executions.length < _minSample) return const [];
  final failed = executions.where((e) => e.figures.status == 'failed');
  final retries = executions.where((e) => e.figures.attempt > 1);
  return [
    if (failed.isNotEmpty && failed.length < executions.length)
      _findingJson(
        'same_inputs_different_result',
        'inconsistency',
        spec,
        '${executions.length} executions with the same definition and inputs '
            'differ in status',
        executions,
      ),
    if (retries.isNotEmpty)
      _findingJson(
        'failure_passed_on_retry',
        'inconsistency',
        spec,
        'a failed attempt passed on retry with the same definition and inputs',
        [
          for (final execution in executions)
            if (execution.runId == retries.first.runId) execution,
        ],
      ),
    if (spec.key == 'prepare')
      _findingJson(
        'no_op_unread_output',
        'no_earn_place',
        spec,
        'completed without changing the workspace and no later node reads its '
            'output',
        executions,
      ),
  ];
}

/// The audit of [target] over the selected runs.
PipelineAudit demoPipelineAudit(
  DemoAuditTarget target, {
  int? lastRuns,
  String? startedAfter,
  String? startedBefore,
}) {
  final runs = target._selected(lastRuns, startedAfter, startedBefore);
  final histories = runs.isEmpty
      ? const <_NodeSpec, List<_Execution>>{}
      : {for (final spec in target._nodes) spec: _history(target, spec, runs)};
  final findings = [
    if (target._isAuditTarget)
      for (final entry in histories.entries)
        ..._findingsOf(entry.key, entry.value),
  ];
  int cited(Map<String, dynamic> finding) =>
      (finding['node_run_ids'] as List).length;
  final ranked = [...findings]
    ..sort((a, b) {
      final byCategory = (a['category'] == 'inconsistency' ? 0 : 1).compareTo(
        b['category'] == 'inconsistency' ? 0 : 1,
      );
      return byCategory != 0 ? byCategory : cited(b).compareTo(cited(a));
    });
  return PipelineAudit.fromJson({
    'pipeline_id': target.pipelineId,
    'min_sample': _minSample,
    'runs': [
      for (final run in runs)
        {
          'run_id': run.id,
          'run_number': run.runNumber,
          'start_timestamp': run.startedAt,
          'status': run.status,
        },
    ],
    'nodes': [
      for (final entry in histories.entries) _nodeJson(entry.key, entry.value),
    ],
    'findings': findings,
    'suspects': [
      for (final (index, finding) in ranked.indexed)
        {...finding, 'rank': index + 1, 'total_cost': 0.0},
    ],
  });
}

// -- node history of the audited executions ---------------------------------

Iterable<_Execution> _allExecutions(DemoAuditTarget target) sync* {
  for (final spec in target._nodes) {
    yield* _history(target, spec, target.runs);
  }
}

NodeExecutionSummary _summary(_Execution execution) => NodeExecutionSummary(
  nodeRunId: execution.nodeRunId,
  runId: execution.runId,
  status: execution.figures.status,
  startedAt: execution.figures.startedAt,
  durationSeconds: execution.figures.durationSeconds,
  attempt: execution.figures.attempt,
  definitionHash: execution.figures.definitionHash,
  servedModel: execution.spec.type == 'agent' ? 'claude-sonnet-5' : null,
  bindingProfile: 'mock',
  subRunDepth: execution.spec.depth,
  nodeIdentity: execution.spec.identity,
);

/// The audited executions of the node [identity] names, newest first.
List<NodeExecutionSummary> demoAuditedExecutions(
  DemoAuditTarget target,
  String identity,
) => [
  if (target._isAuditTarget)
    for (final execution in _allExecutions(target).toList().reversed)
      if (execution.spec.identity == identity) _summary(execution),
];

/// The node-history detail of one audited execution, or null when [nodeRunId]
/// is not one of the demo audit's.
NodeExecutionDetail? demoAuditedExecutionDetail(
  DemoAuditTarget target,
  String nodeRunId,
) {
  final execution = _allExecutions(
    target,
  ).where((candidate) => candidate.nodeRunId == nodeRunId).firstOrNull;
  if (execution == null) return null;
  final recorded = demoRecordedVerdicts(nodeRunId);
  final hasFailed = execution.figures.status == 'failed';
  return NodeExecutionDetail(
    summary: _summary(execution),
    inputs: const {'upstream_output': 'release notes'},
    output: hasFailed ? null : 'Done.',
    failureReason: hasFailed ? 'exit status 1' : null,
    retries: execution.figures.attempt - 1,
    watchdogRecoveries: execution.figures.watchdogRecoveries,
    auditVerdicts: recorded.verdicts,
    auditTokens: recorded.verdicts.isEmpty ? null : recorded.cost,
    deepVerdicts: DemoDeepAudits.instance.verdictsRestingOn(nodeRunId),
  );
}

// -- the deep audit ---------------------------------------------------------

class _StoredDeepAudit {
  _StoredDeepAudit(this.json, this.runIds);

  final Map<String, dynamic> json;

  /// The runs the plan was built from. When they changed it is stale.
  final List<String> runIds;
  DateTime? endsAt;

  Map<String, dynamic> get plan => json['plan'] as Map<String, dynamic>;

  List<Map<String, dynamic>> get nodes =>
      (plan['nodes'] as List).cast<Map<String, dynamic>>();
}

/// The demo server's deep audits. Module-level like the other demo registries:
/// each screen builds its own service fake, and they must agree.
class DemoDeepAudits {
  DemoDeepAudits._();

  static final DemoDeepAudits instance = DemoDeepAudits._();

  final Map<String, _StoredDeepAudit> _audits = {};

  static const _answerAllowance = 1500;

  /// Forgets every deep audit, so a test starts from none.
  void reset() => _audits.clear();

  DeepAudit plan(
    DemoAuditTarget target, {
    required List<String> nodes,
    List<String> rejudge = const [],
    int? lastRuns,
  }) => DeepAudit.fromJson(
    _build(target, nodes: nodes, rejudge: rejudge, lastRuns: lastRuns).json,
  );

  _StoredDeepAudit _build(
    DemoAuditTarget target, {
    required List<String> nodes,
    required List<String> rejudge,
    required int? lastRuns,
  }) {
    final runs = target._selected(lastRuns, null, null);
    final planned = <Map<String, dynamic>>[];
    final alreadyJudged = <Map<String, dynamic>>[];
    final notCovered = <Map<String, dynamic>>[];
    for (final identity in nodes) {
      final spec = target._nodes
          .where((candidate) => candidate.identity == identity)
          .firstOrNull;
      final history = spec == null
          ? const <_Execution>[]
          : _history(target, spec, runs);
      if (spec == null || history.isEmpty) {
        notCovered.add({
          'node_identity': identity,
          'reason': 'no executed run in the audited window',
        });
      } else if (!rejudge.contains(identity) &&
          _isJudged(history.last.figures.definitionHash)) {
        alreadyJudged.add({
          'node_identity': identity,
          'definition_hash': history.last.figures.definitionHash,
          'verdict_ids': const <String>[],
          'withheld_scopes': const <Object>[],
        });
      } else {
        final currentHash = history.last.figures.definitionHash;
        planned.add(
          _planNode(spec, [
            for (final execution in history)
              if (execution.figures.definitionHash == currentHash) execution,
          ]),
        );
      }
    }
    final runIds = [for (final run in runs) run.id];
    final now = DateTime.now().toUtc().toIso8601String();
    final id = 'demo-deep-audit-${_audits.length + 1}';
    final audit = _StoredDeepAudit({
      'id': id,
      'pipeline_id': target.pipelineId,
      'status': 'proposed',
      'cap_tokens': planned.fold<int>(
        0,
        (sum, node) => sum + (node['estimate_tokens'] as int),
      ),
      'approved_cap_tokens': null,
      'dropped_nodes': const <String>[],
      'not_covered': notCovered,
      'created_at': now,
      'updated_at': now,
      'costs': <Map<String, dynamic>>[],
      'measured_tokens': null,
      'verdicts': <Map<String, dynamic>>[],
      'plan': <String, dynamic>{
        'nodes': planned,
        'already_judged': alreadyJudged,
        'model_tier': 'sonnet',
        'audited_run_ids': runIds,
        'request': {
          'nodes': nodes,
          'suspects': false,
          'rejudge': rejudge,
          'last_runs': lastRuns,
        },
      },
    }, runIds);
    _audits[id] = audit;
    return audit;
  }

  bool _isJudged(String definitionHash) => _audits.values.any(
    (audit) => (audit.json['costs'] as List).cast<Map<String, dynamic>>().any(
      (cost) => cost['definition_hash'] == definitionHash,
    ),
  );

  /// Plans [spec] over [history], the executions of its current definition.
  Map<String, dynamic> _planNode(_NodeSpec spec, List<_Execution> history) {
    final failed = history.where((e) => e.figures.status == 'failed');
    final passed = history.where((e) => e.figures.status == 'completed');
    final chosen = failed.isNotEmpty
        ? [(failed.first, 'diverging'), (passed.last, 'diverging')]
        : [
            (history.first, 'cheapest'),
            if (history.length > 1) (history.last, 'most_expensive'),
          ];
    final isAgent = spec.type == 'agent';
    final evidenceSize = isAgent ? 9200 : 1100;
    final sourceSize = isAgent ? 2400 : 640;
    // Once a session was measured its cost is the better basis.
    final measured = [
      for (final audit in _audits.values)
        if (audit.json['measured_tokens'] case final int tokens)
          tokens ~/ (audit.json['costs'] as List).length,
    ];
    return {
      'node_identity': spec.identity,
      'node_type': spec.type,
      'definition_hash': history.last.figures.definitionHash,
      'definition': {'id': spec.key, 'type': spec.type},
      'sources': [
        {
          'kind': isAgent ? 'prompt_file' : 'script',
          'path': isAgent
              ? 'demo/prompts/${spec.key}.md'
              : 'demo/scripts/${spec.key}.py',
          'size': sourceSize,
          'full_size': sourceSize,
          'digest': 'demo-digest-${spec.key}',
          'changed_since_run': false,
        },
      ],
      'executions': [
        for (final (execution, reason) in chosen)
          {
            'node_run_id': execution.nodeRunId,
            'run_id': execution.runId,
            'status': execution.figures.status,
            'reason': reason,
            'evidence_size': evidenceSize,
            'missing_evidence': const <String>[],
          },
      ],
      'scopes': [for (final scope in AuditScope.values) scope.wireName],
      'withheld_scopes': const <Object>[],
      'sessions': 1,
      'model_tier': 'sonnet',
      'estimate_tokens': measured.isEmpty
          ? (chosen.length * evidenceSize + sourceSize) ~/ 4 + _answerAllowance
          : measured.reduce((a, b) => a + b) ~/ measured.length,
      'estimate_basis': measured.isEmpty ? 'evidence_size' : 'deep_audit_costs',
    };
  }

  DeepAuditApproval approve(
    DemoAuditTarget target,
    String deepAuditId, {
    required List<String> drop,
    required int capTokens,
  }) {
    final audit = _find(deepAuditId);
    if (audit.json['status'] != 'proposed') {
      throw PipelineMonitorApiException(
        'the plan is ${audit.json['status']}, not proposed; only a proposed '
        'plan is approved',
        code: 'invalid_request',
        field: 'deep_audit_id',
      );
    }
    if (capTokens > (audit.json['cap_tokens'] as int)) {
      throw PipelineMonitorApiException(
        'cap_tokens $capTokens is above the plan\'s estimate of '
        '${audit.json['cap_tokens']} tokens; an approval can only lower the cap',
        code: 'invalid_request',
        field: 'cap_tokens',
      );
    }
    final request = audit.plan['request'] as Map<String, dynamic>;
    final lastRuns = request['last_runs'] as int?;
    final runIds = [
      for (final run in target._selected(lastRuns, null, null)) run.id,
    ];
    final isStale = runIds.join(',') != audit.runIds.join(',');
    if (isStale) {
      final rebuilt = _build(
        target,
        nodes: (request['nodes'] as List).cast<String>(),
        rejudge: (request['rejudge'] as List).cast<String>(),
        lastRuns: lastRuns,
      );
      audit.json['status'] = 'superseded';
      audit.json['superseded_by'] = rebuilt.json['id'];
      audit.json['status_reason'] =
          'the audited runs or a node definition changed since the plan';
      return DeepAuditApproval.fromJson({
        'status': 'superseded',
        'plan': rebuilt.json,
      });
    }
    audit.json['status'] = 'running';
    audit.json['approved_cap_tokens'] = capTokens;
    audit.json['dropped_nodes'] = drop;
    audit.endsAt = DateTime.now().add(demoDeepAuditDuration);
    return DeepAuditApproval.fromJson({'status': 'running', 'plan': audit.json});
  }

  DeepAudit read(String deepAuditId) {
    final audit = _find(deepAuditId);
    _settle(audit);
    return DeepAudit.fromJson(audit.json);
  }

  /// The deep audits of [target], newest first, and the verdicts of the
  /// definition each of its nodes ran with last.
  DeepAuditList list(DemoAuditTarget target) {
    final audits = [
      for (final audit in _audits.values)
        if (audit.json['pipeline_id'] == target.pipelineId) audit,
    ]..forEach(_settle);
    final runs = target._selected(null, null, null);
    return DeepAuditList.fromJson({
      'deep_audits': [
        for (final audit in audits.reversed)
          {...audit.json, 'node_count': audit.nodes.length},
      ],
      'standing_verdicts': [
        for (final spec in target._nodes)
          if (_history(target, spec, runs).lastOrNull case final execution?)
            if (_standingVerdicts(audits, spec, execution.figures.definitionHash)
                case final verdicts when verdicts.isNotEmpty)
              {
                'node_identity': spec.identity,
                'definition_hash': execution.figures.definitionHash,
                'verdicts': verdicts,
              },
      ],
    });
  }

  /// The newest verdict per scope on [spec] with [definitionHash]; [audits] are
  /// oldest first.
  static List<Object> _standingVerdicts(
    List<_StoredDeepAudit> audits,
    _NodeSpec spec,
    String definitionHash,
  ) {
    final byScope = <Object, Object>{};
    for (final audit in audits) {
      final judgedDefinition = audit.nodes.any(
        (node) =>
            node['node_identity'] == spec.identity &&
            node['definition_hash'] == definitionHash,
      );
      if (!judgedDefinition) continue;
      for (final verdict
          in (audit.json['verdicts'] as List).cast<Map<String, dynamic>>()) {
        if (verdict['node_identity'] == spec.identity) {
          byScope[verdict['scope'] as Object] = verdict;
        }
      }
    }
    return byScope.values.toList();
  }

  /// Ends a running audit whose time has come.
  void _settle(_StoredDeepAudit audit) {
    final endsAt = audit.endsAt;
    if (audit.json['status'] == 'running' &&
        endsAt != null &&
        !DateTime.now().isBefore(endsAt)) {
      _finish(audit);
    }
  }

  /// Judges the kept nodes in plan order while their estimate fits the cap.
  void _finish(_StoredDeepAudit audit) {
    final cap = audit.json['approved_cap_tokens'] as int;
    final dropped = audit.json['dropped_nodes'] as List;
    final costs = <Map<String, dynamic>>[];
    final verdicts = <Map<String, dynamic>>[];
    final notCovered = [
      ...(audit.json['not_covered'] as List).cast<Map<String, dynamic>>(),
      for (final identity in dropped)
        {'node_identity': identity, 'reason': 'dropped at approval'},
    ];
    var spent = 0;
    for (final node in audit.nodes) {
      final identity = node['node_identity'] as String;
      final estimate = node['estimate_tokens'] as int;
      if (dropped.contains(identity)) continue;
      if (spent + estimate > cap) {
        notCovered.add({
          'node_identity': identity,
          'reason':
              'spend cap reached: the run\'s measured tokens plus this '
              'session\'s estimate exceed the cap',
        });
        continue;
      }
      final tokens = estimate * 9 ~/ 10;
      spent += tokens;
      costs.add({
        'node_identity': identity,
        'definition_hash': node['definition_hash'],
        'model_tier': 'sonnet',
        'input_tokens': tokens - 420,
        'output_tokens': 420,
      });
      verdicts.addAll(_judge(audit.json['id'] as String, node));
    }
    audit.json
      ..['status'] = 'completed'
      ..['costs'] = costs
      ..['measured_tokens'] = costs.isEmpty ? null : spent
      ..['verdicts'] = verdicts
      ..['not_covered'] = notCovered;
  }

  static List<Map<String, dynamic>> _judge(
    String deepAuditId,
    Map<String, dynamic> node,
  ) {
    final identity = node['node_identity'] as String;
    final key = identity.split('/').last;
    final nodeRunIds = [
      for (final execution
          in (node['executions'] as List).cast<Map<String, dynamic>>())
        execution['node_run_id'],
    ];
    final isAuditTarget = identity.startsWith('demo:deep-audit-target/');
    return [
      for (final scope in AuditScope.values)
        {
          'verdict_id': '$deepAuditId-$key-${scope.wireName}',
          'node_run_id': nodeRunIds.first,
          'node_id': key,
          'short_id': key,
          'sub_run_depth': identity.split('/').length - 2,
          'scope': scope.wireName,
          'scope_version': 1,
          'verdict': 'pass',
          'severity': null,
          'reason': 'The recorded evidence satisfies the scope.',
          if (isAuditTarget) ...?demoFindingFields(key, scope),
          'evidence': const <Map<String, dynamic>>[],
          'deep_audit_id': deepAuditId,
          'node_identity': identity,
          'execution_node_run_ids': nodeRunIds,
        },
    ];
  }

  /// The verdict [verdictId] of [deepAuditId] and the planned node it is about,
  /// in the wire's shape; null when the audit has no such verdict.
  ({Map<String, dynamic> verdict, Map<String, dynamic> node})? judged(
    String deepAuditId,
    String verdictId,
  ) {
    final audit = _find(deepAuditId);
    final verdict = (audit.json['verdicts'] as List)
        .cast<Map<String, dynamic>>()
        .where((verdict) => verdict['verdict_id'] == verdictId)
        .firstOrNull;
    return verdict == null
        ? null
        : (
            verdict: verdict,
            node: audit.nodes.firstWhere(
              (node) => node['node_identity'] == verdict['node_identity'],
            ),
          );
  }

  /// The deep verdicts that rest on one execution, as node history serves them.
  List<DeepVerdict> verdictsRestingOn(String nodeRunId) => [
    for (final audit in _audits.values)
      for (final verdict in DeepVerdict.parseList(audit.json['verdicts']))
        if (verdict.executionNodeRunIds.contains(nodeRunId)) verdict,
  ];

  _StoredDeepAudit _find(String deepAuditId) {
    final audit = _audits[deepAuditId];
    if (audit == null) {
      throw PipelineMonitorApiException(
        'no such deep-audit plan',
        code: 'invalid_request',
        field: 'deep_audit_id',
      );
    }
    return audit;
  }
}
