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
  group('computeDagLevels', () {
    test('linear chain produces one node per level', () {
      const snapshot = DagSnapshot(
        runId: 'r1',
        nodes: [
          DagNode(id: 'a', label: 'A', kind: DagNodeKind.start, state: DagNodeState.idle),
          DagNode(id: 'b', label: 'B', kind: DagNodeKind.agent, state: DagNodeState.idle),
          DagNode(id: 'c', label: 'C', kind: DagNodeKind.script, state: DagNodeState.idle),
        ],
        edges: [
          DagEdge(source: 'a', target: 'b'),
          DagEdge(source: 'b', target: 'c'),
        ],
      );

      final levels = computeDagLevels(snapshot);

      expect(levels.length, 3);
      expect(levels[0].map((n) => n.id).toList(), ['a']);
      expect(levels[1].map((n) => n.id).toList(), ['b']);
      expect(levels[2].map((n) => n.id).toList(), ['c']);
    });

    test('parallel branches are placed at the same level', () {
      const snapshot = DagSnapshot(
        runId: 'r1',
        nodes: [
          DagNode(id: 'root', label: 'Root', kind: DagNodeKind.start, state: DagNodeState.idle),
          DagNode(id: 'left', label: 'Left', kind: DagNodeKind.agent, state: DagNodeState.idle),
          DagNode(id: 'right', label: 'Right', kind: DagNodeKind.agent, state: DagNodeState.idle),
          DagNode(id: 'merge', label: 'Merge', kind: DagNodeKind.script, state: DagNodeState.idle),
        ],
        edges: [
          DagEdge(source: 'root', target: 'left'),
          DagEdge(source: 'root', target: 'right'),
          DagEdge(source: 'left', target: 'merge'),
          DagEdge(source: 'right', target: 'merge'),
        ],
      );

      final levels = computeDagLevels(snapshot);

      expect(levels.length, 3);
      expect(levels[0].map((n) => n.id).toList(), ['root']);
      final level1Ids = levels[1].map((n) => n.id).toSet();
      expect(level1Ids, {'left', 'right'});
      expect(levels[2].map((n) => n.id).toList(), ['merge']);
    });

    test('single-node DAG returns one level', () {
      const snapshot = DagSnapshot(
        runId: 'r1',
        nodes: [
          DagNode(id: 'solo', label: 'Solo', kind: DagNodeKind.start, state: DagNodeState.idle),
        ],
        edges: [],
      );

      final levels = computeDagLevels(snapshot);

      expect(levels.length, 1);
      expect(levels[0].map((n) => n.id).toList(), ['solo']);
    });

    test('disconnected nodes with no edges form a single level', () {
      const snapshot = DagSnapshot(
        runId: 'r1',
        nodes: [
          DagNode(id: 'a', label: 'A', kind: DagNodeKind.start, state: DagNodeState.idle),
          DagNode(id: 'b', label: 'B', kind: DagNodeKind.agent, state: DagNodeState.idle),
          DagNode(id: 'c', label: 'C', kind: DagNodeKind.script, state: DagNodeState.idle),
        ],
        edges: [],
      );

      final levels = computeDagLevels(snapshot);

      expect(levels.length, 1);
      expect(levels[0].map((n) => n.id).toSet(), {'a', 'b', 'c'});
    });

    test('diamond DAG places merge node at correct depth', () {
      const snapshot = DagSnapshot(
        runId: 'r1',
        nodes: [
          DagNode(id: 's', label: 'Start', kind: DagNodeKind.start, state: DagNodeState.idle),
          DagNode(id: 'l', label: 'Left', kind: DagNodeKind.agent, state: DagNodeState.idle),
          DagNode(id: 'r', label: 'Right', kind: DagNodeKind.agent, state: DagNodeState.idle),
          DagNode(id: 'rl', label: 'RightLong', kind: DagNodeKind.script, state: DagNodeState.idle),
          DagNode(id: 'm', label: 'Merge', kind: DagNodeKind.agentRouter, state: DagNodeState.idle),
        ],
        edges: [
          DagEdge(source: 's', target: 'l'),
          DagEdge(source: 's', target: 'r'),
          DagEdge(source: 'r', target: 'rl'),
          DagEdge(source: 'l', target: 'm'),
          DagEdge(source: 'rl', target: 'm'),
        ],
      );

      final levels = computeDagLevels(snapshot);

      // s(0) -> l(1), r(1) -> rl(2) -> m(3 = max(1,2)+1)
      expect(levels.length, 4);
      expect(levels[0].map((n) => n.id).toList(), ['s']);
      final level1Ids = levels[1].map((n) => n.id).toSet();
      expect(level1Ids, {'l', 'r'});
      expect(levels[2].map((n) => n.id).toList(), ['rl']);
      expect(levels[3].map((n) => n.id).toList(), ['m']);
    });
  });

  // REQ-BUG-041: a retry edge closes a loop; it must neither move a node nor
  // send the level assignment round that loop.
  test('retry edges leave the levels of the forward graph unchanged', () {
    const nodes = [
      DagNode(id: 'begin', label: 'Begin', kind: DagNodeKind.start, state: DagNodeState.idle),
      DagNode(id: 'attempt', label: 'Attempt', kind: DagNodeKind.agent, state: DagNodeState.idle),
      DagNode(id: 'side', label: 'Side', kind: DagNodeKind.agent, state: DagNodeState.idle),
      DagNode(id: 'decide', label: 'Decide', kind: DagNodeKind.script, state: DagNodeState.idle),
      DagNode(id: 'done', label: 'Done', kind: DagNodeKind.script, state: DagNodeState.idle),
    ];
    const forward = [
      DagEdge(source: 'begin', target: 'attempt'),
      DagEdge(source: 'begin', target: 'side'),
      DagEdge(source: 'attempt', target: 'decide'),
      DagEdge(source: 'decide', target: 'done', kind: DagEdgeKind.conditional),
    ];
    const retries = [
      DagEdge(source: 'decide', target: 'attempt', kind: DagEdgeKind.retry),
      DagEdge(source: 'done', target: 'begin', kind: DagEdgeKind.retry),
    ];
    List<List<String>> levelsOf(List<DagEdge> edges) => [
      for (final level in computeDagLevels(
        DagSnapshot(runId: 'r', nodes: nodes, edges: edges),
      ))
        [for (final node in level) node.id],
    ];

    const expected = [
      ['begin'],
      ['attempt', 'side'],
      ['decide'],
      ['done'],
    ];
    expect(levelsOf(forward), expected);
    expect(levelsOf([...retries, ...forward]), expected);
    expect(levelsOf([...forward, ...retries]), expected);
  });
}
