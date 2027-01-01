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

// REQ-UI-114: the client model of a node under Agent Watchdog recovery. The
// payload keys below are the server's real wire shape: `status`/`run_state`
// `recovering` plus the nested `recovery` object
// (server/artalized_server/run_monitor.py `recovery_object`).

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const recoveryJson = {'attempt': 1, 'max_attempts': 2, 'binding': 'skill'};

  test('the recovering status maps to its own non-terminal state', () {
    expect(DagNodeState.fromJson('recovering'), DagNodeState.recovering);
    expect(DagNodeState.recovering.isTerminal, isFalse);
    expect(runStatusToState('recovering'), DagNodeState.recovering);
  });

  test('NodeRecovery parses the wire object and rejects anything else', () {
    expect(
      NodeRecovery.fromJson(recoveryJson),
      const NodeRecovery(attempt: 1, maxAttempts: 2, binding: 'skill'),
    );
    expect(NodeRecovery.fromJson(null), isNull);
    expect(NodeRecovery.fromJson('attempt 1'), isNull);
    expect(NodeRecovery.fromJson(const {'binding': 'skill'}), isNull);
  });

  test('a runs.dag node carries its state, original failure and counter', () {
    final node = DagNode.fromJson({
      'id': 'build',
      'type': 'script',
      'run_state': 'recovering',
      'failure_reason': 'exit 1',
      'attempt': 1,
      'max_attempts': null,
      'recovery': {'attempt': 2, 'max_attempts': 2, 'binding': 'pipeline'},
    });
    expect(node.state, DagNodeState.recovering);
    expect(node.isRecovering, isTrue);
    expect(node.failureReason, 'exit 1');
    expect(
      node.recovery,
      const NodeRecovery(attempt: 2, maxAttempts: 2, binding: 'pipeline'),
    );
    // The retry attempt stays the retry attempt.
    expect(node.attempt, 1);
  });

  test('a node_run_state_changed frame carries the counter', () {
    final change = DagNodeStateChange.fromJson({
      'type': 'node_run_state_changed',
      'run_id': 'run-1',
      'node_run_id': 'nr-1',
      'node_id': 'build',
      'short_id': 'build',
      'status': 'recovering',
      'failure_reason': 'exit 1',
      'recovery': recoveryJson,
    });
    expect(change.state, DagNodeState.recovering);
    expect(change.recovery?.attempt, 1);
    expect(change.recovery?.maxAttempts, 2);
  });

  group('DagSnapshot.withNodeState', () {
    const running = DagSnapshot(
      runId: 'run-1',
      nodes: [
        DagNode(
          id: 'build',
          label: 'build',
          kind: DagNodeKind.script,
          state: DagNodeState.running,
        ),
      ],
      edges: [],
    );

    test('a recovering transition keeps the original failure and counter', () {
      final dag = running.withNodeState(
        'build',
        DagNodeState.recovering,
        failureReason: 'exit 1',
        nodeRunId: 'nr-1',
        recovery: const NodeRecovery(
          attempt: 1,
          maxAttempts: 2,
          binding: 'skill',
        ),
      );
      final node = dag.nodes.single;
      expect(node.state, DagNodeState.recovering);
      expect(node.failureReason, 'exit 1');
      expect(node.recovery?.attempt, 1);
    });

    test('the next attempt replaces the counter', () {
      final dag = running
          .withNodeState(
            'build',
            DagNodeState.recovering,
            failureReason: 'exit 1',
            nodeRunId: 'nr-1',
            recovery: const NodeRecovery(
              attempt: 1,
              maxAttempts: 2,
              binding: 'skill',
            ),
          )
          .withNodeState(
            'build',
            DagNodeState.recovering,
            failureReason: 'exit 1',
            nodeRunId: 'nr-1',
            recovery: const NodeRecovery(
              attempt: 2,
              maxAttempts: 2,
              binding: 'skill',
            ),
          );
      expect(dag.nodes.single.recovery?.attempt, 2);
    });

    test('a recovered completion leaves no recovering marker behind', () {
      final dag = running
          .withNodeState(
            'build',
            DagNodeState.recovering,
            failureReason: 'exit 1',
            nodeRunId: 'nr-1',
            recovery: const NodeRecovery(
              attempt: 1,
              maxAttempts: 1,
              binding: 'skill',
            ),
          )
          .withNodeState('build', DagNodeState.completed, nodeRunId: 'nr-1');
      final node = dag.nodes.single;
      expect(node.state, DagNodeState.completed);
      expect(node.isRecovering, isFalse);
      expect(node.failureReason, isNull);
      expect(node.recovery, isNull);
    });
  });

  test('the recovering label and colours are their own', () {
    expect(nodeStateLabel(DagNodeState.recovering), 'Recovering');
    expect(runStatusLabel('recovering'), 'Recovering');
    for (final palette in [StatusPalette.dark, StatusPalette.light]) {
      expect(palette.forState(DagNodeState.recovering), palette.recovering);
      expect(palette.recovering, isNot(palette.running));
      expect(palette.recovering, isNot(palette.failed));
      expect(palette.recovering, isNot(palette.waitingForHuman));
    }
  });
}
