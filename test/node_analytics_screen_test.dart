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
import 'package:flutter/material.dart';
import 'package:artalized_ui/src/monitor/node_history/node_trend_view.dart'
    show TrendChartPainter;
import 'package:flutter_test/flutter_test.dart';

// REQ-UI-112 widget tests for the Stats / Trend / Compare tabs of the
// node-history screen.

NodeAggregates _aggregates({
  int count = 24,
  double? cost,
  double? failureRate = 0.1667,
}) =>
    NodeAggregates(
      executionCount: count,
      statusCounts: const {'completed': 20, 'failed': 4},
      failureRate: failureRate,
      duration: const DurationStats(p50: 3.2, p95: 4.3, max: 4.4, sampleCount: 24),
      tokens: const {
        'input': TokenStat(total: 1200, mean: 50.0, reportedCount: 24),
        'output': TokenStat(total: 340, mean: 14.2, reportedCount: 20),
        'cache_creation': TokenStat(),
        'cache_read': TokenStat(),
        'thinking': TokenStat(),
        'total': TokenStat(total: 1540, mean: 64.2, reportedCount: 24),
      },
      cost: cost == null
          ? const CostStat()
          : CostStat(total: cost * count, mean: cost, reportedCount: count),
      retryRate: 0.25,
      watchdogRecoveryRate: 0.0,
      watchdogRecoveries: 0,
    );

NodeSeriesPoint _point(
  String id,
  String hash, {
  bool changed = false,
  double? cost,
}) =>
    NodeSeriesPoint(
      nodeRunId: id,
      runId: 'run-$id',
      status: 'completed',
      startedAt: '2026-01-01T00:00:0${id.length}Z',
      durationSeconds: 3.0 + id.length,
      definitionHash: hash,
      hashChanged: changed,
      totalTokens: 100 + id.length,
      reportedCost: cost,
    );

class _FakeSource with MonitorNodeHistorySource, MonitorNodeAnalyticsSource {
  _FakeSource({
    required this.series,
    this.comparison,
    this.analyticsError,
    this.seriesTruncated = false,
  });

  final List<NodeSeriesPoint> series;
  final NodeComparison? comparison;
  final Object? analyticsError;
  final bool seriesTruncated;
  final analyticsFilters = <Map<String, Object>>[];
  final compareCalls = <List<Object?>>[];

  @override
  Future<NodeHistoryPage> listNodeHistory(
    String identity, {
    Map<String, Object> filters = const {},
    String? cursor,
    int? limit,
  }) async =>
      const NodeHistoryPage(
        executions: [
          NodeExecutionSummary(nodeRunId: 'nr-1', runId: 'run-1', status: 'completed'),
        ],
      );

  @override
  Future<NodeExecutionDetail> getNodeExecution(String nodeRunId) async =>
      throw UnimplementedError();

  @override
  Future<NodeHistoryStorage> getNodeHistoryStorage() async =>
      const NodeHistoryStorage();

  @override
  Future<NodeAnalytics> getNodeAnalytics(
    String identity, {
    Map<String, Object> filters = const {},
  }) async {
    analyticsFilters.add(filters);
    if (analyticsError != null) {
      throw analyticsError!;
    }
    return NodeAnalytics(
      nodeIdentity: identity,
      aggregates: _aggregates(),
      series: series,
      seriesTruncated: seriesTruncated,
    );
  }

  @override
  Future<NodeComparison> compareNodeDefinitions(
    String identity,
    String hashA,
    String hashB, {
    Map<String, Object> filters = const {},
    int? minSample,
  }) async {
    compareCalls.add([hashA, hashB, filters, minSample]);
    return comparison!;
  }
}

class _PlainSource with MonitorNodeHistorySource {
  @override
  Future<NodeHistoryPage> listNodeHistory(
    String identity, {
    Map<String, Object> filters = const {},
    String? cursor,
    int? limit,
  }) async =>
      const NodeHistoryPage(executions: []);

  @override
  Future<NodeExecutionDetail> getNodeExecution(String nodeRunId) async =>
      throw UnimplementedError();

  @override
  Future<NodeHistoryStorage> getNodeHistoryStorage() async =>
      const NodeHistoryStorage();
}


// REQ-PIPELINE-108: stored replay comparisons for the compared pair.
const _fidelity = [
  ReplayFidelityEntry(
    part: 'served_model',
    status: 'exact',
    detail: "served model 'claude-x'",
  ),
  ReplayFidelityEntry(part: 'workspace', status: 'not_reproduced'),
];

const _sampledReplay = NodeReplayComparison(
  id: 'cmp-sampled',
  nodeIdentity: 'pack:pipe/node',
  status: 'completed',
  definitionHashA: 'hash-2',
  definitionHashB: 'hash-3',
  dispatchClass: 'sampled',
  samplesPerSide: 3,
  fidelity: _fidelity,
  distributionA: ReplaySideDistribution(
    sampleCount: 3,
    totalTokens: ReplaySpread(min: 90, median: 100, p95: 110, max: 110),
    durationSeconds: ReplaySpread(min: 1.0, median: 1.2, p95: 1.9, max: 1.9),
    outcomes: {'completed': 3},
  ),
  distributionB: ReplaySideDistribution(
    sampleCount: 3,
    totalTokens: ReplaySpread(min: 80, median: 95, p95: 99, max: 99),
    durationSeconds: ReplaySpread(min: 0.9, median: 1.1, p95: 1.5, max: 1.5),
    outcomes: {'completed': 2, 'hitl_diverged': 1},
  ),
  createdAt: '2026-11-09T10:00:00Z',
);

const _singleReplay = NodeReplayComparison(
  id: 'cmp-single',
  nodeIdentity: 'pack:pipe/node',
  status: 'completed',
  definitionHashA: 'hash-2',
  definitionHashB: 'hash-3',
  dispatchClass: 'deterministic',
  samplesPerSide: 1,
  fidelity: _fidelity,
  outputDiff: '--- a\n+++ b\n-old line\n+new line\n',
  createdAt: '2026-11-09T09:00:00Z',
);

class _ReplayFakeSource extends _FakeSource with MonitorNodeReplaySource {
  _ReplayFakeSource({required super.series, super.comparison});

  final listCalls = <List<String?>>[];
  final getCalls = <String>[];

  @override
  Future<NodeReplayLaunch> launchNodeReplay(
    String nodeRunId, {
    int? samples,
    String? patchPrompt,
    Map<String, String>? patchAssets,
  }) =>
      throw UnimplementedError();

  @override
  Future<NodeReplayComparison> getReplayComparison(String comparisonId) async {
    getCalls.add(comparisonId);
    return comparisonId == 'cmp-single' ? _singleReplay : _sampledReplay;
  }

  @override
  Future<NodeReplayComparisonList> listReplayComparisons(
    String identity, {
    String? hashA,
    String? hashB,
  }) async {
    listCalls.add([identity, hashA, hashB]);
    return const NodeReplayComparisonList(
      nodeIdentity: 'pack:pipe/node',
      comparisons: [_sampledReplay, _singleReplay],
    );
  }
}

class _FailingReplayListSource extends _ReplayFakeSource {
  _FailingReplayListSource({required super.series, super.comparison});

  @override
  Future<NodeReplayComparisonList> listReplayComparisons(
    String identity, {
    String? hashA,
    String? hashB,
  }) async =>
      throw PipelineMonitorApiException('boom');
}

NodeComparison _plainComparison() => NodeComparison(
      minSample: 5,
      a: _side('hash-2', _aggregates()),
      b: _side('hash-3', _aggregates()),
      delta: const {'failure_rate': MetricDelta(absolute: -0.1, relative: -0.5)},
    );

Future<void> _pump(WidgetTester tester, MonitorNodeHistorySource source) async {
  tester.view.physicalSize = const Size(1400, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: NodeHistoryScreen(source: source, identity: 'pack:pipe/node'),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openTab(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(NodeHistoryScreen.tabKey(name)));
  await tester.pumpAndSettle();
}

ComparisonSide _side(String prefix, NodeAggregates aggregates) => ComparisonSide(
      hashPrefix: prefix,
      definitionHash: '${prefix}FULL',
      aggregates: aggregates,
    );

List<double?> _plottedValues(WidgetTester tester) {
  final chart = tester.widget<CustomPaint>(
    find.descendant(
      of: find.byKey(NodeHistoryScreen.nodeTrendKey),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is CustomPaint && widget.painter is TrendChartPainter,
      ),
    ),
  );
  return (chart.painter! as TrendChartPainter).values;
}

Future<void> _selectMetric(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(NodeHistoryScreen.trendMetricKey(name)));
  await tester.pumpAndSettle();
}

void main() {
  final twoChanges = [
    _point('a', 'hash-1'),
    _point('bb', 'hash-2', changed: true),
    _point('ccc', 'hash-2'),
    _point('dddd', 'hash-3', changed: true),
  ];

  testWidgets('Stats renders every metric and not reported for null cost', (
    tester,
  ) async {
    await _pump(tester, _FakeSource(series: twoChanges));
    await _openTab(tester, 'stats');

    expect(find.byKey(NodeHistoryScreen.nodeStatsKey), findsOneWidget);
    for (final label in [
      'Executions',
      'Failure rate',
      'Duration p50',
      'Duration p95',
      'Duration max',
      'Tokens input',
      'Tokens output',
      'Tokens cache creation',
      'Tokens cache read',
      'Tokens thinking',
      'Tokens total',
      'Cost total',
      'Cost mean',
      'Retry rate',
      'Watchdog recovery rate',
      'Watchdog recoveries',
    ]) {
      expect(
        find.descendant(
          of: find.byKey(NodeHistoryScreen.nodeStatsKey),
          matching: find.text(label),
        ),
        findsOneWidget,
        reason: label,
      );
    }
    String valueOf(String label) => tester
        .widget<Text>(find.byKey(NodeHistoryScreen.statsMetricKey(label)))
        .data!;
    expect(valueOf('Failure rate'), '16.7%');
    expect(valueOf('Tokens input'), 'total 1200 · mean 50.0 (24 reported)');
    expect(valueOf('Tokens output'), 'total 340 · mean 14.2 (20 reported)');
    expect(valueOf('Tokens total'), 'total 1540 · mean 64.2 (24 reported)');
    for (final label in [
      'Tokens cache creation',
      'Tokens cache read',
      'Tokens thinking',
    ]) {
      expect(valueOf(label), 'total - · mean - (0 reported)', reason: label);
    }
    expect(valueOf('Cost total'), 'not reported');
    expect(valueOf('Cost mean'), 'not reported');
  });

  testWidgets('Trend with two hash changes shows two markers', (tester) async {
    await _pump(tester, _FakeSource(series: twoChanges));
    await _openTab(tester, 'trend');

    expect(find.byKey(NodeHistoryScreen.nodeTrendKey), findsOneWidget);
    expect(find.byKey(NodeHistoryScreen.hashMarkerKey('bb')), findsOneWidget);
    expect(find.byKey(NodeHistoryScreen.hashMarkerKey('dddd')), findsOneWidget);
    expect(find.byKey(NodeHistoryScreen.hashMarkerKey('a')), findsNothing);
    expect(find.textContaining('Definition changed to hash-3'), findsOneWidget);
    expect(find.byKey(NodeHistoryScreen.seriesTruncatedKey), findsNothing);
  });

  testWidgets('Trend metric selector switches the plotted series', (
    tester,
  ) async {
    await _pump(
      tester,
      _FakeSource(
        series: [
          _point('a', 'h', cost: 0.25),
          _point('bb', 'h'),
          _point('ccc', 'h', cost: 0.75),
        ],
      ),
    );
    await _openTab(tester, 'trend');

    expect(_plottedValues(tester), [4.0, 5.0, 6.0]);

    await _selectMetric(tester, 'totalTokens');
    expect(_plottedValues(tester), [101.0, 102.0, 103.0]);

    await _selectMetric(tester, 'cost');
    expect(_plottedValues(tester), [0.25, null, 0.75]);

    await _selectMetric(tester, 'duration');
    expect(_plottedValues(tester), [4.0, 5.0, 6.0]);
  });

  testWidgets('Trend cost metric without reported cost says not reported', (
    tester,
  ) async {
    await _pump(tester, _FakeSource(series: twoChanges));
    await _openTab(tester, 'trend');

    expect(find.text('not reported'), findsNothing);
    await _selectMetric(tester, 'cost');

    expect(find.text('not reported'), findsOneWidget);
    expect(_plottedValues(tester), everyElement(isNull));
  });

  testWidgets('Trend shows the truncation banner only when truncated', (
    tester,
  ) async {
    await _pump(tester, _FakeSource(series: twoChanges, seriesTruncated: true));
    await _openTab(tester, 'trend');

    expect(find.byKey(NodeHistoryScreen.seriesTruncatedKey), findsOneWidget);
    expect(
      find.text('showing newest ${NodeHistoryScreen.seriesLimit}'),
      findsOneWidget,
    );
  });

  testWidgets('Trend with a single hash shows no marker', (tester) async {
    await _pump(
      tester,
      _FakeSource(series: [_point('a', 'h'), _point('bb', 'h')]),
    );
    await _openTab(tester, 'trend');

    expect(find.byKey(NodeHistoryScreen.nodeTrendKey), findsOneWidget);
    expect(find.textContaining('Definition changed to'), findsNothing);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>)
                .value
                .startsWith('node-history-hash-marker-'),
      ),
      findsNothing,
    );
  });

  testWidgets('Compare prefills the two newest distinct hashes and shows deltas', (
    tester,
  ) async {
    final source = _FakeSource(
      series: twoChanges,
      comparison: NodeComparison(
        minSample: 5,
        a: _side('hash-2', _aggregates()),
        b: _side('hash-3', _aggregates(cost: 0.5)),
        delta: const {
          'failure_rate': MetricDelta(absolute: -0.1, relative: -0.5),
          'cost.mean': MetricDelta(),
        },
      ),
    );
    await _pump(tester, source);
    await _openTab(tester, 'compare');

    final fieldA = tester.widget<TextField>(
      find.byKey(NodeHistoryScreen.compareHashAKey),
    );
    final fieldB = tester.widget<TextField>(
      find.byKey(NodeHistoryScreen.compareHashBKey),
    );
    expect(fieldA.controller!.text, 'hash-2');
    expect(fieldB.controller!.text, 'hash-3');

    await tester.tap(find.byKey(NodeHistoryScreen.compareButtonKey));
    await tester.pumpAndSettle();

    expect(source.compareCalls.single.sublist(0, 2), ['hash-2', 'hash-3']);
    expect(source.compareCalls.single[3], isNull);
    expect(find.text('Delta (B - A)'), findsOneWidget);
    expect(find.text('-0.10'), findsOneWidget);
    expect(find.text('-50.0%'), findsOneWidget);
    expect(find.byKey(NodeHistoryScreen.compareReasonKey), findsNothing);
  });

  testWidgets('Compare with a short side shows the reason and no delta column', (
    tester,
  ) async {
    const reason = 'side B has 3 executions, below the minimum sample of 5';
    final source = _FakeSource(
      series: twoChanges,
      comparison: NodeComparison(
        minSample: 5,
        a: _side('hash-2', _aggregates()),
        b: _side('hash-3', _aggregates(count: 3)),
        reason: reason,
      ),
    );
    await _pump(tester, source);
    await _openTab(tester, 'compare');
    await tester.enterText(
      find.byKey(NodeHistoryScreen.compareMinSampleKey),
      '5',
    );
    await tester.tap(find.byKey(NodeHistoryScreen.compareButtonKey));
    await tester.pumpAndSettle();

    expect(source.compareCalls.single[3], 5);
    expect(find.text(reason), findsOneWidget);
    expect(find.byKey(NodeHistoryScreen.compareReasonKey), findsOneWidget);
    expect(find.text('Delta (B - A)'), findsNothing);
    expect(find.text('Relative'), findsNothing);
    expect(find.text('A: 24 executions · B: 3 executions'), findsOneWidget);
    expect(find.text('16.7%'), findsNWidgets(2));
  });

  testWidgets('filters typed in the bar reach getNodeAnalytics', (tester) async {
    final source = _FakeSource(series: twoChanges);
    await _pump(tester, source);
    expect(source.analyticsFilters.single, isEmpty);

    await tester.enterText(
      find.byKey(NodeHistoryScreen.filterFieldKey('status')),
      'failed',
    );
    await tester.enterText(
      find.byKey(NodeHistoryScreen.filterFieldKey('min_tokens')),
      '10',
    );
    await tester.tap(find.byKey(NodeHistoryScreen.applyKey));
    await tester.pumpAndSettle();

    expect(source.analyticsFilters.last, {'status': 'failed', 'min_tokens': 10});
  });

  testWidgets('a failed analytics request errors inline and keeps other tabs', (
    tester,
  ) async {
    await _pump(
      tester,
      _FakeSource(series: twoChanges, analyticsError: StateError('boom')),
    );

    expect(find.byKey(NodeHistoryScreen.rowKey('nr-1')), findsOneWidget);
    await _openTab(tester, 'stats');
    expect(find.byKey(NodeHistoryScreen.analyticsErrorKey), findsOneWidget);
    await _openTab(tester, 'trend');
    expect(find.byKey(NodeHistoryScreen.analyticsErrorKey), findsOneWidget);
    await _openTab(tester, 'compare');
    expect(find.byKey(NodeHistoryScreen.nodeCompareKey), findsOneWidget);
    await _openTab(tester, 'executions');
    expect(find.byKey(NodeHistoryScreen.rowKey('nr-1')), findsOneWidget);
  });

  testWidgets('a source without analytics shows no tabs', (tester) async {
    await _pump(tester, _PlainSource());

    expect(find.byType(TabBar), findsNothing);
    expect(find.byKey(NodeHistoryScreen.tabKey('stats')), findsNothing);
    expect(find.byKey(NodeHistoryScreen.emptyKey), findsOneWidget);
  });

  testWidgets('Compare lists the stored replay comparisons of the pair', (
    tester,
  ) async {
    final source = _ReplayFakeSource(
      series: twoChanges,
      comparison: _plainComparison(),
    );
    await _pump(tester, source);
    await _openTab(tester, 'compare');
    expect(find.byKey(NodeHistoryScreen.replaySectionKey), findsNothing,
        reason: 'nothing listed before a pair is compared');

    await tester.tap(find.byKey(NodeHistoryScreen.compareButtonKey));
    await tester.pumpAndSettle();

    expect(source.listCalls.single, ['pack:pipe/node', 'hash-2', 'hash-3']);
    expect(find.text('Replay comparisons'), findsOneWidget);
    expect(
      find.byKey(NodeHistoryScreen.replayRowKey('cmp-sampled')),
      findsOneWidget,
    );
    expect(
      find.byKey(NodeHistoryScreen.replayRowKey('cmp-single')),
      findsOneWidget,
    );
    expect(find.byKey(NodeHistoryScreen.replayDetailKey), findsNothing);
  });

  testWidgets('a sampled comparison shows per-side distributions and outcomes', (
    tester,
  ) async {
    final source = _ReplayFakeSource(
      series: twoChanges,
      comparison: _plainComparison(),
    );
    await _pump(tester, source);
    await _openTab(tester, 'compare');
    await tester.tap(find.byKey(NodeHistoryScreen.compareButtonKey));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(NodeHistoryScreen.replayRowKey('cmp-sampled')));
    await tester.pumpAndSettle();

    expect(find.byKey(NodeHistoryScreen.replayDistributionKey), findsOneWidget);
    expect(find.text('90 / 100 / 110 / 110'), findsOneWidget);
    expect(find.text('80 / 95 / 99 / 99'), findsOneWidget);
    expect(find.text('0.90 / 1.10 / 1.50 / 1.50'), findsOneWidget);
    expect(find.text('completed x3'), findsOneWidget);
    expect(find.text('completed x2, hitl_diverged x1'), findsOneWidget);
    expect(find.byKey(NodeHistoryScreen.replayDiffKey), findsNothing);
    expect(find.byKey(NodeHistoryScreen.replayFidelityKey), findsOneWidget);
    expect(find.text('not_reproduced'), findsOneWidget);
    expect(find.text("served model 'claude-x'"), findsOneWidget);
  });

  testWidgets('a single comparison shows the output diff and the fidelity', (
    tester,
  ) async {
    final source = _ReplayFakeSource(
      series: twoChanges,
      comparison: _plainComparison(),
    );
    await _pump(tester, source);
    await _openTab(tester, 'compare');
    await tester.tap(find.byKey(NodeHistoryScreen.compareButtonKey));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(NodeHistoryScreen.replayRowKey('cmp-single')));
    await tester.pumpAndSettle();

    expect(find.byKey(NodeHistoryScreen.replayDistributionKey), findsNothing);
    final diff = tester.widget<SelectableText>(
      find.descendant(
        of: find.byKey(NodeHistoryScreen.replayDiffKey),
        matching: find.byType(SelectableText),
      ),
    );
    expect(diff.data, contains('+new line'));
    expect(diff.style!.fontFamily, AppTypeScale.code.fontFamily);
    expect(find.byKey(NodeHistoryScreen.replayFidelityKey), findsOneWidget);
  });

  testWidgets('a source without replay shows no replay section', (
    tester,
  ) async {
    await _pump(
      tester,
      _FakeSource(series: twoChanges, comparison: _plainComparison()),
    );
    await _openTab(tester, 'compare');
    await tester.tap(find.byKey(NodeHistoryScreen.compareButtonKey));
    await tester.pumpAndSettle();

    expect(find.byKey(NodeHistoryScreen.replaySectionKey), findsNothing);
  });

  testWidgets('a replay run opens the compare view on its comparison', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final source = _ReplayFakeSource(
      series: twoChanges,
      comparison: _plainComparison(),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: NodeHistoryScreen(
          source: source,
          identity: 'pack:pipe/node',
          initialReplayComparisonId: 'cmp-sampled',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(source.getCalls, ['cmp-sampled']);
    expect(source.listCalls.single, ['pack:pipe/node', 'hash-2', 'hash-3']);
    final fieldA = tester.widget<TextField>(
      find.byKey(NodeHistoryScreen.compareHashAKey),
    );
    final fieldB = tester.widget<TextField>(
      find.byKey(NodeHistoryScreen.compareHashBKey),
    );
    expect(fieldA.controller!.text, 'hash-2');
    expect(fieldB.controller!.text, 'hash-3');
    expect(find.byKey(NodeHistoryScreen.nodeCompareKey), findsOneWidget);
    expect(find.byKey(NodeHistoryScreen.replayDetailKey), findsOneWidget);
    expect(find.byKey(NodeHistoryScreen.replayDistributionKey), findsOneWidget);
    expect(find.byKey(NodeHistoryScreen.replayFidelityKey), findsOneWidget);
  });

  testWidgets('a failed replay listing errors inline in its own section', (
    tester,
  ) async {
    final source = _FailingReplayListSource(
      series: twoChanges,
      comparison: _plainComparison(),
    );
    await _pump(tester, source);
    await _openTab(tester, 'compare');
    await tester.tap(find.byKey(NodeHistoryScreen.compareButtonKey));
    await tester.pumpAndSettle();

    expect(find.byKey(NodeHistoryScreen.replayErrorKey), findsOneWidget);
    expect(find.byKey(NodeHistoryScreen.compareTableKey), findsOneWidget,
        reason: 'the aggregate comparison is unaffected');
  });
}
