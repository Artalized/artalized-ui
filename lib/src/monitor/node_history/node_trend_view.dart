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

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;

import 'package:flutter/material.dart';

import '../../models/node_analytics.dart';
import '../../theme/app_tokens.dart';
import 'node_history_screen.dart';
import 'node_stats_view.dart';

// REQ-UI-112 AC-002: one point per execution, ascending by start time, with a
// vertical marker wherever the definition hash changed from the previous
// point. The chart is hand-drawn; the markers are real widgets so they stay
// countable.

/// The metrics the trend chart can plot.
enum TrendMetric {
  duration('Duration (s)'),
  totalTokens('Total tokens'),
  cost('Cost');

  const TrendMetric(this.label);

  final String label;

  double? valueOf(NodeSeriesPoint point) => switch (this) {
        TrendMetric.duration => point.durationSeconds,
        TrendMetric.totalTokens => point.totalTokens?.toDouble(),
        TrendMetric.cost => point.reportedCost,
      };
}

class NodeTrendView extends StatefulWidget {
  const NodeTrendView({
    super.key,
    required this.analytics,
    required this.error,
    required this.loading,
  });

  final NodeAnalytics? analytics;
  final Object? error;
  final bool loading;

  @override
  State<NodeTrendView> createState() => _NodeTrendViewState();
}

class _NodeTrendViewState extends State<NodeTrendView> {
  static const double _chartHeight = 220;
  TrendMetric _metric = TrendMetric.duration;

  @override
  Widget build(BuildContext context) {
    final current = widget.analytics;
    final Widget content;
    if (widget.error != null) {
      content = AnalyticsErrorText(error: widget.error!);
    } else if (current == null) {
      content = widget.loading
          ? const Center(child: CircularProgressIndicator())
          : const Text('No analytics available.');
    } else {
      content = _buildTrend(context, current);
    }
    return KeyedSubtree(key: NodeHistoryScreen.nodeTrendKey, child: content);
  }

  Widget _buildTrend(BuildContext context, NodeAnalytics analytics) {
    final series = analytics.series;
    if (series.isEmpty) {
      return const Text('No executions to chart.');
    }
    final changes = [
      for (final point in series)
        if (point.hashChanged) point,
    ];
    final hasValues = series.any((point) => _metric.valueOf(point) != null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<TrendMetric>(
          segments: [
            for (final metric in TrendMetric.values)
              ButtonSegment<TrendMetric>(
                value: metric,
                label: Text(
                  metric.label,
                  key: NodeHistoryScreen.trendMetricKey(metric.name),
                ),
              ),
          ],
          selected: {_metric},
          onSelectionChanged: (selection) =>
              setState(() => _metric = selection.first),
        ),
        const SizedBox(height: AppSpacing.md),
        if (analytics.seriesTruncated)
          const Padding(
            padding: EdgeInsets.only(bottom: AppSpacing.sm),
            child: Text(
              'showing newest ${NodeHistoryScreen.seriesLimit}',
              key: NodeHistoryScreen.seriesTruncatedKey,
            ),
          ),
        if (!hasValues)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Text(
              _metric == TrendMetric.cost
                  ? 'not reported'
                  : 'No values reported for this metric.',
            ),
          ),
        SizedBox(
          height: _chartHeight,
          child: LayoutBuilder(
            builder: (context, constraints) =>
                _buildChart(context, series, constraints.maxWidth),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        for (final point in changes)
          Text(
            'Definition changed to ${shortDefinitionHash(point.definitionHash ?? '-')}'
            ' at ${point.startedAt ?? '-'}',
            style: AppTypeScale.caption,
          ),
      ],
    );
  }

  Widget _buildChart(
    BuildContext context,
    List<NodeSeriesPoint> series,
    double width,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final values = [for (final point in series) _metric.valueOf(point)];
    return Stack(
      children: [
        Positioned.fill(
          child: CustomPaint(
            painter: TrendChartPainter(
              values: values,
              // accent: the metric series line, the one data mark the chart exists to show.
              lineColor: scheme.primary,
              axisColor: scheme.outline,
            ),
          ),
        ),
        for (var index = 0; index < series.length; index++)
          if (series[index].hashChanged)
            Positioned(
              key: NodeHistoryScreen.hashMarkerKey(series[index].nodeRunId),
              left: TrendChartPainter.xFor(index, series.length, width),
              top: 0,
              bottom: 0,
              child: Container(width: 2, color: scheme.tertiary),
            ),
      ],
    );
  }
}

/// Paints the polyline of [values] (null entries leave a gap) over a baseline.
class TrendChartPainter extends CustomPainter {
  const TrendChartPainter({
    required this.values,
    required this.lineColor,
    required this.axisColor,
  });

  static const double padding = 8;

  final List<double?> values;
  final Color lineColor;
  final Color axisColor;

  /// The x position of point [index] of [count] across [width].
  static double xFor(int index, int count, double width) {
    final span = width - 2 * padding;
    return count <= 1 ? width / 2 : padding + span * index / (count - 1);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final axisPaint = Paint()
      ..color = axisColor
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(padding, size.height - padding),
      Offset(size.width - padding, size.height - padding),
      axisPaint,
    );
    final present = values.whereType<double>().toList();
    if (present.isEmpty) {
      return;
    }
    final low = present.reduce(math.min);
    final high = present.reduce(math.max);
    final range = high - low;
    final linePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final dotPaint = Paint()..color = lineColor;
    Offset? previous;
    for (var index = 0; index < values.length; index++) {
      final value = values[index];
      if (value == null) {
        previous = null;
        continue;
      }
      final fraction = range == 0 ? 0.5 : (value - low) / range;
      final point = Offset(
        xFor(index, values.length, size.width),
        size.height - padding - fraction * (size.height - 2 * padding),
      );
      if (previous != null) {
        canvas.drawLine(previous, point, linePaint);
      }
      canvas.drawCircle(point, 3, dotPaint);
      previous = point;
    }
  }

  @override
  bool shouldRepaint(TrendChartPainter oldDelegate) =>
      !listEquals(oldDelegate.values, values) ||
      oldDelegate.lineColor != lineColor ||
      oldDelegate.axisColor != axisColor;
}
