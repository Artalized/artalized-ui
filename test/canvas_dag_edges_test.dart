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

// REQ-BUG-041: the run monitor's canvas draws conditional edges and retry loops
// apart from data edges, explains them on hover, and keeps a retry loop out of
// the layout of the forward graph.

import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/widgets/canvas_dag_edges.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/dag_views.dart';

const _nodes = [
  DagNode(
    id: 'begin',
    label: 'Begin',
    kind: DagNodeKind.start,
    state: DagNodeState.completed,
  ),
  DagNode(
    id: 'attempt',
    label: 'Attempt',
    kind: DagNodeKind.agent,
    state: DagNodeState.completed,
  ),
  DagNode(
    id: 'side',
    label: 'Side',
    kind: DagNodeKind.agent,
    state: DagNodeState.completed,
  ),
  DagNode(
    id: 'decide',
    label: 'Decide',
    kind: DagNodeKind.script,
    state: DagNodeState.completed,
  ),
];

const _dataEdges = [
  DagEdge(source: 'begin', target: 'attempt'),
  DagEdge(source: 'begin', target: 'side'),
  DagEdge(source: 'attempt', target: 'decide'),
];

const _when = 'nodes.attempt.ok == true';

const _kindEdges = [
  DagEdge(source: 'begin', target: 'attempt'),
  DagEdge(source: 'begin', target: 'side'),
  DagEdge(
    source: 'attempt',
    target: 'decide',
    kind: DagEdgeKind.conditional,
    when: _when,
  ),
  DagEdge(
    source: 'decide',
    target: 'attempt',
    kind: DagEdgeKind.retry,
    maxAttempts: 2,
  ),
];

DagSnapshot _snapshot(List<DagEdge> edges) =>
    DagSnapshot(runId: 'r', nodes: _nodes, edges: edges);

// The lifecycle's `runs.dag` reply; see integration_test/fixtures.
DagSnapshot _lifecycle() {
  final file = File('integration_test/fixtures/run_edge_kinds_wire.json');
  final reply = (jsonDecode(file.readAsStringSync()) as Map)['runs_dag'] as Map;
  return DagSnapshot.fromJson(reply['dag'] as Map<String, dynamic>);
}

DagSnapshot _withoutKinds(DagSnapshot snapshot) => DagSnapshot(
  runId: snapshot.runId,
  nodes: snapshot.nodes,
  edges: [
    for (final edge in snapshot.edges)
      if (!edge.isRetry) DagEdge(source: edge.source, target: edge.target),
  ],
);

(CanvasDagLayout, List<DagEdgePath>) _layOut(
  DagSnapshot snapshot,
  DagLayoutDirection direction,
) {
  final layout = CanvasDagRenderer(direction: direction).computeLayout(
    flatDagView(snapshot).levels,
    // Uneven heights, as wrapped cards have.
    {
      for (final (index, node) in snapshot.nodes.indexed)
        node.id: 70.0 + 25 * (index % 3),
    },
    retryEdgeCount: snapshot.edges.where((edge) => edge.isRetry).length,
  );
  return (layout, computeDagEdgePaths(snapshot.edges, layout));
}

Future<void> _pump(WidgetTester tester, DagSnapshot snapshot) async {
  await tester.binding.setSurfaceSize(const Size(1000, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: const CanvasDagRenderer().render(
          view: flatDagView(snapshot),
          selectedNodeId: null,
          onNodeTap: (_) {},
        ),
      ),
    ),
  );
}

List<DagEdgePath> _paintedEdges(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((paint) => paint.painter)
    .whereType<DagEdgePainter>()
    .single
    .edges;

DagEdgePath _edge(List<DagEdgePath> paths, String source, String target) =>
    paths.singleWhere(
      (path) => path.edge.source == source && path.edge.target == target,
    );

int _strokes(DagEdgePath path) => path.stroke.computeMetrics().length;

Offset _pointOn(DagEdgePath path, double fraction) {
  final metric = path.route.computeMetrics().single;
  return metric.getTangentForOffset(metric.length * fraction)!.position;
}

// Moves a mouse to [canvasPoint] and waits for a tooltip to open.
Future<void> _hover(WidgetTester tester, Offset canvasPoint) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: Offset.zero);
  addTearDown(mouse.removePointer);
  final canvas = tester.renderObject<RenderBox>(
    find.byKey(CanvasDagRenderer.canvasKey),
  );
  await mouse.moveTo(canvas.localToGlobal(canvasPoint));
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('a conditional and a retry edge have their own strokes and the '
      'retry edge moves no node', (tester) async {
    Map<String, Offset> cards() => {
      for (final node in _nodes)
        node.id: tester.getTopLeft(find.byKey(DagNodeWidget.nodeKey(node.id))),
    };
    await _pump(tester, _snapshot(_dataEdges));
    final withoutKinds = cards();
    expect(_paintedEdges(tester).map(_strokes), everyElement(1));
    expect(find.byType(DagEdgeTooltip), findsNothing);

    await _pump(tester, _snapshot(_kindEdges));
    expect(cards(), withoutKinds);

    final painted = _paintedEdges(tester);
    expect(painted, hasLength(4));
    final data = _edge(painted, 'begin', 'attempt');
    final conditional = _edge(painted, 'attempt', 'decide');
    final retry = _edge(painted, 'decide', 'attempt');
    expect(_strokes(data), 1);
    expect(_strokes(conditional), greaterThan(3));
    expect(_strokes(retry), greaterThan(3));
    expect(
      conditional.stroke.computeMetrics().first.length,
      isNot(closeTo(retry.stroke.computeMetrics().first.length, 1)),
      reason: 'dashes and dots differ in length, not only in colour',
    );
  });

  testWidgets('hovering a conditional edge shows its condition', (
    tester,
  ) async {
    await _pump(tester, _snapshot(_kindEdges));
    expect(find.textContaining(_when), findsNothing);

    final path = _edge(_paintedEdges(tester), 'attempt', 'decide');
    await _hover(tester, _pointOn(path, 0.5));

    expect(find.textContaining(_when), findsOneWidget);
  });

  testWidgets('hovering a retry edge shows its budget and re-entry node beside '
      'the pointer', (tester) async {
    await _pump(tester, _snapshot(_kindEdges));

    final path = _edge(_paintedEdges(tester), 'decide', 'attempt');
    final point = _pointOn(path, 0.5);
    await _hover(tester, point);

    final tooltip = find.textContaining('Retries up to 2 times');
    expect(tooltip, findsOneWidget);
    expect(find.textContaining('"Attempt"'), findsOneWidget);
    final canvas = tester.renderObject<RenderBox>(
      find.byKey(CanvasDagRenderer.canvasKey),
    );
    expect(
      (tester.getCenter(tooltip).dy - canvas.localToGlobal(point).dy).abs(),
      lessThan(80),
    );
  });

  // The edge list of a `runs.dag` reply as the platform's
  // doc/server-websocket-api.md ("DAG edges") states it: an edge of an older
  // snapshot without `kind`, a forward and a retry edge between the same two
  // nodes, and a budget that comes from a setting.
  Map<String, dynamic> reply({int? resolvedMaxAttempts, int offset = -1}) => {
    'run_id': 'run-1',
    'nodes': [
      for (final id in ['begin', 'attempt', 'decide', 'done'])
        {
          'id': id,
          'type': 'script',
          'name': id,
          'run_state': 'completed',
          'max_attempts': id == 'decide' ? resolvedMaxAttempts : null,
        },
    ],
    'edges': [
      {'source': 'begin', 'target': 'attempt'},
      {'source': 'attempt', 'target': 'decide', 'kind': 'data'},
      {
        'source': 'decide',
        'target': 'attempt',
        'kind': 'retry',
        'max_attempts': {'setting': 'review_attempts', 'offset': offset},
      },
      {
        'source': 'decide',
        'target': 'done',
        'kind': 'conditional',
        'when': "nodes.decide.verdict == 'pass'",
      },
      {'source': 'done', 'target': 'begin', 'kind': 'retry', 'max_attempts': 1},
    ],
  };

  testWidgets(
    'the platform\'s edge list draws every edge once, levelled by its '
    'forward edges',
    (tester) async {
      final snapshot = DagSnapshot.fromJson(reply(resolvedMaxAttempts: 3));
      expect(
        [
          for (final level in computeDagLevels(snapshot))
            [for (final node in level) node.id],
        ],
        [
          ['begin'],
          ['attempt'],
          ['decide'],
          ['done'],
        ],
      );

      await _pump(tester, snapshot);
      final painted = _paintedEdges(tester);
      expect(
        {for (final p in painted) (p.edge.source, p.edge.target): p.edge.kind},
        {
          ('begin', 'attempt'): DagEdgeKind.data,
          ('attempt', 'decide'): DagEdgeKind.data,
          ('decide', 'attempt'): DagEdgeKind.retry,
          ('decide', 'done'): DagEdgeKind.conditional,
          ('done', 'begin'): DagEdgeKind.retry,
        },
      );
      expect(painted, hasLength(5));
    },
  );

  testWidgets(
    'a retry budget from a setting shows the value the run resolved',
    (tester) async {
      await _pump(tester, DagSnapshot.fromJson(reply(resolvedMaxAttempts: 3)));
      final path = _edge(_paintedEdges(tester), 'decide', 'attempt');
      await _hover(tester, _pointOn(path, 0.5));

      expect(find.textContaining('Retries up to 3 times'), findsOneWidget);
    },
  );

  for (final (offset, limit) in [
    (-1, 'up to the setting "review_attempts" minus 1'),
    (0, 'up to the setting "review_attempts",'),
    (2, 'up to the setting "review_attempts" plus 2'),
  ]) {
    testWidgets(
      'an unresolved retry budget names its setting (offset $offset)',
      (tester) async {
        await _pump(tester, DagSnapshot.fromJson(reply(offset: offset)));
        final path = _edge(_paintedEdges(tester), 'decide', 'attempt');
        await _hover(tester, _pointOn(path, 0.5));

        expect(find.textContaining(limit), findsOneWidget);
      },
    );
  }

  testWidgets('hovering away from the line, inside its bounds, shows nothing', (
    tester,
  ) async {
    await _pump(tester, _snapshot(_kindEdges));

    final path = _edge(_paintedEdges(tester), 'decide', 'attempt');
    final inside = path.hoverBounds.center.translate(-12, 0);
    expect(path.hoverArea.contains(inside), isFalse);
    await _hover(tester, inside);

    expect(find.textContaining('Retries up to'), findsNothing);
  });

  testWidgets('a long press on an edge explains it on touch', (tester) async {
    await _pump(tester, _snapshot(_kindEdges));
    final path = _edge(_paintedEdges(tester), 'attempt', 'decide');
    final canvas = tester.renderObject<RenderBox>(
      find.byKey(CanvasDagRenderer.canvasKey),
    );

    await tester.longPressAt(canvas.localToGlobal(_pointOn(path, 0.5)));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.textContaining(_when), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 2));
  });

  for (final direction in DagLayoutDirection.values) {
    group('the lifecycle laid out ${direction.name}', () {
      final snapshot = _lifecycle();
      final (layout, paths) = _layOut(snapshot, direction);
      final cards = {
        for (final id in layout.positions.keys)
          id: layout.positions[id]! & layout.cardSizes[id]!,
      };

      test('places every node once, without overlap, where the forward graph '
          'puts it', () {
        expect(cards.keys.toSet(), {for (final n in snapshot.nodes) n.id});
        final placed = cards.values.toList();
        for (var i = 0; i < placed.length; i++) {
          for (var j = i + 1; j < placed.length; j++) {
            expect(placed[i].overlaps(placed[j]), isFalse);
          }
        }
        final (forward, _) = _layOut(_withoutKinds(snapshot), direction);
        expect(layout.positions, forward.positions);
        expect(layout.levelSlots, forward.levelSlots);
      });

      test('draws the conditional edge into call_implement and the retry loop '
          'back to it', () {
        expect(paths, hasLength(snapshot.edges.length));
        final gate = _edge(paths, 'resolve_open_questions', 'call_implement');
        expect(gate.edge.kind, DagEdgeKind.conditional);
        expect(gate.edge.when, 'nodes.resolve_open_questions.proceed == true');
        final loop = _edge(paths, 'review_outcome', 'call_implement');
        expect(loop.edge.kind, DagEdgeKind.retry);
        expect(loop.edge.maxAttempts, 2);
        expect(
          layout.levelSlots['call_implement']!.level,
          lessThan(layout.levelSlots['review_outcome']!.level),
        );
      });

      test('runs the retry loop clear of every card, inside the canvas', () {
        final loop = _edge(paths, 'review_outcome', 'call_implement');
        final canvas = Offset.zero & layout.canvasSize;
        final metric = loop.route.computeMetrics().single;
        for (var at = 1.0; at < metric.length - 1; at += 2) {
          final point = metric.getTangentForOffset(at)!.position;
          expect(canvas.contains(point), isTrue, reason: 'at $point');
          for (final card in cards.entries) {
            expect(
              card.value.deflate(0.5).contains(point),
              isFalse,
              reason: 'the loop crosses ${card.key} at $point',
            );
          }
        }
      });
    });
  }

  test('nested retry loops each get a lane of their own', () {
    final snapshot = _snapshot(const [
      ..._dataEdges,
      DagEdge(source: 'decide', target: 'begin', kind: DagEdgeKind.retry),
      DagEdge(source: 'decide', target: 'attempt', kind: DagEdgeKind.retry),
    ]);
    final (layout, paths) = _layOut(snapshot, DagLayoutDirection.topToBottom);
    final outer = _edge(paths, 'decide', 'begin').route.getBounds();
    final inner = _edge(paths, 'decide', 'attempt').route.getBounds();
    expect(outer.right, greaterThan(inner.right));
    expect(outer.right, lessThan(layout.canvasSize.width));
  });

  test('a snapshot without retry edges keeps today\'s canvas size', () {
    final (plain, _) = _layOut(
      _snapshot(_dataEdges),
      DagLayoutDirection.topToBottom,
    );
    final (kinds, _) = _layOut(
      _snapshot(_kindEdges),
      DagLayoutDirection.topToBottom,
    );
    // Two cards of the default width side by side, plus padding.
    expect(
      plain.canvasSize.width,
      2 * NodeCardLayout.defaultWidth + 24 + 2 * 32,
    );
    expect(kinds.canvasSize.height, plain.canvasSize.height);
  });
}
