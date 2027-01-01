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

import '../../copy/copy_format.dart';
import '../../models/node_analytics.dart';
import '../../models/pipeline_audit.dart';
import '../../theme/app_tokens.dart';
import '../node_history/node_stats_view.dart';
import '../node_history/node_trend_view.dart';
import 'audit_widgets.dart';

// REQ-UI-138: one node of the pipeline audit: its figures, and folded out its
// trend by time and by pack revision with the shifts at a revision boundary.
class AuditedNodeTile extends StatelessWidget {
  const AuditedNodeTile({
    super.key,
    required this.node,
    required this.minSample,
    this.isSelected = false,
    this.onSelected,
    this.onOpenHistory,
  });

  final AuditedNode node;
  final int minSample;
  final bool isSelected;

  /// Null when the server offers no deep audit to select the node for.
  final ValueChanged<bool>? onSelected;
  final VoidCallback? onOpenHistory;

  static Key selectKey(String identity) => Key('pipeline-audit-select-$identity');
  static Key expandKey(String identity) => Key('pipeline-audit-expand-$identity');
  static Key tooFewKey(String identity) =>
      Key('pipeline-audit-too-few-$identity');
  static Key revisionsKey(String identity) =>
      Key('pipeline-audit-revisions-$identity');
  static Key shiftKey(String identity, String metric) =>
      Key('pipeline-audit-shift-$identity-$metric');

  static String _metricLabel(String metric) => switch (metric) {
    'cost' => 'Mean cost',
    'tokens' => 'Mean tokens',
    'duration_seconds' => 'Median duration',
    'failure_rate' => 'Failure rate',
    'retry_rate' => 'Retry rate',
    'watchdog_repair_rate' => 'Watchdog repair rate',
    'skip_rate' => 'Skip rate',
    _ => metric.replaceAll('_', ' '),
  };

  static String _metricValue(String metric, double value) => switch (metric) {
    'cost' => formatCost(value),
    'tokens' => formatMean(value),
    'duration_seconds' => '${formatSeconds(value)} s',
    _ => formatPercent(value),
  };

  static String _revisionLabel(String? revision) => revision == null
      ? 'no recorded revision'
      : revision.length > 12
      ? revision.substring(0, 12)
      : revision;

  String get _figures {
    final aggregates = node.aggregates;
    return [
      ?node.nodeType,
      if (node.subRunDepth > 0) 'sub-run depth ${node.subRunDepth}',
      countLabel(node.executionCount, 'execution'),
      if (aggregates.failureRate != null)
        '${formatPercent(aggregates.failureRate)} failed',
      if (aggregates.duration.p50 != null)
        'median ${formatSeconds(aggregates.duration.p50)} s',
      if (aggregates.tokens['total']?.mean != null)
        'mean ${formatMean(aggregates.tokens['total']?.mean)} tokens',
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final onSelected = this.onSelected;
    return AuditCard(
      child: ExpansionTile(
        key: expandKey(node.nodeIdentity),
        tilePadding: EdgeInsets.zero,
        // In the title row, so the folded-out trend has the card's full width.
        leading: onSelected == null
            ? null
            : Checkbox(
                key: selectKey(node.nodeIdentity),
                semanticLabel: 'Select ${node.nodeIdentity} for a deep audit',
                value: isSelected,
                onChanged: (value) => onSelected(value ?? false),
              ),
        title: Text(node.nodeIdentity, style: AppTypeScale.identifier),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AuditCaption(_figures),
            if (node.tooFewRuns)
              AuditCaption(
                'Too few runs to judge: ${node.executionCount} of the '
                '$minSample executions needed.',
                key: tooFewKey(node.nodeIdentity),
              ),
          ],
        ),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        childrenPadding: const EdgeInsets.only(bottom: AppSpacing.sm),
        children: node.byTime.isEmpty
            ? const [Text('No execution in the audited runs.')]
            : _buildTrend(),
      ),
    );
  }

  List<Widget> _buildTrend() => [
    const AuditCaption('By time'),
    const SizedBox(height: AppSpacing.xs),
    NodeTrendView(analytics: _asAnalytics(), error: null, loading: false),
    const SizedBox(height: AppSpacing.md),
    const AuditCaption('By pack revision'),
    const SizedBox(height: AppSpacing.xs),
    SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: _buildRevisionTable(),
    ),
    for (final shift in node.shifts)
      Padding(
        padding: const EdgeInsets.only(top: AppSpacing.xs),
        child: Text(
          _shiftText(shift),
          key: shiftKey(node.nodeIdentity, shift.metric),
        ),
      ),
    if (onOpenHistory != null)
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: onOpenHistory,
          child: const Text('Open node history'),
        ),
      ),
  ];

  static String _shiftText(AuditShift shift) {
    final relative = shift.relativeChange;
    final change = relative == null
        ? ''
        : ' (${relative > 0 ? '+' : ''}${(relative * 100).round()}%)';
    return '${_metricLabel(shift.metric)} shifted from '
        '${_metricValue(shift.metric, shift.before)} to '
        '${_metricValue(shift.metric, shift.after)}$change at revision '
        '${_revisionLabel(shift.toPackRevision)}';
  }

  Widget _buildRevisionTable() => DataTable(
    key: revisionsKey(node.nodeIdentity),
    columns: const [
      DataColumn(label: Text('Revision')),
      DataColumn(label: Text('Executions'), numeric: true),
      DataColumn(label: Text('Failed'), numeric: true),
      DataColumn(label: Text('Retried'), numeric: true),
      DataColumn(label: Text('Repaired'), numeric: true),
      DataColumn(label: Text('Skipped'), numeric: true),
      DataColumn(label: Text('Median s'), numeric: true),
      DataColumn(label: Text('Mean tokens'), numeric: true),
      DataColumn(label: Text('Mean cost'), numeric: true),
    ],
    rows: [
      for (final block in node.byPackRevision)
        DataRow(
          cells: [
            DataCell(
              Text(
                _revisionLabel(block.packRevision),
                style: AppTypeScale.identifier,
              ),
            ),
            DataCell(Text('${block.executionCount}')),
            DataCell(Text(formatPercent(block.failureRate))),
            DataCell(Text(formatPercent(block.retryRate))),
            DataCell(Text(formatPercent(block.watchdogRepairRate))),
            DataCell(Text(formatPercent(block.skipRate))),
            DataCell(Text(formatSeconds(block.durationSeconds))),
            DataCell(Text(formatMean(block.tokens))),
            DataCell(Text(formatCost(block.cost))),
          ],
        ),
    ],
  );

  // The audit's points in the shape the node history's chart draws, with a
  // marker where the definition changed.
  NodeAnalytics _asAnalytics() {
    final hashByExecution = {
      for (final attempt in node.attempts)
        attempt.nodeRunId: attempt.definitionHash,
    };
    final series = <NodeSeriesPoint>[];
    String? previousHash;
    for (final point in node.byTime) {
      final hash = hashByExecution[point.nodeRunId];
      series.add(
        NodeSeriesPoint(
          nodeRunId: point.nodeRunId,
          runId: point.runId,
          status: point.status,
          startedAt: point.startedAt,
          durationSeconds: point.durationSeconds,
          attempt: point.attempt,
          definitionHash: hash,
          hashChanged: series.isNotEmpty && hash != previousHash,
          totalTokens: point.tokens,
          reportedCost: point.cost,
          watchdogRecoveries: point.watchdogRecoveries,
        ),
      );
      previousHash = hash;
    }
    return NodeAnalytics(
      nodeIdentity: node.nodeIdentity,
      aggregates: node.aggregates,
      series: series,
    );
  }
}
