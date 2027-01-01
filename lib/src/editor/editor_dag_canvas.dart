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

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../copy/node_kind_labels.dart';
import '../copy/status_labels.dart';
import '../models/dag_snapshot.dart';
import '../models/editor_pipeline.dart';
import '../theme/app_tokens.dart';
import '../theme/node_kind_palette.dart';
import '../tooltips/app_tooltips.dart';
import '../shortcuts/app_shortcuts.dart';
import '../widgets/canvas_minimap.dart';
import '../widgets/canvas_node_focus.dart';
import '../widgets/focus_ring.dart';
import '../widgets/node_card_widget.dart';
import '../widgets/status_dot.dart';

// Evaluates a cubic Bezier at parameter [t] given four control points.
// Shared by the edge painter (for dashed strokes) and the state (for
// hit-testing hover / long-press proximity).
Offset _cubicPointAt(Offset p0, Offset c1, Offset c2, Offset p3, double t) {
  final u = 1 - t;
  final tt = t * t;
  final uu = u * u;
  final uuu = uu * u;
  final ttt = tt * t;
  return Offset(
    uuu * p0.dx + 3 * uu * t * c1.dx + 3 * u * tt * c2.dx + ttt * p3.dx,
    uuu * p0.dy + 3 * uu * t * c1.dy + 3 * u * tt * c2.dy + ttt * p3.dy,
  );
}

// Visual treatment constants per node type for the editor canvas (AC-002).
// [color] is sourced from the shared [NodeKindPalette] (REQ-UI-081 AC-001 /
// AC-003) rather than a locally-defined swatch, so the editor canvas and the
// runtime monitor's DagNodeWidget can never disagree on a kind's accent
// colour again — [icon] and [label] stay local since they carry no
// cross-surface duplication.
class EditorNodeStyle {
  const EditorNodeStyle({
    required this.color,
    required this.icon,
    required this.label,
  });

  final Color color;
  final IconData icon;
  final String label;

  static EditorNodeStyle forKind(DagNodeKind kind, NodeKindPalette palette) {
    final color = palette.forKind(kind);
    return switch (kind) {
      DagNodeKind.start => EditorNodeStyle(
        color: color,
        icon: Icons.play_arrow,
        label: 'Start',
      ),
      DagNodeKind.watch => EditorNodeStyle(
        color: color,
        icon: Icons.visibility,
        label: 'Watch',
      ),
      DagNodeKind.agent => EditorNodeStyle(
        color: color,
        icon: Icons.auto_awesome,
        label: 'Agent',
      ),
      DagNodeKind.script => EditorNodeStyle(
        color: color,
        icon: Icons.code,
        label: 'Script',
      ),
      DagNodeKind.agentRouter => EditorNodeStyle(
        color: color,
        icon: Icons.call_split,
        label: 'Agent router',
      ),
      DagNodeKind.hitl => EditorNodeStyle(
        color: color,
        icon: Icons.person_pin,
        label: 'HITL',
      ),
      // Topology cues per FB-009: fan-out diverges, merge converges,
      // pipeline opens a nested sub-DAG. Distinct colours and icons keep
      // these visually separable from agent boxes in both the editor
      // and the runtime monitor.
      DagNodeKind.fanOut => EditorNodeStyle(
        color: color,
        icon: Icons.alt_route,
        label: 'Fan-out',
      ),
      DagNodeKind.merge => EditorNodeStyle(
        color: color,
        icon: Icons.call_merge,
        label: 'Merge',
      ),
      DagNodeKind.pipeline => EditorNodeStyle(
        color: color,
        icon: Icons.account_tree_outlined,
        label: 'Pipeline',
      ),
      // A review node's approve/reject gate is visually distinct from the
      // hitl launcher-input node above (AC-006): a different colour/icon
      // pair so the two are never mistaken for the same construct.
      DagNodeKind.review => EditorNodeStyle(
        color: color,
        icon: Icons.fact_check,
        label: 'Review',
      ),
    };
  }
}

// Interactive editor DAG canvas (AC-001, AC-002, AC-004).
// Renders nodes as positioned widgets in a Stack with edges drawn by
// CustomPainter. Supports selection and deletion callbacks.
//
// When [nodeStates] is provided (runtime monitor mode) a small status
// indicator dot is overlaid in the top-right corner of each node.
// Sentinel menu value for the node-history entry (kinds are DagNodeKind).
const _nodeHistoryMenuValue = 'node-history';

class EditorDagCanvas extends StatefulWidget {
  const EditorDagCanvas({
    super.key,
    required this.nodes,
    required this.edges,
    this.selectedNodeId,
    this.onNodeTap,
    this.onTapEmptyCanvas,
    this.onDeleteNode,
    this.onAddNode,
    this.onQuickAddNode,
    this.onNodeHistory,
    this.onLinkRequested,
    this.onRemoveEdge,
    this.nodeStates,
    this.pinnedPositions,
    this.onNodeRepositioned,
    this.onResetLayout,
  });

  final List<EditorNode> nodes;
  final List<EditorEdge> edges;
  final String? selectedNodeId;
  final ValueChanged<String>? onNodeTap;
  // REQ-UI-021: fired on a primary tap that lands on empty canvas space
  // (i.e., not absorbed by a per-node detector or other interactive
  // control). The screen wires this to clear the controller's selection
  // so the property panel collapses.
  final VoidCallback? onTapEmptyCanvas;
  final ValueChanged<String>? onDeleteNode;
  // Fired when the user picks a node type from the empty-canvas
  // secondary-tap context menu (REQ-UI-017). When null, the canvas
  // does not open a menu on secondary tap.
  final ValueChanged<DagNodeKind>? onAddNode;
  // REQ-UI-038: fired when the user picks a node type from a node's connected
  // quick-add menu (right-click on the node, Ctrl/Cmd+Enter on the focused
  // node, or touch long-press). The (sourceId, kind) pair drives
  // [PipelineEditorController.addConnectedNode]. When null, a per-node
  // secondary tap simply absorbs so it does not open the empty-canvas menu
  // (pre-REQ-UI-038 behaviour).
  final void Function(String sourceId, DagNodeKind kind)? onQuickAddNode;
  // REQ-SERVER-039 AC-004: fired when the user picks "Node history" from a
  // node's context menu. When null the menu offers no history entry.
  final ValueChanged<String>? onNodeHistory;
  static const nodeHistoryMenuItemKey = Key('editor-node-history-menu-item');
  // REQ-UI-016 AC-001: fired when the user completes a drag from a
  // source node's out-port and releases over a different node body.
  // The canvas only reports the gesture; validation (duplicate, cycle)
  // lives in [PipelineEditorController.tryCreateEdge].
  final void Function(String source, String target)? onLinkRequested;
  // REQ-UI-049: fired when the user removes an edge via the hover badge
  // (desktop/web) or the long-press context menu (touch). When null, the
  // edge-removal affordances are not rendered.
  final void Function(String source, String target)? onRemoveEdge;
  // Optional runtime status per node id (used by monitor screen).
  final Map<String, DagNodeState>? nodeStates;
  // REQ-UI-018 AC-002/AC-003: optional map of node UUID → pinned canvas
  // position. When an entry exists for a node, the canvas renders that
  // node at its pinned position instead of the auto-layout position.
  // Unpinned nodes continue to flow through the topological layout.
  final Map<String, Offset>? pinnedPositions;
  // REQ-UI-018 AC-002: fired when the user finishes a drag-from-body
  // gesture on a node, reporting the new canvas-local position. The
  // screen passes this to [PipelineEditorController.pinNodePosition].
  // Null in monitor mode (repositioning is editor-only).
  final void Function(String nodeId, Offset position)? onNodeRepositioned;
  // REQ-UI-018 AC-004: fired when the user taps the "Reset layout"
  // button that appears in the zoom controls area when any node is
  // pinned. Null means the button is not rendered.
  final VoidCallback? onResetLayout;

  static const canvasKey = Key('editor-dag-canvas');
  static const contextMenuKey = Key('editor-canvas-context-menu');
  // REQ-UI-016: stable test hook indicating the tentative drag edge is
  // currently being painted. Present only while a drag is in progress.
  static const tentativeEdgePainterKey = Key('editor-tentative-edge-painter');
  // REQ-UI-018: test hook for the "Reset layout" button.
  static const resetLayoutKey = Key('editor-reset-layout');
  // REQ-UI-018: stable test hook for the drag-from-body repositioning
  // handle. Present on every node when [onNodeRepositioned] is non-null
  // (editor mode only).
  static Key nodeDragHandleKey(String nodeId) =>
      Key('editor-node-drag-$nodeId');
  static Key nodeKey(String nodeId) => Key('editor-node-$nodeId');
  // REQ-UI-097 AC-008: the runtime-state dot, which carries the state icon.
  static Key runtimeStateDotKey(String nodeId) =>
      Key('editor-runtime-state-dot-$nodeId');
  static Key deleteNodeKey(String nodeId) => Key('editor-delete-node-$nodeId');
  // REQ-UI-042: gated-icon badge shown on a node card whose `when` gate is set.
  // Placed on the top-left corner — a distinct corner from the delete button /
  // runtime dot (top-right) so it never collides with them.
  static Key gatedBadgeKey(String nodeId) => Key('editor-gated-badge-$nodeId');
  // REQ-UI-016: out-port affordance from which the drag-to-link gesture
  // starts (per OQ-001 resolution: dedicated port, never the body).
  static Key outPortKey(String nodeId) => Key('editor-out-port-$nodeId');
  // AC-004: secondary cue overlaid on a dynamic fan-out node so it is
  // distinguishable from a static fan-out without opening the property panel.
  static Key dynamicFanOutBadgeKey(String nodeId) =>
      Key('editor-dynamic-fanout-$nodeId');
  // REQ-EXTENSION-026: badge shown on a node whose `retry:` block is set.
  static Key retryBadgeKey(String nodeId) => Key('editor-retry-badge-$nodeId');
  // REQ-UI-016 AC-002: present on the target node currently eligible to
  // receive a drop (i.e., the cursor is over its body during a drag).
  static Key hoverTargetKey(String nodeId) =>
      Key('editor-hover-target-$nodeId');
  static Key contextMenuItemKey(DagNodeKind kind) =>
      Key('editor-canvas-context-menu-${kind.name}');
  // REQ-UI-038: per-kind items in the connected quick-add menu opened from a
  // node's right-click / keyboard / long-press affordance.
  static Key quickAddMenuItemKey(DagNodeKind kind) =>
      Key('editor-quick-add-menu-${kind.name}');
  // REQ-UI-049: "x" badge that appears when hovering an edge on desktop.
  static Key edgeDeleteBadgeKey(String source, String target) =>
      Key('edge-delete-badge-$source-$target');
  // REQ-UI-049: context menu and its "Delete edge" item for touch platforms.
  static const edgeDeleteMenuKey = Key('edge-delete-context-menu');
  static const edgeDeleteMenuItemKey = Key('edge-delete-menu-item');

  // REQ-UI-084 AC-001: snap-to-grid pitch, in canvas-space logical pixels.
  // Public so the snap-arithmetic test asserts against the same constant
  // the grid painter draws, rather than re-hard-coding 16.
  static const gridPitch = 16.0;
  static const gridPainterKey = Key('editor-dag-canvas-grid');
  static const minimapKey = Key('editor-dag-canvas-minimap');
  static const minimapViewportKey = Key('editor-dag-canvas-minimap-viewport');

  @override
  State<EditorDagCanvas> createState() => _EditorDagCanvasState();
}

class _EditorDagCanvasState extends State<EditorDagCanvas> {
  final TransformationController _transformController =
      TransformationController();

  // REQ-UI-097 AC-005: zoom keys reach the canvas through the [Shortcuts]
  // in [_wrapKeyboardScope], so they act only while focus is on this canvas.
  final FocusNode _canvasFocusNode = FocusNode(
    debugLabel: 'editor-dag-canvas',
    skipTraversal: true,
  );

  // REQ-UI-097 AC-001: node id -> Tab order index (laid-out DAG order), and
  // the viewport size a focused node is revealed within.
  Map<String, int> _focusOrderById = const {};
  Size _viewportSize = Size.zero;

  // GlobalKey on the inner Stack so pan handlers can convert global
  // pointer coordinates into canvas-local space for hit-testing nodes.
  final GlobalKey _stackKey = GlobalKey();

  // Memoization for graph layout to prevent InteractiveViewer resets.
  // When nodes/edges haven't changed, reuse prior layout computation.
  int? _lastGraphHash;
  List<List<EditorNode>>? _memoLevels;
  Map<String, Offset>? _memoPositions;
  Size? _memoCanvasSize;
  List<_EdgePath>? _memoEdgePaths;
  // REQ-UI-090: each card's measured height. Cards grow with their wrapped
  // content, so layout, edge anchors and hit testing read per-node heights.
  Map<String, double> _memoCardHeights = const {};

  // Position recorded on secondary-tap-down. The menu only opens on
  // the matching secondary-tap callback (post arena resolution), so a
  // per-node detector claiming the secondary tap suppresses the menu
  // even though down has already fired (REQ-UI-017 AC-005).
  Offset? _pendingSecondaryTapPos;

  // REQ-UI-038: global position recorded on a node's secondary-tap-down so the
  // connected quick-add menu opens at the cursor on the matching secondary-tap.
  Offset? _pendingNodeSecondaryTapPos;

  // Tracks concurrent pointer count so the Listener-based pan (editor mode)
  // ignores multi-touch — only single-finger/mouse drags translate the canvas.
  int _activePointers = 0;

  // Jittery-tap fallback state (see the canvas-level [Listener]). Newer
  // Flutter versions give precise pointer devices a ~1px tap slop, so a
  // slightly jittery mouse click self-rejects in the tap recognizer and
  // neither selects a node nor clears the selection. The Listener tracks
  // primary-button downs that land on empty canvas space and fires
  // [EditorDagCanvas.onTapEmptyCanvas] on up when the pointer stayed within
  // [kTouchSlop] and the tap recognizer did not already handle it.
  Offset? _emptyTapDownPosition;
  bool _emptyTapExceededSlop = false;
  bool _emptyTapHandledByRecognizer = false;
  // Set by the inner Listeners wrapping interactive canvas children (node
  // bodies, edge-delete badges) on pointer-down, read and reset by the
  // outer Listener's own pointer-down. Distinguishes "down on empty canvas"
  // from "down on a child that owns the tap" so the fallback never clears a
  // selection the child's own recognizer is about to make.
  bool _pointerDownOnInteractiveChild = false;

  // Set when a pointer-down lands on an out-port so the Listener-based pan
  // skips panning before onPanStart wins the arena and sets _dragSourceId.
  String? _pendingLinkSourceId;

  // Set when a pointer-down lands on a node card body so the Listener-based
  // pan skips panning before the body pan recognizer wins the arena and sets
  // _repoNodeId. Without this, the first few pointer-move events (before the
  // ~18dp touch-slop is crossed) pan the whole canvas, producing a visible
  // "layout jumps then snaps back" hiccup at the start of every node drag
  // (bug-001). Symmetric with [_pendingLinkSourceId] for the out-port.
  String? _pendingRepoNodeId;

  // REQ-UI-016 drag-to-link state. All three are non-null only while a
  // drag is in progress; on pan end (or cancel) they reset together.
  String? _dragSourceId;
  Offset? _dragLocalPos;
  String? _hoverTargetId;

  // REQ-UI-049: index into _memoEdgePaths of the edge whose "x" badge is
  // currently visible (desktop hover). Null when no edge is hovered.
  int? _hoveredEdgeIndex;

  // REQ-UI-018 AC-002/AC-005: drag-from-body reposition state.
  // [_repoNodeId] is set when a node-body pan gesture is in progress;
  // [_repoStartCanvasPos] is the canvas-local position of the pointer
  // when the pan started; [_repoStartNodePos] is the node's position
  // (auto-layout or pinned) at that moment. All three reset on pan end.
  String? _repoNodeId;
  Offset? _repoStartCanvasPos;
  Offset? _repoStartNodePos;
  // Live canvas-local position of the node top-left while dragging.
  Offset? _repoCandidatePos;

  // Exposes the internal [TransformationController] so widget tests can
  // apply a known zoom/pan matrix before issuing synthetic drag gestures.
  // Do not use in production code — the controller is managed by this state.
  @visibleForTesting
  TransformationController get transformControllerForTesting =>
      _transformController;

  @override
  void dispose() {
    _canvasFocusNode.dispose();
    _transformController.dispose();
    super.dispose();
  }

  // Delegate helpers to widget fields for legacy references.
  List<EditorNode> get _nodes => widget.nodes;
  List<EditorEdge> get _edges => widget.edges;

  // Simple hash of graph state (nodes IDs + edges + pinned positions).
  // REQ-UI-023 / feedback Bug #2: include each edge's outputChannel and
  // isDefault so the memoised layout invalidates when a source's outputs
  // change (channel renames, default flips). Without these fields the
  // canvas keeps painting stale labels / dashed strokes after the user
  // edits the Outputs section.
  // REQ-UI-018: also include pinned positions so the canvas re-renders
  // immediately after a node is dragged to a new position or after layout
  // is reset, without waiting for the graph topology to change.
  int _computeGraphHash() {
    int hash = 0;
    for (final node in _nodes) {
      hash = (hash * 31 + node.id.hashCode) & 0x7FFFFFFF;
    }
    for (final edge in _edges) {
      hash =
          (hash * 31 + '${edge.source}→${edge.target}'.hashCode) & 0x7FFFFFFF;
      hash = (hash * 31 + (edge.outputChannel?.hashCode ?? 0)) & 0x7FFFFFFF;
      hash = (hash * 31 + (edge.isDefault ? 1 : 0)) & 0x7FFFFFFF;
    }
    final pinned = widget.pinnedPositions;
    if (pinned != null) {
      // Sort keys before folding so identical pin-sets produce the same hash
      // regardless of insertion order (e.g. after a hand-edited YAML reorders
      // the layout: block). Without sorting, the hash is order-sensitive and
      // would trigger a spurious _computePositions pass on every reopen when
      // the YAML key order differs from the previous session's insertion order.
      for (final key in pinned.keys.toList()..sort()) {
        final pos = pinned[key]!;
        hash = (hash * 31 + key.hashCode) & 0x7FFFFFFF;
        hash = (hash * 31 + pos.dx.hashCode) & 0x7FFFFFFF;
        hash = (hash * 31 + pos.dy.hashCode) & 0x7FFFFFFF;
      }
    }
    return hash;
  }

  @override
  Widget build(BuildContext context) {
    // REQ-UI-035 AC-002: per-type index for the `<Type> #<index>` fallback.
    // Computed once per build from the full ordered node list so the index
    // is stable across repaints. Index is 1-based and per-type.
    final perTypeIndex = <String, int>{};
    final typeCounts = <DagNodeKind, int>{};
    for (final node in _nodes) {
      final count = (typeCounts[node.type] ?? 0) + 1;
      typeCounts[node.type] = count;
      perTypeIndex[node.id] = count;
    }
    // Card content (names, resources, runtime state) and the ambient text
    // scale all change a card's height without changing the graph hash, so
    // a height change invalidates the memoised layout on its own.
    final cardHeights = {
      for (final node in _nodes)
        node.id: _measureCardHeight(context, node, perTypeIndex[node.id] ?? 1),
    };
    final heightsChanged = !mapEquals(cardHeights, _memoCardHeights);
    _memoCardHeights = cardHeights;

    final graphHash = _computeGraphHash();
    // REQ-UI-018: also recompute while a node-body drag is in progress so
    // the dragged node tracks the cursor in real time. The graph hash does
    // not capture the live candidate position, so we force a re-derivation
    // on every frame during the drag.
    final dragInProgress = _repoNodeId != null;
    bool graphChanged =
        graphHash != _lastGraphHash || dragInProgress || heightsChanged;

    if (graphChanged) {
      _memoLevels = _computeLevels();
      _memoPositions = _computePositions(_memoLevels!);
      _memoCanvasSize = _canvasSize(_memoPositions!);
      _memoEdgePaths = _edgePaths(_memoPositions!);
      if (!dragInProgress) {
        _lastGraphHash = graphHash;
      }
      // REQ-UI-049: invalidate hovered-edge index when the edge list changes
      // so a stale index does not render the badge for the wrong edge.
      _hoveredEdgeIndex = null;
    }

    final positions = _memoPositions!;
    final canvasSize = _memoCanvasSize!;
    final edgePaths = _memoEdgePaths!;
    _focusOrderById = {
      for (final entry in [for (final level in _memoLevels!) ...level].indexed)
        entry.$2.id: entry.$1,
    };

    return _wrapKeyboardScope(
      LayoutBuilder(
        builder: (context, constraints) {
          _viewportSize = constraints.biggest;
          // Expand the canvas SizedBox to at least the viewport size so the
          // secondary-tap hit-test layer covers the entire visually empty
          // area, not just the topological bounding box. Nodes are still
          // positioned at their computed offsets within this larger box.
          final width = canvasSize.width > constraints.maxWidth
              ? canvasSize.width
              : constraints.maxWidth;
          final height = canvasSize.height > constraints.maxHeight
              ? canvasSize.height
              : constraints.maxHeight;
          // Tentative-edge geometry — non-null while a drag is in progress.
          _EdgePath? tentativeEdge;
          if (_dragSourceId != null && _dragLocalPos != null) {
            final src = positions[_dragSourceId];
            if (src != null) {
              tentativeEdge = _EdgePath(
                start: Offset(
                  src.dx + _nodeWidth / 2,
                  src.dy + _cardHeight(_dragSourceId!),
                ),
                end: _dragLocalPos!,
              );
            }
          }

          // REQ-UI-021: in editor mode we must NOT use InteractiveViewer. Its
          // internal scale GestureDetector lives in the gesture arena and wins
          // over the canvas-level and per-node tap detectors on real mouse
          // clicks (precise-pointer hit slop is ~1 px), starving both selection
          // and deselection. With pan already handled by the outer [Listener]
          // via [_transformController], the InteractiveViewer adds no value in
          // editor mode and only contributes the offending recognizer. Replace
          // it with a ClipRect + AnimatedBuilder + Transform that applies the
          // same matrix without any gesture recognizer.
          // In monitor mode (onLinkRequested == null) we keep InteractiveViewer
          // because that mode relies on its built-in pan + pinch-zoom.
          final isEditorMode = widget.onLinkRequested != null;

          // REQ-UI-049: pointer-capable platforms (macOS, Linux, Windows and
          // web-on-desktop) show a hover "x" badge; touch platforms (Android,
          // iOS) use a long-press context menu instead.
          final platform = Theme.of(context).platform;
          final isHoverCapable =
              kIsWeb ||
              platform == TargetPlatform.macOS ||
              platform == TargetPlatform.linux ||
              platform == TargetPlatform.windows;

          // Hovered-edge badge widget (desktop). Rendered on top of nodes so
          // the badge is always reachable regardless of z-ordering.
          final hoveredIdx = _hoveredEdgeIndex;
          Widget? edgeDeleteBadge;
          if (isEditorMode &&
              isHoverCapable &&
              widget.onRemoveEdge != null &&
              hoveredIdx != null &&
              hoveredIdx < edgePaths.length) {
            final edge = edgePaths[hoveredIdx];
            if (edge.source != null && edge.target != null) {
              final mp = edge.midpoint;
              const badgeSize = 16.0;
              edgeDeleteBadge = Positioned(
                left: mp.dx - badgeSize / 2,
                top: mp.dy - badgeSize / 2,
                width: badgeSize,
                height: badgeSize,
                // The Listener marks the down as child-owned so the jittery-tap
                // fallback never treats a badge click as an empty-canvas tap.
                child: Listener(
                  onPointerDown: (_) => _pointerDownOnInteractiveChild = true,
                  child: Material(
                    key: EditorDagCanvas.edgeDeleteBadgeKey(
                      edge.source!,
                      edge.target!,
                    ),
                    color: context.tokens.colors.surface,
                    shape: const CircleBorder(),
                    elevation: 2,
                    child: Tooltip(
                      message: AppTooltips.canvas.removeEdge,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () =>
                            widget.onRemoveEdge!(edge.source!, edge.target!),
                        child: Icon(
                          Icons.close,
                          size: 10,
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }
          }

          final canvasChild = GestureDetector(
            behavior: HitTestBehavior.translucent,
            // REQ-UI-021: primary-tap detection (both onNodeTap and
            // onTapEmptyCanvas) is wired here so that, with no
            // InteractiveViewer in the arena in editor mode, the standard
            // TapGestureRecognizer wins cleanly without needing the parent
            // [Listener] workaround for taps. The Listener still tracks
            // taps as a belt-and-suspenders fallback for the case where
            // the gesture arena is contested by some other recogniser.
            onTap: widget.onTapEmptyCanvas != null
                ? _handleEmptyCanvasTap
                : null,
            onSecondaryTapDown: widget.onAddNode == null
                ? null
                : (details) => _pendingSecondaryTapPos = details.globalPosition,
            onSecondaryTap: widget.onAddNode == null
                ? null
                : _handleEmptyCanvasSecondaryTap,
            // REQ-UI-049: long-press opens "Delete edge" context menu on touch
            // platforms. The handler checks _edgeAt proximity before showing
            // the menu, so long-presses on nodes or empty space are no-ops.
            onLongPressStart: isEditorMode && !isHoverCapable
                ? _onEdgeLongPressStart
                : null,
            child: SizedBox(
              key: EditorDagCanvas.canvasKey,
              width: width,
              height: height,
              child: Stack(
                key: _stackKey,
                children: [
                  // REQ-UI-084 AC-001: the dot grid is the bottom-most layer,
                  // inside this transformed Stack (so it pans/zooms with
                  // _transformController) and below the edge painter.
                  if (isEditorMode)
                    Positioned.fill(
                      child: CustomPaint(
                        key: EditorDagCanvas.gridPainterKey,
                        painter: _GridPainter(
                          pitch: EditorDagCanvas.gridPitch,
                          color: context.tokens.colors.line,
                        ),
                      ),
                    ),
                  Positioned.fill(
                    child: CustomPaint(
                      key: tentativeEdge != null
                          ? EditorDagCanvas.tentativeEdgePainterKey
                          : null,
                      painter: _EditorEdgePainter(
                        edges: edgePaths,
                        tentativeEdge: tentativeEdge,
                        edgeColor: context.tokens.colors.lineStrong,
                        tentativeEdgeColor: context.tokens.status.running,
                        labelTextColor: context.tokens.colors.text,
                        labelBackgroundColor: context.tokens.colors.card,
                      ),
                    ),
                  ),
                  for (final entry in positions.entries)
                    Positioned(
                      left: entry.value.dx,
                      top: entry.value.dy,
                      width: _nodeWidth,
                      child: _buildEditorNode(
                        _nodes.firstWhere((n) => n.id == entry.key),
                        perTypeIndex[entry.key] ?? 1,
                        isHoverCapable,
                      ),
                    ),
                  // REQ-UI-049: badge sits above nodes so it is never occluded.
                  if (edgeDeleteBadge != null) edgeDeleteBadge,
                ],
              ),
            ),
          );

          final Widget content = isEditorMode
              ? ClipRect(
                  child: OverflowBox(
                    minWidth: 0.0,
                    minHeight: 0.0,
                    maxWidth: double.infinity,
                    maxHeight: double.infinity,
                    alignment: Alignment.topLeft,
                    child: AnimatedBuilder(
                      animation: _transformController,
                      builder: (context, child) => Transform(
                        transform: _transformController.value,
                        alignment: Alignment.topLeft,
                        child: child,
                      ),
                      child: canvasChild,
                    ),
                  ),
                )
              : InteractiveViewer(
                  transformationController: _transformController,
                  constrained: false,
                  boundaryMargin: const EdgeInsets.all(
                    AppSpacing.canvasPanMargin,
                  ),
                  minScale: 0.25,
                  maxScale: 2.0,
                  child: canvasChild,
                );

          final listener = Listener(
            onPointerDown: isEditorMode
                ? (e) {
                    _activePointers++;
                    // Jittery-tap fallback: latch single primary-button downs
                    // that land on empty canvas space. Interactive children
                    // (node bodies, out-ports, edge badges) mark their downs in
                    // their own inner Listeners, which run before this outer
                    // handler, so an unset flag means the down missed them all.
                    final isPrimary = e.buttons & kPrimaryButton != 0;
                    final downOnChild =
                        _pointerDownOnInteractiveChild ||
                        _pendingLinkSourceId != null ||
                        _pendingRepoNodeId != null;
                    _pointerDownOnInteractiveChild = false;
                    if (_activePointers == 1 && isPrimary && !downOnChild) {
                      _emptyTapDownPosition = e.position;
                      _emptyTapExceededSlop = false;
                      _emptyTapHandledByRecognizer = false;
                    } else {
                      _emptyTapDownPosition = null;
                    }
                  }
                : null,
            onPointerUp: isEditorMode
                ? (e) {
                    if (_activePointers > 0) _activePointers--;
                    // Jittery-tap fallback: a sub-slop empty-canvas click must
                    // clear the selection even when the tap recognizer rejects
                    // it for micro-movement. The gesture arena is swept after
                    // this handler returns, so defer the decision one microtask
                    // and yield to GestureDetector.onTap when it did fire.
                    if (_emptyTapDownPosition != null &&
                        !_emptyTapExceededSlop) {
                      scheduleMicrotask(() {
                        if (mounted && !_emptyTapHandledByRecognizer) {
                          widget.onTapEmptyCanvas?.call();
                        }
                        _emptyTapHandledByRecognizer = false;
                      });
                    }
                    _emptyTapDownPosition = null;
                  }
                : null,
            onPointerCancel: isEditorMode
                ? (e) {
                    if (_activePointers > 0) _activePointers--;
                    _emptyTapDownPosition = null;
                  }
                : null,
            onPointerMove: isEditorMode
                ? (e) {
                    final emptyTapDown = _emptyTapDownPosition;
                    if (emptyTapDown != null &&
                        (e.position - emptyTapDown).distance > kTouchSlop) {
                      _emptyTapExceededSlop = true;
                    }
                    if (_activePointers != 1) return;
                    if (_dragSourceId != null ||
                        _pendingLinkSourceId != null ||
                        _pendingRepoNodeId != null ||
                        _repoNodeId != null) {
                      return;
                    }
                    final m = _transformController.value.clone();
                    m.setEntry(0, 3, m.entry(0, 3) + e.delta.dx);
                    m.setEntry(1, 3, m.entry(1, 3) + e.delta.dy);
                    _transformController.value = m;
                  }
                : null,
            // Scroll wheel zooms the canvas around the cursor position.
            onPointerSignal: isEditorMode
                ? (e) {
                    if (e is! PointerScrollEvent) return;
                    const minScale = 0.10;
                    const maxScale = 10.0;
                    // Use 10% per 100px of scroll — feels like browser zoom.
                    final delta = -e.scrollDelta.dy / 1000.0;
                    final box = context.findRenderObject() as RenderBox?;
                    final focal = box != null
                        ? box.globalToLocal(e.position)
                        : Offset.zero;
                    _applyZoom(delta, minScale, maxScale, focalPoint: focal);
                  }
                : null,
            // REQ-UI-049: hover-move events (no button pressed) update the
            // hovered-edge index so the "x" badge tracks the nearest edge.
            // Only wired on hover-capable platforms in editor mode.
            onPointerHover: isEditorMode && isHoverCapable
                ? _onPointerHover
                : null,
            child: content,
          );

          // Zoom overlay (editor mode only) — sits in viewport coordinates
          // above the transformed canvas so it is always readable.
          if (isEditorMode)
            return Stack(
              children: [
                Positioned.fill(child: listener),
                // REQ-UI-084 AC-001: minimap sits outside the transformed
                // subtree (a sibling of `listener`, not inside `content`) so
                // it is never itself panned/zoomed. Top-right by user
                // preference (bug-012); the zoom controls stay bottom-right,
                // so the two no longer contend for the same corner.
                Positioned(
                  right: CanvasMinimap.edgeInset,
                  top: CanvasMinimap.edgeInset,
                  child: AnimatedBuilder(
                    animation: _transformController,
                    builder: (context, _) {
                      return CanvasMinimap(
                        minimapKey: EditorDagCanvas.minimapKey,
                        viewportKey: EditorDagCanvas.minimapViewportKey,
                        nodePositions: positions,
                        nodeSizes: {
                          for (final id in positions.keys)
                            id: Size(_nodeWidth, _cardHeight(id)),
                        },
                        canvasSize: canvasSize,
                        transform: _transformController.value,
                        viewportSize: constraints.biggest,
                        onNavigate: (transform) =>
                            _transformController.value = transform,
                      );
                    },
                  ),
                ),
                Positioned(
                  right: 12,
                  bottom: 12,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      // REQ-UI-018 AC-004: "Reset layout" button appears
                      // only when at least one node is pinned.
                      if (widget.onResetLayout != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                          child: Tooltip(
                            message: AppTooltips.editor.resetLayout,
                            child: ElevatedButton.icon(
                              key: EditorDagCanvas.resetLayoutKey,
                              onPressed: widget.onResetLayout,
                              icon: const Icon(Icons.refresh, size: 14),
                              label: const Text('Reset layout'),
                              style: ElevatedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.sm,
                                  vertical: AppSpacing.xs,
                                ),
                                textStyle: TextStyle(
                                  fontSize: AppTypeScale.label.fontSize,
                                ),
                                minimumSize: Size.zero,
                              ),
                            ),
                          ),
                        ),
                      AnimatedBuilder(
                        animation: _transformController,
                        builder: (context, _) {
                          final pct =
                              (_transformController.value.entry(0, 0) * 100)
                                  .round();
                          return _ZoomControls(
                            zoomPercent: pct,
                            onZoomIn: () => _applyZoom(0.15, 0.10, 10.0),
                            onZoomOut: () => _applyZoom(-0.15, 0.10, 10.0),
                            onReset: () {
                              _transformController.value = Matrix4.identity();
                            },
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ],
            );
          return listener;
        },
      ),
    );
  }

  static const double _zoomStep = 0.15;
  static const double _zoomMin = 0.10;
  static const double _zoomMax = 10.0;

  Object? _onCanvasShortcut(AppShortcutIntent intent) {
    if (intent.actionId == AppShortcuts.canvas.zoomIn.id) {
      _applyZoom(_zoomStep, _zoomMin, _zoomMax);
    } else if (intent.actionId == AppShortcuts.canvas.zoomOut.id) {
      _applyZoom(-_zoomStep, _zoomMin, _zoomMax);
    } else if (intent.actionId == AppShortcuts.canvas.resetZoom.id) {
      _transformController.value = Matrix4.identity();
    } else if (intent.actionId == AppShortcuts.canvas.quickAdd.id) {
      _quickAddFromSelectedNode();
    }
    return null;
  }

  // REQ-UI-038 AC-006: Ctrl+Enter (Linux/Windows) or Cmd+Enter (macOS) with a
  // node selected opens the same connected quick-add menu as the right-click.
  // Gated solely on [onQuickAddNode] -- independent of the unrelated
  // drag-to-link callback -- so an embedding that wires quick-add without
  // drag-to-link still gets the keyboard path. REQ-UI-097 AC-005: bound on
  // the canvas's own focus subtree, not through a global key handler.
  void _quickAddFromSelectedNode() {
    final sourceId = widget.selectedNodeId;
    if (widget.onQuickAddNode == null || sourceId == null) return;
    final anchor = _quickAddAnchorFor(sourceId);
    if (anchor != null) unawaited(_showQuickAddMenu(sourceId, anchor));
  }

  // Brings a node that took keyboard focus into view (REQ-UI-097 AC-001).
  void _revealNode(String nodeId) {
    final position = _memoPositions?[nodeId];
    if (position == null) return;
    final next = transformToRevealNode(
      current: _transformController.value,
      nodeRect:
          position & Size(_nodeWidth, _memoCardHeights[nodeId] ?? _nodeWidth),
      viewportSize: _viewportSize,
    );
    if (next != null) _transformController.value = next;
  }

  // The canvas's keyboard scope: the zoom/reset shortcuts, an ordered Tab
  // traversal over the nodes, and a focus node a pointer press claims so
  // the zoom keys work after clicking the canvas.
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

  // Multiplies the current canvas scale by (1 + delta), clamped to
  // [minScale, maxScale], zooming around [focalPoint] (viewport-local).
  // Falls back to viewport centre when focalPoint is null.
  void _applyZoom(
    double delta,
    double minScale,
    double maxScale, {
    Offset? focalPoint,
  }) {
    final m = _transformController.value.clone();
    // entry(0,0) is the X-axis scale; getMaxScaleOnAxis() would return 1.0
    // whenever scale < 1 because Z stays at 1.0 in a 2D transform.
    final currentScale = m.entry(0, 0);
    final targetScale = (currentScale * (1 + delta)).clamp(minScale, maxScale);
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

  // Opens the empty-canvas context menu and forwards the chosen kind
  // to [widget.onAddNode]. Fires only when the secondary tap was not
  // claimed by a per-node detector (gesture-arena rejection), which is
  // how REQ-UI-017 AC-005 is enforced.
  Future<void> _handleEmptyCanvasSecondaryTap() async {
    final tapPos = _pendingSecondaryTapPos;
    _pendingSecondaryTapPos = null;
    if (tapPos == null) return;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final position = RelativeRect.fromRect(
      Rect.fromPoints(tapPos, tapPos),
      Offset.zero & overlay.size,
    );
    final palette = context.tokens.kind;
    final selected = await showMenu<DagNodeKind>(
      context: context,
      position: position,
      items: [
        for (final kind in creatableDagNodeKinds)
          PopupMenuItem<DagNodeKind>(
            key: EditorDagCanvas.contextMenuItemKey(kind),
            value: kind,
            child: Row(
              children: [
                Icon(
                  EditorNodeStyle.forKind(kind, palette).icon,
                  color: EditorNodeStyle.forKind(kind, palette).color,
                  size: 18,
                ),
                const SizedBox(width: 12),
                Text(nodeKindLabel(kind)),
              ],
            ),
          ),
      ],
    );
    if (selected != null) {
      widget.onAddNode?.call(selected);
    }
  }

  // REQ-UI-038: opens the connected quick-add menu anchored at [globalPos] and
  // forwards the chosen kind to [widget.onQuickAddNode] with [sourceId].
  // Shared by the three quick-add triggers: node right-click, Ctrl/Cmd+Enter
  // on the focused node, and touch long-press. The menu lists the creatable
  // kinds in the fixed [creatableDagNodeKinds] order.
  Future<void> _showQuickAddMenu(String sourceId, Offset globalPos) async {
    if (widget.onQuickAddNode == null && widget.onNodeHistory == null) return;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final position = RelativeRect.fromRect(
      Rect.fromPoints(globalPos, globalPos),
      Offset.zero & overlay.size,
    );
    final palette = context.tokens.kind;
    final selected = await showMenu<Object>(
      context: context,
      position: position,
      items: [
        if (widget.onQuickAddNode != null)
          for (final kind in creatableDagNodeKinds)
            PopupMenuItem<Object>(
              key: EditorDagCanvas.quickAddMenuItemKey(kind),
              value: kind,
              child: Row(
                children: [
                  Icon(
                    EditorNodeStyle.forKind(kind, palette).icon,
                    color: EditorNodeStyle.forKind(kind, palette).color,
                    size: 18,
                  ),
                  const SizedBox(width: 12),
                  Text(nodeKindLabel(kind)),
                ],
              ),
            ),
        if (widget.onNodeHistory != null)
          const PopupMenuItem<Object>(
            key: EditorDagCanvas.nodeHistoryMenuItemKey,
            value: _nodeHistoryMenuValue,
            child: Text('Node history'),
          ),
      ],
    );
    if (!mounted) return;
    if (selected == _nodeHistoryMenuValue) {
      widget.onNodeHistory?.call(sourceId);
    } else if (selected is DagNodeKind) {
      widget.onQuickAddNode?.call(sourceId, selected);
    }
  }

  // REQ-UI-038: global anchor for the keyboard-triggered quick-add menu — the
  // bottom-centre of the focused node (where its out-port sits). Returns null
  // when the node has no computed position yet. [_stackKey]'s render object is
  // in canvas-local space, so [localToGlobal] folds in the pan/zoom transform.
  Offset? _quickAddAnchorFor(String nodeId) {
    final local = _memoPositions?[nodeId];
    if (local == null) return null;
    final box = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return null;
    return box.localToGlobal(
      Offset(local.dx + _nodeWidth / 2, local.dy + _cardHeight(nodeId)),
    );
  }

  static const _nodeWidth = NodeCardLayout.defaultWidth;

  // A node's measured card height (REQ-UI-090: cards grow with their wrapped
  // content). Zero only for an id the current build has not measured.
  double _cardHeight(String nodeId) => _memoCardHeights[nodeId] ?? 0.0;

  // The card's three lines for [node], shared by the card build and the
  // height measurement so both see identical content.
  ({String line1, String line2, String line3}) _cardLines(
    EditorNode node,
    int typeIndex,
  ) {
    final effectiveKind = node.interactive == true
        ? DagNodeKind.hitl
        : node.type;
    final style = EditorNodeStyle.forKind(effectiveKind, context.tokens.kind);
    final runtimeState = widget.nodeStates?[node.id];
    return (
      // REQ-UI-035 AC-002: the author name or `<Type> #<index>` fallback.
      line1: node.name ?? '${style.label} #$typeIndex',
      // Amendment 2: the resource detail line alone, from the editor node
      // config; omitted (returns empty) when the node has no resource.
      line2: editorNodeLine2(node),
      // AC-004: a salient config hint for the editor surface; when a runtime
      // state overlay is active, prefer the runtime status label.
      line3: runtimeState != null
          ? nodeStateLabel(runtimeState)
          : editorNodeLine3(node),
    );
  }

  double _measureCardHeight(
    BuildContext context,
    EditorNode node,
    int typeIndex,
  ) {
    final lines = _cardLines(node, typeIndex);
    return NodeCardLayout.measureHeight(
      context,
      width: _nodeWidth,
      line1: lines.line1,
      line2: lines.line2,
      line3: lines.line3,
    );
  }

  static const _levelSpacing = 80.0;
  static const _nodeSpacing = 24.0;
  static const _padding = 32.0;
  // Out-port circle diameter (REQ-UI-016 OQ-001 — dedicated affordance).
  static const _outPortSize = 14.0;

  // REQ-UI-016: convert a global pointer position into canvas-local
  // coordinates so we can hit-test against [_memoPositions]. Returns null
  // if the canvas is not laid out yet (which would indicate a logic bug
  // in the gesture flow rather than a recoverable state).
  Offset? _toCanvasLocal(Offset globalPos) {
    final box = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return null;
    return box.globalToLocal(globalPos);
  }

  // Returns the id of the node whose body rect contains [point], or null
  // if the point is over empty canvas. Excludes [exclude] (the source of
  // the in-flight drag) so the cursor lingering over its origin does not
  // mark it as a target. Start nodes are also excluded — they are pipeline
  // entry points and have no upstream, so no edge should target them
  // (REQ-UI-029 AC-002).
  String? _nodeAt(Offset point, {String? exclude}) {
    final positions = _memoPositions;
    if (positions == null) return null;
    final nodeById = {for (final n in _nodes) n.id: n};
    for (final entry in positions.entries) {
      if (entry.key == exclude) continue;
      if (nodeById[entry.key]?.type == DagNodeKind.start) continue;
      final rect = Rect.fromLTWH(
        entry.value.dx,
        entry.value.dy,
        _nodeWidth,
        _cardHeight(entry.key),
      );
      if (rect.contains(point)) return entry.key;
    }
    return null;
  }

  void _onPortPanStart(String sourceId, DragStartDetails details) {
    final local = _toCanvasLocal(details.globalPosition);
    if (local == null) return;
    // Detect hover in onPanStart too: Flutter fires pan start at the
    // position where the pan was accepted (the latest pointer position
    // when slop was crossed) — not the pointer-down position. If that
    // landing point is already over a target node, the hover marker
    // must show on this frame, not wait for a further pointer move.
    final target = _nodeAt(local, exclude: sourceId);
    setState(() {
      _dragSourceId = sourceId;
      _dragLocalPos = local;
      _hoverTargetId = target;
    });
  }

  void _onPortPanUpdate(DragUpdateDetails details) {
    if (_dragSourceId == null) return;
    final local = _toCanvasLocal(details.globalPosition);
    if (local == null) return;
    final target = _nodeAt(local, exclude: _dragSourceId);
    setState(() {
      _dragLocalPos = local;
      _hoverTargetId = target;
    });
  }

  void _onPortPanEnd(DragEndDetails details) {
    final source = _dragSourceId;
    final target = _hoverTargetId;
    setState(() {
      _dragSourceId = null;
      _dragLocalPos = null;
      _hoverTargetId = null;
      _pendingLinkSourceId = null;
    });
    if (source != null && target != null && source != target) {
      widget.onLinkRequested?.call(source, target);
    }
  }

  void _onPortPanCancel() {
    if (_dragSourceId == null) return;
    setState(() {
      _dragSourceId = null;
      _dragLocalPos = null;
      _hoverTargetId = null;
      _pendingLinkSourceId = null;
    });
  }

  // REQ-UI-018 AC-002/AC-005: drag-from-body reposition handlers.
  // These are wired to GestureDetector.onPanStart/Update/End on each node
  // card body (not the out-port). Because [_pendingLinkSourceId] is set when
  // a pointer-down lands on the out-port, the canvas-level Listener already
  // suppresses panning for link drags. The body GestureDetector further
  // guards against port-origin drags: it only activates when
  // [_pendingLinkSourceId] is null on pan-start, keeping the two gestures
  // mutually exclusive (AC-005).
  void _onBodyPanStart(String nodeId, DragStartDetails details) {
    // Do not initiate a reposition if the pointer-down was on the out-port.
    if (_pendingLinkSourceId != null) return;
    final local = _toCanvasLocal(details.globalPosition);
    if (local == null) return;
    final nodePos = _memoPositions?[nodeId];
    if (nodePos == null) return;
    setState(() {
      _repoNodeId = nodeId;
      _repoStartCanvasPos = local;
      _repoStartNodePos = nodePos;
      _repoCandidatePos = nodePos;
    });
  }

  void _onBodyPanUpdate(DragUpdateDetails details) {
    if (_repoNodeId == null) return;
    final local = _toCanvasLocal(details.globalPosition);
    if (local == null) return;
    final delta = local - _repoStartCanvasPos!;
    final raw = _repoStartNodePos! + delta;
    setState(() {
      _repoCandidatePos = Offset(
        raw.dx < _padding ? _padding : raw.dx,
        raw.dy < _padding ? _padding : raw.dy,
      );
    });
  }

  void _onBodyPanEnd(DragEndDetails details) {
    final nodeId = _repoNodeId;
    final startPos = _repoStartNodePos;
    final candidatePos = _repoCandidatePos;
    setState(() {
      _repoNodeId = null;
      _repoStartCanvasPos = null;
      _repoStartNodePos = null;
      _repoCandidatePos = null;
    });
    if (nodeId == null || candidatePos == null) return;
    // Jittery-tap fallback: newer Flutter versions give precise pointers a
    // ~1px pan slop, so a slightly jittery mouse click on a node body
    // resolves as a micro-drag instead of a tap. Treat sub-slop drags as
    // selection taps rather than pinning the node at an imperceptibly
    // shifted position.
    if (startPos != null && (candidatePos - startPos).distance < kTouchSlop) {
      widget.onNodeTap?.call(nodeId);
      return;
    }
    // REQ-UI-084 AC-001: snap only at commit time -- the live drag stays
    // smooth and tracks the cursor exactly (see _onBodyPanUpdate above).
    final snapped = Offset(
      snapToGrid(candidatePos.dx, EditorDagCanvas.gridPitch, min: _padding),
      snapToGrid(candidatePos.dy, EditorDagCanvas.gridPitch, min: _padding),
    );
    widget.onNodeRepositioned?.call(nodeId, snapped);
  }

  void _onBodyPanCancel() {
    setState(() {
      _repoNodeId = null;
      _repoStartCanvasPos = null;
      _repoStartNodePos = null;
      _repoCandidatePos = null;
    });
  }

  // Wired to the canvas GestureDetector's onTap. Records that the tap
  // recognizer handled this click so the jittery-tap fallback in the
  // canvas-level Listener does not fire [EditorDagCanvas.onTapEmptyCanvas]
  // a second time for the same pointer sequence.
  void _handleEmptyCanvasTap() {
    _emptyTapHandledByRecognizer = true;
    widget.onTapEmptyCanvas?.call();
  }

  // REQ-UI-049: returns the index of the first edge whose cubic Bezier path
  // passes within [tolerancePx] of [point], or null if no edge qualifies.
  // Samples 20 points along the curve; sufficient for the 8-px hover and
  // 12-px long-press tolerances on the typical node-to-node arc length.
  int? _edgeAt(Offset point, double tolerancePx) {
    final paths = _memoEdgePaths;
    if (paths == null) return null;
    for (var i = 0; i < paths.length; i++) {
      final e = paths[i];
      final midY = (e.start.dy + e.end.dy) / 2;
      for (var s = 0; s <= 20; s++) {
        final t = s / 20.0;
        final pt = _cubicPointAt(
          e.start,
          Offset(e.start.dx, midY),
          Offset(e.end.dx, midY),
          e.end,
          t,
        );
        if ((pt - point).distance < tolerancePx) return i;
      }
    }
    return null;
  }

  // REQ-UI-049: called on every hover-move event (pointer, no button pressed).
  // Updates _hoveredEdgeIndex so the "x" badge tracks the nearest edge.
  void _onPointerHover(PointerHoverEvent e) {
    if (_dragSourceId != null) return;
    final local = _toCanvasLocal(e.position);
    if (local == null) return;
    final idx = _edgeAt(local, 8.0);
    if (idx != _hoveredEdgeIndex) {
      setState(() => _hoveredEdgeIndex = idx);
    }
  }

  // REQ-UI-049: long-press handler for touch platforms. Checks whether the
  // press landed within 12 logical px of an edge and, if so, opens a
  // context menu with a single "Delete edge" entry.
  Future<void> _onEdgeLongPressStart(LongPressStartDetails details) async {
    if (widget.onRemoveEdge == null) return;
    final local = _toCanvasLocal(details.globalPosition);
    if (local == null) return;
    final idx = _edgeAt(local, 12.0);
    if (idx == null) return;
    final edge = _memoEdgePaths![idx];
    if (edge.source == null || edge.target == null) return;

    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final pos = details.globalPosition;
    final position = RelativeRect.fromRect(
      Rect.fromPoints(pos, pos),
      Offset.zero & overlay.size,
    );
    final selected = await showMenu<bool>(
      context: context,
      position: position,
      items: [
        PopupMenuItem<bool>(
          key: EditorDagCanvas.edgeDeleteMenuItemKey,
          value: true,
          child: const Text('Delete edge'),
        ),
      ],
    );
    if (selected == true && mounted) {
      widget.onRemoveEdge!(edge.source!, edge.target!);
    }
  }

  Widget _buildEditorNode(EditorNode node, int typeIndex, bool isHoverCapable) {
    final tokens = context.tokens;
    // An `interactive: true` node (REQ-PIPELINE-027) is a human-in-the-loop
    // gate regardless of its underlying `script`/`agent` type, so it must
    // render in the human family here too — mirrors DagNodeWidget's
    // `_effectiveKind` override for the monitor canvas (bug-013).
    final effectiveKind = node.interactive == true
        ? DagNodeKind.hitl
        : node.type;
    final style = EditorNodeStyle.forKind(effectiveKind, tokens.kind);
    final isSelected = node.id == widget.selectedNodeId;
    final isHoverTarget = node.id == _hoverTargetId;
    final runtimeState = widget.nodeStates?[node.id];

    final lines = _cardLines(node, typeIndex);
    final cardHeight = _cardHeight(node.id);

    // AC-002: hover-eligible target gets the primary theme colour as accent.
    // The isSelected flag makes NodeCardWidget stroke the accent selection
    // outline instead, independent of this resting accentColor (AC-005).
    final accentColor = isHoverTarget
        ? context
              .tokens
              .colors
              .accent // accent: active drop target (focus)
        : style.color;

    // REQ-UI-018 AC-002/AC-005: the body GestureDetector captures pan events
    // that start on the card body (not the out-port). Wired only in editor
    // mode (onNodeRepositioned != null) to leave monitor mode untouched.
    final bodyPanGestures = widget.onNodeRepositioned != null
        ? (
            onPanStart: (DragStartDetails d) => _onBodyPanStart(node.id, d),
            onPanUpdate: _onBodyPanUpdate,
            onPanEnd: _onBodyPanEnd,
            onPanCancel: _onBodyPanCancel,
          )
        : null;

    // REQ-UI-038: a node's secondary tap opens the connected quick-add menu
    // (when wired). It always absorbs the secondary tap regardless — either by
    // opening the menu or via the empty handler — so it never bubbles up to
    // the empty-canvas context menu (REQ-UI-017 AC-005).
    final quickAddWired =
        widget.onQuickAddNode != null || widget.onNodeHistory != null;
    final nodeKindText = node.prefabUnresolved
        ? 'Prefab · ${node.prefabRef}'
        : nodeKindLabel(node.type, interactive: node.interactive == true);
    final bodyCard = CanvasNodeFocusable(
      semanticLabel: CanvasNodeFocusable.composeLabel(
        name: lines.line1,
        kindLabel: nodeKindText,
        stateLabel: runtimeState == null ? null : nodeStateLabel(runtimeState),
      ),
      selected: isSelected,
      focusOrder: (_focusOrderById[node.id] ?? 0).toDouble(),
      excludeChildSemantics: false,
      onActivate: widget.onNodeTap == null
          ? null
          : () => widget.onNodeTap!.call(node.id),
      onFocused: () => _revealNode(node.id),
      child: GestureDetector(
        onTap: () => widget.onNodeTap?.call(node.id),
        onSecondaryTapDown: quickAddWired
            ? (details) => _pendingNodeSecondaryTapPos = details.globalPosition
            : null,
        onSecondaryTap: quickAddWired
            ? () {
                final pos = _pendingNodeSecondaryTapPos;
                _pendingNodeSecondaryTapPos = null;
                if (pos != null) {
                  unawaited(_showQuickAddMenu(node.id, pos));
                }
              }
            : () {},
        // REQ-UI-038 AC-006: long-press opens the same quick-add menu on touch
        // surfaces (no hover-capable pointer). Desktop/web keep long-press free
        // for the edge-delete context menu handled at the canvas level.
        onLongPressStart: quickAddWired && !isHoverCapable
            ? (details) =>
                  unawaited(_showQuickAddMenu(node.id, details.globalPosition))
            : null,
        onPanStart: bodyPanGestures?.onPanStart,
        onPanUpdate: bodyPanGestures?.onPanUpdate,
        onPanEnd: bodyPanGestures?.onPanEnd,
        onPanCancel: bodyPanGestures?.onPanCancel,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            // Card fills the full node slot. The leading icon and × button
            // are embedded inside NodeCardWidget (AC-002 kind cue).
            SizedBox(
              key: widget.onNodeRepositioned != null
                  ? EditorDagCanvas.nodeDragHandleKey(node.id)
                  : null,
              width: _nodeWidth,
              // Fill the measured height, but never cap it: a card whose
              // content outgrows the prediction grows instead of clipping.
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: cardHeight),
                child: NodeCardWidget(
                  key: EditorDagCanvas.nodeKey(node.id),
                  nodeId: node.id,
                  line1: lines.line1,
                  line2: lines.line2,
                  line3: lines.line3,
                  // REQ-UI-098 AC-002 (bug-006): the label comes from the node's
                  // real kind -- `effectiveKind` swaps an interactive agent onto
                  // `hitl` for colour/icon only, and labelling from it read
                  // "Human input" where the inspector reads "Interactive agent".
                  // REQ-BUG-022 AC-006: an unresolved prefab is labelled from its
                  // reference rather than claiming a kind it may not have.
                  kindLabel: node.prefabUnresolved
                      ? 'Prefab · ${node.prefabRef}'
                      : nodeKindLabel(
                          node.type,
                          interactive: node.interactive == true,
                        ),
                  accentColor: accentColor,
                  isSelected: isSelected,
                  leadingIcon: style.icon,
                  leadingIconColor: style.color,
                  // REQ-UI-055 AC-004: the editor canvas tooltip must not
                  // describe an LLM-backed node (e.g. agent) as a
                  // deterministic step.
                  leadingIconTooltip: AppTooltips.canvas.kindTooltip(node.type),
                  deleteKey: widget.onDeleteNode != null
                      ? EditorDagCanvas.deleteNodeKey(node.id)
                      : null,
                  onDelete: widget.onDeleteNode != null
                      ? () => widget.onDeleteNode!(node.id)
                      : null,
                ),
              ),
            ),
            // REQ-UI-016 AC-002: hover-eligible marker for widget tests. The
            // key lives on the SizedBox (a regular widget) rather than the
            // surrounding Positioned (a ParentDataWidget), since keys on
            // ParentDataWidgets are not always reachable via [find.byKey].
            if (isHoverTarget)
              Positioned(
                left: 0,
                top: 0,
                child: SizedBox.shrink(
                  key: EditorDagCanvas.hoverTargetKey(node.id),
                ),
              ),
            // REQ-UI-016 AC-001/AC-002/AC-004: out-port affordance from
            // which the link gesture starts. Centered on the bottom border
            // so the circle straddles the card edge (half inside, half
            // outside). The Stack's Clip.none lets it paint beyond the 72dp
            // node bounds; hit-testing naturally stays within those bounds
            // (the upper half of the circle is still tappable/draggable).
            if (widget.onLinkRequested != null)
              Positioned(
                left: (_nodeWidth - _outPortSize) / 2,
                top: cardHeight - _outPortSize / 2,
                child: Listener(
                  onPointerDown: (_) => _pendingLinkSourceId = node.id,
                  onPointerUp: (_) => _pendingLinkSourceId = null,
                  onPointerCancel: (_) => _pendingLinkSourceId = null,
                  child: GestureDetector(
                    key: EditorDagCanvas.outPortKey(node.id),
                    behavior: HitTestBehavior.opaque,
                    onPanStart: (d) => _onPortPanStart(node.id, d),
                    onPanUpdate: _onPortPanUpdate,
                    onPanEnd: _onPortPanEnd,
                    onPanCancel: _onPortPanCancel,
                    child: Container(
                      width: _outPortSize,
                      height: _outPortSize,
                      decoration: BoxDecoration(
                        color: style.color,
                        shape: BoxShape.circle,
                        // A cut-out ring against the canvas, not a glyph — use
                        // `chrome` so it reads consistently in both themes.
                        border: Border.all(
                          color: tokens.colors.chrome,
                          width: 2,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            // Runtime status dot overlay. REQ-UI-097 AC-008: the dot carries
            // the state's icon, so the state never reads by colour alone.
            if (runtimeState != null)
              Positioned(
                top: -6,
                right: -6,
                child: StatusDot(
                  key: EditorDagCanvas.runtimeStateDotKey(node.id),
                  state: runtimeState,
                ),
              ),
            // REQ-UI-042/AC-004/REQ-EXTENSION-026: the top-left corner hosts
            // up to three cues -- the `when` gate, the dynamic fan-out mode, and
            // the bounded-retry block -- so each is visible on the canvas without
            // opening the property panel. A distinct corner from the
            // delete/runtime affordances (top-right). They use the same contained
            // circular-chip treatment as the runtime status dot so each glyph
            // sits flush on the card's rounded (8dp) corner instead of floating
            // as a bare icon in the dead space outside the arc. Slots are
            // assigned by _positionTopLeftBadges from the badges actually
            // present, so a node carrying every cue renders each one distinctly
            // and adding a cue needs no hand-tuned offsets.
            ..._positionTopLeftBadges([
              if (node.when != null)
                Tooltip(
                  message: AppTooltips.canvas.conditionalBadge(node.when!),
                  child: Container(
                    width: _badgeDiameter,
                    height: _badgeDiameter,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.secondaryContainer,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: tokens.colors.chrome,
                        width: 1.5,
                      ),
                    ),
                    child: Icon(
                      Icons.filter_alt,
                      key: EditorDagCanvas.gatedBadgeKey(node.id),
                      size: 10,
                      color: Theme.of(context).colorScheme.onSecondaryContainer,
                    ),
                  ),
                ),
              if (node.type == DagNodeKind.fanOut && node.isDynamic)
                Tooltip(
                  message: AppTooltips.canvas.dynamicFanOut,
                  child: Container(
                    key: EditorDagCanvas.dynamicFanOutBadgeKey(node.id),
                    width: _badgeDiameter,
                    height: _badgeDiameter,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: style.color,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: tokens.colors.chrome,
                        width: 1.5,
                      ),
                    ),
                    child: Icon(
                      Icons.shuffle,
                      size: 10,
                      color: tokens.colors.text,
                    ),
                  ),
                ),
              if (node.retry != null)
                Tooltip(
                  message: AppTooltips.canvas.retryBadge(
                    _retryMaxAttempts(node.retry!) ?? 0,
                    _retryFrom(node.retry!) ?? '?',
                  ),
                  child: Container(
                    key: EditorDagCanvas.retryBadgeKey(node.id),
                    width: _badgeDiameter,
                    height: _badgeDiameter,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.tertiaryContainer,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: tokens.colors.chrome,
                        width: 1.5,
                      ),
                    ),
                    child: Icon(
                      Icons.replay,
                      size: 10,
                      color: Theme.of(context).colorScheme.onTertiaryContainer,
                    ),
                  ),
                ),
            ]),
          ],
        ),
      ),
    );

    // In editor mode, mark the pointer-down on the card body so the
    // canvas-level Listener suppresses panning from the very first
    // pointer-move — before the body pan recognizer wins the gesture arena
    // and sets _repoNodeId. Mirrors the out-port's _pendingLinkSourceId
    // suppression (bug-001). The interactive-child flag is set even when
    // repositioning is not wired so the jittery-tap fallback never treats a
    // node click as an empty-canvas tap.
    return Listener(
      onPointerDown: (_) {
        _pointerDownOnInteractiveChild = true;
        if (bodyPanGestures != null) {
          _pendingRepoNodeId = node.id;
        }
      },
      onPointerUp: (_) => _pendingRepoNodeId = null,
      onPointerCancel: (_) => _pendingRepoNodeId = null,
      child: bodyCard,
    );
  }

  // Topological level assignment (reuses the same algorithm as the monitor
  // renderer but operates on EditorNode/EditorEdge).
  List<List<EditorNode>> _computeLevels() {
    final nodeMap = {for (final n in _nodes) n.id: n};
    final incoming = <String, List<String>>{};
    for (final n in _nodes) {
      incoming[n.id] = [];
    }
    for (final e in _edges) {
      incoming[e.target]?.add(e.source);
    }

    final levelMap = <String, int>{};
    for (final n in _nodes) {
      _assignLevel(n.id, incoming, levelMap);
    }

    if (levelMap.isEmpty) return [_nodes.toList()];

    final maxLevel = levelMap.values.reduce((a, b) => a > b ? a : b);
    final levels = List.generate(maxLevel + 1, (_) => <EditorNode>[]);
    for (final entry in levelMap.entries) {
      final node = nodeMap[entry.key];
      if (node != null) levels[entry.value].add(node);
    }
    return levels;
  }

  static int _assignLevel(
    String nodeId,
    Map<String, List<String>> incoming,
    Map<String, int> memo,
  ) {
    if (memo.containsKey(nodeId)) return memo[nodeId]!;
    final parents = incoming[nodeId] ?? [];
    if (parents.isEmpty) {
      memo[nodeId] = 0;
      return 0;
    }
    final level =
        parents
            .map((p) => _assignLevel(p, incoming, memo))
            .reduce((a, b) => a > b ? a : b) +
        1;
    memo[nodeId] = level;
    return level;
  }

  // REQ-UI-018 AC-001/AC-002: computes canvas positions for all nodes.
  // Pinned nodes are placed at their stored position; unpinned nodes flow
  // through the topological auto-layout. Pinned nodes are excluded from
  // the level buckets so they do not displace unpinned siblings, but they
  // are still included in _memoLevels for edge-path computation. When
  // [_repoNodeId] is set (live drag in progress), the dragged node's
  // candidate position overrides both the pinned and auto-layout values
  // so the user sees it track the cursor in real time.
  //
  // Two pinned-geometry guarantees keep the auto-layout coherent once the
  // user has dragged nodes around: an unpinned node always renders below
  // the effective position of every parent (downstream = below, even when
  // a parent is pinned lower than its auto-layout level), and an unpinned
  // node never overlaps an already-placed card — its slot advances until
  // the candidate position is free.
  Map<String, Offset> _computePositions(List<List<EditorNode>> levels) {
    final pinned = widget.pinnedPositions ?? {};
    final positions = <String, Offset>{};
    final incoming = <String, List<String>>{};
    for (final e in _edges) {
      incoming.putIfAbsent(e.target, () => []).add(e.source);
    }
    // Effective card origins already on the canvas: every pinned node plus
    // each unpinned node placed so far. Candidate positions are hit-tested
    // against this list so no two cards intersect.
    final occupied = <Rect>[
      for (final entry in pinned.entries) _cardRect(entry.key, entry.value),
    ];
    // Auto-layout level bands: each level is as tall as its tallest card, so
    // a level of short cards wastes no vertical space (REQ-UI-090).
    final levelTops = <double>[];
    var nextLevelTop = _padding;
    for (final level in levels) {
      levelTops.add(nextLevelTop);
      var slotHeight = 0.0;
      for (final node in level) {
        final height = _cardHeight(node.id);
        if (height > slotHeight) slotHeight = height;
      }
      nextLevelTop += slotHeight + _levelSpacing;
    }
    // Auto-layout pass: exclude pinned nodes from level slot assignment so
    // their presence doesn't shift unpinned siblings. Then assign slots in
    // order of the remaining (unpinned) nodes within each level.
    for (var li = 0; li < levels.length; li++) {
      var slotIndex = 0;
      for (final node in levels[li]) {
        if (pinned.containsKey(node.id)) continue;
        var y = levelTops[li];
        // Downstream = below: never render a node above a parent's effective
        // position. Parents always sit in earlier levels, so unpinned parents
        // are already in [positions]; pinned parents are read directly.
        for (final parentId in incoming[node.id] ?? const <String>[]) {
          final parentPos = pinned[parentId] ?? positions[parentId];
          if (parentPos == null) continue;
          final minY = parentPos.dy + _cardHeight(parentId) + _levelSpacing;
          if (minY > y) y = minY;
        }
        var position = Offset(
          _padding + slotIndex * (_nodeWidth + _nodeSpacing),
          y,
        );
        while (_intersectsOccupied(_cardRect(node.id, position), occupied)) {
          slotIndex++;
          position = Offset(
            _padding + slotIndex * (_nodeWidth + _nodeSpacing),
            y,
          );
        }
        positions[node.id] = position;
        occupied.add(_cardRect(node.id, position));
        slotIndex++;
      }
    }
    // Overlay pinned positions.
    for (final entry in pinned.entries) {
      positions[entry.key] = entry.value;
    }
    // Live drag override: show the dragged node at its candidate position.
    if (_repoNodeId != null && _repoCandidatePos != null) {
      positions[_repoNodeId!] = _repoCandidatePos!;
    }
    return positions;
  }

  // True when a card at [candidate] would intersect a card at any position
  // in [occupied].
  static bool _intersectsOccupied(Rect candidate, List<Rect> occupied) {
    for (final other in occupied) {
      if (candidate.overlaps(other)) return true;
    }
    return false;
  }

  // The card rect of [nodeId] with its top-left at [origin].
  Rect _cardRect(String nodeId, Offset origin) =>
      origin & Size(_nodeWidth, _cardHeight(nodeId));

  Size _canvasSize(Map<String, Offset> positions) {
    // Bounding box of the effective positions map — the single source of
    // truth after slot advances, pinned-parent bumps, and pinned overlays —
    // so no card is ever clipped by the SizedBox.
    var maxX = _padding + _nodeWidth;
    var maxY = _padding;
    for (final entry in positions.entries) {
      final pos = entry.value;
      final bottom = pos.dy + _cardHeight(entry.key);
      if (pos.dx + _nodeWidth > maxX) maxX = pos.dx + _nodeWidth;
      if (bottom > maxY) maxY = bottom;
    }
    return Size(maxX + _padding, maxY + _padding);
  }

  List<_EdgePath> _edgePaths(Map<String, Offset> positions) {
    final paths = <_EdgePath>[];
    for (final e in _edges) {
      final s = positions[e.source];
      final t = positions[e.target];
      if (s == null || t == null) continue;
      paths.add(
        _EdgePath(
          start: Offset(s.dx + _nodeWidth / 2, s.dy + _cardHeight(e.source)),
          end: Offset(t.dx + _nodeWidth / 2, t.dy),
          source: e.source,
          target: e.target,
          // REQ-UI-023 AC-003: carry the channel name + default flag through to
          // the painter so labels can be rendered at edge midpoints and the
          // fallback path is drawn with a dashed stroke.
          label: e.outputChannel,
          isDefault: e.isDefault,
        ),
      );
    }
    return paths;
  }

  // Diameter of a top-left corner badge, plus the slot pitch and corner inset
  // the badge row is laid out on. The inset pulls the first badge onto the
  // card's rounded corner; the pitch leaves a 2dp gap between adjacent badges.
  static const double _badgeDiameter = 16;
  static const double _badgeSlotWidth = 18;
  static const double _badgeCornerInset = -6;

  // Lays the present top-left badges out left to right, one slot each.
  static List<Widget> _positionTopLeftBadges(List<Widget> badges) {
    final positioned = <Widget>[];
    for (var slot = 0; slot < badges.length; slot++) {
      positioned.add(
        Positioned(
          top: _badgeCornerInset,
          left: _badgeCornerInset + slot * _badgeSlotWidth,
          child: badges[slot],
        ),
      );
    }
    return positioned;
  }

  // The retry block is parsed verbatim from user-editable YAML, so neither
  // value is guaranteed to have the declared type (`max_attempts: "3"` parses
  // as a String). Coerce defensively rather than hard-casting inside build().
  static int? _retryMaxAttempts(Map<String, dynamic> retry) {
    final raw = retry['max_attempts'];
    if (raw is int) return raw;
    return int.tryParse(raw?.toString() ?? '');
  }

  static String? _retryFrom(Map<String, dynamic> retry) =>
      retry['from']?.toString();
}

class _EdgePath {
  const _EdgePath({
    required this.start,
    required this.end,
    this.source,
    this.target,
    this.label,
    this.isDefault = false,
  });
  final Offset start;
  final Offset end;
  // REQ-UI-049: node IDs carried through so the delete badge / context menu
  // can invoke removeEdge(source, target) without re-looking up the edge.
  // Null for the tentative drag-edge (which is never deletable).
  final String? source;
  final String? target;
  // REQ-UI-023 AC-003: when non-null the painter writes this string at the
  // edge midpoint; the tentative drag-edge has no label.
  final String? label;
  // REQ-UI-023 AC-003: the source's `outputs.default` edge is dashed.
  final bool isDefault;

  Offset get midpoint =>
      Offset((start.dx + end.dx) / 2, (start.dy + end.dy) / 2);
}

// Zoom level indicator with -/+/reset controls, rendered in viewport
// coordinates so it is always readable regardless of canvas transform.
class _ZoomControls extends StatelessWidget {
  const _ZoomControls({
    required this.zoomPercent,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onReset,
  });

  final int zoomPercent;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surface = context.tokens.colors.surface;
    final onSurface = theme.colorScheme.onSurface;

    return Material(
      color: surface,
      elevation: 2,
      borderRadius: AppRadius.controlRadius,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _btn(
            icon: Icons.remove,
            onTap: onZoomOut,
            tooltip: AppTooltips.canvas.zoomOut,
            color: onSurface,
          ),
          // Percentage label — tap to reset to 100%.
          Tooltip(
            message: AppTooltips.canvas.resetZoom,
            child: Semantics(
              button: true,
              label: AppTooltips.canvas.resetZoom,
              value: '$zoomPercent%',
              excludeSemantics: true,
              child: FocusRing(
                borderRadius: AppRadius.badgeRadius,
                child: InkWell(
                  onTap: onReset,
                  borderRadius: AppRadius.badgeRadius,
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
        ],
      ),
    );
  }

  Widget _btn({
    required IconData icon,
    required VoidCallback onTap,
    required String tooltip,
    required Color color,
  }) {
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        excludeSemantics: true,
        child: FocusRing(
          borderRadius: AppRadius.badgeRadius,
          child: InkWell(
            onTap: onTap,
            borderRadius: AppRadius.badgeRadius,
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

// REQ-UI-084 AC-001: a 16px-pitch dot grid painted across the full canvas,
// giving a visual reference for snap-to-grid dragging. A dot per
// intersection rather than a line grid, per the spec's recorded default --
// less visually noisy at the editor's typical zoom levels.
class _GridPainter extends CustomPainter {
  const _GridPainter({required this.pitch, required this.color});

  final double pitch;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // Guard against a non-finite or degenerate size (e.g. an unconstrained
    // ancestor in a test harness) -- looping to an infinite bound would hang
    // rather than throw.
    if (!size.width.isFinite ||
        !size.height.isFinite ||
        size.width <= 0 ||
        size.height <= 0) {
      return;
    }
    final paint = Paint()..color = color;
    const dotRadius = 1.0;
    for (var x = 0.0; x <= size.width; x += pitch) {
      for (var y = 0.0; y <= size.height; y += pitch) {
        canvas.drawCircle(Offset(x, y), dotRadius, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _GridPainter oldDelegate) {
    return pitch != oldDelegate.pitch || color != oldDelegate.color;
  }
}

// Rounds [value] to the nearest multiple of [pitch], clamped to at least
// [min]. Extracted so both the drag-commit handler and the grid test share
// the exact same arithmetic.
double snapToGrid(double value, double pitch, {required double min}) {
  final snapped = (value / pitch).round() * pitch;
  return snapped < min ? min : snapped;
}

class _EditorEdgePainter extends CustomPainter {
  // Colours are resolved from `context.tokens` at the one construction site
  // (this painter runs outside a BuildContext) rather than reached for via
  // `Theme.of` inside `paint()`.
  const _EditorEdgePainter({
    required this.edges,
    this.tentativeEdge,
    required this.edgeColor,
    required this.tentativeEdgeColor,
    required this.labelTextColor,
    required this.labelBackgroundColor,
  });
  final List<_EdgePath> edges;
  // REQ-UI-016 AC-002: when non-null, drawn as a distinct (accent, dashed)
  // line from the source out-port to the current cursor position to give
  // the user a continuous visual handle on the in-flight gesture.
  final _EdgePath? tentativeEdge;
  final Color edgeColor;
  final Color tentativeEdgeColor;
  final Color labelTextColor;
  final Color labelBackgroundColor;

  @override
  void paint(Canvas canvas, Size size) {
    final solidPaint = Paint()
      ..color = edgeColor
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke;

    final arrowPaint = Paint()
      ..color = edgeColor
      ..style = PaintingStyle.fill;

    for (final e in edges) {
      final midY = (e.start.dy + e.end.dy) / 2;
      if (e.isDefault) {
        // REQ-UI-023 AC-003: dashed stroke for the source's `default`
        // output edge; same colour as solid edges so the fallback path is
        // distinguishable without introducing a new colour.
        _drawDashedCubic(
          canvas,
          e.start,
          Offset(e.start.dx, midY),
          Offset(e.end.dx, midY),
          e.end,
          solidPaint,
        );
      } else {
        final path = Path()..moveTo(e.start.dx, e.start.dy);
        path.cubicTo(e.start.dx, midY, e.end.dx, midY, e.end.dx, e.end.dy);
        canvas.drawPath(path, solidPaint);
      }

      final arrow = Path()
        ..moveTo(e.end.dx, e.end.dy)
        ..lineTo(e.end.dx - 4, e.end.dy - 8)
        ..lineTo(e.end.dx + 4, e.end.dy - 8)
        ..close();
      canvas.drawPath(arrow, arrowPaint);

      if (e.label != null && e.label!.isNotEmpty) {
        _drawEdgeLabel(
          canvas,
          e.start,
          e.end,
          e.label!,
          labelTextColor,
          labelBackgroundColor,
        );
      }
    }

    if (tentativeEdge != null) {
      final tentativePaint = Paint()
        ..color = tentativeEdgeColor
        ..strokeWidth = 2.0
        ..style = PaintingStyle.stroke;
      _drawDashedLine(
        canvas,
        tentativeEdge!.start,
        tentativeEdge!.end,
        tentativePaint,
      );
    }
  }

  // REQ-UI-023 AC-003: writes the channel name at the midpoint of the edge.
  // The label sits on top of an opaque background fill (`tokens.colors.card`)
  // so it remains readable when the cubic curve crosses underneath it.
  static void _drawEdgeLabel(
    Canvas canvas,
    Offset start,
    Offset end,
    String label,
    Color textColor,
    Color backgroundColor,
  ) {
    final midpoint = Offset((start.dx + end.dx) / 2, (start.dy + end.dy) / 2);
    final textPainter = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          fontSize: AppTypeScale.caption.fontSize,
          color: textColor,
          fontWeight: FontWeight.w500,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final labelRect = Rect.fromCenter(
      center: midpoint,
      width: textPainter.width + 8,
      height: textPainter.height + 4,
    );
    final bgPaint = Paint()
      ..color = backgroundColor
      ..style = PaintingStyle.fill;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        labelRect,
        const Radius.circular(AppRadius.badge),
      ),
      bgPaint,
    );
    textPainter.paint(
      canvas,
      Offset(
        midpoint.dx - textPainter.width / 2,
        midpoint.dy - textPainter.height / 2,
      ),
    );
  }

  // Draws a dashed line by laying down 6-px dashes separated by 4-px gaps
  // along the segment from [start] to [end].
  static void _drawDashedLine(
    Canvas canvas,
    Offset start,
    Offset end,
    Paint paint,
  ) {
    const dashLength = 6.0;
    const gapLength = 4.0;
    final delta = end - start;
    final distance = delta.distance;
    if (distance == 0) return;
    final direction = delta / distance;
    var travelled = 0.0;
    while (travelled < distance) {
      final dashEnd = travelled + dashLength > distance
          ? distance
          : travelled + dashLength;
      canvas.drawLine(
        start + direction * travelled,
        start + direction * dashEnd,
        paint,
      );
      travelled = dashEnd + gapLength;
    }
  }

  // REQ-UI-023 AC-003: dashes a cubic Bezier curve by walking it in small
  // straight-line segments and alternating dash on / dash off. Used for the
  // `default` output edge so it stays in the same curve family as solid
  // edges while remaining visually distinct.
  static void _drawDashedCubic(
    Canvas canvas,
    Offset p0,
    Offset c1,
    Offset c2,
    Offset p3,
    Paint paint,
  ) {
    const dashLength = 6.0;
    const gapLength = 4.0;
    const samples = 60;
    var travelled = 0.0;
    var pen = p0;
    var penDown = true;
    var residual = 0.0;
    for (var i = 1; i <= samples; i++) {
      final t = i / samples;
      final point = _cubicPoint(p0, c1, c2, p3, t);
      final segment = (point - pen).distance;
      if (segment == 0) continue;
      var remaining = segment;
      var cursor = pen;
      final direction = (point - pen) / segment;
      while (remaining > 0) {
        final phaseLimit = penDown ? dashLength : gapLength;
        final step = remaining < (phaseLimit - residual)
            ? remaining
            : (phaseLimit - residual);
        final next = cursor + direction * step;
        if (penDown) {
          canvas.drawLine(cursor, next, paint);
        }
        cursor = next;
        remaining -= step;
        residual += step;
        if (residual >= phaseLimit) {
          residual = 0.0;
          penDown = !penDown;
        }
      }
      pen = point;
      travelled += segment;
    }
    // Silence unused-warning when distance is short enough that no full
    // dash phase completes; the [travelled] accumulator is retained for
    // future use (e.g., adaptive sampling).
    if (travelled.isNaN) return;
  }

  // Delegates to the top-level _cubicPointAt so the painter and the
  // hit-test helper in _EditorDagCanvasState share one implementation.
  static Offset _cubicPoint(
    Offset p0,
    Offset c1,
    Offset c2,
    Offset p3,
    double t,
  ) => _cubicPointAt(p0, c1, c2, p3, t);

  @override
  bool shouldRepaint(covariant _EditorEdgePainter old) => true;
}
