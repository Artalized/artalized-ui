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

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';
import '../tooltips/app_tooltips.dart';

// REQ-UI-083 AC-001 / REQ-UI-084 AC-001: a model-agnostic minimap overlay
// shared by the monitor's [CanvasDagRenderer] and the editor's
// [EditorDagCanvas]. Draws every node as a small rectangle scaled into a
// fixed box, plus an outlined viewport-indicator rectangle derived from the
// current [Matrix4] transform -- a separate [Positioned] widget (not drawn
// inside the [CustomPaint]) so it carries its own findable key.
//
// Both findable keys are constructor parameters rather than hard-coded so
// two canvases can each mount this widget with their own key without a
// collision in a test that mounts both.
//
// A press or drag on the minimap reports, through [onNavigate], the transform
// that centres the viewport on the graph point under the pointer.
class CanvasMinimap extends StatelessWidget {
  const CanvasMinimap({
    super.key,
    required this.minimapKey,
    required this.viewportKey,
    required this.nodePositions,
    required this.nodeSizes,
    required this.canvasSize,
    required this.transform,
    required this.viewportSize,
    required this.onNavigate,
    this.boxSize = defaultBoxSize,
    this.frames = const [],
  });

  final Key minimapKey;
  final Key viewportKey;
  final Map<String, Offset> nodePositions;
  // Each node's card size, keyed like [nodePositions]: cards grow with their
  // content (REQ-UI-090), so heights differ per node.
  final Map<String, Size> nodeSizes;
  final Size canvasSize;
  final Matrix4 transform;
  final Size viewportSize;

  /// Called with the canvas's new transform, at an unchanged zoom, while the
  /// minimap is pressed or dragged.
  final ValueChanged<Matrix4> onNavigate;

  /// The minimap's own box. A host whose pane can be shorter or narrower
  /// than [defaultBoxSize] passes a smaller box so the minimap is never cut
  /// off by the pane edge (REQ-UI-096 AC7).
  final Size boxSize;

  /// Boxes around several nodes (REQ-UI-131), drawn as outlines so the nodes
  /// inside stay visible.
  final List<Rect> frames;

  static const defaultBoxSize = Size(160, 120);

  /// The gap a host leaves between the canvas's top-right corner and the
  /// minimap.
  static const edgeInset = 12.0;

  /// How much of a card, in logical pixels per axis, navigation keeps in view:
  /// enough to show above the zoom controls in the canvas's bottom corner.
  static const _minimumVisible = 48.0;

  double get _width => boxSize.width;
  double get _height => boxSize.height;

  @override
  Widget build(BuildContext context) {
    if (canvasSize.width <= 0 || canvasSize.height <= 0) {
      return const SizedBox.shrink();
    }

    // Uniform scale (never distorting node shape) that fits the whole
    // canvas inside the fixed minimap box, letterboxed/centred when the
    // canvas's aspect ratio does not match the box's.
    final scale = math.min(
      _width / canvasSize.width,
      _height / canvasSize.height,
    );
    final contentOffset = Offset(
      (_width - canvasSize.width * scale) / 2,
      (_height - canvasSize.height * scale) / 2,
    );

    final viewportRect = _visibleCanvasRect();

    void navigate(PointerEvent event) {
      if (event.buttons & kPrimaryButton == 0) return;
      final target = _transformCentredOn(
        (event.localPosition - contentOffset) / scale,
      );
      if (target != null) onNavigate(target);
    }

    return Tooltip(
      message: AppTooltips.canvas.minimap,
      // Below the minimap, so it does not cover the spot to press.
      verticalOffset: _height / 2 + AppSpacing.xs,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        // Raw pointer events, because a pan recognizer holds a drag back until
        // it exceeds the slop. The eager recognizer claims the pointer, so
        // nothing around the canvas scrolls along with it.
        child: RawGestureDetector(
          gestures: {
            EagerGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                  EagerGestureRecognizer.new,
                  (_) {},
                ),
          },
          child: Listener(
            // The rounded corners belong to the minimap too, not to the canvas
            // behind them.
            behavior: HitTestBehavior.opaque,
            onPointerDown: navigate,
            onPointerMove: navigate,
            child: Material(
              key: minimapKey,
              color: context.tokens.colors.surface,
              elevation: 2,
              borderRadius: BorderRadius.circular(AppRadius.control),
              clipBehavior: Clip.antiAlias,
              child: SizedBox(
                width: _width,
                height: _height,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _MinimapNodesPainter(
                          nodePositions: nodePositions,
                          nodeSizes: nodeSizes,
                          frames: frames,
                          scale: scale,
                          offset: contentOffset,
                          nodeColor: context.tokens.colors.lineStrong,
                        ),
                      ),
                    ),
                    if (viewportRect != null)
                      Positioned(
                        key: viewportKey,
                        left: contentOffset.dx + viewportRect.left * scale,
                        top: contentOffset.dy + viewportRect.top * scale,
                        width: viewportRect.width * scale,
                        height: viewportRect.height * scale,
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              border: Border.all(
                                // accent: current viewport (selection)
                                color: context.tokens.colors.accent,
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // The transform that centres the viewport on [canvasPoint] at the current
  // zoom, moved by as little as it takes to keep part of a card in view.
  Matrix4? _transformCentredOn(Offset canvasPoint) {
    final zoom = transform.entry(0, 0);
    if (viewportSize.isEmpty || zoom <= 0) return null;
    final center = _nearestCenterShowingCard(
      Offset(
        canvasPoint.dx.clamp(0.0, canvasSize.width),
        canvasPoint.dy.clamp(0.0, canvasSize.height),
      ),
      zoom,
    );
    return transform.clone()..setTranslationRaw(
      viewportSize.width / 2 - zoom * center.dx,
      viewportSize.height / 2 - zoom * center.dy,
      transform.entry(2, 3),
    );
  }

  // Zoomed in, the viewport can fit in a gap between the cards, so a point
  // inside the canvas is not enough to keep the graph in view.
  Offset _nearestCenterShowingCard(Offset center, double zoom) {
    final viewportCenter = viewportSize.center(Offset.zero);
    Offset? nearest;
    for (final entry in nodePositions.entries) {
      final card = entry.value & (nodeSizes[entry.key] ?? Size.zero);
      for (final area in _uncoveredViewportAreas()) {
        final needed = Size(
          math.min(
            _minimumVisible / zoom,
            math.min(card.width, area.width / zoom),
          ),
          math.min(
            _minimumVisible / zoom,
            math.min(card.height, area.height / zoom),
          ),
        );
        // The centres at which [card] and [area] share at least [needed].
        final left =
            card.left + needed.width - (area.right - viewportCenter.dx) / zoom;
        final right =
            card.right - needed.width - (area.left - viewportCenter.dx) / zoom;
        final top =
            card.top + needed.height - (area.bottom - viewportCenter.dy) / zoom;
        final bottom =
            card.bottom - needed.height - (area.top - viewportCenter.dy) / zoom;
        final candidate = Offset(
          math.min(math.max(center.dx, left), right),
          math.min(math.max(center.dy, top), bottom),
        );
        if (candidate == center) return center;
        if (nearest == null ||
            (candidate - center).distanceSquared <
                (nearest - center).distanceSquared) {
          nearest = candidate;
        }
      }
    }
    return nearest ?? center;
  }

  // The parts of the viewport the minimap does not cover, beside and below it;
  // a card behind the minimap is not in view.
  List<Rect> _uncoveredViewportAreas() {
    final besideWidth = viewportSize.width - _width - edgeInset;
    final belowTop = _height + edgeInset;
    return [
      if (besideWidth > 0)
        Rect.fromLTWH(0, 0, besideWidth, viewportSize.height),
      if (belowTop < viewportSize.height)
        Rect.fromLTRB(0, belowTop, viewportSize.width, viewportSize.height),
    ];
  }

  // The canvas-space (child) rectangle currently visible inside the
  // viewport, derived from [transform] without a full matrix inversion:
  // [transform] only ever composes a uniform scale with a translation (no
  // rotation, matching every other matrix this widget builds), so
  // `child = (parent - translation) / scale` reads the same entries
  // the zoom-percent readout already relies on (`entry(0, 0)` for scale).
  Rect? _visibleCanvasRect() {
    if (viewportSize.width <= 0 || viewportSize.height <= 0) return null;
    final scale = transform.entry(0, 0);
    if (scale == 0) return null;
    final tx = transform.entry(0, 3);
    final ty = transform.entry(1, 3);
    return Rect.fromLTWH(
      -tx / scale,
      -ty / scale,
      viewportSize.width / scale,
      viewportSize.height / scale,
    );
  }
}

// Paints every node as a filled rectangle scaled into the minimap's fixed
// box. A plain [CustomPaint] rather than positioned widgets: there is no
// per-node interaction or finder need here (the viewport indicator above is
// the only sub-element tests must locate).
class _MinimapNodesPainter extends CustomPainter {
  const _MinimapNodesPainter({
    required this.nodePositions,
    required this.nodeSizes,
    required this.frames,
    required this.scale,
    required this.offset,
    required this.nodeColor,
  });

  final Map<String, Offset> nodePositions;
  final Map<String, Size> nodeSizes;
  final List<Rect> frames;
  final double scale;
  final Offset offset;
  final Color nodeColor;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = nodeColor;
    final outline = Paint()
      ..color = nodeColor
      ..style = PaintingStyle.stroke;
    for (final frame in frames) {
      canvas.drawRect(
        offset + frame.topLeft * scale & frame.size * scale,
        outline,
      );
    }
    for (final entry in nodePositions.entries) {
      final position = entry.value;
      final nodeSize = nodeSizes[entry.key] ?? Size.zero;
      canvas.drawRect(
        Rect.fromLTWH(
          offset.dx + position.dx * scale,
          offset.dy + position.dy * scale,
          nodeSize.width * scale,
          nodeSize.height * scale,
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MinimapNodesPainter oldDelegate) {
    return nodePositions != oldDelegate.nodePositions ||
        nodeSizes != oldDelegate.nodeSizes ||
        !listEquals(frames, oldDelegate.frames) ||
        scale != oldDelegate.scale ||
        offset != oldDelegate.offset ||
        nodeColor != oldDelegate.nodeColor;
  }
}
