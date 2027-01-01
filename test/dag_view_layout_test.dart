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
// REQ-UI-131: where the canvas puts groups, markers and the edges between them.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/widgets/canvas_dag_edges.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _headerHeight = 60.0;

DagNode _node(String id, {String? group, bool skipped = false}) => DagNode(
  id: id,
  label: id,
  kind: DagNodeKind.script,
  state: skipped ? DagNodeState.skipped : DagNodeState.completed,
  group: group,
);

DagEdge _edge(String source, String target) =>
    DagEdge(source: source, target: target);

DagEdge _retry(String source, String target) =>
    DagEdge(source: source, target: target, kind: DagEdgeKind.retry);

typedef _Drawing = ({
  DagView view,
  CanvasDagLayout layout,
  List<DagEdgePath> paths,
});

_Drawing _draw(
  DagSnapshot snapshot, {
  Set<String> open = const {},
  DagLayoutDirection direction = DagLayoutDirection.topToBottom,
}) {
  final view = buildDagView(snapshot, openGroups: open, showSkipped: false);
  final items = view.itemByNodeId.values.toSet().toList();
  final layout = CanvasDagRenderer(direction: direction).computeLayout(
    view.levels,
    {
      // Uneven heights, as wrapped cards have.
      for (final (index, item) in items.indexed)
        item.id: 70.0 + 25 * (index % 3),
      for (final name in open) DagViewGroup.idOf(name): _headerHeight,
    },
    retryEdgeCount: view.edges.where((edge) => edge.isRetry).length,
  );
  return (
    view: view,
    layout: layout,
    paths: computeDagEdgePaths(view.edges, layout),
  );
}

Map<String, Rect> _cards(CanvasDagLayout layout) => {
  for (final id in layout.positions.keys)
    id: layout.positions[id]! & layout.cardSizes[id]!,
};

Rect _frame(CanvasDagLayout layout, String group) {
  final frame = layout.frames[DagViewGroup.idOf(group)];
  expect(frame, isNotNull, reason: 'the open group $group has a frame');
  return frame!.rect;
}

// begin -> outer( a -> inner( b1, b2 -> c ), wide ) and begin -> aside, then
// both -> end.
final _nested = DagSnapshot(
  runId: 'r',
  nodes: [
    _node('begin'),
    _node('a', group: 'outer'),
    _node('b1', group: 'inner'),
    _node('b2', group: 'inner'),
    _node('c', group: 'inner'),
    _node('wide', group: 'outer'),
    _node('aside'),
    _node('end'),
  ],
  edges: [
    _edge('begin', 'a'),
    _edge('begin', 'aside'),
    _edge('a', 'b1'),
    _edge('a', 'b2'),
    _edge('a', 'wide'),
    _edge('b1', 'c'),
    _edge('c', 'end'),
    _edge('aside', 'end'),
    _retry('c', 'b1'),
    _retry('b1', 'a'),
    _retry('end', 'begin'),
  ],
  groups: const {'outer': null, 'inner': 'outer'},
);

void main() {
  for (final direction in DagLayoutDirection.values) {
    group('nested open groups laid out ${direction.name}', () {
      late _Drawing drawing;
      setUp(
        () => drawing = _draw(
          _nested,
          open: {'outer', 'inner'},
          direction: direction,
        ),
      );

      test('are frames around their own items, inside their parent', () {
        final cards = _cards(drawing.layout);
        final outer = _frame(drawing.layout, 'outer');
        final inner = _frame(drawing.layout, 'inner');
        bool holds(Rect frame, Rect rect) =>
            frame.expandToInclude(rect) == frame &&
            rect.top >= frame.top + _headerHeight;

        expect(holds(outer, inner), isTrue);
        for (final MapEntry(key: id, value: card) in cards.entries) {
          expect(
            holds(outer, card),
            ['a', 'b1', 'b2', 'c', 'wide'].contains(id),
            reason: '$id in outer',
          );
          expect(
            holds(inner, card),
            ['b1', 'b2', 'c'].contains(id),
            reason: '$id in inner',
          );
        }
        for (final outside in ['begin', 'aside', 'end']) {
          expect(cards[outside]!.overlaps(outer), isFalse, reason: outside);
        }
        for (final outside in ['a', 'wide']) {
          expect(cards[outside]!.overlaps(inner), isFalse, reason: outside);
        }
      });

      test('keep every card apart and inside the canvas', () {
        final cards = _cards(drawing.layout).values.toList();
        expect(cards, hasLength(_nested.nodes.length));
        final canvas = Offset.zero & drawing.layout.canvasSize;
        for (final (index, card) in cards.indexed) {
          expect(canvas.expandToInclude(card), canvas);
          for (final other in cards.skip(index + 1)) {
            expect(card.overlaps(other), isFalse);
          }
        }
      });

      test('put what follows a group after its frame', () {
        final outer = _frame(drawing.layout, 'outer');
        final end = _cards(drawing.layout)['end']!;
        final gap = switch (direction) {
          DagLayoutDirection.topToBottom => end.top - outer.bottom,
          DagLayoutDirection.leftToRight => end.left - outer.right,
        };
        expect(gap, greaterThan(0));
      });

      test('run their retry loops clear of every card', () {
        _frame(drawing.layout, 'inner');
        final cards = _cards(drawing.layout);
        final canvas = Offset.zero & drawing.layout.canvasSize;
        final loops = drawing.paths.where((path) => path.edge.isRetry);
        expect(loops, hasLength(3));
        for (final loop in loops) {
          final metric = loop.route.computeMetrics().single;
          for (var at = 1.0; at < metric.length - 1; at += 2) {
            final point = metric.getTangentForOffset(at)!.position;
            expect(canvas.contains(point), isTrue, reason: 'at $point');
            for (final MapEntry(key: id, value: card) in cards.entries) {
              expect(
                card.deflate(0.5).contains(point),
                isFalse,
                reason:
                    '${loop.edge.source} to ${loop.edge.target} crosses $id',
              );
            }
          }
        }
      });
    });
  }

  test('a closed group is one card with the edges of its nodes', () {
    final (:layout, :paths, view: _) = _draw(_nested);

    expect(layout.positions.keys.toSet(), {
      'begin',
      'group:outer',
      'aside',
      'end',
    });
    expect(layout.frames, isEmpty);
    expect(
      {for (final path in paths) (path.edge.source, path.edge.target)},
      {
        ('begin', 'group:outer'),
        ('begin', 'aside'),
        ('group:outer', 'end'),
        ('aside', 'end'),
        ('end', 'begin'),
      },
    );
  });

  test('an open group with nothing left to draw keeps a frame', () {
    final layout = _draw(
      DagSnapshot(
        runId: 'r',
        nodes: [
          _node('x', group: 'left', skipped: true),
          _node('y', group: 'right', skipped: true),
          _node('z', group: 'right'),
        ],
        edges: [_edge('x', 'y')],
        groups: const {'left': null, 'right': null},
      ),
      open: {'left', 'right'},
    ).layout;

    final left = _frame(layout, 'left');
    expect(left.height, _headerHeight);
    expect(left.width, greaterThanOrEqualTo(NodeCardLayout.defaultWidth));
    expect(left.overlaps(_frame(layout, 'right')), isFalse);
    expect(layout.positions.keys.toSet(), {'z', 'skipped:x'});
  });

  test('a marker that closes a cycle comes first and its return edge enters '
      'it from above', () {
    final snapshot = DagSnapshot(
      runId: 'r',
      nodes: [
        _node('ran'),
        _node('late', skipped: true),
        _node('early', skipped: true),
      ],
      edges: [
        _edge('early', 'ran'),
        _edge('ran', 'late'),
        _edge('early', 'late'),
      ],
    );
    final drawing = _draw(snapshot);
    final cards = _cards(drawing.layout);

    expect(cards.keys.toSet(), {'skipped:early', 'ran'});
    expect(cards['skipped:early']!.bottom, lessThan(cards['ran']!.top));
    final back = drawing.paths.singleWhere((path) => path.edge.source == 'ran');
    final metric = back.route.computeMetrics().single;
    final arrival = metric.getTangentForOffset(metric.length - 1)!;
    expect(arrival.position.dy, lessThan(cards['skipped:early']!.top));

    final again = _draw(
      DagSnapshot(
        runId: 'r',
        nodes: snapshot.nodes,
        edges: [...snapshot.edges, _retry('ran', 'early')],
      ),
    );
    expect(again.layout.positions, drawing.layout.positions);
  });
}
