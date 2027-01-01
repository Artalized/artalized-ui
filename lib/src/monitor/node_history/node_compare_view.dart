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

import '../../models/node_analytics.dart';
import '../../models/node_replay.dart';
import '../../theme/app_tokens.dart';
import '../pipeline_monitor_api_service.dart';
import 'node_history_screen.dart';
import 'node_replay_comparison_view.dart';
import 'node_stats_view.dart';

// REQ-UI-112 AC-003: compare two definition hashes of one node. With enough
// executions on both sides the table carries the server's per-metric delta;
// otherwise it shows both sides' raw values and the server's reason verbatim,
// with no delta column.

/// Metric label and wire path, in display order.
const List<MapEntry<String, String>> comparedMetrics = [
  MapEntry('Failure rate', 'failure_rate'),
  MapEntry('Duration p50 (s)', 'duration_seconds.p50'),
  MapEntry('Duration p95 (s)', 'duration_seconds.p95'),
  MapEntry('Duration max (s)', 'duration_seconds.max'),
  MapEntry('Mean input tokens', 'tokens.input.mean'),
  MapEntry('Mean output tokens', 'tokens.output.mean'),
  MapEntry('Mean cache creation tokens', 'tokens.cache_creation.mean'),
  MapEntry('Mean cache read tokens', 'tokens.cache_read.mean'),
  MapEntry('Mean thinking tokens', 'tokens.thinking.mean'),
  MapEntry('Mean total tokens', 'tokens.total.mean'),
  MapEntry('Mean cost', 'cost.mean'),
  MapEntry('Retry rate', 'retry_rate'),
  MapEntry('Watchdog recovery rate', 'watchdog_recovery_rate'),
];

/// Reads the metric at wire [path] from [aggregates]; null when not reported.
double? comparedMetricValue(NodeAggregates aggregates, String path) {
  final parts = path.split('.');
  return switch (parts.first) {
    'failure_rate' => aggregates.failureRate,
    'retry_rate' => aggregates.retryRate,
    'watchdog_recovery_rate' => aggregates.watchdogRecoveryRate,
    'cost' => aggregates.cost.mean,
    'duration_seconds' => switch (parts[1]) {
        'p50' => aggregates.duration.p50,
        'p95' => aggregates.duration.p95,
        _ => aggregates.duration.max,
      },
    'tokens' => aggregates.tokens[parts[1]]?.mean,
    _ => null,
  };
}

/// The relative change as a signed percentage; `-` when there is none.
String relativeDeltaText(MetricDelta? delta) {
  final value = delta?.relative;
  if (value == null) {
    return '-';
  }
  final sign = value > 0 ? '+' : '';
  return '$sign${(value * 100).toStringAsFixed(1)}%';
}

class NodeCompareView extends StatefulWidget {
  const NodeCompareView({
    super.key,
    required this.source,
    required this.identity,
    required this.analytics,
    required this.filters,
    this.initialReplayComparisonId,
  });

  final MonitorNodeAnalyticsSource source;
  final String identity;

  /// The analytics of the current filter set; its series prefills the fields.
  final NodeAnalytics? analytics;

  /// Reads the current filter map from the shared filter bar.
  final Map<String, Object> Function() filters;

  /// REQ-PIPELINE-108: a stored replay comparison to open directly. Its hash
  /// pair fills the fields and the comparison is selected in the "Replay
  /// comparisons" section.
  final String? initialReplayComparisonId;

  @override
  State<NodeCompareView> createState() => _NodeCompareViewState();
}

class _NodeCompareViewState extends State<NodeCompareView> {
  final _hashA = TextEditingController();
  final _hashB = TextEditingController();
  final _minSample = TextEditingController();
  bool _edited = false;
  bool _loading = false;
  Object? _error;
  NodeComparison? _comparison;
  int _requestSeq = 0;
  // REQ-PIPELINE-108: the stored replay comparisons of the compared pair.
  List<NodeReplayComparison> _replayComparisons = const [];
  String? _selectedReplayId;
  bool _replayLoading = false;
  Object? _replayError;
  bool _replayLoaded = false;
  int _replaySeq = 0;

  MonitorNodeReplaySource? get _replaySource {
    final source = widget.source;
    return source is MonitorNodeReplaySource
        ? source as MonitorNodeReplaySource
        : null;
  }

  @override
  void initState() {
    super.initState();
    _prefill();
    final initialId = widget.initialReplayComparisonId;
    if (initialId != null) {
      _openInitialReplay(initialId);
    }
  }

  // Fills the hash fields from the linked comparison and lists its pair.
  Future<void> _openInitialReplay(String comparisonId) async {
    final source = _replaySource;
    if (source == null) {
      return;
    }
    final sequence = ++_replaySeq;
    setState(() {
      _replayLoading = true;
      _replayError = null;
    });
    try {
      final opened = await source.getReplayComparison(comparisonId);
      if (!mounted || sequence != _replaySeq) return;
      _edited = true;
      _hashA.text = opened.definitionHashA ?? '';
      _hashB.text = opened.definitionHashB ?? '';
      final list = await source.listReplayComparisons(
        widget.identity,
        hashA: opened.definitionHashA,
        hashB: opened.definitionHashB,
      );
      if (!mounted || sequence != _replaySeq) return;
      // The listing omits samples; the opened comparison always shows.
      final entries = list.comparisons.any((entry) => entry.id == opened.id)
          ? list.comparisons
          : [opened, ...list.comparisons];
      setState(() {
        _replayComparisons = entries;
        _selectedReplayId = opened.id;
        _replayLoaded = true;
      });
    } catch (error) {
      if (mounted && sequence == _replaySeq) {
        setState(() => _replayError = error);
      }
    } finally {
      if (mounted && sequence == _replaySeq) {
        setState(() => _replayLoading = false);
      }
    }
  }

  Future<void> _loadReplayComparisons(String hashA, String hashB) async {
    final source = _replaySource;
    if (source == null) {
      return;
    }
    final sequence = ++_replaySeq;
    setState(() {
      _replayLoading = true;
      _replayError = null;
      _selectedReplayId = null;
    });
    try {
      final list = await source.listReplayComparisons(
        widget.identity,
        hashA: hashA,
        hashB: hashB,
      );
      if (!mounted || sequence != _replaySeq) return;
      setState(() {
        _replayComparisons = list.comparisons;
        _replayLoaded = true;
      });
    } catch (error) {
      if (mounted && sequence == _replaySeq) {
        setState(() => _replayError = error);
      }
    } finally {
      if (mounted && sequence == _replaySeq) {
        setState(() => _replayLoading = false);
      }
    }
  }

  @override
  void didUpdateWidget(NodeCompareView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.analytics, widget.analytics)) {
      _comparison = null;
      _error = null;
      _prefill();
    }
  }

  @override
  void dispose() {
    _hashA.dispose();
    _hashB.dispose();
    _minSample.dispose();
    super.dispose();
  }

  // The two most recent distinct hashes of the series: A the older, B the
  // newest, so the delta reads as the change the newest definition made.
  void _prefill() {
    final series = widget.analytics?.series ?? const <NodeSeriesPoint>[];
    if (_edited || series.isEmpty) {
      return;
    }
    final recent = <String>[];
    for (final point in series.reversed) {
      final hash = point.definitionHash;
      if (hash != null && !recent.contains(hash)) {
        recent.add(hash);
      }
      if (recent.length == 2) {
        break;
      }
    }
    _hashB.text = recent.isNotEmpty ? recent[0] : '';
    _hashA.text = recent.length > 1 ? recent[1] : '';
  }

  Future<void> _compare() async {
    final hashA = _hashA.text.trim();
    final hashB = _hashB.text.trim();
    if (hashA.isEmpty || hashB.isEmpty) {
      setState(() => _error = 'Enter both definition hashes.');
      return;
    }
    final minSample = int.tryParse(_minSample.text.trim());
    final filters = Map<String, Object>.of(widget.filters())
      ..remove('definition_hash');
    final sequence = ++_requestSeq;
    setState(() {
      _loading = true;
      _error = null;
      _comparison = null;
    });
    unawaited(_loadReplayComparisons(hashA, hashB));
    try {
      final comparison = await widget.source.compareNodeDefinitions(
        widget.identity,
        hashA,
        hashB,
        filters: filters,
        minSample: minSample,
      );
      if (!mounted || sequence != _requestSeq) return;
      setState(() => _comparison = comparison);
    } catch (error) {
      if (mounted && sequence == _requestSeq) setState(() => _error = error);
    } finally {
      if (mounted && sequence == _requestSeq) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final comparison = _comparison;
    return Column(
      key: NodeHistoryScreen.nodeCompareKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: AppSpacing.md,
          runSpacing: AppSpacing.md,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _field(NodeHistoryScreen.compareHashAKey, _hashA, 'Hash A'),
            _field(NodeHistoryScreen.compareHashBKey, _hashB, 'Hash B'),
            _field(
              NodeHistoryScreen.compareMinSampleKey,
              _minSample,
              'Minimum sample (default)',
              numeric: true,
            ),
            FilledButton(
              key: NodeHistoryScreen.compareButtonKey,
              onPressed: _loading ? null : _compare,
              child: const Text('Compare'),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        if (_loading) const Center(child: CircularProgressIndicator()),
        if (_error != null) AnalyticsErrorText(error: _error!),
        if (comparison != null) ..._buildResult(comparison),
        if (_replaySource != null &&
            (_replayLoaded || _replayLoading || _replayError != null)) ...[
          const SizedBox(height: AppSpacing.lg),
          NodeReplayComparisonSection(
            comparisons: _replayComparisons,
            selectedId: _selectedReplayId,
            loading: _replayLoading,
            error: _replayError,
            onSelect: (entry) => setState(() => _selectedReplayId = entry.id),
          ),
        ],
      ],
    );
  }

  Widget _field(
    Key key,
    TextEditingController controller,
    String label, {
    bool numeric = false,
  }) {
    return SizedBox(
      width: 220,
      child: TextField(
        key: key,
        controller: controller,
        keyboardType: numeric ? TextInputType.number : null,
        decoration: InputDecoration(labelText: label, isDense: true),
        onChanged: (_) => _edited = true,
      ),
    );
  }

  List<Widget> _buildResult(NodeComparison comparison) {
    final delta = comparison.delta;
    return [
      if (delta == null && comparison.reason != null)
        Container(
          key: NodeHistoryScreen.compareReasonKey,
          padding: const EdgeInsets.all(AppSpacing.md),
          margin: const EdgeInsets.only(bottom: AppSpacing.md),
          color: Theme.of(context).colorScheme.errorContainer,
          child: Text(comparison.reason!),
        ),
      Text(
        'A: ${comparison.a.aggregates.executionCount} executions · '
        'B: ${comparison.b.aggregates.executionCount} executions',
        style: AppTypeScale.caption,
      ),
      const SizedBox(height: AppSpacing.sm),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: _buildTable(comparison, delta),
      ),
    ];
  }

  Widget _buildTable(NodeComparison comparison, Map<String, MetricDelta>? delta) {
    final withDelta = delta != null;
    String raw(NodeAggregates aggregates, String path) {
      final value = comparedMetricValue(aggregates, path);
      if (value == null) {
        return path == 'cost.mean' ? 'not reported' : '-';
      }
      return path.endsWith('rate')
          ? formatPercent(value)
          : value.toStringAsFixed(2);
    }

    return DataTable(
      key: NodeHistoryScreen.compareTableKey,
      columns: [
        const DataColumn(label: Text('Metric')),
        DataColumn(label: Text('A ${shortDefinitionHash(comparison.a.hashPrefix)}')),
        DataColumn(label: Text('B ${shortDefinitionHash(comparison.b.hashPrefix)}')),
        if (withDelta) const DataColumn(label: Text('Delta (B - A)')),
        if (withDelta) const DataColumn(label: Text('Relative')),
      ],
      rows: [
        for (final metric in comparedMetrics)
          DataRow(
            cells: [
              DataCell(Text(metric.key)),
              DataCell(Text(raw(comparison.a.aggregates, metric.value))),
              DataCell(Text(raw(comparison.b.aggregates, metric.value))),
              if (withDelta)
                DataCell(Text(_absolute(delta[metric.value]))),
              if (withDelta)
                DataCell(Text(relativeDeltaText(delta[metric.value]))),
            ],
          ),
      ],
    );
  }

  String _absolute(MetricDelta? delta) {
    final value = delta?.absolute;
    if (value == null) {
      return '-';
    }
    final sign = value > 0 ? '+' : '';
    return '$sign${value.toStringAsFixed(2)}';
  }
}
