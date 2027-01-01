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
import '../../models/node_replay.dart';
import '../../theme/app_tokens.dart';
import 'node_history_screen.dart';

// REQ-PIPELINE-108 AC-004: the "Replay comparisons" section of the before/after
// view. It lists the stored comparisons for the compared pair and, for the
// selected one, shows the per-side distribution (sampled node) or the output
// diff (deterministic node), and the fidelity table. Every figure is the
// server's.

class NodeReplayComparisonSection extends StatelessWidget {
  const NodeReplayComparisonSection({
    super.key,
    required this.comparisons,
    required this.selectedId,
    required this.onSelect,
    this.loading = false,
    this.error,
  });

  final List<NodeReplayComparison> comparisons;
  final String? selectedId;
  final ValueChanged<NodeReplayComparison> onSelect;
  final bool loading;
  final Object? error;

  @override
  Widget build(BuildContext context) {
    final selected =
        comparisons.where((entry) => entry.id == selectedId).firstOrNull;
    return Column(
      key: NodeHistoryScreen.replaySectionKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Replay comparisons', style: AppTypeScale.narration),
        const SizedBox(height: AppSpacing.xs),
        if (loading) const LinearProgressIndicator(),
        if (error != null)
          Text(
            'Replay comparisons could not be loaded: $error',
            key: NodeHistoryScreen.replayErrorKey,
          ),
        if (!loading && error == null && comparisons.isEmpty)
          const Text(
            'No replay comparison stored for this pair.',
            key: NodeHistoryScreen.replayEmptyKey,
            style: AppTypeScale.caption,
          ),
        for (final comparison in comparisons)
          ListTile(
            key: NodeHistoryScreen.replayRowKey(comparison.id),
            dense: true,
            selected: comparison.id == selectedId,
            title: Text(
              '${comparison.isSampled ? 'Sampled' : 'Single'} · '
              '${runStatusLabel(comparison.status)}'
              '${comparison.samplesPerSide != null ? ' · ${comparison.samplesPerSide} per side' : ''}',
              style: AppTypeScale.identifier,
            ),
            subtitle: Text(
              comparison.createdAt ?? '-',
              style: AppTypeScale.caption,
            ),
            onTap: () => onSelect(comparison),
          ),
        if (selected != null) ...[
          const SizedBox(height: AppSpacing.md),
          NodeReplayComparisonDetail(comparison: selected),
        ],
      ],
    );
  }
}

class NodeReplayComparisonDetail extends StatelessWidget {
  const NodeReplayComparisonDetail({super.key, required this.comparison});

  final NodeReplayComparison comparison;

  static String _number(double? value) {
    if (value == null) {
      return '-';
    }
    return value == value.roundToDouble()
        ? value.toStringAsFixed(0)
        : value.toStringAsFixed(2);
  }

  static String _spread(ReplaySpread spread) =>
      '${_number(spread.min)} / ${_number(spread.median)} / '
      '${_number(spread.p95)} / ${_number(spread.max)}';

  static String _outcomes(Map<String, int> outcomes) => outcomes.isEmpty
      ? '-'
      : outcomes.entries.map((e) => '${e.key} x${e.value}').join(', ');

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      key: NodeHistoryScreen.replayDetailKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'A ${shortDefinitionHash(comparison.definitionHashA ?? '-')} · '
          'B ${shortDefinitionHash(comparison.definitionHashB ?? '-')} · '
          '${comparison.dispatchClass ?? 'unknown'} · '
          '${runStatusLabel(comparison.status)}',
          style: AppTypeScale.caption,
        ),
        if (comparison.refusalReason != null)
          Container(
            key: NodeHistoryScreen.replayRefusalKey,
            padding: const EdgeInsets.all(AppSpacing.md),
            margin: const EdgeInsets.only(top: AppSpacing.sm),
            color: colorScheme.errorContainer,
            child: Text(comparison.refusalReason!),
          ),
        if (comparison.isSampled) ...[
          const SizedBox(height: AppSpacing.sm),
          _buildDistribution(),
        ],
        if (comparison.hasOutputDiff) ...[
          const SizedBox(height: AppSpacing.sm),
          const Text('Output diff (A against B)'),
          Container(
            key: NodeHistoryScreen.replayDiffKey,
            padding: const EdgeInsets.all(AppSpacing.md),
            color: colorScheme.surfaceContainerHighest,
            child: SelectableText(
              comparison.outputDiff!.isEmpty
                  ? 'No difference between the two outputs.'
                  : comparison.outputDiff!,
              style: AppTypeScale.code,
            ),
          ),
        ],
        if (comparison.fidelity.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          const Text('Fidelity'),
          _buildFidelity(),
        ],
      ],
    );
  }

  Widget _buildDistribution() {
    final sides = <(String, ReplaySideDistribution?)>[
      ('A', comparison.distributionA),
      ('B', comparison.distributionB),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        key: NodeHistoryScreen.replayDistributionKey,
        columns: const [
          DataColumn(label: Text('Side')),
          DataColumn(label: Text('Samples'), numeric: true),
          DataColumn(label: Text('Tokens min/median/p95/max')),
          DataColumn(label: Text('Duration (s) min/median/p95/max')),
          DataColumn(label: Text('Outcomes')),
        ],
        rows: [
          for (final side in sides)
            if (side.$2 != null)
              DataRow(
                cells: [
                  DataCell(Text(side.$1)),
                  DataCell(Text('${side.$2!.sampleCount}')),
                  DataCell(Text(_spread(side.$2!.totalTokens))),
                  DataCell(Text(_spread(side.$2!.durationSeconds))),
                  DataCell(
                    Text(
                      _outcomes(side.$2!.outcomes),
                      key: NodeHistoryScreen.replayOutcomesKey(side.$1),
                    ),
                  ),
                ],
              ),
        ],
      ),
    );
  }

  Widget _buildFidelity() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        key: NodeHistoryScreen.replayFidelityKey,
        columns: const [
          DataColumn(label: Text('Part')),
          DataColumn(label: Text('Status')),
          DataColumn(label: Text('Detail')),
        ],
        rows: [
          for (final entry in comparison.fidelity)
            DataRow(
              cells: [
                DataCell(Text(entry.part)),
                DataCell(Text(entry.status)),
                DataCell(Text(entry.detail ?? '-')),
              ],
            ),
        ],
      ),
    );
  }
}
