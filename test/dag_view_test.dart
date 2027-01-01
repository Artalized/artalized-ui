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

// REQ-UI-131: the rules that turn a snapshot into the drawn view.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const _idle = DagNodeState.idle;
const _running = DagNodeState.running;
const _completed = DagNodeState.completed;
const _failed = DagNodeState.failed;
const _cancelled = DagNodeState.cancelled;
const _skipped = DagNodeState.skipped;

DagNode _node(
  String id,
  DagNodeState state, {
  String? group,
  DagNodeKind kind = DagNodeKind.script,
  String? urgency,
}) => DagNode(
  id: id,
  label: id,
  kind: kind,
  state: state,
  group: group,
  subRunUrgency: urgency,
);

DagEdge _edge(String source, String target) =>
    DagEdge(source: source, target: target);

DagEdge _conditional(String source, String target, String when) => DagEdge(
  source: source,
  target: target,
  kind: DagEdgeKind.conditional,
  when: when,
);

DagEdge _retry(String source, String target, {int? maxAttempts}) => DagEdge(
  source: source,
  target: target,
  kind: DagEdgeKind.retry,
  maxAttempts: maxAttempts,
);

DagSnapshot _snapshot(
  List<DagNode> nodes, {
  List<DagEdge> edges = const [],
  Map<String, String?> groups = const {},
}) => DagSnapshot(runId: 'run-1', nodes: nodes, edges: edges, groups: groups);

DagView _view(
  DagSnapshot snapshot, {
  Set<String> open = const {},
  bool showSkipped = false,
}) => buildDagView(snapshot, openGroups: open, showSkipped: showSkipped);

List<List<String>> _ids(List<List<DagViewItem>> levels) => [
  for (final level in levels) [for (final item in level) item.id],
];

DagViewGroup _group(DagView view, String name) {
  DagViewGroup? find(Iterable<DagViewItem> items) {
    for (final item in items.whereType<DagViewGroup>()) {
      final found = item.name == name ? item : find(item.children);
      if (found != null) return found;
    }
    return null;
  }

  final found = find(view.levels.expand((level) => level));
  expect(found, isNotNull, reason: 'group $name is drawn');
  return found!;
}

List<(String, String)> _ends(DagView view) => [
  for (final edge in view.edges) (edge.source, edge.target),
];

void main() {
  group('group status and counts (TC-002-01)', () {
    DagNodeState statusOf(List<DagNodeState> states) => _group(
      _view(
        _snapshot([
          for (final (index, state) in states.indexed)
            _node('n$index', state, group: 'g'),
        ]),
      ),
      'g',
    ).status;

    test(
      'failed, then running, cancelled, completed, skipped, not started',
      () {
        const active = [
          _running,
          DagNodeState.hitlNeeded,
          DagNodeState.recovering,
          DagNodeState.paused,
        ];
        for (final state in active) {
          expect(statusOf([_completed, _cancelled, state]), _running);
          expect(statusOf([state, _failed]), _failed);
        }
        expect(statusOf([_completed, _skipped, _idle, _cancelled]), _cancelled);
        expect(statusOf([_skipped, _idle, _completed]), _completed);
        expect(statusOf([_skipped, _skipped]), _skipped);
        expect(statusOf([_skipped, _idle]), _idle);
      },
    );

    test('a wait or activity inside a sub-run counts the node as running', () {
      for (final urgency in [
        'waiting_for_input',
        'waiting_for_batch',
        'running',
      ]) {
        final group = _group(
          _view(
            _snapshot([
              _node(
                'call',
                _completed,
                group: 'g',
                kind: DagNodeKind.pipeline,
                urgency: urgency,
              ),
            ]),
          ),
          'g',
        );
        expect(group.status, _running);
        expect(group.counts, {_running: 1});
      }
    });

    test('a failed node stays failed while its sub-run is active', () {
      final group = _group(
        _view(
          _snapshot([
            _node(
              'call',
              _failed,
              group: 'g',
              kind: DagNodeKind.pipeline,
              urgency: 'running',
            ),
          ]),
        ),
        'g',
      );
      expect(group.counts, {_failed: 1});
    });

    test('counts keep each state apart and include nested groups', () {
      final snapshot = _snapshot(
        [
          _node('a', _completed, group: 'outer'),
          _node('b', DagNodeState.hitlNeeded, group: 'inner'),
          _node('c', _completed, group: 'inner'),
          _node('d', _skipped, group: 'inner'),
        ],
        groups: {'outer': null, 'inner': 'outer'},
      );
      final closed = _view(snapshot);
      expect(_ids(closed.levels), [
        ['group:outer'],
      ]);
      expect(_group(closed, 'outer').counts, {
        _completed: 2,
        DagNodeState.hitlNeeded: 1,
        _skipped: 1,
      });
      expect(_group(closed, 'outer').status, _running);

      final open = _view(snapshot, open: {'outer', 'inner'});
      expect(_group(open, 'outer').counts, _group(closed, 'outer').counts);
      expect(_group(open, 'inner').counts, {
        DagNodeState.hitlNeeded: 1,
        _completed: 1,
        _skipped: 1,
      });
    });
  });

  group('groups to open at load', () {
    test('every ancestor of an active or failed node, and no other', () {
      const opening = [
        _running,
        DagNodeState.hitlNeeded,
        DagNodeState.recovering,
        DagNodeState.paused,
        _failed,
      ];
      for (final state in opening) {
        final snapshot = _snapshot(
          [
            _node('a', _completed, group: 'done'),
            _node('b', state, group: 'inner'),
          ],
          groups: {'done': null, 'outer': null, 'inner': 'outer'},
        );
        expect(groupsToOpenAtLoad(snapshot), {'inner', 'outer'});
      }
      expect(
        groupsToOpenAtLoad(
          _snapshot([
            _node('a', _completed, group: 'g'),
            _node('b', _skipped, group: 'g'),
            _node('c', _cancelled, group: 'g'),
            _node('d', _idle, group: 'g'),
          ]),
        ),
        isEmpty,
      );
    });

    test('a wait inside a sub-run opens the groups of its node', () {
      final snapshot = _snapshot([
        _node(
          'call',
          _completed,
          group: 'g',
          kind: DagNodeKind.pipeline,
          urgency: 'waiting_for_input',
        ),
      ]);
      expect(groupsToOpenAtLoad(snapshot), {'g'});
    });

    test('the groups that hold a node, innermost first', () {
      final snapshot = _snapshot(
        [_node('a', _completed, group: 'inner'), _node('b', _completed)],
        groups: {'outer': null, 'inner': 'outer'},
      );
      expect(groupsHolding(snapshot, 'a'), ['inner', 'outer']);
      expect(groupsHolding(snapshot, 'b'), isEmpty);
      expect(groupsHolding(snapshot, 'unknown'), isEmpty);
    });
  });

  group('folding (TC-003-02)', () {
    test('one marker per connected set; a node not started stays drawn', () {
      final snapshot = _snapshot(
        [
          _node('start', _completed),
          _node('s1', _skipped),
          _node('s2', _skipped),
          _node('lone', _skipped),
          _node('later', _idle),
        ],
        edges: [
          _edge('start', 's1'),
          _edge('s1', 's2'),
          _edge('start', 'later'),
        ],
      );
      final view = _view(snapshot);
      expect(_ids(view.levels), [
        ['start', 'skipped:lone'],
        ['skipped:s1', 'later'],
      ]);
      expect((view.itemByNodeId['s2']! as DagViewSkippedMarker).nodeIds, [
        's1',
        's2',
      ]);
      expect(_ends(view), [('start', 'skipped:s1'), ('start', 'later')]);

      final all = _view(snapshot, showSkipped: true);
      expect(all.itemByNodeId.values, everyElement(isA<DagViewNode>()));
      expect(all.itemByNodeId, hasLength(5));
    });

    test('a retry edge connects skipped nodes', () {
      final view = _view(
        _snapshot(
          [_node('a', _skipped), _node('b', _skipped)],
          edges: [_retry('b', 'a')],
        ),
      );
      expect((view.levels.single.single as DagViewSkippedMarker).count, 2);
      expect(view.edges, isEmpty);
    });

    // outer > (left, right); `far` stands beside outer.
    DagSnapshot crossing({bool withFar = false}) => _snapshot(
      [
        _node('l_run', _completed, group: 'left'),
        _node('l_skip', _skipped, group: 'left'),
        _node('r_skip', _skipped, group: 'right'),
        _node('far_skip', _skipped, group: 'far'),
      ],
      edges: [
        _edge('l_run', 'l_skip'),
        _edge('l_skip', 'r_skip'),
        if (withFar) _edge('r_skip', 'far_skip'),
      ],
      groups: {'outer': null, 'left': 'outer', 'right': 'outer', 'far': null},
    );
    const everyGroup = {'outer', 'left', 'right', 'far'};

    test('a marker sits in the innermost open group that holds its set', () {
      final view = _view(crossing(), open: everyGroup);
      final marker = view.itemByNodeId['r_skip']!;
      expect(marker.id, 'skipped:l_skip');
      expect(_group(view, 'outer').children, contains(marker));
      expect(_ids(_group(view, 'far').levels), [
        ['skipped:far_skip'],
      ], reason: 'a set within one group folds inside it');
    });

    test('a set over two top-level groups has its marker at the top level', () {
      final view = _view(crossing(withFar: true), open: everyGroup);
      final marker = view.itemByNodeId['l_skip']! as DagViewSkippedMarker;
      expect(marker.nodeIds, ['l_skip', 'r_skip', 'far_skip']);
      expect(view.levels.expand((level) => level), contains(marker));
    });

    test('an emptied open group keeps its frame, status and counts', () {
      final view = _view(crossing(), open: everyGroup);
      final right = _group(view, 'right');
      expect(right.isFoldedOutside, isTrue);
      expect(right.status, _skipped);
      expect(right.counts, {_skipped: 1});
      expect(_group(view, 'left').isFoldedOutside, isFalse);

      final all = _view(crossing(), open: everyGroup, showSkipped: true);
      expect(_ids(_group(all, 'right').levels), [
        ['r_skip'],
      ]);
      expect(_group(all, 'right').isFoldedOutside, isFalse);
    });

    test('nodes in a closed group join no marker', () {
      final view = _view(
        crossing(withFar: true),
        // `right` is open itself, but its parent is not.
        open: {'right', 'far'},
      );
      expect(view.itemByNodeId['l_skip']!.id, 'group:outer');
      expect(view.itemByNodeId['r_skip']!.id, 'group:outer');
      expect((view.itemByNodeId['far_skip']! as DagViewSkippedMarker).nodeIds, [
        'far_skip',
      ]);
    });

    test('a closed group of skipped nodes stays a group', () {
      final view = _view(_snapshot([_node('a', _skipped, group: 'g')]));
      final group = view.levels.single.single as DagViewGroup;
      expect(group.isOpen, isFalse);
      expect(group.isFoldedOutside, isFalse);
      expect(group.status, _skipped);
    });

    test('60 nodes with 49 skipped fold to 11 cards and 49 counted', () {
      final snapshot = _snapshot(
        [
          for (var i = 0; i < 60; i++)
            _node('n$i', i < 11 ? _completed : _skipped),
        ],
        edges: [
          for (var i = 1; i < 60; i++)
            if (i != 30) _edge('n${i - 1}', 'n$i'),
        ],
      );
      final items = _view(snapshot).itemByNodeId.values.toSet();
      expect(items.whereType<DagViewNode>(), hasLength(11));
      expect(
        items.whereType<DagViewSkippedMarker>().map((marker) => marker.count),
        [19, 30],
      );
    });
  });

  group('edges between drawn items', () {
    test('self-edges and duplicates go, and retry edges stay apart', () {
      final view = _view(
        _snapshot(
          [
            _node('a', _completed, group: 'g'),
            _node('b', _completed, group: 'g'),
            _node('c', _completed),
          ],
          edges: [
            _edge('a', 'b'),
            _edge('a', 'c'),
            _edge('b', 'c'),
            _retry('c', 'a', maxAttempts: 2),
            _edge('a', 'missing'),
          ],
        ),
      );
      expect(_ends(view), [('group:g', 'c'), ('c', 'group:g')]);
      expect(view.edges.last.isRetry, isTrue);
      expect(view.edges.last.maxAttempts, 2);
    });

    test('a condition is kept only by an edge that stands for one edge', () {
      final nodes = [
        _node('a', _completed, group: 'g'),
        _node('b', _completed, group: 'g'),
        _node('c', _completed),
        _node('d', _completed),
      ];
      final view = _view(
        _snapshot(
          nodes,
          edges: [
            _conditional('a', 'c', 'x'),
            _conditional('b', 'c', 'y'),
            _conditional('b', 'd', 'z'),
          ],
        ),
      );
      final [toC, toD] = view.edges;
      expect((toC.kind, toC.when), (DagEdgeKind.conditional, null));
      expect((toD.kind, toD.when), (DagEdgeKind.conditional, 'z'));

      final mixed = _view(
        _snapshot(nodes, edges: [_conditional('a', 'c', 'x'), _edge('b', 'c')]),
      ).edges.single;
      expect((mixed.kind, mixed.when), (DagEdgeKind.data, null));
    });
  });

  group('levels', () {
    test('an ungrouped run with nothing skipped has the levels of today', () {
      final snapshot = _snapshot(
        [
          for (final id in ['a', 'b', 'c', 'd', 'e']) _node(id, _completed),
        ],
        edges: [
          _edge('a', 'b'),
          _edge('a', 'c'),
          _edge('b', 'd'),
          _edge('a', 'd'),
          _retry('d', 'b'),
        ],
      );
      expect(_ids(_view(snapshot).levels), [
        for (final level in computeDagLevels(snapshot))
          [for (final node in level) node.id],
      ]);
    });

    test('skipped, ran, skipped puts the marker first in any node order', () {
      final edges = [_edge('s1', 'ran'), _edge('ran', 's2'), _edge('s1', 's2')];
      final nodes = [
        _node('s1', _skipped),
        _node('ran', _completed),
        _node('s2', _skipped),
      ];
      for (final ordered in [nodes, nodes.reversed.toList()]) {
        final view = _view(_snapshot(ordered, edges: edges));
        expect(_ids(view.levels), [
          ['skipped:s1'],
          ['ran'],
        ]);
        expect(_ends(view).toSet(), {
          ('skipped:s1', 'ran'),
          ('ran', 'skipped:s1'),
        });
      }
    });

    test('an edge into an open group orders the siblings around it', () {
      final view = _view(
        _snapshot(
          [
            _node('before', _completed),
            _node('x', _completed, group: 'inner'),
            _node('y', _completed, group: 'outer'),
            _node('after', _completed),
          ],
          edges: [_edge('before', 'x'), _edge('x', 'y'), _edge('y', 'after')],
          groups: {'outer': null, 'inner': 'outer'},
        ),
        open: {'outer', 'inner'},
      );
      expect(_ids(view.levels), [
        ['before'],
        ['group:outer'],
        ['after'],
      ]);
      expect(_ids(_group(view, 'outer').levels), [
        ['group:inner'],
        ['y'],
      ]);
      expect(_ends(view), [('before', 'x'), ('x', 'y'), ('y', 'after')]);
    });

    test('nodes on a cycle rank in snapshot order, after what leads there', () {
      final view = _view(
        _snapshot(
          [
            for (final id in ['tail', 'a', 'c', 'b', 'head'])
              _node(id, _completed),
          ],
          edges: [
            _edge('head', 'a'),
            _edge('a', 'b'),
            _edge('b', 'c'),
            _edge('c', 'a'),
            _edge('b', 'tail'),
            _edge('tail', 'tail'),
          ],
        ),
      );
      expect(_ids(view.levels), [
        ['head', 'c'],
        ['a'],
        ['b'],
        ['tail'],
      ]);
    });
  });

  group('unusable groups (TC-007-02)', () {
    test('a graph without groups is drawn flat', () {
      final view = _view(
        _snapshot([_node('a', _completed), _node('b', _idle)]),
        open: {'gone'},
      );
      expect(_ids(view.levels), [
        ['a', 'b'],
      ]);
    });

    test('the parent that closes a cycle is treated as absent', () {
      // A refused run: no node started, so nothing folds.
      final snapshot = _snapshot(
        [
          _node('a', _idle, group: 'A'),
          _node('b', _idle, group: 'B'),
          _node('s', _idle, group: 'Self'),
        ],
        groups: {'A': 'B', 'B': 'A', 'Self': 'Self'},
      );
      expect(_ids(_view(snapshot).levels), [
        ['group:B', 'group:Self'],
      ]);
      final open = _view(snapshot, open: {'A', 'B', 'Self'});
      expect(_ids(_group(open, 'B').levels), [
        ['group:A', 'b'],
      ]);
      for (final id in ['a', 'b', 's']) {
        expect(open.itemByNodeId[id], isA<DagViewNode>());
      }
    });

    test('a group or parent without an entry is a top-level group', () {
      final snapshot = _snapshot(
        [_node('a', _idle, group: 'x'), _node('b', _idle, group: 'y')],
        groups: {'y': 'undeclared'},
      );
      expect(_ids(_view(snapshot).levels), [
        ['group:x', 'group:undeclared'],
      ]);
    });

    test('a group without any node is not drawn', () {
      final view = _view(
        _snapshot([_node('a', _idle)], groups: {'empty': null}),
        open: {'empty'},
      );
      expect(_ids(view.levels), [
        ['a'],
      ]);
    });
  });
}
