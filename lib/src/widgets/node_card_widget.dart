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

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../copy/copy_format.dart';
import '../copy/status_labels.dart';
import '../models/dag_snapshot.dart';
import '../models/editor_pipeline.dart';
import '../theme/app_tokens.dart';
import '../tooltips/app_tooltips.dart';
import 'canvas_node_focus.dart';
import 'focus_ring.dart';

// Discriminates the rendering surface so callers can produce the correct
// Line 3 content without duplicating the decision in multiple widgets.
enum NodeCardSurface { editor, monitor }

// Derives Line 2 content for an [EditorNode].
// Returns the resource alone, or the empty string when the node has no
// resource -- the kind label is already shown in the header (Amendment 1),
// so Line 2 does not repeat it.
String editorNodeLine2(EditorNode node) {
  final resource = switch (node.type) {
    DagNodeKind.script => node.script,
    // REQ-UI-037 AC-003: an inline-prompt agent has no contract to show, so
    // Line 2 carries a prompt excerpt instead. The card wraps it up to its
    // detail line cap and exposes the full prompt in a tooltip beyond that.
    // REQ-UI-139: a node of the removed type still names its file in `script`.
    DagNodeKind.agent when node.removedType != null => node.script,
    DagNodeKind.agent => node.contract ??
        _promptFileLine(node.promptFile) ??
        _inlinePromptExcerpt(node.prompt),
    DagNodeKind.agentRouter => node.contract,
    DagNodeKind.watch =>
      (node.condition?['type'] as String?) ?? node.condition?.keys.firstOrNull,
    DagNodeKind.pipeline => node.pipelineRef,
    DagNodeKind.start => node.runLane,
    DagNodeKind.fanOut =>
      node.fanOutOver != null ? 'over: ${node.fanOutOver}' : null,
    // merge carries no resource; other types fall back to null.
    _ => null,
  };
  return resource ?? '';
}

// REQ-UI-139: a file-sourced agent shows `prompt_file: <address>`.
String? _promptFileLine(String? promptFile) {
  if (promptFile == null || promptFile.trim().isEmpty) return null;
  return 'prompt_file: $promptFile';
}

// Flattens an inline prompt into a single-line `prompt: "..."` excerpt for
// Line 2. Multi-line prompts collapse to single spaces so the card
// detail line reads as one flowing sentence rather than the
// first physical line only. Returns null when the node has no prompt.
String? _inlinePromptExcerpt(String? prompt) {
  if (prompt == null) return null;
  final flattened = prompt.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (flattened.isEmpty) return null;
  return 'prompt: "$flattened"';
}

// Derives Line 3 config hint for an [EditorNode] on the editor surface.
// Returns empty string when no notable hint applies.
String editorNodeLine3(EditorNode node) {
  return switch (node.type) {
    DagNodeKind.agent when node.removedType != null =>
      'Replaced type: use an agent node with a prompt file',
    DagNodeKind.agent => node.model != null ? 'Model: ${node.model}' : '',
    DagNodeKind.script => () {
      if (node.interactive == true) return 'Interactive: ${yesNo(true)}';
      if (node.outputs != null && node.outputs!.mode != 'return_code') {
        return 'Routes by: ${node.outputs!.mode}';
      }
      return '';
    }(),
    DagNodeKind.fanOut =>
      node.fanOutPolicy != null ? 'Policy: ${node.fanOutPolicy}' : '',
    _ => '',
  };
}

// Derives Line 2 content for a [DagNode] on the monitor surface.
// Returns the server-populated [DagNode.resource] alone, or the empty
// string when absent -- the kind label is already shown in the header
// (Amendment 1), so Line 2 does not repeat it.
String monitorNodeLine2(DagNode node) {
  // An interactive node is a human gate: suppress the raw script body (e.g. the
  // `printf '{"prompt":…` source), which is implementation noise for a
  // human-facing gate — the prompt text itself is surfaced in the node detail /
  // thread pane. The person icons on the card remain the sole interactivity cue.
  if (node.interactive) {
    return '';
  }
  return node.resource ?? '';
}

// Derives Line 3 runtime status string for a [DagNode] on the monitor.
// Formats elapsed time to one decimal place; omits timing when unset.
String monitorNodeLine3(DagNode node) {
  final elapsed = node.elapsedSeconds;
  final timeStr = elapsed != null ? ' · ${elapsed.toStringAsFixed(1)}s' : '';
  // REQ-UI-098 AC-001: reuse the shared status word (lower-cased) so Line 3
  // never disagrees with the status badge, which renders `nodeStateLabel`
  // directly (see dag_node_widget.dart).
  final label = nodeStateLabel(node.state).toLowerCase();
  final base = switch (node.state) {
    DagNodeState.running => '$label$timeStr',
    DagNodeState.completed => '$label$timeStr',
    DagNodeState.failed => () {
      final codeStr = node.exitCode != null ? ' · exit ${node.exitCode}' : '';
      return '$label$codeStr$timeStr';
    }(),
    DagNodeState.cancelled => '$label$timeStr',
    // REQ-UI-114: the Agent Watchdog attempt counter shows on the card's own
    // watchdog marker, not in Line 3, so it never reads as the retry suffix.
    DagNodeState.recovering => '$label$timeStr',
    DagNodeState.idle ||
    DagNodeState.hitlNeeded ||
    DagNodeState.paused ||
    // REQ-UI-058 bug-009: an un-taken branch on a finished run.
    DagNodeState.skipped ||
    // REQ-PIPELINE-112: a run-level state; no node card carries it.
    DagNodeState.incomplete => label,
  };
  return '$base${monitorAttemptSuffix(node)}';
}

// REQ-EXTENSION-026 AC-001: "attempt N of M" suffix appended to Line 3 for a
// node that declares a `retry:` block, so a retried node stays as observable
// in the monitor as the unrolled nodes it replaced — one card, but its
// current attempt out of the declared ceiling is always visible rather than
// silently showing only the latest attempt. Empty (no suffix) for a node
// with no attempt/ceiling info, which includes every non-retried node.
String monitorAttemptSuffix(DagNode node) {
  final attempt = node.attempt;
  final maxRetries = node.maxRetries;
  if (attempt == null || maxRetries == null) return '';
  // The ceiling counts ADDITIONAL attempts (see [DagNode.maxRetries]), so the
  // total a node may make -- and the denominator a reader expects next to a
  // 1-based attempt number -- is one more than the declared retry count.
  final totalAttempts = maxRetries + 1;
  return ' · attempt $attempt of $totalAttempts';
}

// Derives Line 3 for watch nodes on the monitor (armed / firing).
// Returns null to fall through to the generic status when the node is
// not a watch node.
String? monitorWatchLine3(DagNode node) {
  if (node.kind != DagNodeKind.watch) return null;
  return switch (node.state) {
    DagNodeState.idle => 'armed',
    DagNodeState.running => 'firing',
    _ => null,
  };
}

// Layout metrics and text styles shared by [NodeCardWidget] and every canvas
// that has to know a card's height before it is laid out (the monitor's
// CanvasDagRenderer and the editor canvas both need node rects up front for
// edge anchors, hit testing and level spacing).
//
// [measureHeight] and the widget read the same constants and styles, so the
// predicted height and the rendered height cannot drift apart; a widget test
// pins the two together.
class NodeCardLayout {
  const NodeCardLayout._();

  // Default card width on both the monitor and the editor canvas.
  static const double defaultWidth = 260;

  static const double horizontalPadding = AppSpacing.md;
  // The kind outline is painted as a foreground decoration over the content
  // box, so the vertical padding includes it to keep text clear of the stroke.
  static const double verticalPadding =
      AppSpacing.sm + NodeCardWidget.kindOutlineWidth;
  // Header row: kind chip, kind label and the trailing status badge.
  static const double headerHeight = 20;
  static const double headerGap = AppSpacing.sm;
  static const double lineGap = AppSpacing.xs;

  static const int titleMaxLines = 2;
  static const int detailMaxLines = 3;
  static const int statusMaxLines = 2;

  // Explicit line heights make the measured height independent of each
  // font's own ascent/descent metrics.
  static final TextStyle titleStyle = AppTypeScale.body.copyWith(
    fontWeight: FontWeight.w600,
    height: 1.3,
  );
  static final TextStyle kindLabelStyle = AppTypeScale.identifier.copyWith(
    height: 1.2,
  );
  static final TextStyle detailStyle = AppTypeScale.identifier.copyWith(
    height: 1.4,
  );
  static final TextStyle statusStyle = AppTypeScale.identifier.copyWith(
    height: 1.4,
  );

  // Predicted rendered height of a card of [width] carrying these lines, in
  // the ambient text style and text scaler of [context]. Rounded up to a
  // whole pixel so a slot sized from it never clips a sub-pixel remainder.
  static double measureHeight(
    BuildContext context, {
    required double width,
    required String line1,
    required String line2,
    required String line3,
  }) {
    final textWidth = width - 2 * horizontalPadding;
    var height =
        2 * verticalPadding +
        headerHeight +
        headerGap +
        textHeight(context, line1, titleStyle, titleMaxLines, textWidth);
    if (line2.isNotEmpty) {
      height +=
          lineGap +
          textHeight(context, line2, detailStyle, detailMaxLines, textWidth);
    }
    if (line3.isNotEmpty) {
      height +=
          lineGap +
          textHeight(context, line3, statusStyle, statusMaxLines, textWidth);
    }
    return height.ceilToDouble();
  }

  // Height of [text] laid out the way a [Text] widget with [style] and
  // [maxLines] lays it out in [context].
  static double textHeight(
    BuildContext context,
    String text,
    TextStyle style,
    int maxLines,
    double maxWidth,
  ) {
    final painter = _painter(context, text, style, maxLines)
      ..layout(maxWidth: maxWidth);
    final height = painter.height;
    painter.dispose();
    return height;
  }

  // True when [text] needs more than [maxLines] lines at [maxWidth].
  static bool exceedsMaxLines(
    BuildContext context,
    String text,
    TextStyle style,
    int maxLines,
    double maxWidth,
  ) {
    final painter = _painter(context, text, style, maxLines)
      ..layout(maxWidth: maxWidth);
    final exceeded = painter.didExceedMaxLines;
    painter.dispose();
    return exceeded;
  }

  static TextPainter _painter(
    BuildContext context,
    String text,
    TextStyle style,
    int maxLines,
  ) {
    final defaultTextStyle = DefaultTextStyle.of(context);
    return TextPainter(
      text: TextSpan(text: text, style: defaultTextStyle.style.merge(style)),
      textDirection: TextDirection.ltr,
      maxLines: maxLines,
      ellipsis: '…',
      textScaler: MediaQuery.textScalerOf(context),
      textHeightBehavior:
          defaultTextStyle.textHeightBehavior ??
          DefaultTextHeightBehavior.maybeOf(context),
    );
  }
}

// Shared node card used by both the pipeline editor canvas and the run
// monitor (REQ-UI-090 option I layout):
//
// Header  -- kind chip and kind label in the kind colour; an optional
//            trailing widget (the monitor's status badge) pinned top-right.
// Line 1  -- node title, semibold, wrapping to at most two lines.
// Line 2  -- the resource detail line, mono in textMuted, omitted when the
//            node has no resource. Script paths, commands and resources
//            wrap onto new lines instead of being truncated.
// Line 3  -- surface-specific status/hint, mono in textFaint; hidden when
//            empty.
//
// Details are capped at [NodeCardLayout.detailMaxLines] /
// [NodeCardLayout.statusMaxLines]; only text beyond that cap is ellipsized,
// and only then does a tooltip (with copy-to-clipboard) expose the full
// string. The card grows to fit its content -- see [NodeCardLayout].
class NodeCardWidget extends StatelessWidget {
  const NodeCardWidget({
    super.key,
    required this.line1,
    required this.line2,
    required this.line3,
    required this.accentColor,
    this.kindLabel = '',
    this.headerTrailing,
    this.isSelected = false,
    this.leadingIcon,
    this.leadingIconColor,
    this.leadingIconTooltip,
    this.leadingIconKey,
    this.onDelete,
    this.deleteKey,
    this.nodeId,
  });

  final String line1;
  final String line2;
  final String line3;
  // The node kind's identity colour: the 2px outline, the solid icon chip and
  // the header kind label. Status never paints the card -- it is carried only
  // by the caller's status badge.
  final Color accentColor;
  // Kind name shown beside the chip in the header (e.g. "script").
  final String kindLabel;
  // Optional widget pinned to the header's right edge (the status badge).
  final Widget? headerTrailing;
  final bool isSelected;
  // Optional kind icon rendered in the header chip.
  final IconData? leadingIcon;
  final Color? leadingIconColor;
  // REQ-UI-055 AC-004: explains what the kind icon means (e.g. distinguishes
  // an LLM-backed `agent` node from a deterministic `script`).
  // Wraps the icon in a Tooltip only when provided.
  final String? leadingIconTooltip;
  // Optional key for the glyph inside the kind chip, so the monitor can keep
  // its addressable per-node kind-icon key.
  final Key? leadingIconKey;
  // Optional delete affordance; when set a × button sits at the header's
  // right edge.
  final VoidCallback? onDelete;
  final Key? deleteKey;
  // REQ-UI-059: when set, tags the line Texts with `line1Key(nodeId)` etc. so
  // a driver can read the rendered node label back by widget key.
  final String? nodeId;

  // Semantic keys used by widget and integration tests.
  static Key line1Key(String nodeId) => Key('node-card-line1-$nodeId');
  static Key line2Key(String nodeId) => Key('node-card-line2-$nodeId');
  static Key line3Key(String nodeId) => Key('node-card-line3-$nodeId');
  static Key tooltipKey(String nodeId) => Key('node-card-tooltip-$nodeId');
  static Key kindChipKey(String nodeId) => Key('node-card-kind-chip-$nodeId');
  static Key selectionRingKey(String nodeId) =>
      Key('node-card-selection-ring-$nodeId');

  // Width of the kind outline; fixed so selection never shifts content.
  static const double kindOutlineWidth = 2.0;

  // Room reserved at the header's right edge for the × overlay.
  static const double _deleteReserve = 16.0;

  // A solid chip in the kind colour carrying the kind glyph in the card
  // colour, so the glyph reads as a cut-out of the chip.
  Widget _leadingIconWidget(Color cardColor) {
    final chip = Container(
      key: nodeId != null ? kindChipKey(nodeId!) : null,
      width: 16,
      height: 16,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: leadingIconColor ?? accentColor,
        borderRadius: BorderRadius.circular(AppRadius.badge),
      ),
      child: Icon(leadingIcon, key: leadingIconKey, size: 11, color: cardColor),
    );
    final tooltip = leadingIconTooltip;
    return tooltip == null || tooltip.isEmpty
        ? chip
        : Tooltip(message: tooltip, child: chip);
  }

  Widget _header(AppTokens tokens) {
    return SizedBox(
      height: NodeCardLayout.headerHeight,
      child: Row(
        children: [
          if (leadingIcon != null) ...[
            _leadingIconWidget(tokens.colors.card),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: kindLabel.isEmpty
                ? const SizedBox.shrink()
                : Text(
                    kindLabel,
                    style: NodeCardLayout.kindLabelStyle.copyWith(
                      color: accentColor,
                    ),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
          ),
          if (headerTrailing != null) ...[
            const SizedBox(width: AppSpacing.xs),
            headerTrailing!,
          ],
          if (onDelete != null) const SizedBox(width: _deleteReserve),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    // The card shrink-wraps its content. A parent that needs a taller card
    // (the editor sizing a card to its measured height) passes a minimum
    // height constraint, which the body fills.
    return Stack(
      clipBehavior: Clip.none,
      children: [
        // Selection ring: warm-sand accent, 2px outside the kind outline.
        if (isSelected)
          Positioned(
            left: -4,
            top: -4,
            right: -4,
            bottom: -4,
            child: IgnorePointer(
              child: Container(
                key: nodeId != null ? selectionRingKey(nodeId!) : null,
                decoration: BoxDecoration(
                  // accent: selected node outline
                  border: Border.all(color: tokens.colors.accent, width: 2),
                  borderRadius: BorderRadius.circular(AppRadius.phoneCard),
                ),
              ),
            ),
          ),
        // Card body: neutral background, 2px kind outline, content.
        Container(
          clipBehavior: Clip.antiAlias,
          // The outline paints as a foreground decoration so the
          // card-coloured content can never paint over it at the edges
          // and rounded corners.
          foregroundDecoration: BoxDecoration(
            border: Border.all(color: accentColor, width: kindOutlineWidth),
            borderRadius: BorderRadius.circular(AppRadius.card),
          ),
          decoration: BoxDecoration(
            color: tokens.colors.card,
            borderRadius: BorderRadius.circular(AppRadius.card),
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: NodeCardLayout.horizontalPadding,
            vertical: NodeCardLayout.verticalPadding,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              _header(tokens),
              const SizedBox(height: NodeCardLayout.headerGap),
              Text(
                line1,
                key: nodeId != null ? line1Key(nodeId!) : null,
                style: NodeCardLayout.titleStyle.copyWith(
                  color: tokens.colors.text,
                ),
                overflow: TextOverflow.ellipsis,
                maxLines: NodeCardLayout.titleMaxLines,
              ),
              if (line2.isNotEmpty) ...[
                const SizedBox(height: NodeCardLayout.lineGap),
                _CappedDetailLine(
                  text: line2,
                  textKey: nodeId != null ? line2Key(nodeId!) : null,
                  style: NodeCardLayout.detailStyle.copyWith(
                    color: tokens.colors.textMuted,
                  ),
                  maxLines: NodeCardLayout.detailMaxLines,
                ),
              ],
              if (line3.isNotEmpty) ...[
                const SizedBox(height: NodeCardLayout.lineGap),
                _CappedDetailLine(
                  text: line3,
                  textKey: nodeId != null ? line3Key(nodeId!) : null,
                  style: NodeCardLayout.statusStyle.copyWith(
                    color: tokens.colors.textFaint,
                  ),
                  maxLines: NodeCardLayout.statusMaxLines,
                ),
              ],
            ],
          ),
        ),
        // Delete button -- the 13 px glyph centred in the header's reserved
        // right edge, inside a hit box of at least CanvasHitBox.minimum
        // (REQ-UI-097 AC-009).
        if (onDelete != null)
          Positioned(
            right:
                NodeCardLayout.horizontalPadding -
                2 -
                (CanvasHitBox.minimum - 13) / 2,
            top:
                NodeCardLayout.verticalPadding +
                (NodeCardLayout.headerHeight - CanvasHitBox.minimum) / 2,
            child: Tooltip(
              message: AppTooltips.editor.deleteNode,
              child: Semantics(
                button: true,
                label: AppTooltips.editor.deleteNode,
                excludeSemantics: true,
                child: FocusRing(
                  borderRadius: AppRadius.controlRadius,
                  child: InkWell(
                    key: deleteKey,
                    onTap: onDelete,
                    borderRadius: AppRadius.controlRadius,
                    child: SizedBox(
                      width: CanvasHitBox.minimum,
                      height: CanvasHitBox.minimum,
                      child: Center(
                        child: Icon(
                          Icons.close,
                          size: 13,
                          color: tokens.colors.textFaint,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// A detail line that wraps up to [maxLines] lines. Only when the text needs
// more than that is it ellipsized and wrapped in a tooltip (hover on desktop,
// long-press on touch) showing the full string with a copy action.
class _CappedDetailLine extends StatelessWidget {
  const _CappedDetailLine({
    required this.text,
    required this.textKey,
    required this.style,
    required this.maxLines,
  });

  final String text;
  final Key? textKey;
  final TextStyle style;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final line = Text(
          text,
          key: textKey,
          style: style,
          overflow: TextOverflow.ellipsis,
          maxLines: maxLines,
        );
        final exceeded =
            constraints.hasBoundedWidth &&
            NodeCardLayout.exceedsMaxLines(
              context,
              text,
              style,
              maxLines,
              constraints.maxWidth,
            );
        if (!exceeded) return line;
        return Tooltip(
          richMessage: WidgetSpan(child: _TooltipContent(text: text)),
          waitDuration: const Duration(milliseconds: 600),
          child: line,
        );
      },
    );
  }
}

// Content rendered inside the tooltip: full text + copy-to-clipboard button.
class _TooltipContent extends StatelessWidget {
  const _TooltipContent({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    // Flutter's own Tooltip decoration is brightness-inverted rather than
    // following AppColorRamp's surface/text pairing, so no ramp token names
    // this surface's text colour correctly in both themes. The ambient
    // `DefaultTextStyle` the Tooltip box installs already resolves to the
    // correct inverted colour per brightness; reading it here (rather than
    // hard-coding Colors.white, which rendered invisible white-on-white in
    // the dark theme) keeps this content legible in both themes.
    final tooltipTextColor = DefaultTextStyle.of(context).style.color;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              text,
              style: AppTypeScale.label.copyWith(color: tooltipTextColor),
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: () => Clipboard.setData(ClipboardData(text: text)),
            child: Icon(Icons.copy, size: 14, color: tooltipTextColor),
          ),
        ],
      ),
    );
  }
}
