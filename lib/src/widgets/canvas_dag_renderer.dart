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

import '../models/dag_snapshot.dart';
import '../models/dag_view.dart';
import '../models/incident.dart';
import '../theme/app_tokens.dart';
import '../tooltips/app_tooltips.dart';
import '../shortcuts/app_shortcuts.dart';
import 'canvas_dag_edges.dart';
import 'canvas_dag_layout.dart';
import 'canvas_minimap.dart';
import 'canvas_node_focus.dart';
import 'dag_group_widget.dart';
import 'dag_node_widget.dart';
import 'dag_renderer.dart';
import 'focus_ring.dart';
import 'node_card_widget.dart';

export 'canvas_dag_layout.dart';

// Canvas-based DAG renderer (REQ-UI-010 AC-002).
// Renders nodes as positioned [DagNodeWidget] instances in a [Stack] with
// edges drawn by a [CustomPainter] behind them. Wraps everything in an
// [InteractiveViewer] for viewport scroll and zoom.
//
// Sizing (REQ-UI-090): cards grow to fit their wrapped content, so node
// heights are not fixed. Each card's height is predicted from its content
// with [DagNodeWidget.measureCardHeight] before layout; every level's slot is
// as tall as the tallest card in that level, so short levels waste no space,
// and edge anchors sit on each card's own visible body.
class CanvasDagRenderer implements DagRenderer {
  const CanvasDagRenderer({
    this.direction = DagLayoutDirection.topToBottom,
    this.nodeWidth = NodeCardLayout.defaultWidth,
    this.levelSpacing = 80.0,
    this.nodeSpacing = 24.0,
    this.padding = 32.0,
  });

  final DagLayoutDirection direction;
  final double nodeWidth;
  final double levelSpacing;
  final double nodeSpacing;
  final double padding;

  static const canvasKey = Key('canvas-dag-renderer');
  // REQ-UI-083 AC-001.
  static const fitToViewKey = Key('canvas-dag-renderer-fit-to-view');

  /// REQ-UI-100 AC-002: fit-to-view never zooms below the scale at which node
  /// titles render at 12 logical px; a graph that does not fit at this scale
  /// is fitted at the floor anchored at its start and stays pannable. Manual
  /// zoom-out keeps [_minScale]. Derived from the title style so it follows
  /// the type scale.
  @visibleForTesting
  static final double legibleMinScale =
      12 / (NodeCardLayout.titleStyle.fontSize ?? 13);
  static const minimapKey = Key('canvas-dag-renderer-minimap');
  static const minimapViewportKey = Key('canvas-dag-renderer-minimap-viewport');

  @override
  Widget render({
    required DagView view,
    required String? selectedNodeId,
    required ValueChanged<String> onNodeTap,
    ValueChanged<String>? onGroupToggle,
    bool showSkipped = false,
    ValueChanged<bool>? onShowSkippedChanged,
    Map<String, bool> nodeUnreadChat = const {},
    Map<String, bool> nodeRecoveredByWatchdog = const {},
    Map<String, bool> nodeWatchdogAttemptedRecovery = const {},
    Map<String, WatchdogNotAttempted> nodeWatchdogNotAttempted = const {},
    DagCenterRequest? centerRequest,
  }) {
    return _CanvasDagView(
      canvasKey: canvasKey,
      fitToViewKey: fitToViewKey,
      minimapKey: minimapKey,
      minimapViewportKey: minimapViewportKey,
      renderer: this,
      view: view,
      selectedNodeId: selectedNodeId,
      onNodeTap: onNodeTap,
      onGroupToggle: onGroupToggle,
      showSkipped: showSkipped,
      onShowSkippedChanged: onShowSkippedChanged,
      nodeUnreadChat: nodeUnreadChat,
      nodeRecoveredByWatchdog: nodeRecoveredByWatchdog,
      nodeWatchdogAttemptedRecovery: nodeWatchdogAttemptedRecovery,
      nodeWatchdogNotAttempted: nodeWatchdogNotAttempted,
      centerRequest: centerRequest,
    );
  }

  // Lays [levels] out given each item's measured height: that of its card, or
  // of the header of an open group. An open group is a frame around its own
  // levels, placed in its parent's level like a card (REQ-UI-131). Pure, so the
  // geometry is testable without pumping widgets. Each of the [retryEdgeCount]
  // retry edges gets a lane beside the cards to run back in (REQ-BUG-041); the
  // lanes widen the canvas and move no card.
  CanvasDagLayout computeLayout(
    List<List<DagViewItem>> levels,
    Map<String, double> heights, {
    int retryEdgeCount = 0,
  }) {
    final blocks = _BlockLayout(this, heights);
    final contentSize = blocks.sizeOfLevels(levels);
    blocks.place(levels, Offset(padding, padding), null);
    final cardsSize = Size(
      contentSize.width + 2 * padding,
      contentSize.height + 2 * padding,
    );
    final lanesExtent = retryEdgeCount * CanvasDagLayout.retryLaneSpacing;
    return CanvasDagLayout(
      direction: direction,
      positions: blocks.positions,
      cardSizes: blocks.cardSizes,
      frames: blocks.frames,
      levelSlots: blocks.levelSlots,
      canvasSize: switch (direction) {
        DagLayoutDirection.topToBottom => Size(
          cardsSize.width + lanesExtent,
          cardsSize.height,
        ),
        DagLayoutDirection.leftToRight => Size(
          cardsSize.width,
          cardsSize.height + lanesExtent,
        ),
      },
      retryLanesStart: switch (direction) {
        DagLayoutDirection.topToBottom => cardsSize.width - padding,
        DagLayoutDirection.leftToRight => cardsSize.height - padding,
      },
      nodeSpacing: nodeSpacing,
    );
  }
}

// Places items level by level. `main` runs along the levels, `cross` along the
// items of one level, so both directions share the arithmetic.
class _BlockLayout {
  _BlockLayout(this._renderer, this._heights);

  final CanvasDagRenderer _renderer;
  final Map<String, double> _heights;
  final _sizes = <String, Size>{};

  final positions = <String, Offset>{};
  final cardSizes = <String, Size>{};
  final frames = <String, CanvasGroupFrame>{};
  final levelSlots = <String, CanvasLevelSlot>{};

  bool get _topToBottom =>
      _renderer.direction == DagLayoutDirection.topToBottom;
  double _mainOf(Size size) => _topToBottom ? size.height : size.width;
  double _crossOf(Size size) => _topToBottom ? size.width : size.height;

  double _heightOf(DagViewItem item) => _heights[item.id] ?? 0.0;

  Size _sizeOf(DagViewItem item) => _sizes.putIfAbsent(item.id, () {
    final Size size;
    if (item is DagViewGroup && item.isOpen) {
      final content = sizeOfLevels(item.levels);
      size = Size(
        content.width + 2 * DagGroupFrame.padding,
        _heightOf(item) +
            (item.levels.isEmpty
                ? 0
                : content.height + 2 * DagGroupFrame.padding),
      );
    } else {
      size = Size(_renderer.nodeWidth, _heightOf(item));
    }
    return size;
  });

  double _levelExtent(List<DagViewItem> level) => level.fold(
    0.0,
    (longest, item) => math.max(longest, _mainOf(_sizeOf(item))),
  );

  double _levelCross(List<DagViewItem> level) => level.fold(
    math.max(0, level.length - 1) * _renderer.nodeSpacing,
    (sum, item) => sum + _crossOf(_sizeOf(item)),
  );

  /// The size of [levels] together, at least one card wide.
  Size sizeOfLevels(List<List<DagViewItem>> levels) {
    final main = levels.fold<double>(
      math.max(0, levels.length - 1) * _renderer.levelSpacing,
      (sum, level) => sum + _levelExtent(level),
    );
    final cross = levels.fold<double>(
      0.0,
      (widest, level) => math.max(widest, _levelCross(level)),
    );
    final size = _topToBottom ? Size(cross, main) : Size(main, cross);
    return Size(math.max(size.width, _renderer.nodeWidth), size.height);
  }

  /// Places [levels] from [origin] on, inside the group item [group] or on the
  /// canvas itself. Each level is centred across the widest one.
  void place(List<List<DagViewItem>> levels, Offset origin, String? group) {
    final widest = _crossOf(sizeOfLevels(levels));
    var main = _topToBottom ? origin.dy : origin.dx;
    for (final (index, level) in levels.indexed) {
      final extent = _levelExtent(level);
      var cross =
          (_topToBottom ? origin.dx : origin.dy) +
          (widest - _levelCross(level)) / 2;
      for (final item in level) {
        final size = _sizeOf(item);
        levelSlots[item.id] = (
          group: group,
          level: index,
          start: main,
          extent: extent,
          isLast: identical(item, level.last),
        );
        _placeItem(
          item,
          (_topToBottom ? Offset(cross, main) : Offset(main, cross)) & size,
        );
        cross += _crossOf(size) + _renderer.nodeSpacing;
      }
      main += extent + _renderer.levelSpacing;
    }
  }

  void _placeItem(DagViewItem item, Rect rect) {
    if (item is DagViewGroup && item.isOpen) {
      final headerHeight = _heightOf(item);
      frames[item.id] = (rect: rect, headerHeight: headerHeight);
      place(
        item.levels,
        rect.topLeft +
            Offset(DagGroupFrame.padding, headerHeight + DagGroupFrame.padding),
        item.id,
      );
    } else {
      positions[item.id] = rect.topLeft;
      cardSizes[item.id] = rect.size;
    }
  }
}

// REQ-UI-096 AC2/AC3: the transform that puts [nodeCenter] (canvas space)
// at the centre of a [viewportSize] viewport at [scale]. Pure, so the
// geometry is testable without pumping widgets, like [computeLayout].
Matrix4 centerNodeTransform({
  required Offset nodeCenter,
  required Size viewportSize,
  required double scale,
}) {
  final translation = Matrix4.translationValues(
    viewportSize.width / 2 - scale * nodeCenter.dx,
    viewportSize.height / 2 - scale * nodeCenter.dy,
    0,
  );
  return translation * Matrix4.diagonal3Values(scale, scale, 1.0);
}

// REQ-UI-126: clamps the translation of [transform] so part of a
// [contentSize] graph always stays inside a [viewportSize] viewport. Only the
// translation is corrected; the scale is left to the zoom bounds. Pure, so the
// geometry is testable without pumping widgets, like [centerNodeTransform].
//
// Per axis, with scaled graph extent E, viewport extent V and an allowance
// a = min(margin * scale, E / 2, V / 2):
//   - a graph larger than the viewport may leave the viewport extending at
//     most a past the graph's edge;
//   - a graph that fits the viewport (REQ-BUG-022 AC-004) may still be
//     dragged, crossing a viewport edge by at most a.
// A [current] transform that already lies beyond that range (a node centred
// near the graph's edge) is never pulled back: the range widens to include it,
// but never past the half-extent limit that keeps part of the graph visible.
// Pass `margin: double.infinity` for that half-extent limit alone.
Matrix4 clampCanvasPan({
  required Matrix4 transform,
  required Size viewportSize,
  required Size contentSize,
  required double margin,
  Matrix4? current,
}) {
  if (viewportSize.isEmpty || contentSize.isEmpty) return transform;
  final scale = transform.entry(0, 0);
  final translation = transform.getTranslation();
  final currentTranslation = current?.getTranslation();
  final clampedX = _clampPanAxis(
    translation.x,
    current: currentTranslation?.x,
    scale: scale,
    viewportExtent: viewportSize.width,
    contentExtent: contentSize.width,
    margin: margin,
  );
  final clampedY = _clampPanAxis(
    translation.y,
    current: currentTranslation?.y,
    scale: scale,
    viewportExtent: viewportSize.height,
    contentExtent: contentSize.height,
    margin: margin,
  );
  if (clampedX == translation.x && clampedY == translation.y) {
    return transform;
  }
  return transform.clone()
    ..setTranslationRaw(clampedX, clampedY, translation.z);
}

(double, double) _panRange({
  required double scale,
  required double viewportExtent,
  required double contentExtent,
  required double margin,
}) {
  final scaledExtent = scale * contentExtent;
  final allowance = math.min(
    margin * scale,
    math.min(scaledExtent / 2, viewportExtent / 2),
  );
  final fitsViewport = scaledExtent <= viewportExtent;
  final lowest = fitsViewport
      ? -allowance
      : viewportExtent - scaledExtent - allowance;
  final highest = fitsViewport
      ? viewportExtent - scaledExtent + allowance
      : allowance;
  return (lowest, highest);
}

double _clampPanAxis(
  double translation, {
  required double? current,
  required double scale,
  required double viewportExtent,
  required double contentExtent,
  required double margin,
}) {
  var (lowest, highest) = _panRange(
    scale: scale,
    viewportExtent: viewportExtent,
    contentExtent: contentExtent,
    margin: margin,
  );
  if (current != null) {
    final (hardLowest, hardHighest) = _panRange(
      scale: scale,
      viewportExtent: viewportExtent,
      contentExtent: contentExtent,
      margin: double.infinity,
    );
    lowest = math.max(hardLowest, math.min(lowest, current));
    highest = math.min(hardHighest, math.max(highest, current));
  }
  return translation.clamp(lowest, highest);
}

// REQ-UI-126: a [TransformationController] that bounds every matrix assigned
// to it, so gestures and the programmatic paths (zoom controls, shortcuts,
// reset, fit-to-view) share one pan limit. The [InteractiveViewer]'s own
// boundary cannot do this: a finite margin blocks all panning of a graph that
// fits the viewport and stops zoom-out short of the minimum scale.
class _BoundedTransformationController extends TransformationController {
  Size viewportSize = Size.zero;
  Size contentSize = Size.zero;

  Matrix4 _clamped(
    Matrix4 transform, {
    required double margin,
    Matrix4? current,
  }) {
    return clampCanvasPan(
      transform: transform,
      viewportSize: viewportSize,
      contentSize: contentSize,
      margin: margin,
      current: current,
    );
  }

  /// Pulls the current value back inside the pan bound after a resize,
  /// without the setter's widening that would keep the stale value.
  void pullBackWithinBound() {
    final current = value;
    final bounded = _clamped(current, margin: AppSpacing.canvasPanMargin);
    if (!identical(bounded, current)) super.value = bounded;
  }

  /// Centring a node (REQ-UI-096) or a point picked on the minimap honours the
  /// half-extent limit alone: the point lies inside the graph, so the viewport
  /// centre does too.
  void centerOn(Matrix4 transform) {
    super.value = _clamped(transform, margin: double.infinity);
  }

  @override
  set value(Matrix4 newValue) {
    super.value = _clamped(
      newValue,
      margin: AppSpacing.canvasPanMargin,
      current: value,
    );
  }
}

// REQ-UI-096 AC7: the minimap box that fits a [viewportSize] canvas pane
// alongside the bottom-right zoom controls, keeping the default aspect ratio
// and never larger than [CanvasMinimap.defaultBoxSize]. Null when the pane is
// too small for a legible minimap, which is then left out rather than drawn
// cut off by the pane edge or on top of the zoom controls.
Size? minimapBoxFor(Size viewportSize) {
  const inset = 12.0;
  // The zoom controls' row height plus the gap kept above them.
  const zoomControlsReserve = 24.0 + inset;
  const minimumHeight = 32.0;
  const defaultBox = CanvasMinimap.defaultBoxSize;
  final availableWidth = viewportSize.width - 2 * inset;
  final availableHeight = viewportSize.height - 2 * inset - zoomControlsReserve;
  final scale = math.min(
    1.0,
    math.min(
      availableWidth / defaultBox.width,
      availableHeight / defaultBox.height,
    ),
  );
  final box = defaultBox * scale;
  return box.height < minimumHeight ? null : box;
}

// Stateful canvas view that owns the [TransformationController] so the zoom
// level survives parent rebuilds (e.g., live monitor updates).
class _CanvasDagView extends StatefulWidget {
  const _CanvasDagView({
    required this.canvasKey,
    required this.fitToViewKey,
    required this.minimapKey,
    required this.minimapViewportKey,
    required this.renderer,
    required this.view,
    required this.selectedNodeId,
    required this.onNodeTap,
    this.onGroupToggle,
    this.showSkipped = false,
    this.onShowSkippedChanged,
    this.nodeUnreadChat = const {},
    this.nodeRecoveredByWatchdog = const {},
    this.nodeWatchdogAttemptedRecovery = const {},
    this.nodeWatchdogNotAttempted = const {},
    this.centerRequest,
  });

  final Key canvasKey;
  final Key fitToViewKey;
  final Key minimapKey;
  final Key minimapViewportKey;
  final CanvasDagRenderer renderer;
  final DagView view;
  final String? selectedNodeId;
  final ValueChanged<String> onNodeTap;
  final ValueChanged<String>? onGroupToggle;
  final bool showSkipped;
  final ValueChanged<bool>? onShowSkippedChanged;
  final Map<String, bool> nodeUnreadChat;
  final Map<String, bool> nodeRecoveredByWatchdog;
  final Map<String, bool> nodeWatchdogAttemptedRecovery;
  final Map<String, WatchdogNotAttempted> nodeWatchdogNotAttempted;
  final DagCenterRequest? centerRequest;

  @override
  State<_CanvasDagView> createState() => _CanvasDagViewState();
}

class _CanvasDagViewState extends State<_CanvasDagView> {
  final _transformController = _BoundedTransformationController();
  // The most recently built layout's canvas size, read by fit-to-view.
  Size _canvasSize = Size.zero;

  // REQ-UI-096: the last [DagCenterRequest.sequence] applied, so a request
  // is honoured once and never re-centres over a later user pan.
  int? _appliedCenterSequence;

  // REQ-UI-131: the selected node, while the canvas still has to centre it
  // because it was hidden when it was selected.
  String? _hiddenSelection;

  // bug-013: the monitor controller calls `notifyListeners()` on every
  // streamed output chunk, which rebuilds this widget tree even though
  // `widget.view` (the drawn items + node metadata) is untouched --
  // `nodeOutputs` is separate state. Without memoisation every such chunk
  // reran a full text-measure pass per item, `computeLayout` and
  // `computeDagEdgePaths`, none of which could have changed. Cached against
  // view identity plus the renderer geometry that feeds layout: the
  // controller builds a new view only when the snapshot, the open groups or
  // the skipped setting changes, and it replaces the snapshot wholesale
  // (never mutated in place) whenever the topology or any node's rendered
  // fields actually change (see `PipelineMonitorController.dagViewWith`), so
  // identity is a sound proxy for "nothing measureHeight reads
  // could have changed" -- Task 08's conditionally-omitted detail line is
  // itself one of the fields `DagNode` carries, so a change to it produces
  // a new node/snapshot/view object and correctly busts this cache.
  DagView? _cachedView;
  double? _cachedNodeWidth;
  DagLayoutDirection? _cachedDirection;
  double? _cachedLevelSpacing;
  double? _cachedNodeSpacing;
  double? _cachedPadding;
  late CanvasDagLayout _cachedLayout;
  late List<DagEdgePath> _cachedEdgePaths;

  bool _layoutCacheValidFor(CanvasDagRenderer renderer, DagView view) {
    return identical(_cachedView, view) &&
        _cachedNodeWidth == renderer.nodeWidth &&
        _cachedDirection == renderer.direction &&
        _cachedLevelSpacing == renderer.levelSpacing &&
        _cachedNodeSpacing == renderer.nodeSpacing &&
        _cachedPadding == renderer.padding;
  }

  static const _minScale = 0.25;

  // Gap between the canvas edge and the minimap / zoom-control overlays.
  static const _overlayInset = CanvasMinimap.edgeInset;

  static const _maxScale = 2.0;
  static const _zoomStep = 0.15;

  // REQ-UI-126: the [InteractiveViewer]'s own boundary margin. A boundary near
  // the graph would block panning a graph that fits the viewport and stop
  // zoom-out short of [_minScale], and a boundary a few viewports wide still
  // snaps a large drag to its edge; the controller's clamp is the one pan
  // limit, so this lies far beyond any position that clamp allows.
  static const _nativeBoundarySlack = 1.0e7;

  // REQ-UI-097 AC-005: the canvas's own focus node. Zoom keys reach it through
  // the [Shortcuts] below, so they act only while focus is on this canvas --
  // never in a text field and never on a canvas in another tab -- instead of
  // through a global key handler.
  final FocusNode _canvasFocusNode = FocusNode(
    debugLabel: 'canvas-dag-renderer',
    skipTraversal: true,
  );

  // Item id -> Tab order index, in laid-out DAG order (REQ-UI-097 AC-001).
  Map<String, int> _focusOrder = const {};

  @override
  void initState() {
    super.initState();
    _noteHiddenSelection(null);
  }

  @override
  void didUpdateWidget(_CanvasDagView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedNodeId != oldWidget.selectedNodeId) {
      _noteHiddenSelection(oldWidget.view);
    }
  }

  // A node that had no card of its own was selected from outside the canvas,
  // so the canvas has to bring it, or the marker it is folded into, into view.
  // A visible node stays where the person clicked it.
  void _noteHiddenSelection(DagView? before) {
    final nodeId = widget.selectedNodeId;
    final item = widget.view.itemByNodeId[nodeId];
    final itemBefore = before?.itemByNodeId[nodeId];
    final bool wasHidden;
    if (item == null) {
      wasHidden = false;
    } else if (itemBefore == null) {
      wasHidden = item is! DagViewNode || item.node.group != null;
    } else {
      wasHidden = itemBefore is! DagViewNode;
    }
    _hiddenSelection = wasHidden ? nodeId : null;
  }

  @override
  void dispose() {
    _canvasFocusNode.dispose();
    _transformController.dispose();
    super.dispose();
  }

  Object? _onCanvasShortcut(AppShortcutIntent intent) {
    if (intent.actionId == AppShortcuts.canvas.zoomIn.id) {
      _applyZoom(_zoomStep);
    } else if (intent.actionId == AppShortcuts.canvas.zoomOut.id) {
      _applyZoom(-_zoomStep);
    } else if (intent.actionId == AppShortcuts.canvas.resetZoom.id) {
      _transformController.value = Matrix4.identity();
    } else if (intent.actionId == AppShortcuts.canvas.fitToView.id) {
      _fitToView();
    }
    return null;
  }

  // Brings an item that took keyboard focus into view (REQ-UI-097 AC-001).
  void _revealItem(CanvasDagLayout layout, String itemId, Size viewportSize) {
    final rect = layout.focusRectOf(itemId);
    if (rect == null) return;
    final next = transformToRevealNode(
      current: _transformController.value,
      nodeRect: rect,
      viewportSize: viewportSize,
    );
    if (next != null) _transformController.value = next;
  }

  void _applyZoom(double delta, {Offset? focalPoint}) {
    final m = _transformController.value.clone();
    final currentScale = m.entry(0, 0);
    final targetScale = (currentScale * (1 + delta)).clamp(
      _minScale,
      _maxScale,
    );
    final factor = targetScale / currentScale;
    final box = context.findRenderObject() as RenderBox?;
    final pivot =
        focalPoint ??
        (box != null
            ? Offset(box.size.width / 2, box.size.height / 2)
            : Offset.zero);
    final toOrigin = Matrix4.translationValues(-pivot.dx, -pivot.dy, 0);
    final scale = Matrix4.diagonal3Values(factor, factor, 1);
    final fromOrigin = Matrix4.translationValues(pivot.dx, pivot.dy, 0);
    _transformController.value = fromOrigin * scale * toOrigin * m;
  }

  // REQ-UI-083 AC-001: sets the scale/translation that frames the whole
  // `widget.canvasSize` inside the current viewport, centred, clamped to the
  // same [_minScale]/[_maxScale] bounds as the other zoom affordances. Sets
  // `_transformController.value` outright (translate + scale) rather than
  // composing about a pivot, matching how the existing reset-zoom control
  // already assigns `Matrix4.identity()`.
  void _fitToView() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    final viewportSize = box.size;
    if (viewportSize.width <= 0 || viewportSize.height <= 0) return;
    if (_canvasSize.width <= 0 || _canvasSize.height <= 0) return;

    final fitScale = math
        .min(
          viewportSize.width / _canvasSize.width,
          viewportSize.height / _canvasSize.height,
        )
        .clamp(_minScale, _maxScale);
    if (fitScale < CanvasDagRenderer.legibleMinScale) {
      _transformController.value = Matrix4.diagonal3Values(
        CanvasDagRenderer.legibleMinScale,
        CanvasDagRenderer.legibleMinScale,
        1.0,
      );
      return;
    }

    final canvasCenter = Offset(_canvasSize.width / 2, _canvasSize.height / 2);
    final viewportCenter = Offset(
      viewportSize.width / 2,
      viewportSize.height / 2,
    );

    final translation = Matrix4.translationValues(
      viewportCenter.dx - fitScale * canvasCenter.dx,
      viewportCenter.dy - fitScale * canvasCenter.dy,
      0,
    );
    final scale = Matrix4.diagonal3Values(fitScale, fitScale, 1.0);
    _transformController.value = translation * scale;
  }

  @override
  Widget build(BuildContext context) {
    // REQ-UI-083 AC-001: the minimap's viewport rectangle needs this
    // widget's own laid-out size (the visible viewport, not the unbounded
    // canvas). A `LayoutBuilder` gets it reactively -- its builder reruns on
    // every relayout (a splitter drag, a window resize), unlike reading
    // `context.findRenderObject()` once per `State.build()`, which this
    // State never re-triggers on its own (zoom/pan only notify
    // `_transformController`, which the nested `AnimatedBuilder`s below
    // observe directly without rebuilding this method) and which returns
    // null before the very first layout pass regardless.
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportSize = constraints.biggest;
        return _buildCanvas(context, viewportSize);
      },
    );
  }

  Widget _buildCanvas(BuildContext context, Size viewportSize) {
    final renderer = widget.renderer;
    final view = widget.view;
    final items = view.itemsInOrder.toList();
    final CanvasDagLayout layout;
    final List<DagEdgePath> edgePaths;
    if (_layoutCacheValidFor(renderer, view)) {
      layout = _cachedLayout;
      edgePaths = _cachedEdgePaths;
    } else {
      layout = renderer.computeLayout(view.levels, {
        for (final item in items) item.id: _measureHeight(context, item),
      }, retryEdgeCount: view.edges.where((edge) => edge.isRetry).length);
      edgePaths = computeDagEdgePaths(view.edges, layout);
      _cachedView = view;
      _cachedNodeWidth = renderer.nodeWidth;
      _cachedDirection = renderer.direction;
      _cachedLevelSpacing = renderer.levelSpacing;
      _cachedNodeSpacing = renderer.nodeSpacing;
      _cachedPadding = renderer.padding;
      _cachedLayout = layout;
      _cachedEdgePaths = edgePaths;
    }
    _canvasSize = layout.canvasSize;
    _syncPanBounds(layout.canvasSize, viewportSize);
    _focusOrder = {for (final (index, item) in items.indexed) item.id: index};
    _scheduleCenterRequest(layout, viewportSize);
    final itemsById = {for (final item in items) item.id: item};

    final viewer = InteractiveViewer(
      transformationController: _transformController,
      constrained: false,
      // The pan limit is `_BoundedTransformationController`'s; the viewer's own
      // boundary is kept too far away to ever bind (see [_nativeBoundarySlack]).
      boundaryMargin: const EdgeInsets.all(_nativeBoundarySlack),
      minScale: _minScale,
      maxScale: _maxScale,
      child: SizedBox(
        key: widget.canvasKey,
        width: layout.canvasSize.width,
        height: layout.canvasSize.height,
        child: Stack(
          children: [
            // An outer frame before the frames inside it, all under the edges.
            for (final item in items)
              if (layout.frames[item.id] case final frame?)
                Positioned.fromRect(
                  rect: frame.rect,
                  child: IgnorePointer(
                    child: DagGroupFrame(
                      key: DagGroupWidget.frameKey((item as DagViewGroup).name),
                    ),
                  ),
                ),
            // The edge layer MUST come before the cards so it paints BEHIND the
            // node widgets. As the last child it sat on top and — being a
            // full-canvas CustomPaint — absorbed every pointer event before it
            // reached the positioned nodes, so no node could be selected
            // (bug-007). `IgnorePointer` additionally makes the decorative
            // edge layer transparent to hit-testing, so taps fall through to
            // the nodes (and the canvas-pan handler) regardless of paint order.
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: DagEdgePainter(
                    edges: edgePaths,
                    // `line` is too faint for an edge stroke against the
                    // dark `canvas`; `lineStrong` keeps edges visible in
                    // both themes.
                    dataColor: context.tokens.colors.lineStrong,
                    // A broken stroke covers less than a solid one, so it
                    // needs the stronger neutral to read as clearly.
                    brokenColor: context.tokens.colors.textMuted,
                  ),
                ),
              ),
            ),
            // Under the cards, so a card always wins the pointer over an edge
            // that passes behind it.
            for (final path in edgePaths)
              if (path.edge.kind != DagEdgeKind.data)
                Positioned.fromRect(
                  rect: path.hoverBounds,
                  child: DagEdgeTooltip(
                    path: path,
                    source: itemsById[path.edge.source]!,
                    target: itemsById[path.edge.target]!,
                  ),
                ),
            // No height: each card shrink-wraps its content, so a measured
            // height can only ever steer layout, never clip the card.
            // Keyed by item, so an item keeps its state, and with it the focus,
            // while others come and go around it.
            for (final item in items)
              if (layout.focusRectOf(item.id) case final rect?)
                Positioned(
                  key: ValueKey('canvas-item-${item.id}'),
                  left: rect.left,
                  top: rect.top,
                  width: rect.width,
                  child: _buildItem(item, layout, viewportSize),
                ),
          ],
        ),
      ),
    );

    final minimapBox = minimapBoxFor(viewportSize);
    return _wrapKeyboardScope(
      Stack(
        children: [
          Positioned.fill(child: viewer),
          // REQ-UI-083 AC-001: the minimap goes in this OUTER Stack (the one
          // holding the viewer and the zoom controls), never inside the
          // transformed canvas. Top-right by user preference (bug-012); the
          // zoom controls stay bottom-right, so the two no longer contend for
          // the same corner.
          if (minimapBox != null)
            Positioned(
              right: _overlayInset,
              top: _overlayInset,
              child: AnimatedBuilder(
                animation: _transformController,
                builder: (context, _) {
                  return CanvasMinimap(
                    minimapKey: widget.minimapKey,
                    viewportKey: widget.minimapViewportKey,
                    nodePositions: layout.positions,
                    nodeSizes: layout.cardSizes,
                    frames: [
                      for (final frame in layout.frames.values) frame.rect,
                    ],
                    canvasSize: layout.canvasSize,
                    transform: _transformController.value,
                    viewportSize: viewportSize,
                    onNavigate: _transformController.centerOn,
                    boxSize: minimapBox,
                  );
                },
              ),
            ),
          Positioned(
            left: _overlayInset,
            right: _overlayInset,
            bottom: _overlayInset,
            // Wraps on a canvas too narrow for both controls.
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                ?_buildShowSkippedControl(items.length),
                AnimatedBuilder(
                  animation: _transformController,
                  builder: (context, _) {
                    final pct = (_transformController.value.entry(0, 0) * 100)
                        .round();
                    return _ZoomControls(
                      zoomPercent: pct,
                      onZoomIn: () => _applyZoom(_zoomStep),
                      onZoomOut: () => _applyZoom(-_zoomStep),
                      onReset: () {
                        _transformController.value = Matrix4.identity();
                      },
                      onFitToView: _fitToView,
                      fitToViewKey: widget.fitToViewKey,
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // The canvas's keyboard scope: the zoom/reset/fit shortcuts, an ordered
  // Tab traversal over the nodes (REQ-UI-097 AC-001), and a focus node a
  // pointer press claims so the zoom keys work after clicking the canvas.
  Widget _wrapKeyboardScope(Widget content) {
    return Shortcuts(
      shortcuts: AppShortcuts.canvasActivatorMap,
      child: Actions(
        actions: <Type, Action<Intent>>{
          AppShortcutIntent: CallbackAction<AppShortcutIntent>(
            onInvoke: _onCanvasShortcut,
          ),
        },
        child: Focus(
          focusNode: _canvasFocusNode,
          child: FocusTraversalGroup(
            policy: OrderedTraversalPolicy(),
            child: Listener(
              onPointerDown: (_) => _canvasFocusNode.requestFocus(),
              child: content,
            ),
          ),
        ),
      ),
    );
  }

  // REQ-UI-126: hands the controller the current graph and viewport sizes and,
  // when a resize left the transform outside the new bound, pulls it back
  // after this frame (assigning during build would notify mid-build).
  void _syncPanBounds(Size contentSize, Size viewportSize) {
    if (_transformController.contentSize == contentSize &&
        _transformController.viewportSize == viewportSize) {
      return;
    }
    _transformController.contentSize = contentSize;
    _transformController.viewportSize = viewportSize;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _transformController.pullBackWithinBound();
    });
  }

  // REQ-UI-096 AC2/AC3: applies a pending centre request after this frame,
  // once [layout] and the viewport are known. Keeps the current zoom: only
  // fit-to-view and the zoom controls change scale.
  // A folded node is centred by its marker, and so is a node that was hidden
  // when it was selected (REQ-UI-131).
  void _scheduleCenterRequest(CanvasDagLayout layout, Size viewportSize) {
    final request = widget.centerRequest;
    final isNewRequest =
        request != null && request.sequence != _appliedCenterSequence;
    final nodeId = isNewRequest ? request.nodeId : _hiddenSelection;
    final itemId = widget.view.itemByNodeId[nodeId]?.id;
    final rect = itemId == null ? null : layout.focusRectOf(itemId);
    if (rect == null || viewportSize.isEmpty) {
      return;
    }
    if (isNewRequest) _appliedCenterSequence = request.sequence;
    _hiddenSelection = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final scale = _transformController.value
          .entry(0, 0)
          .clamp(_minScale, _maxScale);
      _transformController.centerOn(
        centerNodeTransform(
          nodeCenter: rect.center,
          viewportSize: viewportSize,
          scale: scale,
        ),
      );
    });
  }

  double _measureHeight(BuildContext context, DagViewItem item) {
    final nodeWidth = widget.renderer.nodeWidth;
    return switch (item) {
      DagViewNode(:final node) => DagNodeWidget.measureCardHeight(
        context,
        node,
        width: nodeWidth,
      ),
      DagViewGroup() => DagGroupWidget.measureHeight(
        context,
        item,
        width: item.isOpen
            ? math.min(
                nodeWidth + 2 * DagGroupFrame.padding,
                DagGroupFrame.minimumWidth,
              )
            : nodeWidth,
      ),
      DagViewSkippedMarker() => DagSkippedMarkerWidget.measureHeight(
        context,
        item,
        width: nodeWidth,
      ),
    };
  }

  // After every item in the Tab order, before the zoom controls. Absent when
  // the run has nothing skipped.
  Widget? _buildShowSkippedControl(int itemCount) {
    final onChanged = widget.onShowSkippedChanged;
    final skippedCount = widget.view.skippedCount;
    return onChanged == null || skippedCount == 0
        ? null
        : FocusTraversalOrder(
            order: NumericFocusOrder(itemCount.toDouble()),
            child: ShowSkippedControl(
              skippedCount: skippedCount,
              showSkipped: widget.showSkipped,
              onChanged: onChanged,
            ),
          );
  }

  Widget _buildItem(
    DagViewItem item,
    CanvasDagLayout layout,
    Size viewportSize,
  ) {
    final focusOrder = _focusOrder[item.id]!.toDouble();
    void onFocused() => _revealItem(layout, item.id, viewportSize);
    // The selected node, or the marker or closed group that stands for it.
    final isSelected =
        widget.view.itemByNodeId[widget.selectedNodeId]?.id == item.id;
    return switch (item) {
      DagViewNode(:final node) => DagNodeWidget(
        key: DagNodeWidget.nodeKey(node.id),
        node: node,
        isSelected: isSelected,
        onTap: () => widget.onNodeTap(node.id),
        focusOrder: focusOrder,
        onFocused: onFocused,
        hasUnreadChat: widget.nodeUnreadChat[node.id] ?? false,
        recoveredByWatchdog: widget.nodeRecoveredByWatchdog[node.id] ?? false,
        watchdogAttemptedRecovery:
            widget.nodeWatchdogAttemptedRecovery[node.id] ?? false,
        watchdogNotAttempted: widget.nodeWatchdogNotAttempted[node.id],
      ),
      DagViewGroup(:final name) => DagGroupWidget(
        key: DagGroupWidget.groupKey(name),
        group: item,
        isSelected: isSelected,
        onToggle: switch (widget.onGroupToggle) {
          null => null,
          final toggle => () => toggle(name),
        },
        focusOrder: focusOrder,
        onFocused: onFocused,
      ),
      DagViewSkippedMarker(:final nodeIds) => DagSkippedMarkerWidget(
        key: DagSkippedMarkerWidget.markerKey(nodeIds.first),
        marker: item,
        isSelected: isSelected,
        focusOrder: focusOrder,
        onFocused: onFocused,
      ),
    };
  }
}

// Zoom level indicator with -/+/reset controls, pinned to the bottom-right
// corner of the canvas viewport.
class _ZoomControls extends StatelessWidget {
  const _ZoomControls({
    required this.zoomPercent,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onReset,
    required this.onFitToView,
    required this.fitToViewKey,
  });

  final int zoomPercent;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onReset;
  // REQ-UI-083 AC-001: the fourth control.
  final VoidCallback onFitToView;
  final Key fitToViewKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surface = context.tokens.colors.surface;
    final onSurface = theme.colorScheme.onSurface;

    return Material(
      color: surface,
      elevation: 2,
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _btn(
            icon: Icons.remove,
            onTap: onZoomOut,
            tooltip: AppTooltips.canvas.zoomOut,
            color: onSurface,
          ),
          Tooltip(
            message: AppTooltips.canvas.resetZoom,
            child: Semantics(
              button: true,
              label: AppTooltips.canvas.resetZoom,
              value: '$zoomPercent%',
              excludeSemantics: true,
              child: FocusRing(
                borderRadius: BorderRadius.circular(AppRadius.badge),
                child: InkWell(
                  onTap: onReset,
                  borderRadius: BorderRadius.circular(AppRadius.badge),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minWidth: CanvasHitBox.minimum,
                      minHeight: CanvasHitBox.minimum,
                    ),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.xs,
                        ),
                        child: Text(
                          '$zoomPercent%',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: onSurface,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          _btn(
            icon: Icons.add,
            onTap: onZoomIn,
            tooltip: AppTooltips.canvas.zoomIn,
            color: onSurface,
          ),
          _btn(
            key: fitToViewKey,
            icon: Icons.fit_screen,
            onTap: onFitToView,
            tooltip: AppTooltips.canvas.fitToView,
            color: onSurface,
          ),
        ],
      ),
    );
  }

  Widget _btn({
    Key? key,
    required IconData icon,
    required VoidCallback onTap,
    required String tooltip,
    required Color color,
  }) {
    return Tooltip(
      key: key,
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        excludeSemantics: true,
        child: FocusRing(
          borderRadius: BorderRadius.circular(AppRadius.badge),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppRadius.badge),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: CanvasHitBox.minimum,
                minHeight: CanvasHitBox.minimum,
              ),
              child: Center(child: Icon(icon, size: 14, color: color)),
            ),
          ),
        ),
      ),
    );
  }
}
