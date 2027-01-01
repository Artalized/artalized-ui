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

import '../models/audit_patch.dart';
import '../models/run_audit.dart';
import '../monitor/pipeline_monitor_api_service.dart';
import 'demo_node_analytics.dart';
import 'demo_node_replay.dart';
import 'demo_pipeline_audit.dart';

// REQ-PIPELINE-109: the offline demo's audit patches, built in the server's wire
// shape and returned through the client's own parsers. The robustness finding on
// the deploy script is proven and merged; a finding on the draft agent stays
// unproven, because its patched replay uses more tokens or still shows the
// finding. The check script runs inside a called pipeline, which a replay
// refuses, so its patch can only end unproven.

/// How long an approved demo patch plan runs.
Duration demoAuditPatchDuration = const Duration(seconds: 6);

const _mergeCommit = 'c0ffee5d3f0a4b7e9c1d2a6b8e4f7091a3c5d7e9';
const _replayRefusal =
    'the node ran inside a called pipeline, which a replay does not support';

/// Not on the wire: the runs a patch's finding rests on.
const _runIdsKey = '_run_ids';

class _StoredPatchPlan {
  _StoredPatchPlan(this.json);

  final Map<String, dynamic> json;
  DateTime? startedAt;
  String? integrationRunId;

  /// The settled patches; empty until the plan has ended.
  List<Map<String, dynamic>> settled = [];

  String get id => json['id'] as String;
  bool get isRunning => json['status'] == 'running';

  Map<String, dynamic> get _plan => json['plan'] as Map<String, dynamic>;

  List<Map<String, dynamic>> get findings =>
      (_plan['findings'] as List).cast<Map<String, dynamic>>();

  List<Map<String, dynamic>> get notPatched =>
      (_plan['not_patched'] as List).cast<Map<String, dynamic>>();

  /// The findings that were not dropped at approval.
  Iterable<Map<String, dynamic>> get kept => findings.where(
    (finding) => !(json['dropped'] as List).contains(finding['verdict_id']),
  );
}

/// The demo server's patch plans. Module-level like the other demo registries:
/// each screen builds its own service fake, and they must agree.
class DemoAuditPatches {
  DemoAuditPatches._();

  static final DemoAuditPatches instance = DemoAuditPatches._();

  final Map<String, _StoredPatchPlan> _plans = {};

  /// Forgets every plan, so a test starts from none.
  void reset() => _plans.clear();

  AuditPatchPlan plan(String deepAuditId, List<String> verdictIds) {
    final findings = <Map<String, dynamic>>[];
    final notPatched = <Map<String, dynamic>>[];
    for (final verdictId in verdictIds) {
      _refuseCovered(verdictId);
      final judged = DemoDeepAudits.instance.judged(deepAuditId, verdictId);
      if (judged == null) {
        throw _refusal(
          'deep audit $deepAuditId has no verdict $verdictId',
          'verdict_ids',
        );
      }
      final reason = _unpatchableReason(judged.verdict);
      if (reason == null) {
        findings.add(_planFinding(judged.verdict, judged.node));
      } else {
        notPatched.add({
          ..._identityOf(judged.verdict, judged.node),
          'reason': reason,
        });
      }
    }
    final now = DateTime.now().toUtc().toIso8601String();
    final plan = _StoredPatchPlan({
      'id': 'demo-patch-plan-${_plans.length + 1}',
      'deep_audit_id': deepAuditId,
      'status': 'proposed',
      'plan': {'findings': findings, 'not_patched': notPatched},
      'cap_tokens': findings.fold<int>(
        0,
        (sum, finding) => sum + (finding['estimate_tokens'] as int),
      ),
      'approved_cap_tokens': null,
      'dropped': const <String>[],
      'status_reason': null,
      'created_at': now,
      'updated_at': now,
    });
    _plans[plan.id] = plan;
    return _serve(plan);
  }

  void _refuseCovered(String verdictId) {
    for (final plan in _plans.values) {
      for (final patch in _patchesOf(plan)) {
        if (patch['verdict_id'] == verdictId &&
            AuditPatch.fromJson(patch).blocksAnother) {
          throw _refusal(
            'verdict $verdictId already has patch ${patch['patch_id']}, which '
            'is ${patch['status']}',
            'verdict_ids',
          );
        }
      }
    }
  }

  static String? _unpatchableReason(Map<String, dynamic> verdict) {
    final String? reason;
    if (verdict['verdict'] != AuditVerdictKind.finding.wireName) {
      reason = "the verdict is '${verdict['verdict']}', not a finding";
    } else if (verdict['scope'] == AuditScope.fit.wireName) {
      reason =
          'a fit finding asks for another node type or topology, which a '
          'patched copy of the node cannot give';
    } else {
      reason = null;
    }
    return reason;
  }

  static Map<String, dynamic> _identityOf(
    Map<String, dynamic> verdict,
    Map<String, dynamic> node,
  ) => {
    'verdict_id': verdict['verdict_id'],
    'node_identity': verdict['node_identity'],
    'scope': verdict['scope'],
    'judged_definition_hash': node['definition_hash'],
  };

  static Map<String, dynamic> _planFinding(
    Map<String, dynamic> verdict,
    Map<String, dynamic> node,
  ) {
    final isAgent = node['node_type'] == 'agent';
    final isInCalledPipeline = (verdict['sub_run_depth'] as int) > 0;
    final executions = (node['executions'] as List)
        .cast<Map<String, dynamic>>();
    final source = ((node['sources'] as List).first as Map)['path'] as String;
    final authoring = isAgent ? 2400 : 2300;
    final replay = isAgent
        ? executions.length * 2 * demoReplayDefaultSamples * 1500
        : 0;
    final judging = executions.length * 1900;
    return {
      ..._identityOf(verdict, node),
      'node_type': node['node_type'],
      'severity': verdict['severity'],
      'finding': verdict['reason'],
      'proposal': verdict['proposal'],
      'patchable_files': [source.split('/').last],
      'samples_per_side': isAgent ? demoReplayDefaultSamples : 1,
      'judging_sessions': executions.length,
      'executions': [
        for (final execution in executions)
          {
            'node_run_id': execution['node_run_id'],
            'run_id': execution['run_id'],
            'status': execution['status'],
            'replay_estimate_tokens': replay ~/ executions.length,
            'preflight': {
              'outcome': isInCalledPipeline ? 'refused' : 'ready',
              'code': isInCalledPipeline ? 'node_not_replayable' : null,
              'message': isInCalledPipeline ? _replayRefusal : null,
            },
          },
      ],
      'can_be_proven': !isInCalledPipeline,
      'estimate': {
        'authoring_tokens': authoring,
        'authoring_basis': 'evidence_size',
        'replay_tokens': replay,
        'replay_basis': isAgent ? 'definition_mean' : 'no_model',
        'judging_tokens': judging,
        'judging_basis': 'deep_audit_costs',
      },
      'estimate_tokens': authoring + replay + judging,
    };
  }

  /// [integrationRunId] is the demo run a proven patch is merged by.
  AuditPatchPlan approve(
    String planId, {
    required List<String> drop,
    required int capTokens,
    required String integrationRunId,
  }) {
    final plan = _find(planId);
    if (plan.json['status'] != 'proposed') {
      throw _refusal(
        'the plan is ${plan.json['status']}, not proposed; only a proposed '
        'plan is approved',
        'plan_id',
      );
    }
    if (capTokens > (plan.json['cap_tokens'] as int)) {
      throw _refusal(
        "cap_tokens $capTokens is above the plan's estimate of "
        '${plan.json['cap_tokens']} tokens; an approval can only lower the cap',
        'cap_tokens',
      );
    }
    // Another plan may have patched a finding since this one was made.
    for (final finding in plan.findings) {
      final verdictId = finding['verdict_id'] as String;
      if (!drop.contains(verdictId)) _refuseCovered(verdictId);
    }
    plan.json
      ..['status'] = 'running'
      ..['dropped'] = drop
      ..['approved_cap_tokens'] = capTokens;
    plan
      ..integrationRunId = integrationRunId
      ..startedAt = DateTime.now();
    return _serve(plan);
  }

  AuditPatchPlan read(String planId) => _serve(_find(planId));

  /// The patches of a deep audit, or those that rest on a run, oldest first.
  List<AuditPatch> list({String? deepAuditId, String? runId}) =>
      AuditPatch.parseList([
        for (final plan in _plans.values)
          for (final patch in _patchesOf(plan))
            if (deepAuditId == null
                ? (patch[_runIdsKey] as List).contains(runId)
                : patch['deep_audit_id'] == deepAuditId)
              {...patch, 'patch': null, 'costs': const <Object>[]},
      ]);

  AuditPatchPlan _serve(_StoredPatchPlan plan) {
    final patches = _patchesOf(plan);
    return AuditPatchPlan.fromJson({...plan.json, 'patches': patches});
  }

  /// Ends a running plan whose time has come, and returns its patches.
  List<Map<String, dynamic>> _patchesOf(_StoredPatchPlan plan) {
    final startedAt = plan.startedAt;
    final elapsed = startedAt == null
        ? Duration.zero
        : DateTime.now().difference(startedAt);
    if (plan.isRunning && elapsed >= demoAuditPatchDuration) _finish(plan);
    return [
      for (final (index, entry) in plan.notPatched.indexed)
        {
          ..._patchJson(plan, entry, 'refused-$index'),
          'status': 'not_patched',
          'reason': entry['reason'],
        },
      if (plan.isRunning)
        for (final (index, finding) in plan.kept.indexed)
          {
            ..._patchJson(plan, finding, '$index'),
            'status': _progress(elapsed),
          },
      ...plan.settled,
    ];
  }

  static String _progress(Duration elapsed) {
    final third =
        elapsed.inMilliseconds * 3 ~/ demoAuditPatchDuration.inMilliseconds;
    return const ['authoring', 'replaying', 'judging'][third.clamp(0, 2)];
  }

  static Map<String, dynamic> _patchJson(
    _StoredPatchPlan plan,
    Map<String, dynamic> finding,
    String suffix,
  ) {
    final executions = ((finding['executions'] as List?) ?? const [])
        .cast<Map<String, dynamic>>();
    return {
      'patch_id': '${plan.id}-patch-$suffix',
      'plan_id': plan.id,
      'deep_audit_id': plan.json['deep_audit_id'],
      'verdict_id': finding['verdict_id'],
      'node_identity': finding['node_identity'],
      'scope': finding['scope'],
      'reason': null,
      'comparison_ids': const <String>[],
      'decision': null,
      'finding_path': null,
      'execution_node_run_ids': [
        for (final execution in executions) execution['node_run_id'],
      ],
      'integration': null,
      'definitions': null,
      'patch': null,
      'costs': const <Object>[],
      _runIdsKey: [for (final execution in executions) execution['run_id']],
    };
  }

  // -- the end of a plan ------------------------------------------------------

  /// Writes, replays and judges the kept findings in plan order while each
  /// step's estimate fits the cap.
  void _finish(_StoredPatchPlan plan) {
    final cap = plan.json['approved_cap_tokens'] as int;
    var spent = 0;
    for (final (index, finding) in plan.kept.indexed) {
      final patch = _patchJson(plan, finding, '$index');
      final steps = _paySteps(finding, spent, cap);
      spent += steps.costs.fold<int>(
        0,
        (sum, cost) => sum + (cost['charged_tokens'] as int),
      );
      plan.settled.add({
        ...patch,
        'costs': steps.costs,
        if (steps.costs.isNotEmpty)
          'patch': {
            'assets': {
              for (final file in finding['patchable_files'] as List) file: '',
            },
            'reason': _changeSummary(finding),
          },
        ..._decide(plan, patch, finding, steps.costs, steps.stoppedBy),
      });
    }
    plan.json['status'] = 'completed';
  }

  /// The steps that fit the cap, and the reason when one did not.
  static ({List<Map<String, dynamic>> costs, String? stoppedBy}) _paySteps(
    Map<String, dynamic> finding,
    int spentBefore,
    int cap,
  ) {
    final estimate = finding['estimate'] as Map<String, dynamic>;
    final costs = <Map<String, dynamic>>[];
    String? stoppedBy;
    var spent = spentBefore;
    for (final (kind, step) in const [
      ('author', 'authoring'),
      ('replay', 'replay'),
      ('judge', 'judging'),
    ]) {
      // A refused replay costs nothing and leaves nothing to judge.
      if (kind != 'author' && finding['can_be_proven'] == false) break;
      final tokens = estimate['${step}_tokens'] as int;
      if (spent + tokens > cap) {
        stoppedBy =
            'spend cap reached: $spent tokens are spent and the next $kind '
            'step is estimated at $tokens, which exceeds the approved cap of '
            '$cap';
        break;
      }
      final measured = tokens * 9 ~/ 10;
      spent += measured;
      costs.add({
        'kind': kind,
        'state': 'done',
        'estimate_tokens': tokens,
        'measured_tokens': measured,
        'charged_tokens': measured,
      });
    }
    return (costs: costs, stoppedBy: stoppedBy);
  }

  static String _changeSummary(Map<String, dynamic> finding) =>
      finding['node_type'] == 'agent'
      ? 'The brief asks for less reading and states the form of the answer.'
      : 'The script now tries again when the connection is lost.';

  static Map<String, dynamic> _decide(
    _StoredPatchPlan plan,
    Map<String, dynamic> patch,
    Map<String, dynamic> finding,
    List<Map<String, dynamic>> costs,
    String? stoppedBy,
  ) {
    final wasReplayed = costs.any((cost) => cost['kind'] == 'replay');
    final evidence = wasReplayed ? _replay(patch, finding) : null;
    final execution = (patch['execution_node_run_ids'] as List).first;
    final Map<String, dynamic> decision;
    if (costs.isEmpty) {
      decision = {'status': 'not_patched', 'reason': stoppedBy};
    } else if (evidence == null) {
      decision = {
        'status': 'unproven',
        'reason':
            stoppedBy ??
            'the replay of execution $execution was refused: $_replayRefusal',
      };
    } else if (stoppedBy != null) {
      decision = {
        'status': 'unproven',
        'reason': stoppedBy,
        'comparison_ids': evidence['comparison_ids'],
      };
    } else if (finding['node_type'] == 'agent') {
      decision = {
        'status': 'unproven',
        'reason': finding['scope'] == AuditScope.efficiency.wireName
            ? 'on execution $execution the median tokens rose from '
                  '${_medianOf(evidence, 'original')} to '
                  '${_medianOf(evidence, 'patched')}'
            : 'the auditor still finds it on the patched side of execution '
                  '$execution',
        'decision': evidence,
        'comparison_ids': evidence['comparison_ids'],
      };
    } else {
      decision = {
        'status': 'proven',
        'decision': evidence,
        'comparison_ids': evidence['comparison_ids'],
        'finding_path':
            '/demo/.artalized/runs/${plan.id}/repair-findings/'
            '${patch['patch_id']}.json',
        'integration': {
          'status': 'merged',
          'reason': null,
          'run_id': plan.integrationRunId,
          'run_status': 'completed',
          'commit': _mergeCommit,
          'merged_at': DateTime.now().toUtc().toIso8601String(),
        },
        'definitions': _change(finding),
      };
    }
    return decision;
  }

  static Object? _medianOf(Map<String, dynamic> evidence, String side) =>
      (((evidence['executions'] as List).first as Map)[side]
          as Map)['median_tokens'];

  /// Replays each execution and returns the figures the decision rests on.
  static Map<String, dynamic> _replay(
    Map<String, dynamic> patch,
    Map<String, dynamic> finding,
  ) {
    final isAgent = finding['node_type'] == 'agent';
    final stillFound =
        isAgent && finding['scope'] != AuditScope.efficiency.wireName;
    final executions = <Map<String, dynamic>>[];
    for (final (index, execution) in (finding['executions'] as List).indexed) {
      final comparison = DemoNodeReplay.instance.recordPatchReplay(
        comparisonId: '${patch['patch_id']}-replay-$index',
        nodeRunId: execution['node_run_id'] as String,
        identity: finding['node_identity'] as String,
        runId: execution['run_id'] as String,
        definitionHash: finding['judged_definition_hash'] as String,
        deterministic: !isAgent,
      );
      final samples = comparison.samplesPerSide!;
      // The original script fails again where the recorded execution failed.
      final failed = execution['status'] == 'failed' ? samples : 0;
      Map<String, dynamic> verdict(bool isFinding) => {
        'verdict': isFinding ? 'finding' : 'pass',
        'severity': isFinding ? finding['severity'] : null,
        'reason': '',
      };
      executions.add({
        'node_run_id': execution['node_run_id'],
        'comparison_id': comparison.id,
        'original': {
          'samples': samples,
          'completed': samples - failed,
          'failed': failed,
          'median_tokens': comparison.distributionA?.totalTokens.median?.round(),
          // A script is decided by its test and its failures, so only its
          // patched side is judged.
          'verdict': isAgent ? verdict(stillFound) : null,
        },
        'patched': {
          'samples': samples,
          'completed': samples,
          'failed': 0,
          'median_tokens': comparison.distributionB?.totalTokens.median?.round(),
          'verdict': verdict(stillFound),
        },
      });
    }
    return {
      'scope': finding['scope'],
      'comparison_ids': [for (final e in executions) e['comparison_id']],
      'executions': executions,
      'regression_test': isAgent
          ? null
          : const {'passed_on_installed': false, 'passed_on_patched': true},
    };
  }

  /// The metrics of the node before the merge and in the runs since.
  static Map<String, dynamic> _change(Map<String, dynamic> finding) {
    final hash = finding['judged_definition_hash'] as String;
    List<DemoExecution> executions(
      String definitionHash, {
      required int failed,
      required double seconds,
    }) => [
      for (var index = 0; index < 5; index++)
        DemoExecution(
          nodeRunId: '$definitionHash-$index',
          identity: finding['node_identity'] as String,
          status: index < failed ? 'failed' : 'completed',
          startedAt: '2026-11-0${index + 1}T09:00:00Z',
          durationSeconds: seconds,
          definitionHash: definitionHash,
        ),
    ];
    return demoDefinitionChange(
      executions(hash, failed: 1, seconds: 1.4),
      executions('$hash-merged', failed: 0, seconds: 1.6),
    );
  }

  static PipelineMonitorApiException _refusal(String message, String field) =>
      PipelineMonitorApiException(
        message,
        code: 'invalid_request',
        field: field,
      );

  _StoredPatchPlan _find(String planId) {
    final plan = _plans[planId];
    if (plan == null) throw _refusal('no such audit-patch plan', 'plan_id');
    return plan;
  }
}
