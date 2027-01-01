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

// REQ-BUG-021: a fan-out interior node carries one execution per item; its own
// state is their aggregate, and a live transition of one item never overwrites
// the others.

import 'package:artalized_ui/src/models/dag_snapshot.dart';
import 'package:flutter_test/flutter_test.dart';

DagItemRun _run(String id, String item, DagNodeState state, {double? secs}) =>
    DagItemRun(
      nodeRunId: id,
      nodeId: 'regions.branches.$item.nodes.check',
      itemKey: 'regions/$item',
      state: state,
      elapsedSeconds: secs,
    );

DagSnapshot _snapshot() => const DagSnapshot(
  runId: 'run-1',
  nodes: [
    DagNode(
      id: 'check',
      label: 'check',
      kind: DagNodeKind.script,
      state: DagNodeState.idle,
    ),
  ],
  edges: [],
);

void main() {
  group('DagItemRun.aggregateState', () {
    test('failed beats running beats completed beats skipped', () {
      expect(
        DagItemRun.aggregateState([
          _run('a', '0', DagNodeState.completed),
          _run('b', '1', DagNodeState.failed),
          _run('c', '2', DagNodeState.running),
        ]),
        DagNodeState.failed,
      );
      expect(
        DagItemRun.aggregateState([
          _run('a', '0', DagNodeState.completed),
          _run('c', '2', DagNodeState.running),
        ]),
        DagNodeState.running,
      );
      expect(
        DagItemRun.aggregateState([
          _run('a', '0', DagNodeState.completed),
          _run('b', '1', DagNodeState.skipped),
        ]),
        DagNodeState.completed,
      );
      expect(
        DagItemRun.aggregateState([
          _run('a', '0', DagNodeState.skipped),
          _run('b', '1', DagNodeState.skipped),
        ]),
        DagNodeState.skipped,
      );
    });
  });

  group('DagSnapshot.withItemRun', () {
    test('keeps every item and re-derives the node state', () {
      var snapshot = _snapshot().withItemRun(
        'check',
        _run('a', '0', DagNodeState.completed, secs: 1.5),
      );
      snapshot = snapshot.withItemRun(
        'check',
        _run('b', '1', DagNodeState.running),
      );

      var node = snapshot.nodes.single;
      expect(node.itemRuns.map((r) => r.itemKey), ['regions/0', 'regions/1']);
      expect(node.state, DagNodeState.running);

      // The running item finishes: it replaces its own entry, not the node's.
      snapshot = snapshot.withItemRun(
        'check',
        _run('b', '1', DagNodeState.completed, secs: 2.0),
      );
      node = snapshot.nodes.single;
      expect(node.itemRuns, hasLength(2));
      expect(node.state, DagNodeState.completed);
      expect(node.elapsedSeconds, 3.5);
    });

    test('a failed item carries its reason onto the node', () {
      final snapshot = _snapshot().withItemRun(
        'check',
        const DagItemRun(
          nodeRunId: 'a',
          nodeId: 'regions.branches.0.nodes.check',
          itemKey: 'regions/0',
          state: DagNodeState.failed,
          failureReason: 'boom',
        ),
      );

      expect(snapshot.nodes.single.state, DagNodeState.failed);
      expect(snapshot.nodes.single.failureReason, 'boom');
    });
  });

  test('DagNode.fromJson reads item_runs', () {
    final node = DagNode.fromJson({
      'id': 'check',
      'type': 'script',
      'run_state': 'completed',
      'item_runs': [
        {
          'node_run_id': 'nr-1',
          'node_id': 'regions.branches.0.nodes.check',
          'item_key': 'regions/0',
          'status': 'completed',
          'elapsed_seconds': 0.5,
        },
      ],
    });

    expect(node.itemRuns.single.itemKey, 'regions/0');
    expect(node.itemRuns.single.nodeId, 'regions.branches.0.nodes.check');
    expect(node.itemRuns.single.state, DagNodeState.completed);
  });

  test('DagNodeStateChange.fromJson reads item_key and the storage node id', () {
    final change = DagNodeStateChange.fromJson({
      'run_id': 'run-1',
      'node_run_id': 'nr-1',
      'node_id': 'regions.branches.0.nodes.check',
      'short_id': 'check',
      'status': 'completed',
      'item_key': 'regions/0',
    });

    expect(change.nodeId, 'check');
    expect(change.itemKey, 'regions/0');
    expect(change.storageNodeId, 'regions.branches.0.nodes.check');
  });
}
