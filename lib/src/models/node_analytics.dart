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

import 'package:flutter/foundation.dart';

// REQ-UI-112: parsed shapes of the server's `node_history_analytics` and
// `node_history_comparison` messages. The server owns every figure; a null on
// the wire stays null here (never 0).

/// The token kinds the metric block reports, in display order.
const List<String> analyticsTokenKinds = [
  'input',
  'output',
  'cache_creation',
  'cache_read',
  'thinking',
  'total',
];

int? _intOrNull(Object? raw) => raw is num ? raw.toInt() : null;

double? _doubleOrNull(Object? raw) => raw is num ? raw.toDouble() : null;

Map<String, dynamic> _mapOrEmpty(Object? raw) =>
    raw is Map ? Map<String, dynamic>.from(raw) : const <String, dynamic>{};

@immutable
class TokenStat {
  const TokenStat({this.total, this.mean, this.reportedCount = 0});

  final int? total;
  final double? mean;
  final int reportedCount;

  factory TokenStat.fromJson(Map<String, dynamic> json) => TokenStat(
        total: _intOrNull(json['total']),
        mean: _doubleOrNull(json['mean']),
        reportedCount: _intOrNull(json['reported_count']) ?? 0,
      );
}

@immutable
class DurationStats {
  const DurationStats({this.p50, this.p95, this.max, this.sampleCount = 0});

  final double? p50;
  final double? p95;
  final double? max;
  final int sampleCount;

  factory DurationStats.fromJson(Map<String, dynamic> json) => DurationStats(
        p50: _doubleOrNull(json['p50']),
        p95: _doubleOrNull(json['p95']),
        max: _doubleOrNull(json['max']),
        sampleCount: _intOrNull(json['sample_count']) ?? 0,
      );
}

@immutable
class CostStat {
  const CostStat({this.total, this.mean, this.reportedCount = 0});

  final double? total;
  final double? mean;
  final int reportedCount;

  factory CostStat.fromJson(Map<String, dynamic> json) => CostStat(
        total: _doubleOrNull(json['total']),
        mean: _doubleOrNull(json['mean']),
        reportedCount: _intOrNull(json['reported_count']) ?? 0,
      );
}

@immutable
class NodeAggregates {
  const NodeAggregates({
    required this.executionCount,
    this.statusCounts = const {},
    this.failureRate,
    this.duration = const DurationStats(),
    this.tokens = const {},
    this.cost = const CostStat(),
    this.retryRate,
    this.watchdogRecoveryRate,
    this.watchdogRecoveries,
  });

  final int executionCount;
  final Map<String, int> statusCounts;
  final double? failureRate;
  final DurationStats duration;

  /// Keyed by [analyticsTokenKinds].
  final Map<String, TokenStat> tokens;
  final CostStat cost;
  final double? retryRate;
  final double? watchdogRecoveryRate;
  final int? watchdogRecoveries;

  factory NodeAggregates.fromJson(Map<String, dynamic> json) {
    final rawStatuses = _mapOrEmpty(json['status_counts']);
    final rawTokens = _mapOrEmpty(json['tokens']);
    return NodeAggregates(
      executionCount: _intOrNull(json['execution_count']) ?? 0,
      statusCounts: {
        for (final entry in rawStatuses.entries)
          entry.key: _intOrNull(entry.value) ?? 0,
      },
      failureRate: _doubleOrNull(json['failure_rate']),
      duration:
          DurationStats.fromJson(_mapOrEmpty(json['duration_seconds'])),
      tokens: {
        for (final entry in rawTokens.entries)
          entry.key: TokenStat.fromJson(_mapOrEmpty(entry.value)),
      },
      cost: CostStat.fromJson(_mapOrEmpty(json['cost'])),
      retryRate: _doubleOrNull(json['retry_rate']),
      watchdogRecoveryRate: _doubleOrNull(json['watchdog_recovery_rate']),
      watchdogRecoveries: _intOrNull(json['watchdog_recoveries']),
    );
  }
}

@immutable
class NodeSeriesPoint {
  const NodeSeriesPoint({
    required this.nodeRunId,
    required this.runId,
    required this.status,
    this.startedAt,
    this.durationSeconds,
    this.attempt,
    this.definitionHash,
    this.hashChanged = false,
    this.totalTokens,
    this.reportedCost,
    this.watchdogRecoveries,
  });

  final String nodeRunId;
  final String runId;
  final String status;
  final String? startedAt;
  final double? durationSeconds;
  final int? attempt;
  final String? definitionHash;
  final bool hashChanged;
  final int? totalTokens;
  final double? reportedCost;
  final int? watchdogRecoveries;

  factory NodeSeriesPoint.fromJson(Map<String, dynamic> json) =>
      NodeSeriesPoint(
        nodeRunId: json['node_run_id'] as String? ?? '',
        runId: json['run_id'] as String? ?? '',
        status: json['status'] as String? ?? 'unknown',
        startedAt: json['start_timestamp'] as String?,
        durationSeconds: _doubleOrNull(json['duration_seconds']),
        attempt: _intOrNull(json['attempt']),
        definitionHash: json['definition_hash'] as String?,
        hashChanged: json['hash_changed'] == true,
        totalTokens: _intOrNull(json['total_tokens']),
        reportedCost: _doubleOrNull(json['reported_cost']),
        watchdogRecoveries: _intOrNull(json['watchdog_recoveries']),
      );
}

@immutable
class NodeAnalytics {
  const NodeAnalytics({
    required this.nodeIdentity,
    required this.aggregates,
    this.series = const [],
    this.seriesTruncated = false,
  });

  final String nodeIdentity;
  final NodeAggregates aggregates;
  final List<NodeSeriesPoint> series;
  final bool seriesTruncated;

  factory NodeAnalytics.fromJson(Map<String, dynamic> json) => NodeAnalytics(
        nodeIdentity: json['node_identity'] as String? ?? '',
        aggregates: NodeAggregates.fromJson(_mapOrEmpty(json['aggregates'])),
        series: [
          for (final point in (json['series'] as List<dynamic>? ?? const []))
            NodeSeriesPoint.fromJson(_mapOrEmpty(point)),
        ],
        seriesTruncated: json['series_truncated'] == true,
      );
}

@immutable
class MetricDelta {
  const MetricDelta({this.absolute, this.relative});

  final double? absolute;
  final double? relative;

  factory MetricDelta.fromJson(Map<String, dynamic> json) => MetricDelta(
        absolute: _doubleOrNull(json['absolute']),
        relative: _doubleOrNull(json['relative']),
      );
}

@immutable
class ComparisonSide {
  const ComparisonSide({
    required this.hashPrefix,
    required this.aggregates,
    this.definitionHash,
  });

  final String hashPrefix;

  /// The resolved full hash, or null when nothing matched the prefix.
  final String? definitionHash;
  final NodeAggregates aggregates;

  factory ComparisonSide.fromJson(Map<String, dynamic> json) => ComparisonSide(
        hashPrefix: json['hash_prefix'] as String? ?? '',
        definitionHash: json['definition_hash'] as String?,
        aggregates: NodeAggregates.fromJson(_mapOrEmpty(json['aggregates'])),
      );
}

@immutable
class NodeComparison {
  const NodeComparison({
    required this.a,
    required this.b,
    this.minSample,
    this.delta,
    this.reason,
  });

  final int? minSample;
  final ComparisonSide a;
  final ComparisonSide b;

  /// Metric path to change from side A to side B; null when a side is below
  /// the minimum sample (then [reason] says why).
  final Map<String, MetricDelta>? delta;
  final String? reason;

  factory NodeComparison.fromJson(Map<String, dynamic> json) {
    final rawDelta = json['delta'];
    return NodeComparison(
      minSample: _intOrNull(json['min_sample']),
      a: ComparisonSide.fromJson(_mapOrEmpty(json['a'])),
      b: ComparisonSide.fromJson(_mapOrEmpty(json['b'])),
      delta: rawDelta is Map
          ? {
              for (final entry in rawDelta.entries)
                entry.key as String:
                    MetricDelta.fromJson(_mapOrEmpty(entry.value)),
            }
          : null,
      reason: json['reason'] as String?,
    );
  }
}
