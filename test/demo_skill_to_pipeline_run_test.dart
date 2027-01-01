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

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

// REQ-PLATFORM-053: the offline demo serves a skill-to-pipeline run paused at
// the nested improver's closing review gate, its one interaction point.
const _pipelineId = 'demo-skill-to-pipeline-example';

void main() {
  test('the catalog lists the wrapper and the pack pipeline', () async {
    final configs = (await DemoPipelineApiService().listPipelines(
      'demo-project',
    )).map((pipeline) => pipeline.pipelineConfig);
    expect(
      configs,
      containsAll([
        '.artalized/pipelines/skill-to-pipeline-example.yaml',
        'artalized:pipelines/skill-to-pipeline.yaml',
      ]),
    );
  });

  test('the nested review gate opens with its report and completes the run '
      'when approved', () async {
    final service = DemoPipelineMonitorApiService();
    addTearDown(service.dispose);
    await service.initialize('demo-project', _pipelineId);

    final pending = await service.hitlPending.first.timeout(
      const Duration(seconds: 2),
    );
    expect(pending.nodeId, 'gate');
    final runId = (await service.listRuns()).first.id;
    expect(pending.runId, runId);

    // The gate sits two scopes down: wrapper -> skill-to-pipeline -> improver.
    final top = await service.getDag(runId);
    final outerScope = top.nodes
        .singleWhere((node) => node.id == 'vet')
        .singleSubRunScope!;
    final outer = await service.getScopedDag(runId, outerScope);
    expect(outer.nodes.map((node) => node.id), [
      'begin',
      'validate',
      'generate',
      'stage',
      'improve',
      'report',
    ]);
    final gateScope = outer.nodes
        .singleWhere((node) => node.id == 'improve')
        .singleSubRunScope!;
    expect(pending.variableScope, gateScope);
    final gate = (await service.getScopedDag(runId, gateScope)).nodes
        .singleWhere((node) => node.id == 'gate');
    expect(gate.state, DagNodeState.hitlNeeded);

    final prompt = service.hitlPromptChunks.first;
    await service.fetchPrompt(runId, pending.nodeRunId);
    expect((await prompt).reviewContent, isNotNull);
    final history = await service.fetchScopedThreadHistory(
      runId,
      'gate',
      gateScope,
    );
    expect(history.turns.single.reviewContent, isNotNull);
    expect(history.turns.single.response, isNull);

    final completed = <String>[];
    final subscription = service.stateChanges
        .where((change) => change.state == DagNodeState.completed)
        .listen((change) => completed.add(change.nodeId));
    addTearDown(subscription.cancel);
    await service.respondToHitlReviewDecide(
      runId,
      pending.nodeRunId,
      decision: 'approved',
    );
    await Future<void>.delayed(Duration.zero);
    expect(completed, ['gate', 'apply', 'improve', 'report', 'vet']);
  });
}
