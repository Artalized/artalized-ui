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

import '../models/node_analytics.dart';

// REQ-UI-112: offline node analytics for the demo. The fixtures are computed
// with the server's rules (failed / (completed + failed), nearest-rank
// percentiles, NULL-excluded means, delta = B minus A) and returned through
// the same wire parsers the real service uses, so the views render the
// server's shapes without a server.

/// The identity the demo node-history screen and pipeline editor open.
const String demoDraftIdentity = 'demo:demo-pipeline/draft';
const String demoResearchIdentity = 'demo:demo-pipeline/research';

/// The identity of the seeded run's `narrate` node (REQ-UI-127): its run
/// monitor inspector shows a History tab backed by four executions, one per
/// seeded run of the demo pipeline.
const String demoNarrateIdentity = 'demo:demo-pipeline/narrate';
const String demoSubRunIdentity = 'demo:demo-review-subpipeline/check';

/// Hashes of the draft node's definition: 12 executions each of `-a` and `-b`
/// (a delta case) and 3 of `-c` (the insufficient-sample case).
const String demoHashA = 'demo-hash-a';
const String demoHashB = 'demo-hash-b';
const String demoHashC = 'demo-hash-c';

const int _defaultMinSample = 5;
const List<String> _tokenKinds = [
  'input',
  'output',
  'cache_creation',
  'cache_read',
  'thinking',
];
const List<String> _comparedMetrics = [
  'failure_rate',
  'duration_seconds.p50',
  'duration_seconds.p95',
  'duration_seconds.max',
  'tokens.input.mean',
  'tokens.output.mean',
  'tokens.cache_creation.mean',
  'tokens.cache_read.mean',
  'tokens.thinking.mean',
  'tokens.total.mean',
  'cost.mean',
  'retry_rate',
  'watchdog_recovery_rate',
];

/// One demo node execution, carrying only what the aggregates read.
class DemoExecution {
  const DemoExecution({
    required this.nodeRunId,
    required this.identity,
    required this.status,
    required this.startedAt,
    required this.durationSeconds,
    required this.definitionHash,
    this.subRunDepth = 0,
    this.attempt = 1,
    this.usage = const {},
    this.reportedCost,
    this.watchdogRecoveries = 0,
  });

  final String nodeRunId;
  final String identity;
  final String status;
  final String startedAt;
  final double durationSeconds;
  final String definitionHash;
  final int subRunDepth;
  final int attempt;

  /// Token kind (see [_tokenKinds]) to count; an absent kind was not reported.
  final Map<String, int> usage;
  final double? reportedCost;
  final int watchdogRecoveries;

  int? get totalTokens =>
      usage.isEmpty ? null : usage.values.fold<int>(0, (sum, v) => sum + v);
}

/// The draft node's 27 executions, oldest first: every sixth failed (and was
/// retried), cost is reported on most, one recovered through the watchdog.
List<DemoExecution> _draftExecutions() => [
  for (var index = 1; index <= 27; index++)
    DemoExecution(
      nodeRunId: 'demo-nr-$index',
      identity: demoDraftIdentity,
      status: index % 6 == 0 ? 'failed' : 'completed',
      startedAt: '2026-10-${index.toString().padLeft(2, '0')}T10:00:00Z',
      durationSeconds: 2.0 + index / 10,
      definitionHash: index > 24
          ? demoHashC
          : index > 12
          ? demoHashB
          : demoHashA,
      attempt: index % 6 == 0 ? 2 : 1,
      usage: {
        'input': 400 + index * 20,
        'output': 300 + index * 10,
        'cache_creation': 100 + index * 5,
        'cache_read': 150 + index * 5,
        'thinking': 50,
      },
      reportedCost: index % 4 == 0 ? null : 0.02 + index * 0.001,
      watchdogRecoveries: index == 18 ? 2 : 0,
    ),
];

List<DemoExecution> _generated(
  String identity, {
  required int count,
  required int subRunDepth,
  required int failureEvery,
  required double baseDuration,
  required int baseTokens,
}) => [
  for (var index = 1; index <= count; index++)
    DemoExecution(
      nodeRunId: '${identity.split('/').last}-$index',
      identity: identity,
      status: index % failureEvery == 0 ? 'failed' : 'completed',
      startedAt: '2026-10-${index.toString().padLeft(2, '0')}T11:00:00Z',
      durationSeconds: baseDuration + index,
      definitionHash: 'demo-hash-a',
      subRunDepth: subRunDepth,
      usage: {'input': baseTokens + index * 10, 'output': baseTokens ~/ 4},
    ),
];

final List<DemoExecution> _demoExecutions = [
  ..._draftExecutions(),
  ..._generated(
    demoResearchIdentity,
    count: 10,
    subRunDepth: 0,
    failureEvery: 10,
    baseDuration: 4,
    baseTokens: 2400,
  ),
  ..._generated(
    demoSubRunIdentity,
    count: 6,
    subRunDepth: 1,
    failureEvery: 3,
    baseDuration: 20,
    baseTokens: 600,
  ),
];

double _round(double value, int digits) {
  final factor = math.pow(10, digits).toDouble();
  return (value * factor).round() / factor;
}

double _nearestRank(List<double> sorted, double fraction) =>
    sorted[math.max((fraction * sorted.length).ceil(), 1) - 1];

Map<String, dynamic> _valueBlock(List<num> values, num? emptyTotal) {
  if (values.isEmpty) {
    return {'total': emptyTotal, 'mean': null, 'reported_count': 0};
  }
  final total = values.fold<num>(0, (sum, v) => sum + v);
  return {
    'total': total is double ? _round(total, 6) : total,
    'mean': _round(total / values.length, 4),
    'reported_count': values.length,
  };
}

/// The server's metric block over [rows].
Map<String, dynamic> demoAggregateJson(List<DemoExecution> rows) {
  int count(String status) => rows.where((e) => e.status == status).length;
  final judged = count('completed') + count('failed');
  final durations =
      rows
          .where((e) => e.status == 'completed' || e.status == 'failed')
          .map((e) => e.durationSeconds)
          .toList()
        ..sort();
  final totals = [
    for (final row in rows)
      if (row.totalTokens != null) row.totalTokens!,
  ];
  double? rate(int part, int whole) =>
      whole == 0 ? null : _round(part / whole, 4);
  return {
    'execution_count': rows.length,
    'status_counts': {
      'completed': count('completed'),
      'failed': count('failed'),
      'cancelled': count('cancelled'),
      'skipped': count('skipped'),
      'other': rows.length - count('completed') - count('failed') -
          count('cancelled') - count('skipped'),
    },
    'failure_rate': rate(count('failed'), judged),
    'duration_seconds': durations.isEmpty
        ? {'p50': null, 'p95': null, 'max': null, 'sample_count': 0}
        : {
            'p50': _round(_nearestRank(durations, 0.5), 3),
            'p95': _round(_nearestRank(durations, 0.95), 3),
            'max': _round(durations.last, 3),
            'sample_count': durations.length,
          },
    'tokens': {
      for (final kind in _tokenKinds)
        kind: _valueBlock([
          for (final row in rows)
            if (row.usage.containsKey(kind)) row.usage[kind]!,
        ], 0),
      'total': _valueBlock(totals, 0),
    },
    'cost': _valueBlock([
      for (final row in rows)
        if (row.reportedCost != null) row.reportedCost!,
    ], null),
    'retry_rate': rate(rows.where((e) => e.attempt > 1).length, rows.length),
    'watchdog_recovery_rate': rate(
      rows.where((e) => e.watchdogRecoveries > 0).length,
      rows.length,
    ),
    'watchdog_recoveries': rows.fold<int>(0, (s, e) => s + e.watchdogRecoveries),
  };
}

List<DemoExecution> _filtered(
  String identity,
  Map<String, Object> filters,
) => [
  for (final row in _demoExecutions)
    if (row.identity == identity &&
        (filters['status'] == null || row.status == filters['status']) &&
        (filters['definition_hash'] == null ||
            row.definitionHash.startsWith('${filters['definition_hash']}')))
      row,
];

/// The aggregates and time series of [identity] under [filters] (`status`,
/// `definition_hash`), oldest point first with hash-change flags.
NodeAnalytics demoNodeAnalytics(
  String identity,
  Map<String, Object> filters,
) {
  final rows = _filtered(identity, filters);
  String? previousHash;
  final series = <Map<String, dynamic>>[];
  for (final row in rows) {
    series.add({
      'node_run_id': row.nodeRunId,
      'run_id': 'demo-run-${row.nodeRunId.split('-').last}',
      'start_timestamp': row.startedAt,
      'status': row.status,
      'duration_seconds': row.durationSeconds,
      'attempt': row.attempt,
      'definition_hash': row.definitionHash,
      'hash_changed':
          previousHash != null && previousHash != row.definitionHash,
      'total_tokens': row.totalTokens,
      'reported_cost': row.reportedCost,
      'watchdog_recoveries': row.watchdogRecoveries,
    });
    previousHash = row.definitionHash;
  }
  return NodeAnalytics.fromJson({
    'node_identity': identity,
    'aggregates': demoAggregateJson(rows),
    'series': series,
    'series_truncated': false,
  });
}

Map<String, dynamic> _side(String identity, String prefix) {
  final rows = _filtered(identity, {'definition_hash': prefix});
  return {
    'hash_prefix': prefix,
    'definition_hash': rows.isEmpty ? null : rows.first.definitionHash,
    'aggregates': demoAggregateJson(rows),
  };
}

num? _metric(Map<String, dynamic> aggregates, String path) {
  Object? value = aggregates;
  for (final part in path.split('.')) {
    value = (value as Map<String, dynamic>)[part];
  }
  return value as num?;
}

String? _insufficientReason(int countA, int countB, int minSample) {
  final shortA = countA < minSample;
  final shortB = countB < minSample;
  if (shortA && shortB) {
    return 'side A has $countA executions and side B has $countB executions, '
        'below the minimum sample of $minSample';
  }
  if (shortA) {
    return 'side A has $countA executions, below the minimum sample of '
        '$minSample';
  }
  if (shortB) {
    return 'side B has $countB executions, below the minimum sample of '
        '$minSample';
  }
  return null;
}

/// Compares two definition hashes (prefixes) of [identity]; the delta is null,
/// with the server's reason text, when a side is under [minSample].
NodeComparison demoNodeComparison(
  String identity,
  String hashA,
  String hashB,
  int? minSample,
) {
  final effectiveMinSample = minSample ?? _defaultMinSample;
  final sideA = _side(identity, hashA);
  final sideB = _side(identity, hashB);
  final aggregatesA = sideA['aggregates'] as Map<String, dynamic>;
  final aggregatesB = sideB['aggregates'] as Map<String, dynamic>;
  final reason = _insufficientReason(
    aggregatesA['execution_count'] as int,
    aggregatesB['execution_count'] as int,
    effectiveMinSample,
  );
  Map<String, dynamic>? delta;
  if (reason == null) {
    delta = {
      for (final path in _comparedMetrics)
        path: _delta(_metric(aggregatesA, path), _metric(aggregatesB, path)),
    };
  }
  return NodeComparison.fromJson({
    'node_identity': identity,
    'min_sample': effectiveMinSample,
    'a': sideA,
    'b': sideB,
    'delta': delta,
    'reason': reason,
  });
}

/// The before and after of a merged patch, in the wire's shape.
Map<String, dynamic> demoDefinitionChange(
  List<DemoExecution> before,
  List<DemoExecution> after,
) {
  final aggregatesBefore = demoAggregateJson(before);
  final aggregatesAfter = demoAggregateJson(after);
  return {
    'before_hash': before.first.definitionHash,
    'after_hash': after.first.definitionHash,
    'before': aggregatesBefore,
    'after': aggregatesAfter,
    'delta': {
      for (final path in _comparedMetrics)
        path: _delta(
          _metric(aggregatesBefore, path),
          _metric(aggregatesAfter, path),
        ),
    },
    'reason': null,
  };
}

Map<String, dynamic> _delta(num? before, num? after) {
  if (before == null || after == null) {
    return {'absolute': null, 'relative': null};
  }
  final absolute = after - before;
  return {
    'absolute': _round(absolute.toDouble(), 6),
    'relative': before == 0 ? null : _round(absolute / before, 4),
  };
}
