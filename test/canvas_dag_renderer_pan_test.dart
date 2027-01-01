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
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/dag_views.dart';

// REQ-BUG-022 AC-004: the run view canvas pans by dragging, also when the
// whole graph fits inside the viewport.
// REQ-UI-126: the pan is bounded, so part of the graph always stays in view.

DagSnapshot _chain(int nodeCount) {
  return DagSnapshot(
    runId: 'pan-run',
    nodes: [
      for (var index = 0; index < nodeCount; index++)
        DagNode(
          id: 'n-$index',
          label: 'Node $index',
          kind: DagNodeKind.script,
          state: DagNodeState.idle,
        ),
    ],
    edges: [
      for (var index = 0; index < nodeCount - 1; index++)
        DagEdge(source: 'n-$index', target: 'n-${index + 1}'),
    ],
  );
}

Future<void> _pumpRenderer(
  WidgetTester tester, {
  required DagSnapshot snapshot,
  required Size viewportSize,
  ValueChanged<String>? onNodeTap,
  DagCenterRequest? centerRequest,
}) async {
  tester.view.physicalSize = viewportSize;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: const CanvasDagRenderer().render(
          view: flatDagView(snapshot),
          selectedNodeId: null,
          onNodeTap: onNodeTap ?? (_) {},
          centerRequest: centerRequest,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Offset _translation(WidgetTester tester) {
  final viewer = tester.widget<InteractiveViewer>(
    find.byType(InteractiveViewer),
  );
  final translation = viewer.transformationController!.value.getTranslation();
  return Offset(translation.x, translation.y);
}

TransformationController _controller(WidgetTester tester) {
  return tester
      .widget<InteractiveViewer>(find.byType(InteractiveViewer))
      .transformationController!;
}

Rect _viewportRect(WidgetTester tester) {
  return tester.getRect(find.byType(InteractiveViewer));
}

// The rendered graph, transformed into global coordinates.
Rect _graphRect(WidgetTester tester) {
  return tester.getRect(find.byKey(CanvasDagRenderer.canvasKey));
}

void _expectGraphInView(WidgetTester tester, {String? reason}) {
  final overlap = _graphRect(tester).intersect(_viewportRect(tester));
  expect(
    overlap.width > 0 && overlap.height > 0,
    isTrue,
    reason: reason ?? 'part of the graph must stay inside the viewport',
  );
}

void _setScale(WidgetTester tester, double scale) {
  _controller(tester).value = Matrix4.diagonal3Values(scale, scale, 1.0);
}

Offset _emptyCanvasPoint(WidgetTester tester) {
  return tester.getTopLeft(find.byKey(CanvasDagRenderer.canvasKey)) +
      const Offset(4, 4);
}

void main() {
  group('CanvasDagRenderer panning', () {
    testWidgets('drags a graph that fits the viewport', (tester) async {
      await _pumpRenderer(
        tester,
        snapshot: _chain(2),
        viewportSize: const Size(2400, 1800),
      );
      final before = _translation(tester);

      await tester.dragFrom(_emptyCanvasPoint(tester), const Offset(120, 80));
      await tester.pumpAndSettle();

      final moved = _translation(tester) - before;
      expect(moved.dx, closeTo(120, 20));
      expect(moved.dy, closeTo(80, 20));
    });

    testWidgets('drags a graph larger than the viewport', (tester) async {
      await _pumpRenderer(
        tester,
        snapshot: _chain(12),
        viewportSize: const Size(600, 400),
      );
      final before = _translation(tester);

      await tester.dragFrom(_emptyCanvasPoint(tester), const Offset(-20, -60));
      await tester.pumpAndSettle();

      final moved = _translation(tester) - before;
      expect(moved.dx, closeTo(-20, 20));
      expect(moved.dy, closeTo(-60, 20));
    });

    testWidgets('a node tap after a drag still selects the node', (
      tester,
    ) async {
      final tappedIds = <String>[];
      await _pumpRenderer(
        tester,
        snapshot: _chain(2),
        viewportSize: const Size(2400, 1800),
        onNodeTap: tappedIds.add,
      );

      await tester.dragFrom(_emptyCanvasPoint(tester), const Offset(40, 30));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(DagNodeWidget.nodeKey('n-0')));
      await tester.pumpAndSettle();

      expect(tappedIds, ['n-0']);
    });
  });

  group('clampCanvasPan', () {
    const viewport = Size(600, 400);
    const graph = Size(1000, 800);
    const margin = AppSpacing.canvasPanMargin;

    Matrix4 at(double scale, double dx, double dy) =>
        Matrix4.translationValues(dx, dy, 0) *
        Matrix4.diagonal3Values(scale, scale, 1.0);

    Offset clamped(
      Matrix4 transform, {
      Size content = graph,
      Matrix4? current,
    }) {
      final translation = clampCanvasPan(
        transform: transform,
        viewportSize: viewport,
        contentSize: content,
        margin: margin,
        current: current,
      ).getTranslation();
      return Offset(translation.x, translation.y);
    }

    test('a graph larger than the viewport extends at most the margin past the '
        'viewport', () {
      // Scale 1: scaled extent 1000x800; the viewport may extend `margin` past
      // the graph's edge, so translation stays within [V - E - m, m].
      expect(clamped(at(1, 500, 500)), const Offset(margin, margin));
      expect(
        clamped(at(1, -5000, -5000)),
        const Offset(600 - 1000 - margin, 400 - 800 - margin),
      );
    });

    test('the margin scales with the zoom', () {
      // Scale 0.25 makes the graph fit (250x200): the lower bound is the
      // scaled margin past the viewport's top-left edge.
      expect(
        clamped(at(0.25, -500, -500)),
        const Offset(-margin * 0.25, -margin * 0.25),
      );
      expect(clamped(at(2, 500, 500)), const Offset(margin * 2, margin * 2));
    });

    test('a graph that fits the viewport still pans, by at most the margin '
        'past a viewport edge', () {
      const small = Size(200, 100);
      expect(
        clamped(at(1, -500, -500), content: small),
        const Offset(-margin, -margin),
      );
      expect(
        clamped(at(1, 5000, 5000), content: small),
        const Offset(600 - 200 + margin, 400 - 100 + margin),
      );
      expect(clamped(at(1, 40, 30), content: small), const Offset(40, 30));
    });

    test('at least half a tiny graph stays visible', () {
      const tiny = Size(40, 40);
      expect(clamped(at(1, -500, 0), content: tiny).dx, -20);
    });

    test('the half-extent limit keeps part of the graph visible with an '
        'infinite margin', () {
      final translation = clampCanvasPan(
        transform: at(1, 5000, 5000),
        viewportSize: viewport,
        contentSize: graph,
        margin: double.infinity,
      ).getTranslation();
      expect(translation.x, 300);
      expect(translation.y, 200);
    });

    test('a current transform beyond the margin is not pulled back but never '
        'pushed further out', () {
      final current = at(1, 200, 0);
      expect(clamped(at(1, 250, 0), current: current).dx, 200);
      expect(clamped(at(1, 150, 0), current: current).dx, 150);
    });

    test('an empty viewport or graph returns the transform unchanged', () {
      final transform = at(1, 9999, 9999);
      expect(
        identical(
          clampCanvasPan(
            transform: transform,
            viewportSize: Size.zero,
            contentSize: graph,
            margin: margin,
          ),
          transform,
        ),
        isTrue,
      );
    });
  });

  group('CanvasDagRenderer bounded pan (REQ-UI-126)', () {
    const scales = [0.25, 1.0, 2.0];
    const directions = {
      'left': Offset(-4000, 0),
      'right': Offset(4000, 0),
      'up': Offset(0, -4000),
      'down': Offset(0, 4000),
      'up-left': Offset(-4000, -4000),
      'down-right': Offset(4000, 4000),
    };

    for (final scale in scales) {
      for (final entry in directions.entries) {
        testWidgets('AC-001: a large drag ${entry.key} at scale $scale keeps '
            'part of a larger graph in view', (tester) async {
          await _pumpRenderer(
            tester,
            snapshot: _chain(12),
            viewportSize: const Size(600, 400),
          );
          _setScale(tester, scale);
          await tester.pumpAndSettle();

          final before = _graphRect(tester).topLeft;
          await tester.dragFrom(const Offset(300, 200), entry.value);
          await tester.pumpAndSettle();

          expect(_graphRect(tester).topLeft, isNot(before));
          _expectGraphInView(tester);
        });

        testWidgets('AC-001: a large drag ${entry.key} at scale $scale keeps '
            'part of a fitting graph in view', (tester) async {
          await _pumpRenderer(
            tester,
            snapshot: _chain(2),
            viewportSize: const Size(1200, 900),
          );
          _setScale(tester, scale);
          await tester.pumpAndSettle();

          final before = _graphRect(tester).topLeft;
          await tester.dragFrom(const Offset(600, 450), entry.value);
          await tester.pumpAndSettle();

          expect(_graphRect(tester).topLeft, isNot(before));
          _expectGraphInView(tester);
        });
      }
    }

    testWidgets('AC-003: a larger graph stops at the shared margin past its '
        'edge', (tester) async {
      await _pumpRenderer(
        tester,
        snapshot: _chain(12),
        viewportSize: const Size(600, 400),
      );
      final viewport = _viewportRect(tester);

      await tester.dragFrom(const Offset(300, 200), const Offset(0, 4000));
      await tester.pumpAndSettle();
      expect(
        _graphRect(tester).top - viewport.top,
        closeTo(AppSpacing.canvasPanMargin, 0.5),
      );

      await tester.dragFrom(const Offset(300, 200), const Offset(0, -4000));
      await tester.pumpAndSettle();
      await tester.dragFrom(const Offset(300, 200), const Offset(0, -4000));
      await tester.pumpAndSettle();
      expect(
        viewport.bottom - _graphRect(tester).bottom,
        closeTo(AppSpacing.canvasPanMargin, 0.5),
      );
    });

    testWidgets('AC-003: the monitor and the read-only editor canvas share one '
        'named pan margin', (tester) async {
      expect(AppSpacing.canvasPanMargin, AppSpacing.xxl);
    });

    testWidgets('AC-002: zoom buttons never leave the graph outside the '
        'viewport', (tester) async {
      await _pumpRenderer(
        tester,
        snapshot: _chain(12),
        viewportSize: const Size(600, 400),
      );
      await tester.dragFrom(const Offset(300, 200), const Offset(4000, 4000));
      await tester.pumpAndSettle();

      for (var press = 0; press < 12; press++) {
        await tester.tap(find.byIcon(Icons.remove));
        await tester.pump();
        _expectGraphInView(tester);
      }
      for (var press = 0; press < 20; press++) {
        await tester.tap(find.byIcon(Icons.add));
        await tester.pump();
        _expectGraphInView(tester);
      }
    });

    testWidgets('AC-002: Ctrl+= and Ctrl+- never leave the graph outside the '
        'viewport', (tester) async {
      await _pumpRenderer(
        tester,
        snapshot: _chain(12),
        viewportSize: const Size(600, 400),
      );
      await tester.dragFrom(const Offset(300, 200), const Offset(-4000, -4000));
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      for (var press = 0; press < 12; press++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.minus);
        await tester.pump();
        _expectGraphInView(tester);
      }
      for (var press = 0; press < 20; press++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.equal);
        await tester.pump();
        _expectGraphInView(tester);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    });

    for (final pointer in const {
      'top-left': Offset(2, 2),
      'bottom-right': Offset(598, 398),
    }.entries) {
      testWidgets('AC-002: wheel zoom about the ${pointer.key} corner never '
          'leaves the graph outside the viewport', (tester) async {
        await _pumpRenderer(
          tester,
          snapshot: _chain(12),
          viewportSize: const Size(600, 400),
        );
        await tester.dragFrom(const Offset(300, 200), const Offset(4000, 4000));
        await tester.pumpAndSettle();

        final mouse = TestPointer(1, PointerDeviceKind.mouse);
        await tester.sendEventToBinding(mouse.hover(pointer.value));
        for (final wheelDelta in const [900.0, -900.0, 900.0, -900.0]) {
          await tester.sendEventToBinding(mouse.scroll(Offset(0, wheelDelta)));
          await tester.pump();
          _expectGraphInView(tester);
        }
      });
    }

    testWidgets('AC-002: reset zoom keeps the graph in view', (tester) async {
      await _pumpRenderer(
        tester,
        snapshot: _chain(12),
        viewportSize: const Size(600, 400),
      );
      await tester.dragFrom(const Offset(300, 200), const Offset(-4000, -4000));
      await tester.pumpAndSettle();

      await tester.tap(find.text('100%'));
      await tester.pump();

      _expectGraphInView(tester);
    });

    testWidgets('AC-002: centring on a node keeps the graph in view, also '
        'from the limit of a drag', (tester) async {
      await _pumpRenderer(
        tester,
        snapshot: _chain(12),
        viewportSize: const Size(600, 400),
      );
      await tester.dragFrom(const Offset(300, 200), const Offset(4000, 4000));
      await tester.pumpAndSettle();

      for (final (sequence, nodeId) in [(1, 'n-11'), (2, 'n-0')]) {
        await _pumpRenderer(
          tester,
          snapshot: _chain(12),
          viewportSize: const Size(600, 400),
          centerRequest: DagCenterRequest(nodeId: nodeId, sequence: sequence),
        );
        _expectGraphInView(tester);
      }
    });

    testWidgets('AC-002: a viewport shrunk after a drag pulls the graph back '
        'into view', (tester) async {
      await _pumpRenderer(
        tester,
        snapshot: _chain(12),
        viewportSize: const Size(1200, 900),
      );
      await tester.dragFrom(const Offset(600, 450), const Offset(-4000, -4000));
      await tester.pumpAndSettle();

      tester.view.physicalSize = const Size(300, 200);
      await tester.pumpAndSettle();

      _expectGraphInView(tester);
    });

    testWidgets('AC-004: fit-to-view puts every node of a larger graph in the '
        'viewport and the minimap still draws every node', (tester) async {
      await _pumpRenderer(
        tester,
        snapshot: _chain(4),
        viewportSize: const Size(2400, 1800),
      );
      // At identity the rendered rect is the graph's own size. A viewport 5%
      // shorter than the graph is larger-than-viewport with a fit scale above
      // CanvasDagRenderer.legibleMinScale.
      final graphSize = tester.getSize(find.byKey(CanvasDagRenderer.canvasKey));
      await _pumpRenderer(
        tester,
        snapshot: _chain(4),
        viewportSize: Size(graphSize.width * 1.2, graphSize.height * 0.95),
      );
      await tester.dragFrom(
        tester.getCenter(find.byType(InteractiveViewer)),
        const Offset(4000, 4000),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(CanvasDagRenderer.fitToViewKey));
      await tester.pumpAndSettle();

      final viewport = _viewportRect(tester);
      for (var index = 0; index < 4; index++) {
        final nodeRect = tester.getRect(
          find.byKey(DagNodeWidget.nodeKey('n-$index')),
        );
        expect(
          viewport.expandToInclude(nodeRect),
          viewport,
          reason: 'node n-$index must lie inside the viewport after fit',
        );
      }
      expect(find.byKey(CanvasDagRenderer.minimapKey), findsOneWidget);
      expect(find.byKey(CanvasDagRenderer.minimapViewportKey), findsOneWidget);
      final minimap = tester.widget<CanvasMinimap>(find.byType(CanvasMinimap));
      expect(minimap.nodePositions.keys, {for (var i = 0; i < 4; i++) 'n-$i'});
    });
  });
}
