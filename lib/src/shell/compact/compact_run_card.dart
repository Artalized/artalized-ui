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
import 'package:provider/provider.dart';

import '../../endpoints/run_action_gate.dart';
import '../../copy/copy_format.dart';
import '../../copy/status_labels.dart';
import '../../models/dag_snapshot.dart';
import '../../monitor/pipeline_monitor_api_service.dart';
import '../../running/running_pipelines_api_service.dart'
    show RunningPipelineRow;
import '../../theme/app_icons.dart';
import '../../theme/app_tokens.dart';
import '../../threads/node_thread_controller.dart' show NodeRunStatus;
import '../../threads/node_thread_view.dart';
import '../../widgets/truncated_name.dart';
import 'compact_runs_view.dart';

/// REQ-UI-093 AC-002/AC-003: the Active-runs (and Needs-you) card, extracted
/// out of `CompactRunsView`'s inline `ListTile` as a `StatefulWidget` so it
/// can expand an inline Reply composer without rewriting the whole list's
/// `build`.
///
/// Renders completed-of-total node progress from task-02's
/// [RunningPipelineRow.completedNodeCount] / [RunningPipelineRow.totalNodeCount].
/// REQ-BUG-013 AC-002: the whole progress line (label + bar) is omitted
/// when [RunningPipelineRow.totalNodeCount] is null (not yet known) or zero
/// (an empty DAG) -- neither is a truthful count to show.
/// Also renders explicit actions -- Reply (only while [waitingNodeId] is set), Open
/// run, Pause/Resume (REQ-SERVER-037), Stop -- laid out beneath the
/// title/subtitle/progress column rather than in `ListTile.trailing`, which
/// overflows at 360px with several actions alongside a title and subtitle
/// (see `b66ce42d`, the same class of defect on the sidebar).
class CompactRunCard extends StatefulWidget {
  const CompactRunCard({
    super.key,
    required this.row,
    required this.onOpen,
    this.waitingNodeId,
    this.waitingNodeName,
  });

  final RunningPipelineRow row;
  final VoidCallback onOpen;

  /// REQ-UI-093 AC-003: the DAG short id of the node this run is currently
  /// paused on (`WorkbenchWaitingItem.nodeId` for a Needs-you row, or the
  /// first of [RunningPipelineRow.hitlNeededNodes] for an Active-runs row).
  /// Null when nothing is waiting on this run -- the Reply action is hidden,
  /// not disabled, in that case.
  final String? waitingNodeId;

  /// REQ-UI-096 AC6: the display name of [waitingNodeId], shown as the
  /// card's `Waiting on <node>` line so the card names what is waiting.
  final String? waitingNodeName;

  @override
  State<CompactRunCard> createState() => _CompactRunCardState();
}

class _CompactRunCardState extends State<CompactRunCard> {
  RunningPipelineRow get row => widget.row;
  VoidCallback get onOpen => widget.onOpen;

  PipelineMonitorApiService? _replyService;
  StreamSubscription<DagNodeStateChange>? _replyStateSub;
  bool _replyExpanded = false;

  @override
  void dispose() {
    _closeReplyService();
    super.dispose();
  }

  void _closeReplyService() {
    _replyStateSub?.cancel();
    _replyStateSub = null;
    _replyService?.dispose();
    _replyService = null;
  }

  Future<void> _toggleReply(BuildContext context) async {
    if (_replyExpanded) {
      setState(() {
        _replyExpanded = false;
        _closeReplyService();
      });
      return;
    }

    final nodeId = widget.waitingNodeId;
    if (nodeId == null) {
      return;
    }
    final factory = context.read<MonitorServiceFactory>();
    final service = factory(row.projectId, row.pipelineId);
    await service.initialize(row.projectId, row.pipelineId);
    if (!mounted) {
      service.dispose();
      return;
    }
    _replyService = service;
    // REQ-UI-093 AC-003: collapse the composer once the node this Reply is
    // for leaves `hitl_needed` -- e.g. the reply resolves the turn and the
    // node resumes running, or the run completes while the composer is open.
    _replyStateSub = service.stateChanges.listen((change) {
      if (change.runId != row.runId || change.nodeId != nodeId) {
        return;
      }
      if (change.state != DagNodeState.hitlNeeded && mounted) {
        setState(() {
          _replyExpanded = false;
          _closeReplyService();
        });
      }
    });
    setState(() => _replyExpanded = true);
  }

  Future<void> _confirmAndStop(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Stop this run?'),
        content: const Text('The run will be cancelled and cannot be resumed.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Stop'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final factory = context.read<MonitorServiceFactory>();
    final service = factory(row.projectId, row.pipelineId);
    try {
      await service.initialize(row.projectId, row.pipelineId);
      if (service is MonitorRunControlSource) {
        await (service as MonitorRunControlSource).cancelRun(row.runId);
      }
    } finally {
      service.dispose();
    }
  }

  // REQ-SERVER-037: mirrors [_confirmAndStop]'s service-per-call pattern for
  // the Pause/Resume toggle -- no confirmation dialog, since pausing (unlike
  // cancelling) is reversible.
  Future<void> _pauseOrResume(
    BuildContext context, {
    required bool resume,
  }) async {
    final factory = context.read<MonitorServiceFactory>();
    final service = factory(row.projectId, row.pipelineId);
    try {
      await service.initialize(row.projectId, row.pipelineId);
      if (service is MonitorRunControlSource) {
        final control = service as MonitorRunControlSource;
        if (resume) {
          await control.resumeRun(row.runId);
        } else {
          await control.pauseRun(row.runId);
        }
      }
    } finally {
      service.dispose();
    }
  }

  /// REQ-BUG-013 AC-002: a null total means the DAG snapshot has not
  /// arrived yet; a zero total means it arrived but described an empty
  /// graph. Neither is a truthful progress statement, so no progress line
  /// is built at all -- rendering `0 of 0 nodes` would claim completeness
  /// for a run that has not reported any real node count.
  bool get _hasKnownTotal =>
      row.totalNodeCount != null && row.totalNodeCount != 0;

  Widget? _buildProgress(BuildContext context) {
    if (!_hasKnownTotal) {
      return null;
    }
    final total = row.totalNodeCount!;
    final completed = row.completedNodeCount;
    final label = '$completed of ${countLabel(total, 'node')}';
    final ratio = completed / total;

    return Padding(
      key: CompactRunsView.progressKey(row.runId),
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: AppSpacing.xs),
          LinearProgressIndicator(value: ratio),
        ],
      ),
    );
  }

  // REQ-UI-100 AC-006: labelled buttons (Open, Pause/Resume, Stop) in a
  // `Wrap` so they never overflow at 360 px; the label replaces the former
  // icon-only buttons' tooltips, which do not work on touch.
  Widget _buildActions(BuildContext context) {
    final waitingNodeId = widget.waitingNodeId;
    const minimumSize = Size(
      AppSpacing.controlHeightPhone,
      AppSpacing.controlHeightPhone,
    );
    final buttonStyle = TextButton.styleFrom(minimumSize: minimumSize);
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: AppSpacing.xs,
      runSpacing: AppSpacing.xs,
      children: [
        // REQ-UI-093 AC-003: hidden (not disabled) whenever nothing is
        // waiting on this run -- see [waitingNodeId].
        // REQ-UI-096 AC6: a labelled, filled Reply leads the actions -- the
        // card's primary action -- instead of an icon-only button whose
        // tooltip a touch screen never shows.
        if (waitingNodeId != null)
          FilledButton.icon(
            key: CompactRunsView.replyKey(row.runId, waitingNodeId),
            style: FilledButton.styleFrom(minimumSize: minimumSize),
            icon: Icon(_replyExpanded ? Icons.expand_less : AppIcons.reply),
            label: const Text('Reply'),
            onPressed: () => unawaited(_toggleReply(context)),
          ),
        TextButton.icon(
          key: CompactRunsView.openKey(row.runId),
          style: buttonStyle,
          icon: const Icon(Icons.open_in_new),
          label: const Text('Open'),
          onPressed: onOpen,
        ),
        if (row.run.status == 'paused')
          withRunActionGate(
            context,
            TextButton.icon(
              key: CompactRunsView.resumeKey(row.runId),
              style: buttonStyle,
              icon: const Icon(Icons.play_arrow),
              label: const Text('Resume'),
              onPressed: runActionsAllowed(context)
                  ? () => unawaited(_pauseOrResume(context, resume: true))
                  : null,
            ),
          )
        else
          withRunActionGate(
            context,
            TextButton.icon(
              key: CompactRunsView.pauseKey(row.runId),
              style: buttonStyle,
              icon: const Icon(Icons.pause),
              label: const Text('Pause'),
              onPressed:
                  row.run.status == 'running' && runActionsAllowed(context)
                  ? () => unawaited(_pauseOrResume(context, resume: false))
                  : null,
            ),
          ),
        withRunActionGate(
          context,
          TextButton.icon(
            key: CompactRunsView.stopKey(row.runId),
            style: buttonStyle,
            icon: const Icon(Icons.stop),
            label: const Text('Stop'),
            onPressed: runActionsAllowed(context)
                ? () => unawaited(_confirmAndStop(context))
                : null,
          ),
        ),
      ],
    );
  }

  // REQ-UI-093 AC-003: the inline Reply composer, expanded inside the card
  // itself -- never a route push or `Dialog.fullscreen` -- so the Runs list
  // and the bottom navigation stay visible and interactive while it is open.
  // Built on the same HITL stack the desktop inspector/thread dock use
  // ([NodeThreadView]/[NodeThreadController]), driven by a service created
  // for this composer's lifetime (see [_toggleReply]/[_closeReplyService]).
  Widget _buildReplyComposer(BuildContext context) {
    final service = _replyService;
    final nodeId = widget.waitingNodeId;
    if (!_replyExpanded || service == null || nodeId == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: SizedBox(
        height: 320,
        child: NodeThreadView(
          key: ValueKey('compact-run-card-reply-${row.runId}-$nodeId'),
          runId: row.runId,
          nodeId: nodeId,
          monitorService: service,
          initialStatus: NodeRunStatus.hitlNeeded,
          manageSubscription: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      key: CompactRunsView.activeRowKey(row.runId),
      margin: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xxs,
      ),
      shape: const RoundedRectangleBorder(
        borderRadius: AppRadius.phoneCardRadius,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: AppSpacing.listRowHeightPhone,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.sm,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              InkWell(
                borderRadius: AppRadius.phoneCardRadius,
                onTap: onOpen,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TruncatedName(
                      row.pipelineName,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Text(
                      '${row.shortRunId} · ${runStatusLabel(row.run.status)} · '
                      '${row.currentNodeName}',
                      style: Theme.of(context).textTheme.bodySmall,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (widget.waitingNodeName case final nodeName?)
                      Text(
                        'Waiting on $nodeName',
                        key: CompactRunsView.waitingNodeKey(row.runId),
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    if (_hasKnownTotal) _buildProgress(context)!,
                    _buildActions(context),
                  ],
                ),
              ),
              _buildReplyComposer(context),
            ],
          ),
        ),
      ),
    );
  }
}
