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
// REQ-UI-131: what the run monitor draws besides node cards -- a group, a
// marker for folded skipped nodes, and the control that shows them again.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../copy/dag_view_labels.dart';
import '../copy/status_labels.dart';
import '../models/dag_snapshot.dart';
import '../models/dag_view.dart';
import '../theme/app_tokens.dart';
import '../tooltips/app_tooltips.dart';
import 'canvas_node_focus.dart';
import 'focus_ring.dart';
import 'node_card_widget.dart';
import 'node_state_badge.dart';

/// A group: one card while closed, the header of its frame while open. Both
/// are this one widget, so the keyboard focus stays on a group that is opened
/// or closed.
class DagGroupWidget extends StatelessWidget {
  const DagGroupWidget({
    super.key,
    required this.group,
    this.isSelected = false,
    this.onToggle,
    this.focusOrder = 0,
    this.onFocused,
  });

  final DagViewGroup group;

  /// True for a closed group that holds the selected node.
  final bool isSelected;
  final VoidCallback? onToggle;
  final double focusOrder;
  final VoidCallback? onFocused;

  static Key groupKey(String name) => Key('dag-group-$name');
  static Key frameKey(String name) => Key('dag-group-frame-$name');
  static Key foldedOutsideKey(String name) => Key('dag-group-folded-$name');

  static const double _headerPadding = AppSpacing.md;

  /// Predicted height of [group] drawn at [width]: its card, or the header of
  /// its frame. The header's text keeps to [width] in a wider frame.
  static double measureHeight(
    BuildContext context,
    DagViewGroup group, {
    required double width,
  }) {
    final counts = stateCountsLabel(group.counts);
    if (!group.isOpen) {
      return NodeCardLayout.measureHeight(
        context,
        width: width,
        line1: group.name,
        line2: counts,
        line3: '',
      );
    }
    final textWidth = width - 2 * _headerPadding;
    double detailHeight(String text) =>
        NodeCardLayout.lineGap +
        NodeCardLayout.textHeight(
          context,
          text,
          NodeCardLayout.detailStyle,
          NodeCardLayout.detailMaxLines,
          textWidth,
        );
    final titleHeight = NodeCardLayout.textHeight(
      context,
      group.name,
      NodeCardLayout.titleStyle,
      1,
      textWidth,
    );
    final height =
        2 * _headerPadding +
        math.max(NodeCardLayout.headerHeight, titleHeight) +
        detailHeight(counts) +
        (group.isFoldedOutside ? detailHeight(foldedOutsideLabel) : 0);
    return height.ceilToDouble();
  }

  @override
  Widget build(BuildContext context) {
    final counts = stateCountsLabel(group.counts);
    return CanvasNodeFocusable(
      semanticLabel: [
        CanvasNodeFocusable.composeLabel(
          name: group.name,
          kindLabel: groupKindLabel,
          stateLabel: nodeStateLabel(group.status),
        ),
        counts,
        if (group.isFoldedOutside) foldedOutsideLabel,
      ].join(', '),
      selected: isSelected,
      expanded: group.isOpen,
      focusOrder: focusOrder,
      onActivate: onToggle,
      onFocused: onFocused,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onToggle,
        child: group.isOpen
            ? _header(context, counts)
            : NodeCardWidget(
                line1: group.name,
                line2: counts,
                line3: '',
                accentColor: context.tokens.colors.textMuted,
                kindLabel: groupKindLabel,
                headerTrailing: NodeStateBadge(state: group.status),
                isSelected: isSelected,
                leadingIcon: Icons.chevron_right,
                leadingIconTooltip: AppTooltips.canvas.openGroup,
              ),
      ),
    );
  }

  Widget _header(BuildContext context, String counts) {
    final colors = context.tokens.colors;
    final detailStyle = NodeCardLayout.detailStyle.copyWith(
      color: colors.textMuted,
    );
    Widget detail(String text, {Key? key}) => Padding(
      padding: const EdgeInsets.only(top: NodeCardLayout.lineGap),
      child: Text(
        text,
        key: key,
        style: detailStyle,
        maxLines: NodeCardLayout.detailMaxLines,
        overflow: TextOverflow.ellipsis,
      ),
    );
    final corners = group.isFoldedOutside
        ? AppRadius.cardRadius
        : const BorderRadius.vertical(top: Radius.circular(AppRadius.card));
    return Container(
      alignment: Alignment.topLeft,
      padding: const EdgeInsets.all(_headerPadding),
      // Opaque, so an edge into the group passes behind the text. It covers the
      // top of the frame, so it draws that part of the outline itself.
      decoration: BoxDecoration(color: colors.surface, borderRadius: corners),
      foregroundDecoration: BoxDecoration(
        border: Border.all(color: colors.lineStrong),
        borderRadius: corners,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: DagGroupFrame.minimumWidth - 2 * _headerPadding,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Tooltip(
                  message: AppTooltips.canvas.closeGroup,
                  child: Icon(
                    Icons.expand_more,
                    size: AppIconSize.row,
                    color: colors.textMuted,
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    group.name,
                    style: NodeCardLayout.titleStyle.copyWith(
                      color: colors.text,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                NodeStateBadge(state: group.status),
              ],
            ),
            detail(counts),
            if (group.isFoldedOutside)
              detail(foldedOutsideLabel, key: foldedOutsideKey(group.name)),
          ],
        ),
      ),
    );
  }
}

/// The box around an open group, behind its header and its items.
class DagGroupFrame extends StatelessWidget {
  const DagGroupFrame({super.key});

  /// Distance from the frame to the items inside it. Wide enough for the
  /// retry edges that run between the items and the frame.
  static const double padding = AppSpacing.xxl;

  /// The width of a frame around a single card.
  static const double minimumWidth = NodeCardLayout.defaultWidth + 2 * padding;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.cardRadius,
      ),
      foregroundDecoration: BoxDecoration(
        border: Border.all(color: colors.lineStrong),
        borderRadius: AppRadius.cardRadius,
      ),
    );
  }
}

/// A set of connected skipped nodes, folded into their count. It takes the
/// focus so its count can be read, but has no action of its own.
class DagSkippedMarkerWidget extends StatelessWidget {
  const DagSkippedMarkerWidget({
    super.key,
    required this.marker,
    this.isSelected = false,
    this.focusOrder = 0,
    this.onFocused,
  });

  final DagViewSkippedMarker marker;

  /// True when the selected node is folded into this marker.
  final bool isSelected;
  final double focusOrder;
  final VoidCallback? onFocused;

  /// The key of the marker that starts with [nodeId].
  static Key markerKey(String nodeId) => Key('dag-skipped-$nodeId');

  static const double _padding = AppSpacing.sm;

  static double measureHeight(
    BuildContext context,
    DagViewSkippedMarker marker, {
    required double width,
  }) {
    final textHeight = NodeCardLayout.textHeight(
      context,
      skippedMarkerLabel(marker.count),
      NodeCardLayout.detailStyle,
      1,
      width,
    );
    return (2 * _padding + math.max(AppIconSize.row, textHeight))
        .ceilToDouble();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final label = skippedMarkerLabel(marker.count);
    return CanvasNodeFocusable(
      semanticLabel: label,
      selected: isSelected,
      focusable: true,
      focusOrder: focusOrder,
      onFocused: onFocused,
      child: Container(
        padding: const EdgeInsets.all(_padding),
        decoration: BoxDecoration(
          color: tokens.colors.surface,
          borderRadius: AppRadius.cardRadius,
        ),
        foregroundDecoration: BoxDecoration(
          border: isSelected
              ? Border.all(
                  // accent: the selected node is folded in here
                  color: tokens.colors.accent,
                  width: AppStroke.nodeOutline,
                )
              : Border.all(color: tokens.colors.lineStrong),
          borderRadius: AppRadius.cardRadius,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              tokens.status.iconForState(DagNodeState.skipped),
              size: AppIconSize.row,
              color: tokens.colors.textMuted,
            ),
            const SizedBox(width: AppSpacing.sm),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: NodeCardLayout.detailStyle.copyWith(
                  color: tokens.colors.textMuted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Switches between folding the skipped nodes and drawing each of them.
class ShowSkippedControl extends StatelessWidget {
  const ShowSkippedControl({
    super.key = controlKey,
    required this.skippedCount,
    required this.showSkipped,
    required this.onChanged,
  });

  final int skippedCount;
  final bool showSkipped;
  final ValueChanged<bool> onChanged;

  static const controlKey = Key('dag-show-skipped');

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    void toggle() => onChanged(!showSkipped);
    return Semantics(
      container: true,
      button: true,
      toggled: showSkipped,
      label: AppTooltips.canvas.showSkippedNodes,
      value: '$skippedCount skipped',
      excludeSemantics: true,
      onTap: toggle,
      child: Material(
        color: colors.surface,
        elevation: 2,
        borderRadius: AppRadius.controlRadius,
        child: Tooltip(
          message: showSkipped
              ? AppTooltips.canvas.foldSkippedNodes
              : AppTooltips.canvas.showSkippedNodes,
          child: FocusRing(
            borderRadius: AppRadius.controlRadius,
            child: InkWell(
              onTap: toggle,
              borderRadius: AppRadius.controlRadius,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: CanvasHitBox.minimum,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        showSkipped
                            ? Icons.visibility_off_outlined
                            : Icons.visibility,
                        size: AppIconSize.row,
                        color: colors.text,
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Text(
                        '${showSkipped ? 'Fold' : 'Show'} '
                        '$skippedCount skipped',
                        style: AppTypeScale.label.copyWith(color: colors.text),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
