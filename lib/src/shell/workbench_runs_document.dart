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

import '../copy/copy_format.dart';
import '../models/dag_snapshot.dart';
import '../pipelines/pipeline_overview_controller.dart';
import '../running/running_pipelines_controller.dart';
import '../theme/app_tokens.dart';
import '../theme/status_palette.dart';
import '../widgets/empty_state.dart';
import '../widgets/error_notice.dart';
import '../widgets/skeleton.dart';
import 'open_run_monitor.dart';
import 'runs_status_filter.dart';
import 'workbench_destination.dart';
import 'workbench_destinations.dart';
import 'workbench_run_row.dart';
import 'workbench_page.dart';
import 'workbench_page_controller.dart';

export 'runs_status_filter.dart';

class _RunEntry {
  const _RunEntry({
    required this.runId,
    required this.pipelineId,
    required this.pipelineName,
    required this.status,
    required this.runNumber,
    required this.startedAt,
    this.waitingNodeId,
  });

  final String runId;
  final String pipelineId;
  final String pipelineName;
  final String status;
  final int runNumber;
  final String startedAt;

  /// The DAG short id of the node this run is waiting on, or null when
  /// nothing is waiting (terminal runs never wait).
  final String? waitingNodeId;

  bool get needsYou => waitingNodeId != null;

  bool matches(RunsStatusFilter filter) {
    final state = runStatusToState(status);
    return switch (filter) {
      RunsStatusFilter.all => true,
      RunsStatusFilter.needsYou => needsYou,
      RunsStatusFilter.succeeded => state == DagNodeState.completed,
      RunsStatusFilter.failed => state == DagNodeState.failed,
      RunsStatusFilter.cancelled => state == DagNodeState.cancelled,
      RunsStatusFilter.active =>
        state == DagNodeState.running ||
            state == DagNodeState.hitlNeeded ||
            state == DagNodeState.paused ||
            state == DagNodeState.idle,
    };
  }
}

/// REQ-UI-099 AC-001: the Runs rail destination's page body -- the single
/// full run list. It merges live runs (`RunningPipelinesController`) with
/// finished runs (`PipelineOverviewController.recentTerminalRuns`, plus
/// `RunningPipelinesController.endedRuns` for runs that ended while
/// watched), newest
/// first, every row a [WorkbenchRunRow], with status and pipeline filters.
///
/// Finished runs load a page at a time: while the server holds older ones the
/// count reads "N+" and a control loads the next page. While the connection is
/// down a notice says the list may be out of date (REQ-BUG-039).
class WorkbenchRunsDocument extends StatefulWidget {
  const WorkbenchRunsDocument({super.key});

  static const listKey = Key('workbench-runs-document-list');
  static const emptyKey = Key('workbench-runs-document-empty');
  static const loadingKey = Key('workbench-runs-document-loading');
  static const errorKey = Key('workbench-runs-document-error');
  static const filteredEmptyKey = Key('workbench-runs-document-filtered-empty');
  static const headerKey = Key('workbench-runs-document-header');
  static const pipelineFilterKey = Key('workbench-runs-document-pipeline');
  static const countKey = Key('workbench-runs-document-count');
  static const disconnectedKey = Key('workbench-runs-document-disconnected');
  static const loadMoreKey = Key('workbench-runs-document-load-more');

  static Key rowKey(String runId) => Key('workbench-runs-document-row-$runId');
  static Key statusFilterKey(String name) =>
      Key('workbench-runs-document-status-$name');

  @override
  State<WorkbenchRunsDocument> createState() => _WorkbenchRunsDocumentState();
}

class _WorkbenchRunsDocumentState extends State<WorkbenchRunsDocument> {
  RunsStatusFilter _statusFilter = RunsStatusFilter.all;
  String? _pipelineId;

  // REQ-UI-135: a Projects page count asks for the runs it counted, through
  // the page controller, whether or not this page is already mounted.
  WorkbenchPageController? _pages;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = context.read<WorkbenchPageController>();
    if (identical(next, _pages)) return;
    _pages?.removeListener(_applyPendingFilter);
    _pages = next..addListener(_applyPendingFilter);
    final pending = next.consumeRunsFilter();
    if (pending != null) _statusFilter = pending;
  }

  @override
  void dispose() {
    _pages?.removeListener(_applyPendingFilter);
    super.dispose();
  }

  void _applyPendingFilter() {
    final pending = _pages?.consumeRunsFilter();
    if (pending == null || !mounted) return;
    setState(() {
      _statusFilter = pending;
      _pipelineId = null;
    });
  }

  void _clearFilters() => setState(() {
    _statusFilter = RunsStatusFilter.all;
    _pipelineId = null;
  });

  void _openRun(_RunEntry entry) {
    final pages = context.read<WorkbenchPageController>();
    // REQ-UI-096 AC3: a waiting run's row (the start page's former Needs-you
    // list) lands answer-focused on its waiting node.
    final waitingNodeId = entry.waitingNodeId;
    if (waitingNodeId != null) {
      openRunToAnswer(
        pages,
        runId: entry.runId,
        pipelineId: entry.pipelineId,
        title: entry.pipelineName,
        nodeId: waitingNodeId,
      );
      return;
    }
    pages.open(
      WorkbenchPage(
        id: WorkbenchPage.idFor(
          kind: WorkbenchPageKind.runMonitor,
          runId: entry.runId,
        ),
        kind: WorkbenchPageKind.runMonitor,
        title: entry.pipelineName,
        pipelineId: entry.pipelineId,
        runId: entry.runId,
      ),
    );
  }

  // A run that just went terminal can briefly be in both the live and the
  // overview source; the terminal entry wins because it carries the final
  // status.
  List<_RunEntry> _mergedRuns(
    RunningPipelinesController runningPipelines,
    PipelineOverviewController overview,
  ) {
    final byRunId = <String, _RunEntry>{};
    for (final row in runningPipelines.runningRuns) {
      byRunId[row.runId] = _RunEntry(
        runId: row.runId,
        pipelineId: row.pipelineId,
        pipelineName: row.pipelineName,
        status: row.displayStatus,
        runNumber: row.run.runNumber,
        startedAt: row.run.startedAt,
        waitingNodeId: row.hitlNeededNodes.firstOrNull?.shortId,
      );
    }
    for (final terminal in overview.recentTerminalRuns) {
      byRunId[terminal.run.id] = _RunEntry(
        runId: terminal.run.id,
        pipelineId: terminal.pipelineId,
        pipelineName: terminal.pipelineName,
        status: terminal.run.status,
        runNumber: terminal.run.runNumber,
        startedAt: terminal.run.startedAt,
      );
    }
    // bug-004: a run the live source watched end. The overview controller
    // runs its own subscription and may not have seen the transition (yet,
    // or at all), so without this the run vanished from the list the moment
    // it left `runningRuns`. The overview's terminal entry, when present,
    // stays authoritative.
    for (final ended in runningPipelines.endedRuns) {
      byRunId.putIfAbsent(
        ended.runId,
        () => _RunEntry(
          runId: ended.runId,
          pipelineId: ended.pipelineId,
          pipelineName: ended.pipelineName,
          status: ended.run.status,
          runNumber: ended.run.runNumber,
          startedAt: ended.run.startedAt,
          ),
      );
    }
    final entries = byRunId.values.toList();
    entries.sort((a, b) {
      final byStart = b.startedAt.compareTo(a.startedAt);
      return byStart != 0 ? byStart : a.runId.compareTo(b.runId);
    });
    return entries;
  }

  @override
  Widget build(BuildContext context) {
    final runningPipelines = context.watch<RunningPipelinesController>();
    final overview = context.watch<PipelineOverviewController>();
    final content = _buildContent(context, runningPipelines, overview);
    if (!runningPipelines.mayBeOutOfDate && !overview.mayBeOutOfDate) {
      return content;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _DisconnectedNotice(),
        Expanded(child: content),
      ],
    );
  }

  Widget _buildContent(
    BuildContext context,
    RunningPipelinesController runningPipelines,
    PipelineOverviewController overview,
  ) {
    final initializationError = runningPipelines.initializationError;
    if (initializationError != null) {
      return Center(
        key: WorkbenchRunsDocument.errorKey,
        child: ErrorNotice(
          message: 'Could not connect to the server to load runs.',
          onRetry: () => unawaited(runningPipelines.retry()),
          details: initializationError,
        ),
      );
    }
    if (!runningPipelines.isInitialized || overview.isLoading) {
      return const SkeletonList(key: WorkbenchRunsDocument.loadingKey);
    }
    final all = _mergedRuns(runningPipelines, overview);
    if (all.isEmpty) {
      return EmptyState(
        key: WorkbenchRunsDocument.emptyKey,
        icon: Icons.play_circle_outline,
        title: 'No runs yet',
        message:
            'Launch a pipeline from the project overview to see it here.',
        actionLabel: 'Browse pipelines',
        onAction: () => WorkbenchDestinations.select(
          context.read<WorkbenchPageController>(),
          WorkbenchDestination.overview,
        ),
      );
    }

    final pipelineNames = <String, String>{
      for (final entry in all) entry.pipelineId: entry.pipelineName,
    };
    // A selected pipeline can vanish from the list; treat that as no filter.
    final selectedPipeline = pipelineNames.containsKey(_pipelineId)
        ? _pipelineId
        : null;
    final visible = all
        .where(
          (entry) =>
              entry.matches(_statusFilter) &&
              (selectedPipeline == null ||
                  entry.pipelineId == selectedPipeline),
        )
        .toList(growable: false);
    // Older pages hold finished runs only, so they cannot add to these two.
    final hasMore =
        _statusFilter != RunsStatusFilter.active &&
        _statusFilter != RunsStatusFilter.needsYou &&
        overview.hasMoreTerminalRuns(selectedPipeline);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _FilterBar(
          statusFilter: _statusFilter,
          pipelineId: selectedPipeline,
          pipelineNames: pipelineNames,
          onStatusChanged: (value) => setState(() => _statusFilter = value),
          onPipelineChanged: (value) => setState(() => _pipelineId = value),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.xs,
          ),
          child: Text(
            hasMore
                ? '${visible.length}+ runs'
                : countLabel(visible.length, 'run'),
            key: WorkbenchRunsDocument.countKey,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: context.tokens.colors.textMuted,
            ),
          ),
        ),
        const _ColumnHeader(),
        const Divider(height: 1),
        Expanded(
          child: visible.isEmpty
              ? EmptyState(
                  key: WorkbenchRunsDocument.filteredEmptyKey,
                  icon: Icons.filter_alt_off_outlined,
                  title: 'No runs match these filters',
                  message: 'Widen the status or pipeline filter.',
                  actionLabel: 'Clear filters',
                  onAction: _clearFilters,
                )
              : ListView(
                  key: WorkbenchRunsDocument.listKey,
                  children: [
                    for (final entry in visible)
                      WorkbenchRunRow(
                        key: WorkbenchRunsDocument.rowKey(entry.runId),
                        status: entry.status,
                        pipelineName: entry.pipelineName,
                        runNumber: entry.runNumber,
                        runId: entry.runId,
                        startedAt: entry.startedAt,
                        onTap: () => _openRun(entry),
                      ),
                  ],
                ),
        ),
        if (hasMore)
          Padding(
            padding: const EdgeInsets.all(AppSpacing.sm),
            child: Center(
              child: TextButton(
                key: WorkbenchRunsDocument.loadMoreKey,
                onPressed: overview.isLoadingMore
                    ? null
                    : () => unawaited(
                        overview.loadMoreTerminalRuns(selectedPipeline),
                      ),
                child: const Text('Load more runs'),
              ),
            ),
          ),
      ],
    );
  }
}

class _DisconnectedNotice extends StatelessWidget {
  const _DisconnectedNotice();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Container(
        key: WorkbenchRunsDocument.disconnectedKey,
        color: colors.errorContainer,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.sm,
        ),
        child: Row(
          children: [
            Icon(Icons.cloud_off_outlined, color: colors.onErrorContainer),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                'Connection to the server was interrupted. This list may be '
                'out of date.',
                style: TextStyle(color: colors.onErrorContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({
    required this.statusFilter,
    required this.pipelineId,
    required this.pipelineNames,
    required this.onStatusChanged,
    required this.onPipelineChanged,
  });

  final RunsStatusFilter statusFilter;
  final String? pipelineId;
  final Map<String, String> pipelineNames;
  final ValueChanged<RunsStatusFilter> onStatusChanged;
  final ValueChanged<String?> onPipelineChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final filter in RunsStatusFilter.values)
            ChoiceChip(
              key: WorkbenchRunsDocument.statusFilterKey(filter.name),
              label: Text(filter.label),
              selected: statusFilter == filter,
              onSelected: (_) => onStatusChanged(filter),
            ),
          DropdownButton<String?>(
            key: WorkbenchRunsDocument.pipelineFilterKey,
            value: pipelineId,
            items: [
              const DropdownMenuItem<String?>(
                value: null,
                child: Text('All pipelines'),
              ),
              for (final entry in pipelineNames.entries)
                DropdownMenuItem<String?>(
                  value: entry.key,
                  child: Text(entry.value),
                ),
            ],
            onChanged: onPipelineChanged,
          ),
        ],
      ),
    );
  }
}

class _ColumnHeader extends StatelessWidget {
  const _ColumnHeader();

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(
      context,
    ).textTheme.labelMedium?.copyWith(color: context.tokens.colors.textMuted);
    return Padding(
      key: WorkbenchRunsDocument.headerKey,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.xs,
      ),
      child: Text('Status · Pipeline · Run · Started', style: style),
    );
  }
}
