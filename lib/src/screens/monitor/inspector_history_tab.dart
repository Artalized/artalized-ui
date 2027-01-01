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

import '../../copy/status_labels.dart';
import '../../models/node_history.dart';
import '../../monitor/node_history/node_history_screen.dart';
import '../../monitor/pipeline_monitor_api_service.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/relative_time.dart';

// REQ-UI-127: the inspector's History tab -- the node's recent executions
// across runs, newest first, read from the existing `node_history.list`
// message through [MonitorNodeHistorySource]. It is a compact list; the full
// filters, compare, stats and trend stay in the node history screen, which the
// rows and the "Open full history" action open.
class InspectorHistoryTab extends StatefulWidget {
  const InspectorHistoryTab({
    super.key,
    required this.service,
    required this.identity,
    required this.runId,
    required this.runLabelFor,
  });

  final PipelineMonitorApiService? service;

  // `<pack>:<pipeline>/<node_id>`; null when the current run holds no
  // execution of the node, in which case there is nothing to list.
  final String? identity;

  // The inspector's selected run: the execution of this run is marked current.
  final String? runId;

  // The run's display label (`#N`) for an execution's run id.
  final String Function(String runId) runLabelFor;

  // The newest executions requested; "Open full history" is the route to the
  // rest.
  static const recentLimit = 10;

  static const emptyKey = Key('inspector-history-empty');
  static const errorKey = Key('inspector-history-error');
  static const listKey = Key('inspector-history-list');
  static const openFullKey = Key('inspector-history-open-full');

  static Key rowKey(String nodeRunId) =>
      Key('inspector-history-row-$nodeRunId');
  static Key currentMarkerKey(String nodeRunId) =>
      Key('inspector-history-current-$nodeRunId');
  static Key runLabelKey(String nodeRunId) =>
      Key('inspector-history-run-$nodeRunId');
  static Key statusKey(String nodeRunId) =>
      Key('inspector-history-status-$nodeRunId');
  static Key startedKey(String nodeRunId) =>
      Key('inspector-history-started-$nodeRunId');
  static Key durationKey(String nodeRunId) =>
      Key('inspector-history-duration-$nodeRunId');
  static Key tokensKey(String nodeRunId) =>
      Key('inspector-history-tokens-$nodeRunId');

  @override
  State<InspectorHistoryTab> createState() => _InspectorHistoryTabState();
}

class _InspectorHistoryTabState extends State<InspectorHistoryTab> {
  List<NodeExecutionSummary>? _executions;
  Object? _error;

  MonitorNodeHistorySource? get _source {
    final service = widget.service;
    return service is MonitorNodeHistorySource
        ? service as MonitorNodeHistorySource
        : null;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(InspectorHistoryTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.identity != widget.identity ||
        !identical(oldWidget.service, widget.service)) {
      _executions = null;
      _error = null;
      _load();
    }
  }

  Future<void> _load() async {
    final source = _source;
    final identity = widget.identity;
    if (source == null || identity == null) {
      return;
    }
    try {
      final page = await source.listNodeHistory(
        identity,
        limit: InspectorHistoryTab.recentLimit,
      );
      if (mounted && identity == widget.identity) {
        setState(() => _executions = page.executions);
      }
    } catch (error) {
      if (mounted && identity == widget.identity) {
        setState(() => _error = error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_source == null || widget.identity == null) {
      return _empty();
    }
    final executions = _executions;
    if (executions == null) {
      if (_error != null) {
        return Center(
          key: InspectorHistoryTab.errorKey,
          child: Text('History could not be loaded: $_error'),
        );
      }
      return const Center(child: CircularProgressIndicator());
    }
    if (executions.isEmpty) {
      return _empty();
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        key: InspectorHistoryTab.listKey,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              key: InspectorHistoryTab.openFullKey,
              icon: const Icon(Icons.history),
              label: const Text('Open full history'),
              onPressed: _openFullHistory,
            ),
          ),
          for (final execution in executions) _row(context, execution),
        ],
      ),
    );
  }

  Widget _empty() {
    return const Center(
      key: InspectorHistoryTab.emptyKey,
      child: Text('No history is recorded for this node.'),
    );
  }

  Widget _row(BuildContext context, NodeExecutionSummary execution) {
    final id = execution.nodeRunId;
    final isCurrent = widget.runId != null && execution.runId == widget.runId;
    final started = execution.startedAt;
    final duration = execution.durationSeconds;
    final tokens = execution.totalTokens;
    return ListTile(
      key: InspectorHistoryTab.rowKey(id),
      dense: true,
      selected: isCurrent,
      title: Row(
        children: [
          Text(
            widget.runLabelFor(execution.runId),
            key: InspectorHistoryTab.runLabelKey(id),
            style: AppTypeScale.identifier,
          ),
          const SizedBox(width: AppSpacing.md),
          Text(
            runStatusLabel(execution.status),
            key: InspectorHistoryTab.statusKey(id),
          ),
          if (isCurrent) ...[
            const SizedBox(width: AppSpacing.md),
            Chip(
              key: InspectorHistoryTab.currentMarkerKey(id),
              label: const Text('Current run'),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ],
      ),
      subtitle: Wrap(
        spacing: AppSpacing.md,
        children: [
          started == null
              ? Text('-', key: InspectorHistoryTab.startedKey(id))
              : RelativeTimestamp(
                  started,
                  key: InspectorHistoryTab.startedKey(id),
                  style: AppTypeScale.caption,
                ),
          Text(
            duration == null ? '-' : '${duration}s',
            key: InspectorHistoryTab.durationKey(id),
            style: AppTypeScale.caption,
          ),
          Text(
            tokens == null ? '-' : '$tokens tokens',
            key: InspectorHistoryTab.tokensKey(id),
            style: AppTypeScale.caption,
          ),
        ],
      ),
      onTap: () => _openExecution(execution),
    );
  }

  void _openExecution(NodeExecutionSummary execution) {
    openNodeHistory(
      context,
      widget.service,
      widget.identity!,
      initialNodeRunId: execution.nodeRunId,
    );
  }

  void _openFullHistory() {
    openNodeHistory(context, widget.service, widget.identity!);
  }
}
