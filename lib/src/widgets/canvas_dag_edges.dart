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

import 'package:flutter/material.dart';

import '../copy/dag_view_labels.dart';
import '../models/dag_snapshot.dart';
import '../models/dag_view.dart';
import '../tooltips/app_tooltips.dart';
import 'canvas_dag_layout.dart';

// One edge laid out on the canvas: its route, the stroke its kind is drawn
// with, and the area that answers a hover.
class DagEdgePath {
  DagEdgePath({
    required this.edge,
    required this.start,
    required this.end,
    required this.arrowDirection,
    required this.route,
  });

  final DagEdge edge;
  final Offset start;
  final Offset end;

  /// Unit vector the arrowhead at [end] points along.
  final Offset arrowDirection;
  final Path route;

  /// Dash and gap lengths, or null for a solid stroke. The pattern, not the
  /// colour, is what tells the kinds apart.
  static (double, double)? dashFor(DagEdgeKind kind) => switch (kind) {
    DagEdgeKind.data => null,
    DagEdgeKind.conditional => (8, 5),
    DagEdgeKind.retry => (2, 4),
  };

  late final Path stroke = _buildStroke();

  Path _buildStroke() {
    final dash = dashFor(edge.kind);
    if (dash == null) return route;
    final (dashLength, gapLength) = dash;
    final dashed = Path();
    for (final metric in route.computeMetrics()) {
      for (var at = 0.0; at < metric.length; at += dashLength + gapLength) {
        dashed.addPath(metric.extractPath(at, at + dashLength), Offset.zero);
      }
    }
    return dashed;
  }

  static const double _hoverReach = 8.0;

  // The strip around [route] that answers a hover, in canvas coordinates.
  late final Path hoverArea = _buildHoverArea();

  Path _buildHoverArea() {
    final area = Path();
    for (final metric in route.computeMetrics()) {
      for (var at = 0.0; at < metric.length; at += _hoverReach) {
        final point = metric.getTangentForOffset(at)!.position;
        area.addRect(Rect.fromCircle(center: point, radius: _hoverReach));
      }
    }
    return area;
  }

  late final Rect hoverBounds = hoverArea.getBounds();
}

// Routes every edge whose two items are laid out. Forward edges curve from
// the source card to the target card; each retry edge runs back in a lane of
// its own beside the cards.
List<DagEdgePath> computeDagEdgePaths(
  List<DagEdge> edges,
  CanvasDagLayout layout,
) {
  final drawn = [
    for (final edge in edges)
      if (layout.positions.containsKey(edge.source) &&
          layout.positions.containsKey(edge.target))
        edge,
  ];
  double span(DagEdge edge) =>
      (layout.levelSlots[edge.source]!.start -
              layout.levelSlots[edge.target]!.start)
          .abs();
  // The shortest loop takes the innermost lane, so nested loops nest.
  final retries = drawn.where((edge) => edge.isRetry).toList()
    ..sort((a, b) => span(a).compareTo(span(b)));
  return [
    // Data edges first: where edges share a card's port, the kinds that say
    // more paint over them.
    for (final kind in [DagEdgeKind.data, DagEdgeKind.conditional])
      for (final edge in drawn)
        if (edge.kind == kind) _forwardPath(edge, layout),
    for (final (lane, edge) in retries.indexed) _retryPath(edge, layout, lane),
  ];
}

// How far an edge that leads back up runs past its two cards.
const double _backEdgeReach = 60.0;

DagEdgePath _forwardPath(DagEdge edge, CanvasDagLayout layout) {
  final source =
      layout.positions[edge.source]! & layout.cardSizes[edge.source]!;
  final target =
      layout.positions[edge.target]! & layout.cardSizes[edge.target]!;
  // Anchored to the cards' own bounds rather than their level slots, so an
  // edge connects to the visible card body.
  final (start, end) = switch (layout.direction) {
    DagLayoutDirection.topToBottom => (source.bottomCenter, target.topCenter),
    DagLayoutDirection.leftToRight => (source.centerRight, target.centerLeft),
  };
  // Folding can leave an edge that leads back up (REQ-UI-131). It still leaves
  // downward and enters from above, like every other edge.
  final leadsBack =
      layout.direction == DagLayoutDirection.topToBottom && end.dy < start.dy;
  final reach = leadsBack ? _backEdgeReach : (end.dy - start.dy) / 2;
  return DagEdgePath(
    edge: edge,
    start: start,
    end: end,
    arrowDirection: const Offset(0, 1),
    route: Path()
      ..moveTo(start.dx, start.dy)
      ..cubicTo(
        start.dx,
        start.dy + reach,
        end.dx,
        end.dy - reach,
        end.dx,
        end.dy,
      ),
  );
}

// Works in level coordinates so both directions share one route: `main` runs
// along the levels, `cross` along the cards of one level. The route leaves and
// enters on the cards' far cross side, and reaches the lane through the gaps
// between levels, so it never passes behind a card.
DagEdgePath _retryPath(DagEdge edge, CanvasDagLayout layout, int lane) {
  final topToBottom = layout.direction == DagLayoutDirection.topToBottom;
  Offset at(double main, double cross) =>
      topToBottom ? Offset(cross, main) : Offset(main, cross);
  double mainOf(Offset point) => topToBottom ? point.dy : point.dx;
  double crossOf(Offset point) => topToBottom ? point.dx : point.dy;

  final source =
      layout.positions[edge.source]! & layout.cardSizes[edge.source]!;
  final target =
      layout.positions[edge.target]! & layout.cardSizes[edge.target]!;

  // A card can be the source of one loop and the target of another, so the
  // two ends sit apart on its side.
  double along(Rect card, double fraction) =>
      mainOf(card.topLeft) +
      (mainOf(card.bottomRight) - mainOf(card.topLeft)) * fraction;
  final sourceMain = along(source, 0.7);
  final targetMain = along(target, 0.3);
  final sourceCross = crossOf(source.bottomRight);
  final targetCross = crossOf(target.bottomRight);
  final laneCross =
      layout.retryLanesStart + (lane + 1) * CanvasDagLayout.retryLaneSpacing;

  // Staggered so loops that share a gap do not run on one line.
  final gapInset = 12.0 + 6.0 * (lane % 4);

  // From a card's side at [main] to the lane. Where a later item of the same
  // level is in the way, of the card's own level or of a group around it, the
  // route goes round through the gap that [gapOf] picks beside that level.
  List<Offset> toLane(
    String itemId,
    double main,
    double Function(CanvasLevelSlot slot) gapOf,
  ) {
    final points = <Offset>[];
    var along = main;
    String? id = itemId;
    while (id != null) {
      final slot = layout.levelSlots[id]!;
      if (!slot.isLast) {
        final rect =
            layout.frames[id]?.rect ??
            layout.positions[id]! & layout.cardSizes[id]!;
        final beside = crossOf(rect.bottomRight) + layout.nodeSpacing / 2;
        points.add(at(along, beside));
        along = gapOf(slot);
        points.add(at(along, beside));
      }
      id = slot.group;
    }
    return points..add(at(along, laneCross));
  }

  final points = [
    at(sourceMain, sourceCross),
    ...toLane(
      edge.source,
      sourceMain,
      (slot) => slot.start + slot.extent + gapInset,
    ),
    ...toLane(
      edge.target,
      targetMain,
      (slot) => slot.start - gapInset,
    ).reversed,
    at(targetMain, targetCross),
  ];
  return DagEdgePath(
    edge: edge,
    start: points.first,
    end: points.last,
    arrowDirection: at(0, -1),
    route: _roundedRoute(points),
  );
}

// A polyline through [points] with its corners rounded.
Path _roundedRoute(List<Offset> points) {
  const cornerRadius = 8.0;
  final path = Path()..moveTo(points.first.dx, points.first.dy);
  for (var i = 1; i < points.length - 1; i++) {
    final corner = points[i];
    final before = points[i - 1] - corner;
    final after = points[i + 1] - corner;
    final radius = math.min(
      cornerRadius,
      math.min(before.distance, after.distance) / 2,
    );
    if (radius == 0) continue;
    final enter = corner + before / before.distance * radius;
    final leave = corner + after / after.distance * radius;
    path
      ..lineTo(enter.dx, enter.dy)
      ..quadraticBezierTo(corner.dx, corner.dy, leave.dx, leave.dy);
  }
  return path..lineTo(points.last.dx, points.last.dy);
}

// Paints each edge with its kind's stroke, an arrowhead at the target and a
// port circle on both cards. Takes its colours as constructor arguments
// (resolved from `context.tokens` at the widget-tree call site, REQ-UI-081
// AC-001) rather than reaching for `Theme.of` inside `paint()`, since a
// CustomPainter's paint method runs outside a BuildContext.
class DagEdgePainter extends CustomPainter {
  const DagEdgePainter({
    required this.edges,
    required this.dataColor,
    required this.brokenColor,
  });

  final List<DagEdgePath> edges;
  final Color dataColor;

  /// Colour of the dashed and dotted strokes.
  final Color brokenColor;

  static const _arrowSize = 8.0;
  static const _portRadius = 4.5;

  @override
  void paint(Canvas canvas, Size size) {
    for (final path in edges) {
      final color = path.edge.kind == DagEdgeKind.data
          ? dataColor
          : brokenColor;
      final fillPaint = Paint()
        ..color = color
        ..style = PaintingStyle.fill;

      canvas.drawPath(
        path.stroke,
        Paint()
          ..color = color
          ..strokeWidth = 2.0
          ..style = PaintingStyle.stroke,
      );
      _drawArrowhead(canvas, path.end, path.arrowDirection, fillPaint);
      canvas.drawCircle(path.start, _portRadius, fillPaint);
      canvas.drawCircle(path.end, _portRadius, fillPaint);
    }
  }

  void _drawArrowhead(
    Canvas canvas,
    Offset tip,
    Offset direction,
    Paint paint,
  ) {
    final base = tip - direction * _arrowSize;
    final side = Offset(-direction.dy, direction.dx) * (_arrowSize / 2);
    canvas.drawPath(
      Path()..addPolygon([tip, base + side, base - side], true),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant DagEdgePainter oldDelegate) {
    return edges != oldDelegate.edges ||
        dataColor != oldDelegate.dataColor ||
        brokenColor != oldDelegate.brokenColor;
  }
}

// Explains a conditional or retry edge while the pointer is on its line, and
// on a long press on touch. Fills [DagEdgePath.hoverBounds].
class DagEdgeTooltip extends StatefulWidget {
  const DagEdgeTooltip({
    super.key,
    required this.path,
    required this.source,
    required this.target,
  });

  final DagEdgePath path;
  final DagViewItem source;
  final DagViewItem target;

  @override
  State<DagEdgeTooltip> createState() => _DagEdgeTooltipState();
}

class _DagEdgeTooltipState extends State<DagEdgeTooltip> {
  // An edge can be far longer than the viewport, so its tooltip opens at the
  // pointer rather than at the centre of its bounds.
  Offset? _pointer;

  Offset _besidePointer(TooltipPositionContext tooltip) {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final pointer = _pointer;
    return positionDependentBox(
      size: tooltip.overlaySize,
      childSize: tooltip.tooltipSize,
      target: pointer == null ? tooltip.target : overlay.globalToLocal(pointer),
      verticalOffset: tooltip.verticalOffset,
      preferBelow: tooltip.preferBelow,
    );
  }

  @override
  Widget build(BuildContext context) {
    final edge = widget.path.edge;
    final sourceLabel = dagViewItemLabel(widget.source);
    final targetLabel = dagViewItemLabel(widget.target);
    final resolvedBudget = switch (widget.source) {
      DagViewNode(:final node) => node.maxRetries,
      _ => null,
    };
    final message = edge.isRetry
        ? AppTooltips.canvas.retryEdge(
            targetLabel,
            maxRetries: edge.maxAttempts ?? resolvedBudget,
            setting: edge.maxAttemptsSetting,
          )
        : AppTooltips.canvas.conditionalEdge(edge.when);
    return Semantics(
      label: '$sourceLabel to $targetLabel: $message',
      child: ClipPath(
        // Only narrows hit testing to the line; nothing inside is painted.
        clipBehavior: Clip.none,
        clipper: _HoverAreaClipper(widget.path),
        child: MouseRegion(
          onEnter: (event) => _pointer = event.position,
          onHover: (event) => _pointer = event.position,
          child: Listener(
            onPointerDown: (event) => _pointer = event.position,
            child: Tooltip(
              message: message,
              excludeFromSemantics: true,
              positionDelegate: _besidePointer,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
  }
}

class _HoverAreaClipper extends CustomClipper<Path> {
  const _HoverAreaClipper(this.path);

  final DagEdgePath path;

  @override
  Path getClip(Size size) => path.hoverArea.shift(-path.hoverBounds.topLeft);

  @override
  bool shouldReclip(_HoverAreaClipper oldClipper) => path != oldClipper.path;
}
