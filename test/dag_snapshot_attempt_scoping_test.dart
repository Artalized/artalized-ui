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

DagNode _node({
  String id = 'check',
  DagNodeState state = DagNodeState.idle,
  String? failureReason,
  double? elapsedSeconds,
  int? exitCode,
  String? nodeRunId,
}) {
  return DagNode(
    id: id,
    label: id,
    kind: DagNodeKind.script,
    state: state,
    failureReason: failureReason,
    elapsedSeconds: elapsedSeconds,
    exitCode: exitCode,
    nodeRunId: nodeRunId,
  );
}

DagSnapshot _snapshot(DagNode node) {
  return DagSnapshot(runId: 'run-1', nodes: [node], edges: const []);
}

void main() {
  group('DagNode.copyWith — attempt-scoped tri-state fields', () {
    test('omitting failureReason keeps the current value', () {
      final node = _node(failureReason: 'boom');
      final updated = node.copyWith(state: DagNodeState.running);
      expect(updated.failureReason, 'boom');
    });

    test('passing a closure that returns null clears failureReason', () {
      final node = _node(failureReason: 'boom');
      final updated = node.copyWith(failureReason: () => null);
      expect(updated.failureReason, isNull);
    });

    test('passing a closure that returns a value replaces failureReason', () {
      final node = _node(failureReason: 'old reason');
      final updated = node.copyWith(failureReason: () => 'new reason');
      expect(updated.failureReason, 'new reason');
    });

    test('nodeRunId is a plain nullable that is only ever learned', () {
      final node = _node(nodeRunId: 'nr-1');
      final updated = node.copyWith();
      expect(updated.nodeRunId, 'nr-1');
      final relearned = node.copyWith(nodeRunId: 'nr-2');
      expect(relearned.nodeRunId, 'nr-2');
    });
  });

  group('DagSnapshot.withNodeState — AC-001: stale reason cleared on re-run', () {
    test(
      'a transition to running that carries no failure reason clears the '
      'previous failed attempt\'s reason',
      () {
        final snapshot = _snapshot(
          _node(
            state: DagNodeState.failed,
            failureReason: 'exit 1: precondition failed',
            nodeRunId: 'nr-attempt-1',
          ),
        );

        final updated = snapshot.withNodeState(
          'check',
          DagNodeState.running,
          nodeRunId: 'nr-attempt-2',
        );

        expect(updated.nodes.single.failureReason, isNull);
        expect(updated.nodes.single.state, DagNodeState.running);
      },
    );

    test(
      'a transition to failed with no failure reason still clears the prior '
      'reason -- only a value the transition itself carries is shown',
      () {
        final snapshot = _snapshot(
          _node(
            state: DagNodeState.running,
            failureReason: 'stale from a previous attempt',
            nodeRunId: 'nr-attempt-1',
          ),
        );

        final updated = snapshot.withNodeState(
          'check',
          DagNodeState.failed,
          nodeRunId: 'nr-attempt-1',
        );

        expect(updated.nodes.single.failureReason, isNull);
      },
    );

    test('a transition to failed WITH a reason shows that reason', () {
      final snapshot = _snapshot(_node(state: DagNodeState.running));

      final updated = snapshot.withNodeState(
        'check',
        DagNodeState.failed,
        failureReason: 'PRECONDITION FAILED: Nothing to optimize.',
        nodeRunId: 'nr-attempt-1',
      );

      expect(
        updated.nodes.single.failureReason,
        'PRECONDITION FAILED: Nothing to optimize.',
      );
    });

    test('a transition to a non-failed state never shows a reason even if one is passed', () {
      final snapshot = _snapshot(_node(state: DagNodeState.idle));

      // Defensive: only a `failed` transition has a cause to announce by
      // definition; withNodeState ignores a reason string on any other
      // target state rather than trusting the caller not to pass one.
      final updated = snapshot.withNodeState(
        'check',
        DagNodeState.completed,
        failureReason: 'should never appear',
      );

      expect(updated.nodes.single.failureReason, isNull);
    });
  });

  group(
    'DagSnapshot.withNodeState — AC-002: clearing keyed on attempt identity, '
    'explicit fallback',
    () {
      test('a differing node_run_id is treated as a new attempt', () {
        final snapshot = _snapshot(
          _node(
            state: DagNodeState.failed,
            elapsedSeconds: 12.3,
            exitCode: 1,
            nodeRunId: 'nr-attempt-1',
          ),
        );

        final updated = snapshot.withNodeState(
          'check',
          DagNodeState.running,
          nodeRunId: 'nr-attempt-2',
        );

        final node = updated.nodes.single;
        expect(node.elapsedSeconds, isNull);
        expect(node.exitCode, isNull);
        expect(node.nodeRunId, 'nr-attempt-2');
      });

      test(
        'the SAME node_run_id replayed at the same status is not treated as '
        'a new attempt -- elapsedSeconds a runs.dag fetch supplied survives',
        () {
          final snapshot = _snapshot(
            _node(
              state: DagNodeState.running,
              elapsedSeconds: 3.1,
              nodeRunId: 'nr-attempt-1',
            ),
          );

          final updated = snapshot.withNodeState(
            'check',
            DagNodeState.running,
            nodeRunId: 'nr-attempt-1',
          );

          expect(updated.nodes.single.elapsedSeconds, 3.1);
        },
      );

      test(
        'explicit fallback: no attempt identity on either side falls back '
        'to state-polarity -- leaving a terminal state starts a new attempt',
        () {
          final snapshot = _snapshot(
            _node(
              state: DagNodeState.failed,
              elapsedSeconds: 5.0,
              exitCode: 1,
              // No node_run_id: this node was populated from a runs.dag
              // snapshot fetch, which carries no attempt identity.
            ),
          );

          final updated = snapshot.withNodeState(
            'check',
            DagNodeState.running,
            // The live transition also carries no node_run_id (an older
            // server build, or a producer that predates the field) -- the
            // ONLY signal available is that the node left a terminal state.
          );

          final node = updated.nodes.single;
          expect(node.elapsedSeconds, isNull);
          expect(node.exitCode, isNull);
        },
      );

      test(
        'explicit fallback: staying within a non-terminal-to-non-terminal '
        'transition with no identity on either side does NOT clear',
        () {
          final snapshot = _snapshot(
            _node(state: DagNodeState.idle, elapsedSeconds: 1.0),
          );

          final updated = snapshot.withNodeState(
            'check',
            DagNodeState.running,
          );

          expect(updated.nodes.single.elapsedSeconds, 1.0);
        },
      );

      test(
        'a fresh runs.dag fetch (no node_run_id) followed by the first live '
        'frame of the SAME attempt does not clear -- state-polarity fallback '
        'sees a non-terminal-to-non-terminal move and leaves fields alone',
        () {
          // Simulates: runs.dag fetch shows the node already `running` with
          // elapsedSeconds supplied, no node_run_id (snapshot never carries
          // one). The first live frame for that same attempt then arrives.
          final snapshot = _snapshot(
            _node(
              state: DagNodeState.running,
              elapsedSeconds: 2.0,
              // node_run_id unknown from the snapshot fetch.
            ),
          );

          final updated = snapshot.withNodeState(
            'check',
            DagNodeState.running,
            nodeRunId: 'nr-attempt-1',
          );

          // node.nodeRunId was null, so knownAttemptsDiffer is false
          // (requires BOTH sides non-null); running -> running is not a
          // terminal-state exit either, so this is not treated as a new
          // attempt and the snapshot-supplied value survives.
          expect(updated.nodes.single.elapsedSeconds, 2.0);
          expect(updated.nodes.single.nodeRunId, 'nr-attempt-1');
        },
      );
    },
  );

  group(
    'DagSnapshot.withNodeState — AC-003: attempt-scoped fields survive '
    'omission on non-carrying transitions',
    () {
      test(
        'a transition that supplies elapsedSeconds/exitCode always wins, '
        'new attempt or not',
        () {
          final snapshot = _snapshot(
            _node(
              state: DagNodeState.running,
              elapsedSeconds: 1.0,
              nodeRunId: 'nr-attempt-1',
            ),
          );

          final updated = snapshot.withNodeState(
            'check',
            DagNodeState.completed,
            elapsedSeconds: 9.9,
            nodeRunId: 'nr-attempt-1',
          );

          expect(updated.nodes.single.elapsedSeconds, 9.9);
        },
      );

      test(
        'resource is node-scoped and is never touched by withNodeState',
        () {
          final node = DagNode(
            id: 'check',
            label: 'check',
            kind: DagNodeKind.script,
            state: DagNodeState.idle,
            resource: 'scripts/check.py',
          );
          final snapshot = DagSnapshot(
            runId: 'run-1',
            nodes: [node],
            edges: const [],
          );

          final updated = snapshot.withNodeState('check', DagNodeState.running);

          expect(updated.nodes.single.resource, 'scripts/check.py');
        },
      );

      test('a transition for a different node id leaves this node untouched', () {
        final snapshot = DagSnapshot(
          runId: 'run-1',
          nodes: [
            _node(id: 'check', failureReason: 'boom'),
            _node(id: 'other'),
          ],
          edges: const [],
        );

        final updated = snapshot.withNodeState('other', DagNodeState.running);

        final check = updated.nodes.firstWhere((n) => n.id == 'check');
        expect(check.failureReason, 'boom');
      });
    },
  );
}
