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
import 'package:artalized_ui/src/demo/demo_nested_run.dart';
import 'package:flutter_test/flutter_test.dart';

// REQ-UI-113: the offline demo serves a three-level nested run through the
// scoped runs.dag / hitl.history surfaces and tags its live chunks by scope.
void main() {
  late DemoPipelineMonitorApiService service;

  setUp(() async {
    service = DemoPipelineMonitorApiService();
    await service.initialize('demo-project', demoNestedPipelineId);
  });
  tearDown(() => service.dispose());

  test('three scoped levels resolve and an unknown scope is rejected',
      () async {
    final top = await service.getDag(demoNestedRunId);
    expect(top.nodes.firstWhere((n) => n.id == 'review').subRunScopes,
        [demoNestedBranchOneScope, demoNestedBranchTwoScope]);
    final branch =
        await service.getScopedDag(demoNestedRunId, demoNestedBranchOneScope);
    expect(branch.nodes.firstWhere((n) => n.id == 'validate').subRunScopes,
        [demoNestedDeepScope]);
    final deep = await service.getScopedDag(demoNestedRunId, demoNestedDeepScope);
    expect(deep.nodes.map((n) => n.id), [demoNestedStreamingNodeId, 'verdict']);
    expect(
      service.getScopedDag(demoNestedRunId, '$demoNestedRunId/nope'),
      throwsA(isA<PipelineMonitorApiException>()),
    );
  });

  test('live chunks carry their own scope, and the deep thread history is '
      'scoped', () async {
    final chunks = <NodeOutputChunk>[];
    final sub = service.outputChunks
        .where((chunk) => chunk.runId == demoNestedRunId)
        .listen(chunks.add);
    addTearDown(sub.cancel);
    await service.subscribeRun(demoNestedRunId);
    await Future<void>.delayed(const Duration(milliseconds: 2800));
    expect(chunks.map((c) => c.variableScope).toSet(),
        {demoNestedRunId, demoNestedDeepScope});

    final deepHistory = await service.fetchScopedThreadHistory(
        demoNestedRunId, demoNestedStreamingNodeId, demoNestedDeepScope);
    expect(deepHistory.nodeRunId, demoNestedDeepNodeRunId);
    expect(deepHistory.outputChunks, isNotEmpty);
    final topHistory = await service.fetchScopedThreadHistory(
        demoNestedRunId, demoNestedStreamingNodeId, demoNestedRunId);
    expect(topHistory.outputChunks, isEmpty);
  });
}
