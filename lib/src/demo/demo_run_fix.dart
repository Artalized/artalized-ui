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

import 'dart:convert';

import '../models/dag_snapshot.dart';
import '../models/node_usage.dart';
import '../models/pipeline.dart';
import '../models/pipeline_run.dart';
import '../models/run_fix.dart';
import '../models/run_usage_ledger.dart';

// REQ-UI-134: the offline counterpart of the platform's `failing-script-fix`
// demo pipeline and its failed-run helper. A run fails at `deploy` on a typo in
// its script; the helper proposes the one-line fix, and the continuation of the
// failed run then completes. [DemoRunFixWorld] holds the runs that come into
// being on the way, so the monitor fake can show the helper's own run and the
// continuation (see demo_run_fix_api_service.dart for the helper itself).

const demoFailingScriptPipelineId = 'demo-failing-script-fix';
const demoFailingScriptRunId = 'demo-run-scriptfix1';
const demoFailingScriptNodeId = 'deploy';
const demoFailingScriptFile = 'demo/scripts/failing_script_fix_deploy.py';
const demoRunFixHelperPipelineId = 'demo-run-fix-helper';
const demoRunFixGateNodeId = 'gate';

const demoFailingScriptPipeline = Pipeline(
  id: demoFailingScriptPipelineId,
  pipelineConfig: '.artalized/pipelines/failing-script-fix.yaml',
  status: 'registered',
  pack: 'artalized/demo',
);

const demoRunFixHelperPipeline = Pipeline(
  id: demoRunFixHelperPipelineId,
  pipelineConfig: runFixHelperPipelineConfig,
  status: 'registered',
  userInvocable: false,
  pack: 'artalized/artalized',
);

const _failureReason =
    "Script node 'deploy' exited with code 1: [failing-script-fix] unknown "
    "deploy target 'stagging'; expected one of: staging, production";

/// The failed run, started [startedAt] and ended [endedAt].
PipelineRun demoFailingScriptRun({
  required String startedAt,
  required String endedAt,
}) => PipelineRun(
  id: demoFailingScriptRunId,
  runNumber: 1,
  branch: 'main',
  status: 'failed',
  startedAt: startedAt,
  endedAt: endedAt,
  failureReason: "node 'deploy' failed: $_failureReason",
  failureKind: 'node_failure',
  bindingProfile: 'mock',
);

final _acceptedTarget = RegExp('DEPLOY_TARGET = "(staging|production)"');

/// The deploy script as the failed run left it.
const demoFailingScriptText = '''
import sys

KNOWN_TARGETS = ("staging", "production")
DEPLOY_TARGET = "stagging"


def main() -> int:
    if DEPLOY_TARGET not in KNOWN_TARGETS:
        print(f"unknown deploy target '{DEPLOY_TARGET}'", file=sys.stderr)
        return 1
    print(f"deploy -- target '{DEPLOY_TARGET}' accepted")
    return 0


if __name__ == "__main__":
    sys.exit(main())
''';

DagSnapshot _scriptRunDag(String runId, {required bool failed}) =>
    _chain(runId, [
      const DagNode(
        id: 'main',
        label: 'Main',
        kind: DagNodeKind.start,
        state: DagNodeState.completed,
      ),
      const DagNode(
        id: 'prepare',
        label: 'Prepare',
        kind: DagNodeKind.script,
        state: DagNodeState.completed,
        elapsedSeconds: 0.1,
      ),
      DagNode(
        id: demoFailingScriptNodeId,
        label: 'Deploy',
        kind: DagNodeKind.script,
        state: failed ? DagNodeState.failed : DagNodeState.completed,
        resource: 'failing_script_fix_deploy.py',
        failureReason: failed ? _failureReason : null,
        exitCode: failed ? 1 : 0,
        elapsedSeconds: 0.2,
      ),
      DagNode(
        id: 'announce',
        label: 'Announce',
        kind: DagNodeKind.script,
        state: failed ? DagNodeState.idle : DagNodeState.completed,
      ),
    ]);

DagSnapshot _chain(String runId, List<DagNode> nodes) => DagSnapshot(
  runId: runId,
  nodes: nodes,
  edges: [
    for (var index = 1; index < nodes.length; index++)
      DagEdge(source: nodes[index - 1].id, target: nodes[index].id),
  ],
);

/// How far one demo helper run has come.
enum DemoHelperPhase { working, waiting, completed, cancelled }

class _HelperRun {
  _HelperRun(this.run);

  PipelineRun run;
  DemoHelperPhase phase = DemoHelperPhase.working;
  String? proposalJson;
}

/// The helper runs and continuations of this demo session.
class DemoRunFixWorld {
  DemoRunFixWorld._();

  static final DemoRunFixWorld instance = DemoRunFixWorld._();

  final Map<String, _HelperRun> _helperRuns = {};
  PipelineRun? _continuation;

  /// The deploy script on the demo's disk; an approved fix changes it.
  String scriptText = demoFailingScriptText;

  /// Puts back the state the demo starts with.
  void reset() {
    _helperRuns.clear();
    _continuation = null;
    scriptText = demoFailingScriptText;
  }

  String startHelperRun() {
    final number = _helperRuns.length + 1;
    final id = 'demo-run-fixhelper$number';
    _helperRuns[id] = _HelperRun(
      PipelineRun(
        id: id,
        runNumber: number,
        branch: 'main',
        status: 'running',
        startedAt: _now(),
        bindingProfile: 'mock',
      ),
    );
    return id;
  }

  /// Moves a helper run on; [proposalJson] is what its gate shows.
  void moveHelperRun(
    String runId,
    DemoHelperPhase phase, {
    String? proposalJson,
  }) {
    final helper = _helperRuns[runId]!;
    final ended =
        phase == DemoHelperPhase.completed ||
        phase == DemoHelperPhase.cancelled;
    helper
      ..phase = phase
      ..proposalJson = proposalJson ?? helper.proposalJson
      ..run = PipelineRun(
        id: helper.run.id,
        runNumber: helper.run.runNumber,
        branch: helper.run.branch,
        status: ended ? phase.name : 'running',
        startedAt: helper.run.startedAt,
        endedAt: ended ? _now() : null,
        bindingProfile: helper.run.bindingProfile,
      );
  }

  /// Continues the failed run, once: a repeated request answers the same run.
  String continueFailedRun() {
    final now = _now();
    final failed = !_acceptedTarget.hasMatch(scriptText);
    final continuation = _continuation ??= PipelineRun(
      id: 'demo-run-scriptfix2',
      runNumber: 2,
      branch: 'main',
      status: failed ? 'failed' : 'completed',
      startedAt: now,
      endedAt: now,
      failureReason: failed ? "node 'deploy' failed: $_failureReason" : null,
      failureKind: failed ? 'node_failure' : null,
      bindingProfile: 'mock',
    );
    return continuation.id;
  }

  /// The runs of [pipelineId] that this session added.
  List<PipelineRun> runsOf(String? pipelineId) => switch (pipelineId) {
    demoFailingScriptPipelineId => [?_continuation],
    demoRunFixHelperPipelineId => [
      for (final helper in _helperRuns.values) helper.run,
    ],
    _ => const [],
  };

  /// The graph of a run of either pipeline, or null for any other run.
  DagSnapshot? dagOf(String runId) {
    final helper = _helperRuns[runId];
    final continuation = _continuation;
    final DagSnapshot? dag;
    if (runId == demoFailingScriptRunId) {
      dag = _scriptRunDag(runId, failed: true);
    } else if (runId == continuation?.id) {
      dag = _scriptRunDag(runId, failed: continuation!.status == 'failed');
    } else if (helper != null) {
      dag = _helperDag(runId, helper.phase);
    } else {
      dag = null;
    }
    return dag;
  }

  /// The review block of the helper's gate, or null when [runId] shows none.
  List<Map<String, dynamic>>? gateBlocksOf(String runId) {
    final proposal = _helperRuns[runId]?.proposalJson;
    return proposal == null
        ? null
        : [
            {
              'type': 'review',
              'producer_node_id': 'render',
              'in_band_output': jsonEncode({'proposal': proposal}),
              'out_of_band_paths': const <String>[],
            },
          ];
  }

  /// The gate's decision, or null while it waits.
  String? gateDecisionOf(String runId) => switch (_helperRuns[runId]?.phase) {
    DemoHelperPhase.completed => 'approved',
    DemoHelperPhase.cancelled => 'cancelled',
    _ => null,
  };

  bool isHelperRun(String runId) => _helperRuns.containsKey(runId);

  static String _now() => DateTime.now().toUtc().toIso8601String();
}

DagSnapshot _helperDag(String runId, DemoHelperPhase phase) {
  final proposed = phase != DemoHelperPhase.working;
  final gate = switch (phase) {
    DemoHelperPhase.working => DagNodeState.idle,
    DemoHelperPhase.waiting => DagNodeState.hitlNeeded,
    DemoHelperPhase.completed => DagNodeState.completed,
    DemoHelperPhase.cancelled => DagNodeState.cancelled,
  };
  return _chain(runId, [
    const DagNode(
      id: 'begin',
      label: 'Begin',
      kind: DagNodeKind.start,
      state: DagNodeState.completed,
    ),
    const DagNode(
      id: 'stage',
      label: 'Read the failure context',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
      resource: 'run_fix_helper_pipeline.py',
    ),
    DagNode(
      id: 'propose',
      label: 'Explain the failure and propose one fix',
      kind: DagNodeKind.agent,
      state: proposed ? DagNodeState.completed : DagNodeState.running,
      resource: 'run-fix-helper-propose',
      usage: proposed
          ? const NodeUsage(inputTokens: 2140, outputTokens: 310)
          : NodeUsage.empty,
      servedModel: proposed ? 'claude-sonnet-5' : null,
    ),
    DagNode(
      id: 'render',
      label: 'Build the proposal and diff',
      kind: DagNodeKind.script,
      state: proposed ? DagNodeState.completed : DagNodeState.idle,
      resource: 'run_fix_helper_pipeline.py',
    ),
    DagNode(
      id: demoRunFixGateNodeId,
      label: 'Review the proposed fix',
      kind: DagNodeKind.review,
      state: gate,
    ),
    DagNode(
      id: 'apply',
      label: 'Write the approved fix',
      kind: DagNodeKind.script,
      state: switch (phase) {
        DemoHelperPhase.completed => DagNodeState.completed,
        DemoHelperPhase.cancelled => DagNodeState.skipped,
        _ => DagNodeState.idle,
      },
      resource: 'run_fix_helper_pipeline.py',
    ),
  ]);
}

/// The token ledger of a helper run: its one agent call.
RunUsageLedger demoRunFixUsageLedger(String runId) => RunUsageLedger.fromJson({
  'type': 'run_usage',
  'run_id': runId,
  'invocations': const [
    {
      'node_id': 'propose',
      'attempt': 1,
      'served_model': 'claude-sonnet-5',
      'input_tokens': 2140,
      'output_tokens': 310,
      'cache_write_tokens': 0,
      'cache_read_tokens': 0,
      'cache_status': 'cold_start_expected',
    },
  ],
});
