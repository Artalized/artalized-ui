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

void main() {
  group('DagNode.fromJson — server runs.dag payload shape', () {
    test('parses run_state when YAML node has no state field', () {
      final node = DagNode.fromJson({
        'id': '0555bbc4-1e00-41ae-9cc2-ed95ce3b5f2e',
        'type': 'start',
        'name': 'Start #1',
        'run_state': 'completed',
      });
      expect(node.state, DagNodeState.completed);
      expect(node.kind, DagNodeKind.start);
      expect(node.label, 'Start #1');
    });

    test(
        'REQ-UI-139 AC-003: a node recorded as script_with_context reads as '
        'the agent node that replaced it', () {
      final node = DagNode.fromJson({
        'id': 'a95dd760-61ac-4701-a982-3590f7ff5d77',
        'type': 'script_with_context',
        'name': 'Contextual #1',
        'run_state': 'completed',
        'config': {'script': 'reference:pipelines/old.prompt.txt'},
      });
      expect(node.kind, DagNodeKind.agent);
      expect(node.state, DagNodeState.completed);
      expect(node.config.script, 'reference:pipelines/old.prompt.txt');
    });

    test('REQ-PIPELINE-132: the new and the pre-rename type read as a router',
        () {
      for (final type in ['agent_router', 'logic']) {
        final node = DagNode.fromJson({'id': 'route', 'type': type});
        expect(node.kind, DagNodeKind.agentRouter, reason: type);
      }
    });

    test('parses hitl_needed run_state', () {
      final node = DagNode.fromJson({
        'id': '91d3f7a2-1ee0-4c0b-9b95-7ad3c4ebd910',
        'type': 'hitl',
        'name': 'Hitl #10 - Describe',
        'run_state': 'hitl_needed',
      });
      expect(node.state, DagNodeState.hitlNeeded);
      expect(node.kind, DagNodeKind.hitl);
    });

    test('falls back to idle when run_state is null', () {
      final node = DagNode.fromJson({
        'id': 'f75393ba-c73a-4fe6-918a-5edeb1b8d331',
        'type': 'agent',
        'name': 'Agent #2',
        'run_state': null,
      });
      expect(node.state, DagNodeState.idle);
    });

    test('parses failure_reason for failed nodes', () {
      final node = DagNode.fromJson({
        'id': 'f75393ba-c73a-4fe6-918a-5edeb1b8d331',
        'type': 'agent',
        'name': 'Agent #2',
        'run_state': 'failed',
        'failure_reason': "[Errno 2] No such file or directory: 'noop'",
      });
      expect(node.state, DagNodeState.failed);
      expect(node.failureReason, "[Errno 2] No such file or directory: 'noop'");
    });

    test('failureReason is null when server omits the field', () {
      final node = DagNode.fromJson({
        'id': 'a',
        'type': 'agent',
        'name': 'A',
        'run_state': 'completed',
      });
      expect(node.failureReason, isNull);
    });

    test('full DagSnapshot.fromJson with mixed states', () {
      final snapshot = DagSnapshot.fromJson({
        'run_id': 'run-1',
        'nodes': [
          {
            'id': 'a',
            'type': 'start',
            'name': 'Start',
            'run_state': 'completed',
          },
          {
            'id': 'b',
            'type': 'hitl',
            'name': 'HITL',
            'run_state': 'hitl_needed',
          },
          {
            'id': 'c',
            'type': 'agent',
            'name': 'Agent',
            'run_state': null,
          },
        ],
        'edges': [
          {'source': 'a', 'target': 'b'},
          {'source': 'b', 'target': 'c'},
        ],
      });

      expect(snapshot.nodes[0].state, DagNodeState.completed);
      expect(snapshot.nodes[1].state, DagNodeState.hitlNeeded);
      expect(snapshot.nodes[2].state, DagNodeState.idle);
    });
  });

  group('NodeConfig — detail-panel configuration (REQ-UI-036)', () {
    test('parses agent model, inputs, and contract from config blob', () {
      final node = DagNode.fromJson({
        'id': 'plan',
        'type': 'agent',
        'name': 'Plan',
        'run_state': 'completed',
        'config': {
          'model': 'sonnet',
          'contract': 'planner',
          'inputs': {'goal': '\${pipeline.goal}'},
        },
      });
      expect(node.config.model, 'sonnet');
      expect(node.config.contract, 'planner');
      expect(node.config.inputs, {'goal': '\${pipeline.goal}'});
      expect(node.config.hasInlinePrompt, isFalse);
      expect(node.config.isEmpty, isFalse);
    });

    test('parses inline-prompt flag and watch condition', () {
      final agent = DagNode.fromJson({
        'id': 'summarise',
        'type': 'agent',
        'config': {
          'has_inline_prompt': true,
          'prompt': 'Summarise the upstream output.',
        },
      });
      expect(agent.config.hasInlinePrompt, isTrue);
      // REQ-UI-037: full prompt text for the Configuration section.
      expect(agent.config.prompt, 'Summarise the upstream output.');
      expect(agent.config.contract, isNull);

      final watch = DagNode.fromJson({
        'id': 'gate',
        'type': 'watch',
        'config': {
          'condition': {'type': 'schedule', 'cron': '0 * * * *'},
        },
      });
      expect(watch.config.condition!['type'], 'schedule');
    });

    // REQ-UI-139: a file-sourced agent carries its prompt_file address.
    test('parses the prompt_file address', () {
      final agent = DagNode.fromJson({
        'id': 'summarise',
        'type': 'agent',
        'config': {'prompt_file': 'reference:prompts/summarise.md'},
      });
      expect(agent.config.promptFile, 'reference:prompts/summarise.md');
      expect(agent.config.hasInlinePrompt, isFalse);
      expect(agent.config.isEmpty, isFalse);
    });

    test('defaults to empty config when the payload omits it', () {
      final node = DagNode.fromJson({
        'id': 'legacy',
        'type': 'script',
        'run_state': 'completed',
      });
      expect(node.config.isEmpty, isTrue);
    });
  });

  group('NodeOutputChunk stream discriminator', () {
    test('parses the stream field from the wire frame', () {
      final chunk = NodeOutputChunk.fromJson({
        'run_id': 'run-1',
        'node_id': 'summarize',
        'node_run_id': 'nr-1',
        'seq': 0,
        'stream': 'headline',
        'content': 'Drafting the summary',
      });
      expect(chunk.stream, 'headline');
      expect(chunk.content, 'Drafting the summary');
    });

    test('defaults to stdout when the server omits the field', () {
      final chunk = NodeOutputChunk.fromJson({
        'run_id': 'run-1',
        'node_id': 'summarize',
        'content': 'legacy frame',
      });
      expect(chunk.stream, 'stdout');
    });
  });

  group('DagEdge.fromJson: edge kinds (REQ-BUG-041)', () {
    test('parses a conditional edge and its condition', () {
      final edge = DagEdge.fromJson(const {
        'source': 'gate',
        'target': 'work',
        'kind': 'conditional',
        'when': 'nodes.gate.proceed == true',
      });
      expect(edge.kind, DagEdgeKind.conditional);
      expect(edge.when, 'nodes.gate.proceed == true');
      expect(edge.maxAttempts, isNull);
    });

    test('parses a retry edge whose budget is a number or a setting', () {
      final edge = DagEdge.fromJson(const {
        'source': 'decide',
        'target': 'attempt',
        'kind': 'retry',
        'max_attempts': 2,
      });
      expect(edge.kind, DagEdgeKind.retry);
      expect(edge.maxAttempts, 2);

      final fromSetting = DagEdge.fromJson(const {
        'source': 'decide',
        'target': 'attempt',
        'kind': 'retry',
        'max_attempts': {'setting': 'review_attempts', 'offset': -1},
      });
      expect(fromSetting.maxAttempts, isNull);
      expect(fromSetting.maxAttemptsSetting?.setting, 'review_attempts');
      expect(fromSetting.maxAttemptsSetting?.offset, -1);
    });

    test('reads an absent or unknown kind as a data edge', () {
      for (final kind in [null, 'data', 'later_kind']) {
        final edge = DagEdge.fromJson({
          'source': 'a',
          'target': 'b',
          'kind': ?kind,
        });
        expect(edge.kind, DagEdgeKind.data, reason: 'kind: $kind');
      }
    });
  });
}
