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

import 'dart:math' as math;

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'pump_helpers.dart';

/// Drives a canvas's rendered minimap with a mouse and checks where the canvas
/// ends up on screen (REQ-UI-084 Amendment). Every position is read from the
/// laid-out widgets, so the run monitor and the pipeline editor share it.
class MinimapRobot {
  MinimapRobot(
    this.tester, {
    required this.pane,
    required this.canvas,
    required this.cards,
    required this.minimap,
    required this.minimapViewport,
  });

  final WidgetTester tester;

  /// The part of the screen the canvas shows through.
  final Finder pane;

  /// The panned and zoomed canvas itself.
  final Finder canvas;
  final List<Finder> cards;
  final Finder minimap;
  final Finder minimapViewport;

  static const _tolerance = 1.5;

  Rect get _pane => tester.getRect(pane);
  Rect get _minimap => tester.getRect(minimap);
  double get zoom =>
      tester.getRect(canvas).width / tester.getSize(canvas).width;

  /// Where [canvasPoint] is on screen now.
  Offset _onScreen(Offset canvasPoint) =>
      tester.getTopLeft(canvas) + canvasPoint * zoom;

  /// The centre of [card] on the canvas, whatever the pan and zoom.
  Offset centreOf(Finder card) =>
      (tester.getRect(card).center - tester.getTopLeft(canvas)) / zoom;

  // The minimap shows the whole graph at one scale, centred in its box.
  double get _minimapScale {
    final graph = _graphSize;
    return math.min(
      _minimap.width / graph.width,
      _minimap.height / graph.height,
    );
  }

  Size get _graphSize =>
      tester.widget<CanvasMinimap>(find.byType(CanvasMinimap)).canvasSize;

  Offset _onMinimap(Offset canvasPoint) =>
      _minimap.center +
      (canvasPoint - _graphSize.center(Offset.zero)) * _minimapScale;

  /// Turns the mouse wheel over the middle of the canvas.
  Future<void> scrollCanvas(double delta) async {
    final mouse = TestPointer(91, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(mouse.hover(_pane.center));
    await tester.sendEventToBinding(mouse.scroll(Offset(0, delta)));
    await tester.sendEventToBinding(mouse.removePointer());
    await tester.pumpAndSettle();
  }

  void _expectCentredOn(Offset canvasPoint, String reason) {
    expect(
      (_onScreen(canvasPoint) - _pane.center).distance,
      lessThan(_tolerance),
      reason:
          '$reason: $canvasPoint is at ${_onScreen(canvasPoint)}, the '
          'canvas centre at ${_pane.center}',
    );
    expect(
      (tester.getRect(minimapViewport).center - _onMinimap(canvasPoint))
          .distance,
      lessThan(_tolerance),
      reason: '$reason: the viewport rectangle is not on the pointer',
    );
  }

  /// Clicks each card on the minimap and expects the canvas to centre it.
  Future<void> expectClickCentresEachCard() async {
    final zoomBefore = zoom;
    for (final card in cards) {
      final target = centreOf(card);
      await tester.tapAt(_onMinimap(target), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      _expectCentredOn(target, 'after a click');
      expect(zoom, moreOrLessEquals(zoomBefore, epsilon: 0.001));
    }
  }

  /// Drags from the first card to the last on the minimap and expects the
  /// canvas to follow at every step, before the button is released.
  Future<void> expectDragPansLive() async {
    const steps = 6;
    final zoomBefore = zoom;
    final from = centreOf(cards.first);
    final to = centreOf(cards.last);
    final gesture = await tester.startGesture(
      _onMinimap(from),
      kind: PointerDeviceKind.mouse,
    );
    for (var step = 1; step <= steps; step++) {
      final point = Offset.lerp(from, to, step / steps)!;
      await gesture.moveTo(_onMinimap(point));
      await tester.pump();
      _expectCentredOn(point, 'at drag step $step');
      expect(zoom, moreOrLessEquals(zoomBefore, epsilon: 0.001));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    _expectCentredOn(to, 'after the drag');
  }

  /// Hovers the minimap and expects the pointer cursor and the tooltip.
  Future<void> expectHoverOffersNavigation() async {
    // The device id flutter_test gives every mouse gesture.
    const device = 1;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: _pane.bottomLeft);
    await mouse.moveTo(_minimap.center);
    await tester.pump();
    expect(
      RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(device),
      SystemMouseCursors.click,
    );
    await pumpUntil(
      tester,
      () => find
          .textContaining('Click or drag to navigate')
          .evaluate()
          .isNotEmpty,
      description: 'the minimap tooltip',
    );
    await mouse.removePointer();
    await tester.pumpAndSettle();
  }

  /// Presses points all over the minimap, then drags past each of its corners,
  /// and expects part of a card in view each time and a different view at each
  /// corner.
  Future<void> expectGraphStaysInView() async {
    const divisions = 6;
    final box = _minimap.deflate(1);
    for (var row = 0; row <= divisions; row++) {
      for (var column = 0; column <= divisions; column++) {
        await tester.tapAt(
          box.topLeft +
              Offset(
                box.width * column / divisions,
                box.height * row / divisions,
              ),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        _expectCardInView('after a click at column $column, row $row');
      }
    }
    final cornerViews = <Offset>{};
    for (final corner in [
      box.topLeft,
      box.topRight,
      box.bottomLeft,
      box.bottomRight,
    ]) {
      final gesture = await tester.startGesture(
        box.center,
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveTo(corner + (corner - box.center) * 3);
      await tester.pump();
      _expectCardInView('while dragged past $corner');
      cornerViews.add(tester.getTopLeft(canvas));
      await gesture.up();
    }
    await tester.pumpAndSettle();
    expect(cornerViews, hasLength(4));
  }

  void _expectCardInView(String reason) {
    final inView = cards.any((card) {
      final shown = tester.getRect(card).intersect(_pane);
      if (shown.width < 1 || shown.height < 1) return false;
      final behindMinimap = shown.intersect(_minimap);
      return behindMinimap != shown;
    });
    expect(
      inView,
      isTrue,
      reason:
          'no card in view $reason: the canvas shows through $_pane, the '
          'cards are at ${[for (final card in cards) tester.getRect(card)]}',
    );
  }
}
