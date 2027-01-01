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

// Guards the offline-demo editor surface (TRD "Demo Is the Living Reference"):
// the demo editor must serve pipelines that exercise the topology constructs so
// the fan-out / pipeline editors and the dynamic-fan-out canvas cue render
// without a live server.
void main() {
  const workspace = '/tmp/demo-project';

  Future<EditorNode> nodeFrom(String config, String nodeId) async {
    final service = DemoPipelineEditorApiService();
    final yaml = (await service.readPipeline(workspace, config)).yaml;
    final result = parsePipelineYaml(yaml);
    expect(
      result.isSuccess,
      isTrue,
      reason: 'demo pipeline $config must parse',
    );
    return result.state!.nodes.firstWhere((n) => n.id == nodeId);
  }

  test(
    'static fan-out demo serves a fan-out node with an items list',
    () async {
      final regions = await nodeFrom(
        'reference:pipelines/example-fan-out-static.yaml',
        'cb30f272-2e94-4eaa-a4db-6a62ed9e8af7',
      );
      expect(regions.type, DagNodeKind.fanOut);
      expect(regions.isDynamic, isFalse);
      expect(regions.items, ['alpha', 'beta']);
    },
  );

  test(
    'dynamic fan-out demo serves a dynamic fan-out node with a policy',
    () async {
      final regions = await nodeFrom(
        'reference:pipelines/example-fan-out-dynamic.yaml',
        'bcd53bf8-8ba6-4eba-a5b5-be2b523c5519',
      );
      expect(regions.type, DagNodeKind.fanOut);
      expect(regions.isDynamic, isTrue);
      expect(regions.items, isNull);
      expect(regions.fanOutPolicy, 'fail_fast');
    },
  );

  test(
    'agent prompt_file demo serves a contextual node with additional context',
    () async {
      final contextual = await nodeFrom(
        'reference:pipelines/example-agent-prompt-file.yaml',
        'a95dd760-61ac-4701-a982-3590f7ff5d77',
      );
      expect(contextual.type, DagNodeKind.agent);
      expect(contextual.promptFile,
          'reference:pipelines/example-agent-prompt-file.prompt.md');
      expect(contextual.additionalContext, 'extra-context payload');
    },
  );

  test('agent-dialogue demo serves a two-node pipeline with an interactive '
      'concierge node', () async {
    final service = DemoPipelineEditorApiService();
    final yaml = (await service.readPipeline(
      workspace,
      '.artalized/pipelines/agent-dialogue.yaml',
    )).yaml;
    final result = parsePipelineYaml(yaml);
    expect(
      result.isSuccess,
      isTrue,
      reason: 'demo agent-dialogue pipeline must parse',
    );
    final state = result.state!;
    expect(state.nodes, hasLength(2));
    final concierge = state.nodes.firstWhere(
      (n) => n.id == 'e4a9d271-3b85-4c60-8f12-7a05c9e6b2d4',
    );
    expect(concierge.interactive, isTrue);
  });

  test(
      'agent prompt_file demo serves a contextual node with additional context',
      () async {
    final contextual = await nodeFrom(
      'reference:pipelines/example-agent-prompt-file.yaml',
      'a95dd760-61ac-4701-a982-3590f7ff5d77',
    );
    expect(contextual.type, DagNodeKind.agent);
      expect(contextual.promptFile,
          'reference:pipelines/example-agent-prompt-file.prompt.md');
    expect(contextual.additionalContext, 'extra-context payload');
  });

  test(
      'example-base-session demo serves a shared-context node naming its base',
      () async {
    final downstream = await nodeFrom(
      'reference:pipelines/example-base-session.yaml',
      'c3a8f905-6d1e-4b7a-9c04-2e5b8a1f6d93',
    );
    expect(downstream.context, 'shared');
    expect(downstream.baseSession, 'base');

    final sibling = await nodeFrom(
      'reference:pipelines/example-base-session.yaml',
      '9e4c2b71-8a0d-4f36-b5e2-3d7a1c6f9b84',
    );
    expect(sibling.context, 'shared');
    expect(sibling.baseSession, isNull);
  });

  test(
      'shared-context-base demo scenario has apply name plan directly, '
      "skipping note's aside", () async {
    final apply = await nodeFrom(
      '.artalized/pipelines/shared-context-base.yaml',
      'e91a4c73-5d0b-4f28-9c6a-2b8e1d5a7f34',
    );
    expect(apply.context, 'shared');
    expect(apply.baseSession, 'plan');
  });

  test(
      'example-pipeline-base-session demo serves a pipeline node handing '
      'its base session to a callee', () async {
    final sub = await nodeFrom(
      'reference:pipelines/example-pipeline-base-session.yaml',
      '5e3a5d28-a2e1-4136-be1a-38485f3e0c8a',
    );
    expect(sub.type, DagNodeKind.pipeline);
    expect(sub.pipelineRef, 'example-pipeline-base-session-callee');
    expect(sub.baseSession, 'base');

    final step = await nodeFrom(
      '.artalized/pipelines/example-pipeline-base-session-callee.yaml',
      'f158d0e8-d72e-4172-a777-cbe00d3be984',
    );
    expect(step.context, 'shared');
    expect(step.baseSession, 'inputs.caller_session');
  });

  test('default demo pipeline serves a pipeline node with a sub-pipeline ref',
      () async {
    // The default demo pipeline's nodes carry no `uuid:` sidecar, so the parser
    // assigns generated ids; match the pipeline node by type instead.
    final service = DemoPipelineEditorApiService();
    final yaml = (await service.readPipeline(
            workspace, '.artalized/pipelines/development.yaml'))
        .yaml;
    final result = parsePipelineYaml(yaml);
    expect(result.isSuccess, isTrue);
    final subcheck =
        result.state!.nodes.firstWhere((n) => n.type == DagNodeKind.pipeline);
    expect(subcheck.pipelineRef, 'sub-validate');
  });

  test('REQ-UI-107: copying the prompt-file example offers its mock binding',
      () async {
    final targets = await DemoPipelineEditorApiService().bindingCopyTargets(
      '/workspace',
      'reference:pipelines/example-agent-prompt-file.yaml',
    );
    expect(targets.map((t) => t.path),
        ['.artalized/bindings/example-agent-prompt-file.mock.binding.yaml']);
  });
}
