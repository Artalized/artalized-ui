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

import '../copy/node_kind_labels.dart';
import '../copy/status_labels.dart';
import '../models/dag_snapshot.dart';
import '../models/incident.dart';
import '../run_fix/run_fix_scope.dart';
import '../theme/app_tokens.dart';
import '../theme/status_text.dart';
import '../tooltips/app_tooltips.dart';
import 'audit_verdict_badge.dart';
import 'canvas_node_focus.dart';
import 'node_card_widget.dart';
import 'node_state_badge.dart';

// Standalone presentation widget for a single DAG node.
// Colour-codes the node via the shared REQ-UI-081 token module: the kind
// icon/accent through `NodeKindPalette.forKind` and the state badge through
// `StatusPalette.forState` / `.iconForState` — the same palettes
// `editor_dag_canvas.dart` and `pipeline_overview_screen.dart` resolve
// through, so a given kind or run state renders identically everywhere.
class DagNodeWidget extends StatelessWidget {
  const DagNodeWidget({
    super.key,
    required this.node,
    this.isSelected = false,
    this.onTap,
    this.hasUnreadChat = false,
    this.recoveredByWatchdog = false,
    this.watchdogAttemptedRecovery = false,
    this.watchdogNotAttempted,
    this.focusOrder = 0,
    this.onFocused,
  });

  final DagNode node;
  final bool isSelected;
  final VoidCallback? onTap;
  // True when the current user has at least one unread message in this node's
  // chat thread. Renders a small chat badge on the top-left corner (AC-001).
  final bool hasUnreadChat;
  // REQ-UI-078 AC-001: true when this (completed) node's output was recovered
  // by the Agent Watchdog. Renders a distinct top-right badge so a recovered
  // node reads differently from an ordinary completed one at a glance.
  final bool recoveredByWatchdog;
  // REQ-UI-078 AC-003: true when this (failed) node's correlated incident
  // carries a genuine Agent Watchdog recovery attempt. Renders a distinct
  // top-right badge so the failure reads differently from an ordinary
  // unhandled failure at a glance. Mutually exclusive with
  // [recoveredByWatchdog] in practice (a node is either completed-and-
  // recovered or failed-and-attempted, never both).
  final bool watchdogAttemptedRecovery;
  // REQ-UI-115 AC-002: why an enabled Agent Watchdog did not attempt to
  // recover this (failed) node. Renders a marker naming the reason beside the
  // card; never set together with [watchdogAttemptedRecovery].
  final WatchdogNotAttempted? watchdogNotAttempted;
  // REQ-UI-097 AC-001: this node's place in the keyboard (Tab) order -- the
  // renderer passes the laid-out DAG order -- and the hook that lets the
  // canvas scroll the node into view when it takes focus.
  final double focusOrder;
  final VoidCallback? onFocused;

  // Semantic keys used by widget and integration tests.
  static Key nodeKey(String nodeId) => Key('dag-node-$nodeId');
  static Key hitlBadgeKey(String nodeId) => Key('dag-node-hitl-badge-$nodeId');
  // REQ-UI-138: the worst deep audit verdict for this node's definition.
  static Key auditBadgeKey(String nodeId) =>
      Key('dag-node-audit-badge-$nodeId');
  // REQ-UI-113: the sub-run urgency roll-up badge on a pipeline node.
  static Key urgencyBadgeKey(String nodeId) =>
      Key('dag-node-urgency-badge-$nodeId');
  // REQ-UI-116: the Agent Watchdog repair run marker on a failed node.
  static Key repairRunBadgeKey(String nodeId) =>
      Key('dag-node-repair-run-badge-$nodeId');
  // REQ-UI-040: unread chat badge on the node card.
  static Key chatBadgeKey(String nodeId) => Key('dag-node-chat-badge-$nodeId');
  // Per-kind cue used to verify FB-009 visuals in widget tests.
  static Key kindIconKey(String nodeId) => Key('dag-node-kind-icon-$nodeId');
  static Key stateBadgeKey(String nodeId) =>
      Key('dag-node-state-badge-$nodeId');
  // REQ-UI-078: recovered / watchdog-attempted-failure corner badges.
  static Key recoveredBadgeKey(String nodeId) =>
      Key('dag-node-recovered-badge-$nodeId');
  static Key watchdogAttemptedBadgeKey(String nodeId) =>
      Key('dag-node-watchdog-attempted-badge-$nodeId');
  // REQ-UI-115: the "recovery not attempted: <reason>" marker on a failed node.
  static Key watchdogNotAttemptedMarkerKey(String nodeId) =>
      Key('dag-node-watchdog-not-attempted-$nodeId');
  // REQ-UI-114: the "attempt N of M" marker on a node under Agent Watchdog
  // recovery.
  static Key watchdogRecoveringMarkerKey(String nodeId) =>
      Key('dag-node-watchdog-recovering-$nodeId');
  // REQ-PIPELINE-076: compact per-node usage caption beside the card.
  static Key usageCaptionKey(String nodeId) => Key('dag-node-usage-$nodeId');
  // REQ-PIPELINE-082 AC-004: "xN" invocation-count badge beside the caption.
  static Key invocationBadgeKey(String nodeId) =>
      Key('dag-node-invocation-badge-$nodeId');

  // An `interactive: true` node (REQ-PIPELINE-027) is a human-in-the-loop gate
  // regardless of its underlying `script`/`agent` type, so it renders with the
  // HITL affordance (person_pin icon, hitl kind colour, "HITL" tooltip)
  // rather than as an indistinguishable plain script (bug-013).
  // REQ-PIPELINE-076: total tokens + served model as a short caption, or
  // null when there is nothing to show (no figure reported and no model).
  // Never renders "0 tokens" — the caption is entirely absent instead.
  static String? _usageCaption(DagNode node) {
    final usage = node.usage;
    final servedModel = node.servedModel;
    if (!usage.hasAnyFigure && servedModel == null) {
      return null;
    }
    final tokens =
        (usage.inputTokens ?? 0) +
        (usage.outputTokens ?? 0) +
        (usage.cacheCreationTokens ?? 0) +
        (usage.cacheReadTokens ?? 0) +
        (usage.thinkingTokens ?? 0);
    final tokenPart = usage.hasAnyFigure ? '$tokens tok' : '';
    final modelPart = servedModel ?? '';
    if (tokenPart.isNotEmpty && modelPart.isNotEmpty) {
      return '$tokenPart · $modelPart';
    }
    return tokenPart.isNotEmpty ? tokenPart : modelPart;
  }

  DagNodeKind get _effectiveKind =>
      node.interactive ? DagNodeKind.hitl : node.kind;

  // The monitor card's three lines for [node], shared by [build] and
  // [measureCardHeight] so the laid-out and predicted content agree.
  static ({String line1, String line2, String line3}) cardLines(DagNode node) {
    return (
      line1: node.label,
      // REQ-UI-035: Line 2 uses the server-populated resource field.
      line2: monitorNodeLine2(node),
      // AC-007: watch nodes with idle/running state get armed/firing labels.
      line3: monitorWatchLine3(node) ?? monitorNodeLine3(node),
    );
  }

  // Predicted rendered card height for [node] at [width] (see
  // [NodeCardLayout.measureHeight]); CanvasDagRenderer sizes level slots and
  // anchors edges from it.
  static double measureCardHeight(
    BuildContext context,
    DagNode node, {
    required double width,
  }) {
    final lines = cardLines(node);
    return NodeCardLayout.measureHeight(
      context,
      width: width,
      line1: lines.line1,
      line2: lines.line2,
      line3: lines.line3,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final effectiveKind = _effectiveKind;
    final accentColor = tokens.kind.forKind(effectiveKind);
    final lines = cardLines(node);

    // REQ-UI-058 bug-009: dim an un-taken branch's card so it reads as
    // intentionally skipped on a finished run, distinct from a live/pending
    // node. The tap target is preserved so its (read-only) detail still opens.
    final isSkipped = node.state == DagNodeState.skipped;

    // idle is deliberately badge-less: an unstarted node should not carry a
    // badge.
    final badge = node.state == DagNodeState.idle
        ? null
        : NodeStateBadge(state: node.state, iconKey: stateBadgeKey(node.id));
    final headerTrailing = node.requiresHitl || badge != null
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (node.requiresHitl)
                Tooltip(
                  message: AppTooltips.canvas.humanInputRequired,
                  child: Icon(
                    Icons.person_pin,
                    key: hitlBadgeKey(node.id),
                    color: tokens.status.waitingForHuman,
                    size: 16,
                  ),
                ),
              if (node.requiresHitl && badge != null)
                const SizedBox(width: AppSpacing.xs),
              ?badge,
            ],
          )
        : null;

    final offersFix =
        node.state == DagNodeState.failed &&
        (RunFixScope.maybeOf(context)?.offers(nodeId: node.id) ?? false);

    return CanvasNodeFocusable(
      // Keeps the button under the card reachable by a screen reader.
      excludeChildSemantics: !offersFix,
      semanticLabel: CanvasNodeFocusable.composeLabel(
        name: node.label,
        kindLabel: nodeKindLabel(node.kind, interactive: node.interactive),
        stateLabel: nodeStateLabel(node.state),
      ),
      selected: isSelected,
      focusOrder: focusOrder,
      onActivate: onTap,
      onFocused: onFocused,
      child: GestureDetector(
        onTap: onTap,
        child: Opacity(
          opacity: isSkipped ? 0.5 : 1.0,
          // Align passes loosened constraints down, so the Column shrink-wraps
          // the card and corner-pinned badges land on the card's own corners
          // even when a parent hands this widget a taller slot.
          child: Align(
            alignment: Alignment.topLeft,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: NodeCardWidget(
                        line1: lines.line1,
                        line2: lines.line2,
                        line3: lines.line3,
                        accentColor: accentColor,
                        // REQ-UI-098 AC-002 bug: `effectiveKind` collapses onto
                        // `DagNodeKind.hitl` for accent-colour purposes only;
                        // feeding it into the label rendered "Human input" for an
                        // interactive agent/script node, never "Interactive
                        // agent"/"Interactive script". The label must come from
                        // the node's own real kind.
                        kindLabel: nodeKindLabel(
                          node.kind,
                          interactive: node.interactive,
                        ),
                        headerTrailing: headerTrailing,
                        isSelected: isSelected,
                        // Kind cue (FB-009): the kind glyph in a solid chip of the
                        // kind colour, inside the card header.
                        leadingIcon: _iconForKind(effectiveKind),
                        leadingIconKey: kindIconKey(node.id),
                        // bug-005: the tooltip must match the card's own kind
                        // label above, which comes from `node.kind` +
                        // `node.interactive` (never the accent-only
                        // `effectiveKind`) so an interactive node's tooltip always
                        // starts with "Interactive agent"/"Interactive script".
                        leadingIconTooltip: AppTooltips.canvas.kindTooltip(
                          node.kind,
                          interactive: node.interactive,
                        ),
                        // REQ-UI-059: line keys make the rendered label readable
                        // back by widget key for payload-fidelity verification.
                        nodeId: node.id,
                      ),
                    ),
                    // REQ-UI-040: unread chat badge pinned to the top-left corner.
                    // AC-004: this is informational (an unread-message indicator),
                    // not a selection or focus affordance, so it reads in textMuted
                    // rather than the accent.
                    if (hasUnreadChat)
                      Positioned(
                        top: -4,
                        left: -4,
                        child: Icon(
                          Icons.chat_bubble_outline,
                          key: DagNodeWidget.chatBadgeKey(node.id),
                          color: tokens.colors.textMuted,
                          size: 16,
                        ),
                      ),
                    // REQ-UI-138: the worst deep audit verdict for the node's
                    // current definition, pinned to the bottom-left corner (the
                    // other three corners are taken). Absent for a node no
                    // deep audit judged.
                    if (node.auditBadgeLevel case final level?)
                      Positioned(
                        bottom: -8,
                        left: -8,
                        child: AuditVerdictBadge(
                          key: auditBadgeKey(node.id),
                          level: level,
                          tooltip:
                              'Deep ${AuditVerdictBadge.labelFor(level).toLowerCase()}',
                        ),
                      ),
                    // REQ-UI-113 D-2: server-rolled-up urgency of the sub-run
                    // subtree, so a node waiting for you three levels down is
                    // visible from the top-level canvas.
                    if (_urgencyBadge(context) case final urgency?)
                      Positioned(bottom: -8, right: -8, child: urgency)
                    // REQ-UI-116: a failed node the Agent Watchdog repaired
                    // (or tried to) says so; select it to open the repair run.
                    else if (node.repairRuns.isNotEmpty)
                      Positioned(
                        bottom: -8,
                        right: -8,
                        child: Tooltip(
                          message: 'Agent Watchdog repair run available',
                          child: Icon(
                            Icons.handyman,
                            key: DagNodeWidget.repairRunBadgeKey(node.id),
                            color: tokens.colors.textMuted,
                            size: 16,
                          ),
                        ),
                      ),
                    // REQ-UI-078 AC-001 / AC-003: recovered / watchdog-attempted-
                    // failure badge pinned to the top-right corner. Mutually
                    // exclusive in practice (see field docs), so at most one renders.
                    // REQ-UI-114: the in-progress recovery marker shares the slot
                    // and wins it -- the outcome badges only follow once
                    // recovery ends.
                    if (_recoveringMarker(context) case final marker?)
                      Positioned(top: -10, right: -8, child: marker)
                    else if (recoveredByWatchdog)
                      Positioned(
                        top: -8,
                        right: -8,
                        child: Tooltip(
                          message: AppTooltips.canvas.recoveredByWatchdog,
                          child: Icon(
                            Icons.health_and_safety,
                            key: DagNodeWidget.recoveredBadgeKey(node.id),
                            // AC-004: informational (this node's output was
                            // recovered), not a selection state, so textMuted.
                            color: tokens.colors.textMuted,
                            size: 16,
                          ),
                        ),
                      )
                    else if (watchdogAttemptedRecovery)
                      Positioned(
                        top: -8,
                        right: -8,
                        child: Tooltip(
                          message: AppTooltips.canvas.watchdogAttemptedRecovery,
                          child: Icon(
                            Icons.build_circle,
                            key: DagNodeWidget.watchdogAttemptedBadgeKey(
                              node.id,
                            ),
                            color: tokens.status.waitingForHuman,
                            size: 16,
                          ),
                        ),
                      ),
                  ],
                ),
                // REQ-UI-134: directly under the card, where it still lies on
                // the canvas when the node is in the graph's last row.
                if (offersFix)
                  RunFixButton.forNode(
                    node.id,
                    placement: RunFixPlacement.card,
                  ),
                // REQ-UI-115 AC-002: a failed node the Agent Watchdog considered
                // and deliberately did not repair says why, in the card's own
                // column so it never overlaps the corner badges.
                ?_notAttemptedMarker(context),
                // REQ-PIPELINE-076: compact usage caption (total tokens + served
                // model) beside the node, only when at least one figure or the
                // model was actually reported — an idle/never-started node (or
                // one whose tool reports no usage) shows no caption at all,
                // never a "0 tokens" placeholder.
                if (_usageCaption(node) case final caption?)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // A long served-model name ellipsizes inside the fixed
                      // card width instead of overflowing it.
                      Flexible(
                        child: Tooltip(
                          message: node.servedModel != null
                              ? 'Served by ${node.servedModel}'
                              : '',
                          child: Text(
                            caption,
                            key: DagNodeWidget.usageCaptionKey(node.id),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypeScale.caption.copyWith(
                              color: tokens.colors.textFaint,
                            ),
                          ),
                        ),
                      ),
                      // REQ-PIPELINE-082 AC-004: only shown once a node has
                      // actually retried -- a single-invocation node's badge
                      // would be pure noise beside its usage caption.
                      if ((node.invocationCount ?? 0) > 1) ...[
                        const SizedBox(width: AppSpacing.xs),
                        Tooltip(
                          message:
                              '${node.invocationCount} AI-tool invocations',
                          child: Text(
                            'x${node.invocationCount}',
                            key: DagNodeWidget.invocationBadgeKey(node.id),
                            style: AppTypeScale.caption.copyWith(
                              color: tokens.colors.textFaint,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // REQ-UI-113: maps the server's `sub_run_urgency` onto the node-state
  // vocabulary so the badge reuses the status palette and labels.
  static const urgencyStates = {
    'waiting_for_input': DagNodeState.hitlNeeded,
    'failed': DagNodeState.failed,
    'running': DagNodeState.running,
  };

  Widget? _urgencyBadge(BuildContext context) {
    final state = urgencyStates[node.subRunUrgency];
    if (node.kind != DagNodeKind.pipeline || state == null) {
      return null;
    }
    final status = context.tokens.status;
    return Tooltip(
      message: 'Sub-pipeline: ${nodeStateLabel(state)}',
      child: Icon(
        status.iconForState(state),
        key: urgencyBadgeKey(node.id),
        color: status.forState(state),
        size: 16,
      ),
    );
  }

  // FB-009: per-kind icon shown alongside the state icon. The choices here
  // mirror EditorNodeStyle.forKind so a node looks the same in the editor
  // canvas and the runtime monitor.
  IconData _iconForKind(DagNodeKind kind) => switch (kind) {
    DagNodeKind.start => Icons.play_arrow,
    DagNodeKind.watch => Icons.visibility,
    DagNodeKind.agent => Icons.auto_awesome,
    DagNodeKind.script => Icons.code,
    DagNodeKind.agentRouter => Icons.call_split,
    DagNodeKind.hitl => Icons.person_pin,
    DagNodeKind.fanOut => Icons.alt_route,
    DagNodeKind.merge => Icons.call_merge,
    DagNodeKind.pipeline => Icons.account_tree_outlined,
    DagNodeKind.review => Icons.fact_check,
  };

  Widget? _notAttemptedMarker(BuildContext context) {
    final notAttempted = watchdogNotAttempted;
    if (notAttempted == null || node.state != DagNodeState.failed) {
      return null;
    }
    final colors = context.tokens.colors;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Tooltip(
        message: notAttempted.summary,
        child: Container(
          key: watchdogNotAttemptedMarkerKey(node.id),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xs,
            vertical: AppSpacing.xxs,
          ),
          decoration: BoxDecoration(
            color: colors.card,
            border: Border.all(color: colors.textMuted),
            borderRadius: BorderRadius.circular(
              NodeCardLayout.headerHeight / 2,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.do_not_disturb_on, color: colors.textMuted, size: 12),
              const SizedBox(width: AppSpacing.xxs),
              Text(
                'Recovery not attempted: ${notAttempted.label}',
                maxLines: 1,
                style: AppTypeScale.caption.copyWith(
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                  color: colors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // REQ-UI-114: the watchdog marker of a node under Agent Watchdog recovery,
  // reading "attempt N of M" from the public `recovery` object. Keyed on the
  // node's state, never on the counter alone: the server keeps the counter
  // after recovery ends.
  Widget? _recoveringMarker(BuildContext context) {
    final recovery = node.recovery;
    if (!node.isRecovering || recovery == null) {
      return null;
    }
    final status = context.tokens.status;
    final color = status.forState(DagNodeState.recovering);
    return Tooltip(
      message: AppTooltips.canvas.watchdogRecovering(recovery.binding),
      child: Container(
        key: watchdogRecoveringMarkerKey(node.id),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xs,
          vertical: AppSpacing.xxs,
        ),
        decoration: BoxDecoration(
          color: context.tokens.colors.card,
          border: Border.all(color: color),
          borderRadius: BorderRadius.circular(NodeCardLayout.headerHeight / 2),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              status.iconForState(DagNodeState.recovering),
              color: color,
              size: 12,
            ),
            const SizedBox(width: AppSpacing.xxs),
            Text(
              recoveryAttemptText(recovery),
              maxLines: 1,
              style: AppTypeScale.caption.copyWith(
                fontWeight: FontWeight.w600,
                height: 1.2,
                color: context.tokens.statusTextForState(
                  DagNodeState.recovering,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
