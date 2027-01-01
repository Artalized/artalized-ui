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

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

// REQ-UI-112: wire parsing of the node-analytics messages. Nulls stay null.

Map<String, dynamic> _aggregates({
  bool withCost = false,
  bool withTokens = true,
}) =>
    {
      'execution_count': 24,
      'status_counts': {'completed': 20, 'failed': 4},
      'failure_rate': 0.1667,
      'duration_seconds': {'p50': 3.2, 'p95': 4.3, 'max': 4.4, 'sample_count': 24},
      'tokens': {
        'input': {
          'total': 1200,
          'mean': withTokens ? 50.0 : null,
          'reported_count': 24,
        },
        'output': {'total': 0, 'mean': null, 'reported_count': 0},
      },
      'cost': withCost
          ? {'total': 1.5, 'mean': 0.0625, 'reported_count': 24}
          : {'total': null, 'mean': null, 'reported_count': 0},
      'retry_rate': 0.1667,
      'watchdog_recovery_rate': 0.0,
      'watchdog_recoveries': 0,
    };

void main() {
  test('aggregates parse every metric and keep nulls null', () {
    final aggregates = NodeAggregates.fromJson(_aggregates());

    expect(aggregates.executionCount, 24);
    expect(aggregates.statusCounts['failed'], 4);
    expect(aggregates.failureRate, 0.1667);
    expect(aggregates.duration.p95, 4.3);
    expect(aggregates.duration.sampleCount, 24);
    expect(aggregates.tokens['input']!.mean, 50.0);
    expect(aggregates.tokens['output']!.mean, isNull);
    expect(aggregates.tokens['output']!.reportedCount, 0);
    expect(aggregates.cost.total, isNull);
    expect(aggregates.cost.mean, isNull);
    expect(aggregates.watchdogRecoveryRate, 0.0);
  });

  test('empty execution set parses null rates, not zeros', () {
    final aggregates = NodeAggregates.fromJson({
      'execution_count': 0,
      'failure_rate': null,
      'duration_seconds': {'p50': null, 'p95': null, 'max': null, 'sample_count': 0},
      'retry_rate': null,
    });

    expect(aggregates.failureRate, isNull);
    expect(aggregates.duration.p50, isNull);
    expect(aggregates.retryRate, isNull);
  });

  test('analytics parses the series and the hash-changed flag', () {
    final analytics = NodeAnalytics.fromJson({
      'node_identity': 'pack:pipe/node',
      'aggregates': _aggregates(),
      'series_truncated': true,
      'series': [
        {
          'node_run_id': 'nr-1',
          'run_id': 'run-1',
          'start_timestamp': '2026-01-01T00:00:00Z',
          'status': 'completed',
          'duration_seconds': 3.0,
          'attempt': 1,
          'definition_hash': 'aaa',
          'hash_changed': false,
          'total_tokens': 10,
          'reported_cost': null,
          'watchdog_recoveries': 0,
        },
        {
          'node_run_id': 'nr-2',
          'run_id': 'run-2',
          'status': 'failed',
          'duration_seconds': null,
          'definition_hash': 'bbb',
          'hash_changed': true,
          'total_tokens': null,
          'reported_cost': 0.5,
        },
      ],
    });

    expect(analytics.nodeIdentity, 'pack:pipe/node');
    expect(analytics.seriesTruncated, isTrue);
    expect(analytics.series, hasLength(2));
    expect(analytics.series[0].hashChanged, isFalse);
    expect(analytics.series[0].reportedCost, isNull);
    expect(analytics.series[1].hashChanged, isTrue);
    expect(analytics.series[1].durationSeconds, isNull);
    expect(analytics.series[1].totalTokens, isNull);
    expect(analytics.series[1].reportedCost, 0.5);
  });

  test('comparison parses a delta map including null metric deltas', () {
    final comparison = NodeComparison.fromJson({
      'min_sample': 5,
      'a': {
        'hash_prefix': 'aaa',
        'definition_hash': 'aaaFULL',
        'aggregates': _aggregates(),
      },
      'b': {
        'hash_prefix': 'bbb',
        'definition_hash': 'bbbFULL',
        'aggregates': _aggregates(withCost: true),
      },
      'delta': {
        'failure_rate': {'absolute': -0.1, 'relative': -0.5},
        'cost.mean': {'absolute': null, 'relative': null},
      },
      'reason': null,
    });

    expect(comparison.minSample, 5);
    expect(comparison.a.definitionHash, 'aaaFULL');
    expect(comparison.b.aggregates.cost.mean, 0.0625);
    expect(comparison.delta!['failure_rate']!.absolute, -0.1);
    expect(comparison.delta!['failure_rate']!.relative, -0.5);
    expect(comparison.delta!['cost.mean']!.absolute, isNull);
    expect(comparison.reason, isNull);
  });

  test('comparison with a null delta keeps the reason verbatim', () {
    final comparison = NodeComparison.fromJson({
      'min_sample': 5,
      'a': {'hash_prefix': 'aaa', 'definition_hash': null, 'aggregates': _aggregates()},
      'b': {'hash_prefix': 'bbb', 'definition_hash': 'bbbFULL', 'aggregates': _aggregates()},
      'delta': null,
      'reason': 'side B has 3 executions, below the minimum sample of 5',
    });

    expect(comparison.delta, isNull);
    expect(comparison.a.definitionHash, isNull);
    expect(
      comparison.reason,
      'side B has 3 executions, below the minimum sample of 5',
    );
  });
}
