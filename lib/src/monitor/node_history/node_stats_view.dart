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

import '../../models/node_analytics.dart';
import '../../theme/app_tokens.dart';
import 'node_history_screen.dart';

// REQ-UI-112 AC-001: the aggregate figures over the filtered execution set.
// A null rate or statistic renders as `-`, never 0; a null cost renders as
// `not reported`.

/// Renders a 0..1 rate as a percent, or `-` when the server sent null.
String formatPercent(double? rate) =>
    rate == null ? '-' : '${(rate * 100).toStringAsFixed(1)}%';

/// Renders a duration in seconds, or `-` when the server sent null.
String formatSeconds(double? seconds) =>
    seconds == null ? '-' : seconds.toStringAsFixed(2);

/// Renders a mean, or `-` when the server sent null.
String formatMean(double? value) =>
    value == null ? '-' : value.toStringAsFixed(1);

/// Renders a cost figure, or `not reported` when nothing reported cost.
String formatCost(double? value) =>
    value == null ? 'not reported' : value.toStringAsFixed(4);

/// Renders an integer, or `-` when the server sent null.
String formatCount(int? value) => value == null ? '-' : '$value';

/// The inline error shown by one analytics view whose request failed.
class AnalyticsErrorText extends StatelessWidget {
  const AnalyticsErrorText({super.key, required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) {
    return Text(
      'Analytics could not be loaded: $error',
      key: NodeHistoryScreen.analyticsErrorKey,
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    );
  }
}

class NodeStatsView extends StatelessWidget {
  const NodeStatsView({
    super.key,
    required this.analytics,
    required this.error,
    required this.loading,
  });

  final NodeAnalytics? analytics;
  final Object? error;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final current = analytics;
    final Widget content;
    if (error != null) {
      content = AnalyticsErrorText(error: error!);
    } else if (current == null) {
      content = loading
          ? const Center(child: CircularProgressIndicator())
          : const Text('No analytics available.');
    } else {
      content = _buildMetrics(current.aggregates);
    }
    return KeyedSubtree(key: NodeHistoryScreen.nodeStatsKey, child: content);
  }

  Widget _buildMetrics(NodeAggregates aggregates) {
    final statuses = aggregates.statusCounts.entries
        .map((entry) => '${entry.key} ${entry.value}')
        .join(' · ');
    final tokenLines = <MapEntry<String, String>>[
      for (final kind in analyticsTokenKinds)
        MapEntry(
          'Tokens ${kind.replaceAll('_', ' ')}',
          _tokenLine(aggregates.tokens[kind]),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _metric('Executions', '${aggregates.executionCount}'),
        _metric('Statuses', statuses.isEmpty ? '-' : statuses),
        _metric('Failure rate', formatPercent(aggregates.failureRate)),
        _metric('Duration p50', '${formatSeconds(aggregates.duration.p50)} s'),
        _metric('Duration p95', '${formatSeconds(aggregates.duration.p95)} s'),
        _metric('Duration max', '${formatSeconds(aggregates.duration.max)} s'),
        for (final line in tokenLines) _metric(line.key, line.value),
        _metric('Cost total', formatCost(aggregates.cost.total)),
        _metric(
          'Cost mean',
          aggregates.cost.mean == null
              ? 'not reported'
              : '${formatCost(aggregates.cost.mean)} '
                  '(${aggregates.cost.reportedCount} reported)',
        ),
        _metric('Retry rate', formatPercent(aggregates.retryRate)),
        _metric(
          'Watchdog recovery rate',
          formatPercent(aggregates.watchdogRecoveryRate),
        ),
        _metric(
          'Watchdog recoveries',
          formatCount(aggregates.watchdogRecoveries),
        ),
      ],
    );
  }

  String _tokenLine(TokenStat? stat) {
    if (stat == null) {
      return '-';
    }
    return 'total ${formatCount(stat.total)} · mean ${formatMean(stat.mean)} '
        '(${stat.reportedCount} reported)';
  }

  Widget _metric(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 200,
            child: Text(label, style: AppTypeScale.caption),
          ),
          Expanded(
            child: Text(
              value,
              key: NodeHistoryScreen.statsMetricKey(label),
              style: AppTypeScale.identifier,
            ),
          ),
        ],
      ),
    );
  }
}
