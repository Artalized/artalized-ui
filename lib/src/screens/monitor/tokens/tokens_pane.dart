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

import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../models/run_usage_ledger.dart';
import '../../../monitor/pipeline_monitor_api_service.dart';
import '../../../copy/copy_format.dart';
import '../../../theme/app_tokens.dart';
import 'token_chart.dart';
import 'token_data_table.dart';
import 'token_swatch.dart';
import 'token_view.dart';

// Saves the exported JSON. Injected so a test can capture what the Export
// action would write without a native save dialog.
typedef TokenExportSink = Future<void> Function(String fileName, String json);

Future<void> saveTokenExport(String fileName, String json) async {
  await FilePicker.saveFile(
    dialogTitle: 'Export token usage',
    fileName: fileName,
    type: FileType.custom,
    allowedExtensions: const ['json'],
    bytes: Uint8List.fromList(utf8.encode(json)),
  );
}

// REQ-PIPELINE-090 AC-003..AC-005, AC-007: the run monitor's bottom-panel
// "Tokens" tab. Purely supervisory -- it reads `runs.usage` and renders it; a
// failed or unavailable fetch shows a message in the tab and affects nothing
// else, and the run never waits on it.
class TokensPane extends StatefulWidget {
  const TokensPane({
    super.key,
    required this.service,
    required this.runId,
    this.refreshOn,
    this.completedNodeCount,
    this.exportSink = saveTokenExport,
  });

  final PipelineMonitorApiService service;
  final String runId;

  // The ledger grows as nodes finish: when [refreshOn] notifies and
  // [completedNodeCount] has moved, the pane refetches. Both are optional so
  // the pane can be mounted without a live monitor controller.
  final Listenable? refreshOn;
  final int Function()? completedNodeCount;
  final TokenExportSink exportSink;

  static const unavailableKey = Key('tokens-unavailable');
  static const errorKey = Key('tokens-error');
  static const emptyKey = Key('tokens-empty');
  static const nodeFilterKey = Key('tokens-node-filter');
  static const modelFilterKey = Key('tokens-model-filter');
  static const sortKey = Key('tokens-sort');
  static const viewToggleKey = Key('tokens-view-toggle');
  static const exportKey = Key('tokens-export');
  static const refreshKey = Key('tokens-refresh');
  static const runTokensTileKey = Key('tokens-tile-run');
  static const hitRateTileKey = Key('tokens-tile-hit-rate');
  static const cacheWriteTileKey = Key('tokens-tile-cache-write');
  static const missTileKey = Key('tokens-tile-miss');
  static const byModelKey = Key('tokens-by-model');

  @override
  State<TokensPane> createState() => _TokensPaneState();
}

enum _TokensViewMode { chart, data }

class _TokensPaneState extends State<TokensPane> {
  TokenView? _view;
  Object? _error;
  bool _loading = false;
  String? _nodeFilter;
  String? _modelFilter;
  TokenSort _sort = TokenSort.executionOrder;
  _TokensViewMode _mode = _TokensViewMode.chart;
  int _lastCompletedCount = -1;

  bool get _supported => widget.service is MonitorTokenEconomicsSource;

  @override
  void initState() {
    super.initState();
    widget.refreshOn?.addListener(_onControllerChanged);
    _lastCompletedCount = _completedCount();
    _load();
  }

  @override
  void dispose() {
    widget.refreshOn?.removeListener(_onControllerChanged);
    super.dispose();
  }

  int _completedCount() => widget.completedNodeCount?.call() ?? 0;

  // The ledger grows as nodes finish; refetch when the completed count moves
  // rather than on every controller notification.
  void _onControllerChanged() {
    final completed = _completedCount();
    if (completed != _lastCompletedCount) {
      _lastCompletedCount = completed;
      _load();
    }
  }

  Future<void> _load() async {
    final service = widget.service;
    if (service is! MonitorTokenEconomicsSource || _loading) {
      return;
    }
    setState(() => _loading = true);
    try {
      final ledger = await (service as MonitorTokenEconomicsSource)
          .getRunUsageLedger(widget.runId);
      if (!mounted) {
        return;
      }
      setState(() {
        _view = TokenView(ledger);
        _error = null;
        _loading = false;
        final view = _view!;
        if (_nodeFilter != null && !view.nodeIds.contains(_nodeFilter)) {
          _nodeFilter = null;
        }
        if (_modelFilter != null && !view.models.contains(_modelFilter)) {
          _modelFilter = null;
        }
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error;
          _loading = false;
        });
      }
    }
  }

  Future<void> _export(TokenView view, List<RunUsageInvocation> filtered) {
    final json = const JsonEncoder.withIndent(
      '  ',
    ).convert(view.ledger.toJson(subset: filtered));
    return widget.exportSink('run-usage-${widget.runId}.json', json);
  }

  @override
  Widget build(BuildContext context) {
    if (!_supported) {
      return const Center(
        key: TokensPane.unavailableKey,
        child: Text('Token usage is not available from this server.'),
      );
    }
    final view = _view;
    if (view == null) {
      if (_error != null) {
        return _errorMessage(context);
      }
      return const Center(child: CircularProgressIndicator());
    }
    if (view.ledger.invocations.isEmpty) {
      return const Center(
        key: TokensPane.emptyKey,
        child: Text('No token usage recorded for this run yet.'),
      );
    }
    final filtered = view.filtered(nodeId: _nodeFilter, model: _modelFilter);
    final shownModels = view.modelTotals(filtered).map((t) => t.model).toList();
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _tiles(context, filtered),
          const SizedBox(height: AppSpacing.md),
          _byModelStrip(context, view, filtered),
          const SizedBox(height: AppSpacing.lg),
          _controls(context, view, filtered),
          const SizedBox(height: AppSpacing.md),
          if (_mode == _TokensViewMode.chart) ...[
            TokenChart(view: view, invocations: view.sorted(filtered, _sort)),
            const SizedBox(height: AppSpacing.md),
            TokenLegend(view: view, models: shownModels),
          ] else
            TokenDataTable(view: view, invocations: filtered),
        ],
      ),
    );
  }

  Widget _errorMessage(BuildContext context) {
    return Center(
      key: TokensPane.errorKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Token usage could not be loaded: $_error'),
          TextButton(onPressed: _load, child: const Text('Retry')),
        ],
      ),
    );
  }

  Widget _tiles(BuildContext context, List<RunUsageInvocation> filtered) {
    final hitRate = TokenView.cacheHitRate(filtered);
    final writes = TokenView.cacheWriteTokens(filtered);
    final missWrites = TokenView.missCacheWriteTokens(filtered);
    final missShare = writes == 0 ? 0 : (missWrites * 100 / writes).round();
    // The pane scrolls vertically (unbounded height), so equal-height tiles
    // need their intrinsic height rather than a stretch against infinity.
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _tile(
            context,
            TokensPane.runTokensTileKey,
            'Run tokens',
            formatTokenCount(TokenView.runTokens(filtered)),
          ),
          _tile(
            context,
            TokensPane.hitRateTileKey,
            'Cache hit rate',
            hitRate == null ? 'n/a' : '${(hitRate * 100).round()}%',
          ),
          _tile(
            context,
            TokensPane.cacheWriteTileKey,
            'Cache write',
            formatTokenCount(writes),
            detail: '$missShare% from misses',
          ),
          _tile(
            context,
            TokensPane.missTileKey,
            'Cache misses',
            '${TokenView.missCount(filtered)}',
          ),
        ],
      ),
    );
  }

  Widget _tile(
    BuildContext context,
    Key key,
    String label,
    String value, {
    String? detail,
  }) {
    final colors = context.tokens.colors;
    return Expanded(
      child: Container(
        key: key,
        margin: const EdgeInsets.only(right: AppSpacing.sm),
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: colors.card,
          border: Border.all(color: colors.line),
          borderRadius: AppRadius.cardRadius,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              columnHeaderLabel(label),
              style: AppTypeScale.sectionLabel.copyWith(
                color: colors.textMuted,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              value,
              style: AppTypeScale.narration.copyWith(color: colors.text),
            ),
            if (detail != null)
              Text(
                detail,
                style: AppTypeScale.caption.copyWith(color: colors.textMuted),
              ),
          ],
        ),
      ),
    );
  }

  Widget _byModelStrip(
    BuildContext context,
    TokenView view,
    List<RunUsageInvocation> filtered,
  ) {
    final colors = context.tokens.colors;
    return Wrap(
      key: TokensPane.byModelKey,
      spacing: AppSpacing.lg,
      runSpacing: AppSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          'BY MODEL',
          style: AppTypeScale.sectionLabel.copyWith(color: colors.textMuted),
        ),
        for (final total in view.modelTotals(filtered))
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TokenSwatch(color: total.hue.base),
              const SizedBox(width: AppSpacing.xs),
              Text(
                '${total.model}  ${formatTokenCount(total.tokens)}',
                style: AppTypeScale.identifier.copyWith(color: colors.text),
              ),
            ],
          ),
      ],
    );
  }

  Widget _controls(
    BuildContext context,
    TokenView view,
    List<RunUsageInvocation> filtered,
  ) {
    return Wrap(
      spacing: AppSpacing.md,
      runSpacing: AppSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _dropdown<String?>(
          key: TokensPane.nodeFilterKey,
          label: 'Node',
          value: _nodeFilter,
          items: {null: 'All nodes', for (final id in view.nodeIds) id: id},
          onChanged: (value) => setState(() => _nodeFilter = value),
        ),
        _dropdown<String?>(
          key: TokensPane.modelFilterKey,
          label: 'Model',
          value: _modelFilter,
          items: {null: 'All models', for (final m in view.models) m: m},
          onChanged: (value) => setState(() => _modelFilter = value),
        ),
        // Sort orders the chart only; the Data view is always execution order.
        _dropdown<TokenSort>(
          key: TokensPane.sortKey,
          label: 'Sort',
          value: _sort,
          items: {for (final s in TokenSort.values) s: s.label},
          onChanged: (value) =>
              setState(() => _sort = value ?? TokenSort.executionOrder),
        ),
        SegmentedButton<_TokensViewMode>(
          key: TokensPane.viewToggleKey,
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: _TokensViewMode.chart, label: Text('Chart')),
            ButtonSegment(value: _TokensViewMode.data, label: Text('Data')),
          ],
          selected: {_mode},
          onSelectionChanged: (selection) =>
              setState(() => _mode = selection.first),
        ),
        TextButton(
          key: TokensPane.exportKey,
          onPressed: () => _export(view, filtered),
          child: const Text('Export JSON'),
        ),
        IconButton(
          key: TokensPane.refreshKey,
          tooltip: 'Refresh',
          onPressed: _loading ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    );
  }

  Widget _dropdown<T>({
    required Key key,
    required String label,
    required T value,
    required Map<T, String> items,
    required ValueChanged<T?> onChanged,
  }) {
    final muted = AppTypeScale.label.copyWith(
      color: context.tokens.colors.textMuted,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('$label ', style: muted),
        DropdownButton<T>(
          key: key,
          value: value,
          isDense: true,
          style: AppTypeScale.label.copyWith(color: context.tokens.colors.text),
          items: [
            for (final entry in items.entries)
              DropdownMenuItem<T>(value: entry.key, child: Text(entry.value)),
          ],
          onChanged: onChanged,
        ),
      ],
    );
  }
}
