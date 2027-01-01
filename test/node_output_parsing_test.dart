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

// REQ-PIPELINE-057: parseNodeRunOutput maps a node_run record from runs.get
// into a structured NodeOutput the detail pane can render.
void main() {
  group('parseNodeRunOutput', () {
    test(
        'REQ-PIPELINE-135: a pipeline node that captured its callee ending '
        'maps to a PipelineNodeOutput carrying the end status and message', () {
      final output = parseNodeRunOutput({
        'output': 'callee halted: nothing to deliver',
        'output_detail':
            '{"kind": "pipeline", "captured_ending": '
            '{"end_status": "halted", "end_message": "callee halted: nothing to deliver"}}',
      });
      expect(output, isA<PipelineNodeOutput>());
      final ending = (output as PipelineNodeOutput).capturedEnding;
      expect(ending?.endStatus, 'halted');
      expect(ending?.endMessage, 'callee halted: nothing to deliver');
    });

    test(
        'REQ-PIPELINE-135: a pipeline node whose callee completed carries no '
        'captured ending', () {
      final output = parseNodeRunOutput({
        'output': 'done',
        'output_detail': '{"kind": "pipeline", "captured_ending": null}',
      });
      expect(output, isA<PipelineNodeOutput>());
      expect((output as PipelineNodeOutput).capturedEnding, isNull);
    });

    test('agent node maps to a AgentNodeOutput with the transcript', () {
      final output = parseNodeRunOutput({
        'output': 'The change is a one-line docs fix.',
        'output_detail': '{"kind": "agent"}',
      });
      expect(output, isA<AgentNodeOutput>());
      expect(
        (output as AgentNodeOutput).transcript,
        'The change is a one-line docs fix.',
      );
    });

    test(
        'REQ-PIPELINE-058: agent node replays the full output_chunks transcript '
        'instead of only the final result', () {
      final output = parseNodeRunOutput({
        'output': 'FINAL ANSWER',
        'output_detail': '{"kind": "agent"}',
        'output_chunks': [
          'Reasoning: inspect the file',
          '[tool] Read {"path": "a.py"}',
          'FINAL ANSWER',
        ],
      });
      expect(output, isA<AgentNodeOutput>());
      final transcript = (output as AgentNodeOutput).transcript;
      expect(transcript, contains('Reasoning: inspect the file'));
      expect(transcript, contains('[tool] Read'));
      expect(transcript, contains('FINAL ANSWER'));
    });

    test(
        'REQ-PIPELINE-058: agent node with empty output_chunks falls back to '
        'the final result', () {
      final output = parseNodeRunOutput({
        'output': 'FINAL ANSWER',
        'output_detail': '{"kind": "agent"}',
        'output_chunks': <String>[],
      });
      expect((output! as AgentNodeOutput).transcript, 'FINAL ANSWER');
    });

    test('script node maps to a ScriptNodeOutput with stdout text', () {
      final output = parseNodeRunOutput({
        'output': 'hello\n',
        'output_detail': '{"kind": "script"}',
      });
      expect(output, isA<ScriptNodeOutput>());
      expect((output as ScriptNodeOutput).stdout, 'hello\n');
    });

    test('routing script node surfaces real stdout and the routed channel', () {
      // bug-001: a routing script node's `output` is the matched channel key,
      // so the detail blob carries the real stdout/stderr and routed channel.
      // The parser must surface the script output, NOT the channel key.
      final output = parseNodeRunOutput({
        'output': 'validated',
        'output_detail': '{"kind": "script", "routed_channel": "validated", '
            '"stdout": "all checks passed\\n", '
            '"stderr": "warning: deprecated\\n"}',
      });
      expect(output, isA<ScriptNodeOutput>());
      final script = output as ScriptNodeOutput;
      expect(script.stdout, 'all checks passed\n');
      expect(script.stderr, 'warning: deprecated\n');
      expect(script.routedChannel, 'validated');
      // The channel key must never leak into the stdout surface.
      expect(script.stdout, isNot('validated'));
    });

    test('plain script node has a null routedChannel', () {
      final output = parseNodeRunOutput({
        'output': 'hello\n',
        'output_detail': '{"kind": "script"}',
      });
      expect((output as ScriptNodeOutput).routedChannel, isNull);
    });

    test('agent router node carries selected channel and rationale', () {
      final output = parseNodeRunOutput({
        'output': 'approve',
        'output_detail':
            '{"kind": "agent_router", "selected_channel": "approve", '
            '"criteria": "Is it safe?"}',
      });
      expect(output, isA<AgentRouterNodeOutput>());
      final logic = output as AgentRouterNodeOutput;
      expect(logic.branchDecision, 'approve');
      expect(logic.rationale, 'Is it safe?');
    });

    test('an output recorded before the rename still shows its decision', () {
      final output = parseNodeRunOutput({
        'output': 'approve',
        'output_detail': '{"kind": "logic", "selected_channel": "approve"}',
      });
      expect((output as AgentRouterNodeOutput).branchDecision, 'approve');
    });

    test('agent router node without criteria leaves rationale null', () {
      final output = parseNodeRunOutput({
        'output': 'approve',
        'output_detail': '{"kind": "agent_router", "selected_channel": "approve"}',
      });
      expect((output as AgentRouterNodeOutput).rationale, isNull);
    });

    test('node with no output and no detail returns null', () {
      expect(parseNodeRunOutput({'output': null, 'output_detail': null}), isNull);
    });

    test('converge merge surfaces its pass-through output and source (arch-002)',
        () {
      final output = parseNodeRunOutput({
        'output': 'Optimization plan approved for execution.',
        'output_detail':
            '{"kind": "merge", "source_label": "auto_approve"}',
      });
      expect(output, isA<MergeNodeOutput>());
      final merge = output as MergeNodeOutput;
      expect(merge.passThrough, 'Optimization plan approved for execution.');
      expect(merge.sourceLabel, 'auto_approve');
    });

    test('sync-barrier merge (empty pass-through) returns null so the UI '
        'shows the synchronisation completion card (arch-002)', () {
      // The engine only tags kind:merge with a non-empty pass-through; a pure
      // sync barrier leaves the node_run output-less. Guard the empty case too.
      expect(
        parseNodeRunOutput({'output': '', 'output_detail': '{"kind": "merge"}'}),
        isNull,
      );
    });

    test('converge merge without a recorded source leaves sourceLabel null',
        () {
      final output = parseNodeRunOutput({
        'output': 'passed through',
        'output_detail': '{"kind": "merge"}',
      });
      expect((output as MergeNodeOutput).sourceLabel, isNull);
    });

    test('untagged output falls back to a transcript', () {
      final output = parseNodeRunOutput({'output': 'raw text'});
      expect(output, isA<AgentNodeOutput>());
      expect((output as AgentNodeOutput).transcript, 'raw text');
    });

    test('REQ-UI-036 AC-005: failed script surfaces captured stderr from detail',
        () {
      final output = parseNodeRunOutput({
        'output': 'deploying...',
        'output_detail': '{"kind": "script", "stdout": "deploying...", '
            '"stderr": "connection refused"}',
      });
      final script = output as ScriptNodeOutput;
      expect(script.stdout, 'deploying...');
      expect(script.stderr, 'connection refused');
      expect(script.routedChannel, isNull);
    });

    group('REQ-UI-078 AC-002: recovered_by_watchdog / watchdog_confidence', () {
      test('a script node with the recovered marker surfaces both fields',
          () {
        final output = parseNodeRunOutput({
          'output': 'repaired output',
          'output_detail': '{"kind": "script", "stdout": "repaired output", '
              '"stderr": "", "recovered_by_watchdog": true, '
              '"watchdog_confidence": 0.87}',
        });
        final script = output as ScriptNodeOutput;
        expect(script.recoveredByWatchdog, isTrue);
        expect(script.watchdogConfidence, 0.87);
      });

      test('an agent node with the recovered marker surfaces both fields',
          () {
        final output = parseNodeRunOutput({
          'output': 'repaired agent output',
          'output_detail': '{"kind": "agent", "recovered_by_watchdog": true, '
              '"watchdog_confidence": 0.95}',
        });
        final agent = output as AgentNodeOutput;
        expect(agent.recoveredByWatchdog, isTrue);
        expect(agent.watchdogConfidence, 0.95);
      });

      test('a node with no output_detail at all defaults both fields to '
          'unset', () {
        final output = parseNodeRunOutput({
          'output': 'hello\n',
          'output_detail': '{"kind": "script"}',
        });
        final script = output as ScriptNodeOutput;
        expect(script.recoveredByWatchdog, isFalse);
        expect(script.watchdogConfidence, isNull);
      });

      test(
          'the minimal {"kind": "recovered"} blob (a recovered node whose '
          'type carries no other type-specific detail) still surfaces the '
          'markers via the untagged fallback', () {
        final output = parseNodeRunOutput({
          'output': 'repaired',
          'output_detail': '{"kind": "recovered", '
              '"recovered_by_watchdog": true, "watchdog_confidence": 0.9}',
        });
        expect(output, isA<AgentNodeOutput>());
        expect(output!.recoveredByWatchdog, isTrue);
        expect(output.watchdogConfidence, 0.9);
      });
    });
  });
}
