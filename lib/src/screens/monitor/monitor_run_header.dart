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

import 'package:flutter/material.dart';

import '../../models/dag_snapshot.dart';
import '../../models/hitl.dart';
import '../../models/node_replay.dart';
import '../../models/node_usage.dart';
import '../../models/pack.dart';
import '../../models/pipeline_run.dart';
import '../../models/run_audit.dart';
import '../../packs/claude_login_button.dart';
import '../../run_fix/run_fix_scope.dart';
import '../../monitor/node_history/node_history_screen.dart';
import '../../monitor/pipeline_monitor_api_service.dart';
import '../../monitor/pipeline_monitor_controller.dart';
import '../../theme/app_breakpoints.dart';
import '../../theme/app_icons.dart';
import '../../theme/status_palette.dart';
import '../../theme/status_text.dart';
import '../../theme/app_tokens.dart';
import '../../tooltips/app_tooltips.dart';
import '../pipeline_monitor_screen.dart';
import 'audit_findings_pane.dart';

// REQ-UI-083 task-05: the run header -- run selector, binding-profile badge
// and failure banner -- extracted unchanged from the former monolithic
// screen body. [controlsSlot] is a documented no-op seam for task-08 (Pause /
// Stop / Restart): it renders nothing today, but gives that task a place to
// add the controls without touching this widget's structure.
//
// REQ-UI-083 task-07 (AC-004): [controller] is read (not merely forwarded)
// so this header can show a distinct Waiting-for-you state -- the only
// reason this task reaches into a file GROUP-3 already built. Passing the
// whole controller, rather than pre-extracting `hitlPendingItems`/`dag`,
// mirrors how `MonitorCockpitBody` already hands the same controller to
// `MonitorNodeDetailPane`/`InspectorThreadTab` elsewhere in this screen.
class MonitorRunHeader extends StatelessWidget {
  const MonitorRunHeader({
    super.key,
    required this.runs,
    required this.selectedRun,
    required this.onChanged,
    required this.controller,
    this.service,
    this.controlsSlot,
    this.actionsSlot,
  });

  final List<PipelineRun> runs;
  final PipelineRun? selectedRun;
  final ValueChanged<PipelineRun> onChanged;
  final PipelineMonitorController controller;

  // REQ-PIPELINE-108: the monitor's service, used only by the replay banner's
  // links (source execution, comparison); null leaves the links out.
  final PipelineMonitorApiService? service;

  // Seam for task-08 (AC-005): Pause/Stop/Restart controls will render here,
  // beside the run selector. Left null by this task's decomposition.
  final Widget? controlsSlot;

  // REQ-UI-091 AC 3: the former screen-level `AppBar`'s actions (Open in
  // editor, Run test cases, renderer toggle, chat icon), relocated here now
  // that the page body no longer carries its own `AppBar`.
  final Widget? actionsSlot;

  static const waitingForYouKey = Key('monitor-run-header-waiting-for-you');
  // REQ-PIPELINE-126 AC-004: the note on a run a node ended `completed` with a message.
  static const runEndedKey = Key('monitor-run-header-ended');
  static const waitDurationKey = Key('monitor-run-header-wait-duration');
  // REQ-UI-096 AC2: the Waiting-for-you banner's Answer action.
  static const answerButtonKey = Key('monitor-run-header-answer');
  // REQ-UI-114 AC-005: the run-level line announcing an Agent Watchdog
  // recovery in progress.
  static const watchdogRecoveringKey =
      Key('monitor-run-header-watchdog-recovering');
  // REQ-PIPELINE-108: the replay badge, and its links to the replayed
  // execution and to the stored comparison.
  static Key runRowReplayKey(String runId) =>
      Key('monitor-run-row-replay-$runId');
  static const replayBadgeKey = Key('monitor-run-header-replay-badge');
  static const replaySourceLinkKey = Key('monitor-run-header-replay-source');
  static const replayComparisonLinkKey =
      Key('monitor-run-header-replay-comparison');

  /// The text of the replay badge: the replayed node and the execution.
  static String replayBadgeText(ReplayOf replayOf) {
    final id = replayOf.nodeRunId;
    final execution = id.length > 8 ? id.substring(id.length - 8) : id;
    return 'Replay of ${replayOf.nodeIdentity} ($execution)';
  }

  @override
  Widget build(BuildContext context) {
    // AC-004: `hitlPendingItems` is already scoped to the selected run (see
    // `PipelineMonitorController._selectRunInternal`'s clear-on-switch), so
    // any entry here means *this* run is waiting. The dag scan is a
    // defensive fallback for the narrow race where a `node_run_state_changed`
    // transition to hitlNeeded has landed but the corresponding
    // `hitl.pending` push (which carries the timestamp) has not yet arrived.
    //
    // REQ-UI-096 AC4: a run that has ended (failed/cancelled/completed) can
    // still carry a stale pending item or a node left in hitlNeeded; the
    // banner never announces a wait the run can no longer resolve.
    final waitingItem = _earliestPendingItem(controller.hitlPendingItems);
    final runStatus = selectedRun?.status;
    final isRunLive = runStatus != null && !isTerminalRunStatus(runStatus);
    final isWaitingForYou = isRunLive &&
        (waitingItem != null || _hasHitlNeededNode(controller.dag));
    final mayAnswer = selectedRun == null ||
        RunAnswerPermission.of(service, selectedRun!.id);
    // REQ-UI-096 AC2: Answer targets the node the banner names (the
    // longest-waiting pending item), else the first hitlNeeded node.
    final waitingNodeId =
        waitingItem?.nodeId ?? _firstHitlNeededNodeId(controller.dag);
    // REQ-UI-114 AC-005: read from the nodes' public `recovering` state only,
    // never inferred from timing.
    final recoveringNodes = isRunLive
        ? _recoveringNodes(controller.dag)
        : const <DagNode>[];
    final badge = bindingProfileBadgeLabel(selectedRun?.bindingProfile) != null
        ? _BindingProfileBadge(bindingProfile: selectedRun!.bindingProfile!)
        : null;
    // REQ-UI-100 AC-001/AC-004 / REQ-UI-096 AC7: the run controls and the
    // badges are pinned -- never inside a scroll view; only the secondary
    // actions may scroll (see [_buildSingleRow] / [_buildStacked]).
    final usageTotal = controller.runUsageTotal;
    final usageBadge = usageTotal != null && usageTotal.hasAnyFigure
        ? _RunUsageTotalBadge(total: usageTotal)
        : null;
    final selector = _RunSelector(
      runs: runs,
      selectedRun: selectedRun,
      onChanged: onChanged,
    );
    // REQ-PIPELINE-107 AC-006: shown only for a run launched with an audit.
    final runAudit = controller.runAudit;
    final auditBadge = runAudit != null ? _RunAuditBadge(audit: runAudit) : null;
    final badges = [?badge, ?usageBadge, ?auditBadge];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) => context.isCompact ||
                  constraints.maxWidth < singleRowMinWidth
              ? _buildStacked(context, selector, badges)
              : _buildSingleRow(selector, badges),
        ),
        if (selectedRun?.replayOf != null)
          _ReplayBanner(
            key: MonitorRunHeader.replayBadgeKey,
            replayOf: selectedRun!.replayOf!,
            comparisonId: selectedRun!.replayComparisonId,
            service: service,
          ),
        if (isWaitingForYou)
          _WaitingForYouBanner(
            key: MonitorRunHeader.waitingForYouKey,
            pendingItem: waitingItem,
            mayAnswer: mayAnswer,
            onAnswer: waitingNodeId == null || !mayAnswer
                ? null
                : () => controller.requestAnswer(waitingNodeId),
          ),
        if (recoveringNodes.isNotEmpty)
          _WatchdogRecoveringBanner(
            key: MonitorRunHeader.watchdogRecoveringKey,
            nodes: recoveringNodes,
          ),
        if (selectedRun?.status == 'failed')
          _RunFailureBanner(
            key: PipelineMonitorScreen.runFailureBannerKey,
            run: selectedRun!,
          ),
        if (selectedRun?.status == 'incomplete')
          _RunIncompleteBanner(
            key: PipelineMonitorScreen.runIncompleteBannerKey,
            run: selectedRun!,
          ),
        if (selectedRun?.status == 'completed' &&
            (selectedRun?.endMessage ?? '').isNotEmpty)
          _RunEndedBanner(
            key: MonitorRunHeader.runEndedKey,
            run: selectedRun!,
          ),
      ],
    );
  }

  // REQ-UI-096 AC7: the header width below which the badges move off the
  // controls row onto their own wrapping line. Above it every pinned item
  // (selector, controls, badges) still fits beside a usable actions strip.
  static const double singleRowMinWidth = 960;

  // One row: selector, run controls and badges pinned, the secondary actions
  // in a horizontally scrolling strip. The badges are never inside that
  // strip -- a reverse-scrolling strip narrower than its content scrolled
  // the cost chip out of view (REQ-UI-096 AC7).
  Widget _buildSingleRow(Widget selector, List<Widget> badges) {
    final slot = controlsSlot;
    return Row(
      children: [
        Expanded(child: selector),
        ?slot,
        for (final badge in badges)
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.lg),
            child: badge,
          ),
        if (actionsSlot != null)
          // The strip outweighs the run selector so the actions keep room
          // while the selector can still shrink.
          Flexible(
            flex: 3,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true,
              child: actionsSlot,
            ),
          ),
      ],
    );
  }

  // REQ-UI-100 AC-001/AC-004: the run controls stay pinned on the first row
  // -- never inside a scroll view -- so Pause/Stop stay on screen at 800 px
  // and on the phone. The badges wrap onto their own line below, so the
  // first row's actions strip may scroll without ever hiding them. On a
  // phone the actions slot is the chat icon alone and sits inline.
  Widget _buildStacked(
    BuildContext context,
    Widget selector,
    List<Widget> badges,
  ) {
    final slot = controlsSlot;
    final actions = actionsSlot;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: selector),
            ?slot,
            if (actions != null)
              if (context.isCompact)
                actions
              else
                Flexible(
                  flex: 3,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    reverse: true,
                    child: actions,
                  ),
                ),
          ],
        ),
        if (badges.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            child: Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: badges,
            ),
          ),
      ],
    );
  }
}

// Sorts by parsed timestamp when possible (falling back to a raw string
// compare for a malformed value) and returns the longest-waiting item --
// the one whose duration is most urgent to surface.
HitlPendingItem? _earliestPendingItem(Map<String, HitlPendingItem> items) {
  if (items.isEmpty) {
    return null;
  }
  final sorted = items.values.toList()
    ..sort((a, b) {
      final parsedA = DateTime.tryParse(a.timestamp);
      final parsedB = DateTime.tryParse(b.timestamp);
      if (parsedA != null && parsedB != null) {
        return parsedA.compareTo(parsedB);
      }
      return a.timestamp.compareTo(b.timestamp);
    });
  return sorted.first;
}

bool _hasHitlNeededNode(DagSnapshot? dag) =>
    dag?.nodes.any((node) => node.requiresHitl) ?? false;

String? _firstHitlNeededNodeId(DagSnapshot? dag) =>
    dag?.nodes.where((node) => node.requiresHitl).firstOrNull?.id;

List<DagNode> _recoveringNodes(DagSnapshot? dag) =>
    dag?.nodes.where((node) => node.isRecovering).toList(growable: false) ??
    const [];

// REQ-PIPELINE-108 AC-008: marks a replay run as an experiment and links back
// to the execution it replays and to the comparison it produced.
class _ReplayBanner extends StatelessWidget {
  const _ReplayBanner({
    super.key,
    required this.replayOf,
    required this.comparisonId,
    required this.service,
  });

  final ReplayOf replayOf;
  final String? comparisonId;
  final PipelineMonitorApiService? service;

  @override
  Widget build(BuildContext context) {
    final color = context.tokens.kind.forKind(DagNodeKind.watch);
    final canOpenSource = service is MonitorNodeHistorySource;
    final canOpenComparison = comparisonId != null &&
        service is MonitorNodeHistorySource &&
        service is MonitorNodeAnalyticsSource &&
        service is MonitorNodeReplaySource;
    return Material(
      color: color.withValues(alpha: 0.12),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.sm,
        ),
        child: Row(
          children: [
            Icon(Icons.replay, color: color, size: 18),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                MonitorRunHeader.replayBadgeText(replayOf),
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: color, fontWeight: FontWeight.w600),
              ),
            ),
            if (canOpenSource)
              TextButton(
                key: MonitorRunHeader.replaySourceLinkKey,
                onPressed: () => unawaited(
                  openNodeHistoryForExecution(
                    context,
                    service,
                    replayOf.nodeRunId,
                  ),
                ),
                child: const Text('Open source execution'),
              ),
            if (canOpenComparison)
              TextButton(
                key: MonitorRunHeader.replayComparisonLinkKey,
                onPressed: () => openReplayComparison(
                  context,
                  service,
                  replayOf.nodeIdentity,
                  comparisonId!,
                ),
                child: const Text('Open comparison'),
              ),
          ],
        ),
      ),
    );
  }
}

// REQ-UI-114 AC-005: the run header's line while at least one node of the run
// is under Agent Watchdog recovery, naming the node(s). Informational: a
// recovery needs no answer, so the line carries no action.
class _WatchdogRecoveringBanner extends StatelessWidget {
  const _WatchdogRecoveringBanner({super.key, required this.nodes});

  final List<DagNode> nodes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = context.tokens.status;
    final color = status.forState(DagNodeState.recovering);
    final labels = nodes.map((node) => node.label).join(', ');
    return Material(
      color: color.withValues(alpha: 0.12),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg, vertical: AppSpacing.sm),
        child: Row(
          children: [
            Icon(status.iconForState(DagNodeState.recovering), color: color),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                'Agent Watchdog recovery in progress — $labels',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: context.tokens.statusTextForState(
                    DagNodeState.recovering,
                  ),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// REQ-UI-083 AC-004: the run header's distinct Waiting-for-you state --
// rendered whenever any node in the selected run is paused for human input.
class _WaitingForYouBanner extends StatelessWidget {
  const _WaitingForYouBanner({
    super.key,
    required this.pendingItem,
    required this.mayAnswer,
    required this.onAnswer,
  });

  final HitlPendingItem? pendingItem;
  final bool mayAnswer;

  // REQ-UI-096 AC2: selects the waiting node, centres it, opens the
  // inspector on Thread and focuses the reply input. Null when no waiting
  // node id resolves or this account may not answer; Answer is then omitted.
  final VoidCallback? onAnswer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = context.tokens.kind.forKind(DagNodeKind.hitl);
    final item = pendingItem;
    final label = mayAnswer ? 'Waiting for you' : 'Waiting for an answer';
    return Material(
      color: color.withValues(alpha: 0.12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.sm),
        child: Row(
          children: [
            Icon(Icons.pause_circle_outline, color: color),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                item != null ? '$label — ${item.nodeLabel}' : label,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            // Only an actual pending item carries the timestamp the duration
            // is derived from -- the dag-only fallback state has none.
            if (item != null)
              _WaitDurationText(
                key: MonitorRunHeader.waitDurationKey,
                since: item.timestamp,
                style: theme.textTheme.labelMedium?.copyWith(color: color),
              ),
            if (onAnswer != null) ...[
              const SizedBox(width: AppSpacing.md),
              FilledButton.tonalIcon(
                key: MonitorRunHeader.answerButtonKey,
                onPressed: onAnswer,
                icon: const Icon(AppIcons.reply, size: 18),
                label: const Text('Answer'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// REQ-UI-083 AC-004: ticks once a second to show how long the node has been
// waiting, isolated in its own small stateful widget so only this text --
// never the run header, the DAG pane or the inspector -- rebuilds on every
// tick. The `Timer` is cancelled on dispose (node re-selection, run switch,
// or the item resolving all tear this widget down via the parent rebuild).
class _WaitDurationText extends StatefulWidget {
  const _WaitDurationText({super.key, required this.since, this.style});

  // ISO-8601 timestamp the wait is measured from (`HitlPendingItem.timestamp`).
  final String since;
  final TextStyle? style;

  @override
  State<_WaitDurationText> createState() => _WaitDurationTextState();
}

class _WaitDurationTextState extends State<_WaitDurationText> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final startedAt = DateTime.tryParse(widget.since);
    if (startedAt == null) {
      return const SizedBox.shrink();
    }
    var elapsed = DateTime.now().toUtc().difference(startedAt.toUtc());
    if (elapsed.isNegative) {
      elapsed = Duration.zero;
    }
    return Text('Waiting ${_formatElapsed(elapsed)}', style: widget.style);
  }
}

String _formatElapsed(Duration elapsed) {
  final hours = elapsed.inHours;
  final minutes = elapsed.inMinutes.remainder(60);
  final seconds = elapsed.inSeconds.remainder(60);
  if (hours > 0) {
    return '${hours}h ${minutes}m';
  }
  if (minutes > 0) {
    return '${minutes}m ${seconds}s';
  }
  return '${seconds}s';
}

// REQ-UI-064 AC-003: run-level "Mock"/"Real" indicator so a reviewer can
// distinguish a scripted mock run from a live-LLM run without inspecting the
// YAML. Reflects the profile the selected run was actually triggered with.
class _BindingProfileBadge extends StatelessWidget {
  const _BindingProfileBadge({required this.bindingProfile});

  final String bindingProfile;

  @override
  Widget build(BuildContext context) {
    final label = bindingProfileBadgeLabel(bindingProfile)!;
    final isMock = bindingProfile == 'mock';
    // Not a run status, so this reads from the decorative kind palette
    // (REQ-UI-081 AC-001) rather than StatusPalette. `hitl`'s deepOrange
    // matches this badge's prior literal for "real" exactly.
    final kind = context.tokens.kind;
    final color = isMock
        ? kind.forKind(DagNodeKind.watch)
        : kind.forKind(DagNodeKind.hitl);
    return Container(
      key: PipelineMonitorScreen.bindingProfileBadgeKey,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: AppRadius.controlRadius,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isMock ? Icons.smart_toy_outlined : Icons.bolt,
            color: color,
            size: 16,
          ),
          const SizedBox(width: AppSpacing.xs),
          Text(
            label,
            style: TextStyle(color: color, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

// REQ-PIPELINE-076 AC-003: run-level total tokens + cost, server-computed
// (`usage_total`), rendered next to the binding-profile badge so the total
// cost of a run is visible without opening any single node.
class _RunUsageTotalBadge extends StatelessWidget {
  const _RunUsageTotalBadge({required this.total});

  final NodeUsage total;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final tokenCount = (total.inputTokens ?? 0) +
        (total.outputTokens ?? 0) +
        (total.cacheCreationTokens ?? 0) +
        (total.cacheReadTokens ?? 0) +
        (total.thinkingTokens ?? 0);
    final costSuffix = total.reportedCost != null
        ? ' · \$${total.reportedCost!.toStringAsFixed(4)}'
        : '';
    final color = tokens.colors.textMuted;
    return Container(
      key: PipelineMonitorScreen.runUsageTotalKey,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: AppRadius.controlRadius,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.token, color: color, size: 16),
          const SizedBox(width: AppSpacing.xs),
          Text(
            '$tokenCount tok$costSuffix',
            style: TextStyle(color: color, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

// REQ-PIPELINE-107 AC-006: the audit's progress while it runs ("Auditing 7/12"),
// its outcome once it settles ("Audit complete: 5 findings", or why it was
// unavailable) and the audit's own measured token cost, kept apart from the
// run's usage total.
class _RunAuditBadge extends StatelessWidget {
  const _RunAuditBadge({required this.audit});

  final RunAudit audit;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final color = switch (audit.status) {
      RunAuditStatus.failed || RunAuditStatus.unavailable =>
        tokens.status.waitingForHuman,
      _ => tokens.colors.textMuted,
    };
    final cost = audit.tokenCost.total;
    final text = [
      RunAuditSummary.line(audit),
      if (cost != null) '$cost tok',
    ].join(' · ');
    return Container(
      key: PipelineMonitorScreen.runAuditBadgeKey,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: AppRadius.controlRadius,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.fact_check, color: color, size: 16),
          const SizedBox(width: AppSpacing.xs),
          Flexible(
            child: Text(
              text,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _RunSelector extends StatelessWidget {
  const _RunSelector({
    required this.runs,
    required this.selectedRun,
    required this.onChanged,
  });

  final List<PipelineRun> runs;
  final PipelineRun? selectedRun;
  final ValueChanged<PipelineRun> onChanged;

  // bug-010: an empty run list used to render nothing at all, which is
  // indistinguishable from "the picker never loaded" -- exactly the symptom
  // reported as "previous runs are not visible". A visible empty state
  // makes a genuinely empty history look different from a hidden bug.
  static Key get emptyStateKey => const Key('run-selector-empty-state');

  @override
  Widget build(BuildContext context) {
    if (runs.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.sm),
        child: Text(
          'No previous runs',
          key: emptyStateKey,
          style: TextStyle(color: context.tokens.colors.textFaint),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.sm),
      child: Tooltip(
        message: AppTooltips.monitor.runSelector,
        child: DropdownButtonFormField<PipelineRun>(
          key: PipelineMonitorScreen.runSelectorKey,
          // REQ-PIPELINE-107 bug-011: the value is resolved by run id
          // against this very item list. A refreshed run list holds new
          // PipelineRun objects, and PipelineRun has no value equality, so
          // passing [selectedRun] itself trips DropdownButton's
          // exactly-one-item assertion; a selected run absent from the list
          // renders as no selection rather than crashing the monitor.
          // ignore: deprecated_member_use
          value: runs.where((run) => run.id == selectedRun?.id).firstOrNull,
          // REQ-UI-087 AC-001: a run's label carries its branch name, whose
          // length is out of this screen's control -- `isExpanded` makes the
          // dropdown's closed-state row fill (and clip to) the width it is
          // actually given, rather than sizing to its unclipped content and
          // overflowing at a narrow width.
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Run',
            border: OutlineInputBorder(),
            contentPadding: EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
            isDense: true,
          ),
          items: runs.map((run) {
            return DropdownMenuItem<PipelineRun>(
              value: run,
              child: Text(
                run.replayOf == null
                    ? run.displayLabel
                    : '${run.displayLabel} · '
                        '${MonitorRunHeader.replayBadgeText(run.replayOf!)}',
                key: run.replayOf == null
                    ? null
                    : MonitorRunHeader.runRowReplayKey(run.id),
                overflow: TextOverflow.ellipsis,
              ),
            );
          }).toList(),
          onChanged: (run) {
            if (run != null) {
              onChanged(run);
            }
          },
        ),
      ),
    );
  }
}

// REQ-UI-023 FB-009: surfaces a terminal-failure state on the run-monitor
// view. Without this banner a run that the engine rejected at registration
// renders identically to a not-yet-started run, masking a hard failure as an
// idle pipeline.
/// Human-readable label for a run's `failure_kind`, or null when unclassified.
///
/// An unrecognised value is surfaced verbatim rather than swallowed: the
/// server contract declares the kind set open, so a new kind must still
/// reach the operator -- just unprettified.
String? _failureKindLabel(String? failureKind) {
  switch (failureKind) {
    case null:
      return null;
    case 'configuration_error':
      return 'Configuration error';
    case 'node_failure':
      return 'Node failure';
    case 'timeout':
      return 'Execution timed out';
    case 'subprocess_died':
      return 'Subprocess died';
    case 'verdict_failed':
      return 'Delivery verdict failed';
    case 'halted':
      return 'Halted by a node';
    default:
      return failureKind;
  }
}

class _RunFailureBanner extends StatelessWidget {
  const _RunFailureBanner({super.key, required this.run});

  static const failureKindKey = Key('monitor-run-failure-kind');

  final PipelineRun run;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final reason = run.failureReason;
    final kindLabel = _failureKindLabel(run.failureKind);
    return Material(
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.error_outline, color: scheme.onErrorContainer),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Run ${run.displayLabel} failed to complete',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: scheme.onErrorContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  // REQ-PIPELINE-056 AC-004: the classification tells the
                  // operator at a glance whether the pipeline refused to
                  // start or a node failed mid-run.
                  if (kindLabel != null) ...[
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      kindLabel,
                      key: _RunFailureBanner.failureKindKey,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onErrorContainer,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                  if (reason != null && reason.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.xs),
                    SelectableText(
                      reason,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onErrorContainer,
                      ),
                    ),
                  ],
                  const ClaudeLoginButton(),
                  // The helper is an AI step too and could not find more.
                  if (MissingClaudeLogin.tryParse(reason) == null)
                    const RunFixButton.forRun(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// REQ-PIPELINE-126 AC-004: the note on a run that a node ended `completed` with
// a message -- the run delivered, and the node says why it stopped where it did
// (for example "No open requirements -- nothing to plan."). A `halted` run is
// the amber banner below and a `failed` one the red banner above; both carry
// the same message as their reason.
class _RunEndedBanner extends StatelessWidget {
  const _RunEndedBanner({super.key, required this.run});

  static const messageKey = Key('monitor-run-ended-message');

  final PipelineRun run;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.flag_outlined, color: scheme.onSecondaryContainer),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Run ${run.displayLabel} ended by a node',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: scheme.onSecondaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  SelectableText(
                    run.endMessage ?? '',
                    key: _RunEndedBanner.messageKey,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSecondaryContainer,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// REQ-PIPELINE-112: the banner for a run that ended `incomplete` -- every node
// ran without an error, but the node the pipeline declares as deciding
// delivery reported that the work did not meet its bar. It names the node and
// its reason (the run's `failure_reason`, "<node>: <reason>") in the amber of
// a state that needs attention, so it never reads as the red failure banner
// above nor as a delivered run.
class _RunIncompleteBanner extends StatelessWidget {
  const _RunIncompleteBanner({super.key, required this.run});

  static const reasonKey = Key('monitor-run-incomplete-reason');

  final PipelineRun run;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = context.tokens.status;
    final color = status.forRunStatus('incomplete');
    final textColor = status.waitingText;
    final reason = run.failureReason;
    return Material(
      color: color.withValues(alpha: 0.12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(status.iconForState(runStatusToState('incomplete')), color: color),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Run ${run.displayLabel} did not deliver',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: textColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (reason != null && reason.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.xs),
                    SelectableText(
                      reason,
                      key: _RunIncompleteBanner.reasonKey,
                      style: theme.textTheme.bodySmall?.copyWith(color: textColor),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
