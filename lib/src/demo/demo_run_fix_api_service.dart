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

import 'dart:async';
import 'dart:convert';

import '../models/pipeline.dart';
import '../models/run_fix.dart';
import '../run_fix/run_fix_api_service.dart';
import 'demo_fix_helper_api_service.dart' show demoUnifiedDiff;
import 'demo_run_fix.dart';
import 'demo_services.dart';

const Duration _demoStepTime = Duration(milliseconds: 500);
const String _demoGateNodeRunId = 'demo-run-fix-gate';

// The failed nodes of the seeded failed run of the demo pipeline, which shows
// the choice between them and the two remedies that change no file.
const _demoPipelineFailedNodes = [
  'deploy',
  'push_release',
  'publish_docs',
  'open_pull_request',
];

/// REQ-UI-134: the offline stand-in for `runs.fix` and the run-fix-helper
/// pipeline. Its documents have the server's wire shape and go through the same
/// parser as the live client's. Nothing changes before an approval.
class DemoRunFixApiService implements RunFixApiService {
  DemoRunFixApiService({Duration stepTime = _demoStepTime})
    : _stepTime = stepTime;

  final Duration _stepTime;
  final DemoRunFixWorld _world = DemoRunFixWorld.instance;
  final Map<String, _DemoHandOver> _handOvers = {};

  @override
  Future<Pipeline?> findHelper(String projectId) async {
    final pipelines = await DemoPipelineApiService().listPipelines(projectId);
    return pipelines
        .where((p) => p.pipelineConfig == runFixHelperPipelineConfig)
        .firstOrNull;
  }

  @override
  Future<({String helperRunId, String nodeId})> start({
    required String projectId,
    required String runId,
    String? nodeId,
  }) async {
    final node = nodeId ?? _onlyFailedNode(runId);
    final helperRunId = _world.startHelperRun();
    _handOvers[helperRunId] = _DemoHandOver(runId: runId, nodeId: node);
    return (helperRunId: helperRunId, nodeId: node);
  }

  String _onlyFailedNode(String runId) {
    final failedNodes = switch (runId) {
      demoFailedRunId => _demoPipelineFailedNodes,
      demoRefusedRunId => const <String>[],
      _ => const [demoFailingScriptNodeId],
    };
    if (failedNodes.length == 1) return failedNodes.single;
    throw RunFixApiException(
      'Name the node to fix: this run has '
      '${failedNodes.isEmpty ? 'no failed node' : '${failedNodes.length} failed nodes'}',
      code: RunFixApiException.codeNodeRequired,
      failedNodes: failedNodes,
    );
  }

  @override
  Stream<RunFixEvent> watch({
    required String projectId,
    required String helperRunId,
  }) {
    final handOver = _handOvers[helperRunId]!;
    unawaited(_propose(helperRunId, handOver, RunFixStep.explaining));
    return handOver.events.stream;
  }

  Future<void> _propose(
    String helperRunId,
    _DemoHandOver handOver,
    RunFixStep firstStep,
  ) async {
    for (final step in [firstStep, RunFixStep.preparing]) {
      handOver.emit(RunFixProgress(step));
      await Future<void>.delayed(_stepTime);
    }
    if (handOver.events.isClosed) return;
    final proposalJson = jsonEncode(_proposalOf(handOver));
    _world.moveHelperRun(
      helperRunId,
      DemoHelperPhase.waiting,
      proposalJson: proposalJson,
    );
    handOver.emit(
      RunFixProposalReady(
        proposal: RunFixDocument.parseProposal(
          jsonEncode({'proposal': proposalJson}),
        ),
        nodeRunId: _demoGateNodeRunId,
      ),
    );
  }

  Map<String, dynamic> _proposalOf(_DemoHandOver handOver) =>
      switch ((handOver.runId, handOver.nodeId)) {
        (demoFailedRunId, 'deploy') => _inputsProposal(),
        (demoFailedRunId, 'publish_docs') => _grantProposal(),
        (demoFailingScriptRunId, _)
            when handOver.editedContent != null ||
                _world.scriptText == demoFailingScriptText =>
          _diffProposal(handOver),
        (demoFailingScriptRunId, _) => _explanation(
          'The script no longer has the typo the run failed on. Continue the '
          'failed run or start a new one.',
        ),
        _ => _explanation(
          'The failure comes from a system outside the workspace, which a '
          'change to the pipeline or its scripts cannot repair.',
        ),
      };

  Map<String, dynamic> _diffProposal(_DemoHandOver handOver) {
    final proposed =
        handOver.editedContent ??
        _world.scriptText.replaceFirst('"stagging"', '"staging"');
    return {
      'label': 'fix_proposed',
      'cause':
          'The script deploys to "stagging", which is not one of the targets '
          'it accepts. The name is misspelt: it should read "staging".',
      'remedy': {
        'kind': 'diff',
        'file': demoFailingScriptFile,
        'summary': 'Correct the deploy target',
        'diff': demoUnifiedDiff(
          demoFailingScriptFile,
          _world.scriptText,
          proposed,
        ),
      },
      'followup': {
        'kind': 'continue',
        'run_id': handOver.runId,
        'expected_difference': demoFailingScriptFile,
      },
      'proposed_content': proposed,
      'edited': handOver.editedContent != null,
    };
  }

  static Map<String, dynamic> _inputsProposal() => {
    'label': 'fix_proposed',
    'cause':
        'The run was started with port 8443, and nothing listens there. The '
        'deploy target answers on port 8080.',
    'remedy': {
      'kind': 'inputs',
      'summary': 'Use the port the target listens on',
      'inputs': {'port': '8080'},
    },
    'followup': {
      'kind': 'new_trigger',
      'pipeline': demoMainPipelineConfig,
      'inputs': {'port': '8080'},
    },
  };

  static Map<String, dynamic> _grantProposal() {
    const command = 'artalized pack grant --capability network --pack demo';
    return {
      'label': 'fix_proposed',
      'cause':
          'Publishing needs the network, and the pack of this node is not '
          'granted it.',
      'remedy': {
        'kind': 'grant',
        'summary': 'Grant the network capability',
        'capability': 'network',
        'pack': 'demo',
        'command': command,
      },
      'followup': {
        'kind': 'new_trigger',
        'pipeline': demoMainPipelineConfig,
        'inputs': const <String, dynamic>{},
        'after': command,
      },
    };
  }

  static Map<String, dynamic> _explanation(String cause) => {
    'label': 'explanation_only',
    'cause': cause,
    'remedy': null,
    'followup': null,
  };

  @override
  Future<void> approve(String helperRunId, String nodeRunId) async {
    final handOver = _handOvers[helperRunId]!;
    final proposal = _proposalOf(handOver);
    handOver.emit(const RunFixProgress(RunFixStep.applying));
    await Future<void>.delayed(_stepTime);
    final proposedContent = proposal['proposed_content'];
    final applied = proposedContent is String;
    if (applied) _world.scriptText = proposedContent;
    _world.moveHelperRun(helperRunId, DemoHelperPhase.completed);
    handOver
      ..emit(
        RunFixCompleted(
          RunFixDocument.parseResult(
            jsonEncode({
              'result': jsonEncode({
                ...proposal,
                'applied': applied,
                'file': applied ? demoFailingScriptFile : '',
              }),
            }),
          ),
        ),
      )
      ..close();
  }

  @override
  Future<void> submitEdit(
    String helperRunId,
    String nodeRunId,
    String editedContent,
  ) async {
    final handOver = _handOvers[helperRunId]!..editedContent = editedContent;
    unawaited(_propose(helperRunId, handOver, RunFixStep.preparing));
  }

  @override
  Future<void> cancel({
    required String projectId,
    required String helperRunId,
  }) async {
    _world.moveHelperRun(helperRunId, DemoHelperPhase.cancelled);
    _handOvers[helperRunId]!
      ..emit(const RunFixCancelled())
      ..close();
  }

  @override
  Future<String> continueRun({
    required String projectId,
    required String runId,
  }) async => _world.continueFailedRun();

  @override
  Future<({Pipeline pipeline, String runId})> startNewRun({
    required String projectId,
    required RunFixNewTrigger trigger,
    String? bindingProfile,
  }) async {
    final pipelines = await DemoPipelineApiService().listPipelines(projectId);
    final pipeline = pipelines.firstWhere(
      (p) => p.pipelineConfig == trigger.pipelineConfig,
    );
    final runId = await DemoPipelineLauncherApiService().triggerPipeline(
      pipeline.id,
      bindingProfile: bindingProfile,
    );
    return (pipeline: pipeline, runId: runId!);
  }
}

class _DemoHandOver {
  _DemoHandOver({required this.runId, required this.nodeId});

  final String runId;
  final String nodeId;
  final StreamController<RunFixEvent> events = StreamController<RunFixEvent>();
  String? editedContent;

  void emit(RunFixEvent event) {
    if (!events.isClosed) events.add(event);
  }

  void close() => unawaited(events.close());
}
