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

import '../../../models/run_usage_ledger.dart';
import '../../../copy/copy_format.dart';
import '../../../theme/app_tokens.dart';
import '../../../theme/token_palette.dart';
import 'token_swatch.dart';
import 'token_view.dart';

// REQ-PIPELINE-090 AC-003 / AC-004: the Data view of the Tokens tab -- the
// same invocations as the chart, always in execution order, with each token
// column's figure carrying the swatch of its kind in the row's model hue.
// "Total input" (input + cache write + cache read) leads the four raw
// columns so a cached call's tiny uncached `Input` is never read alone.
class TokenDataTable extends StatelessWidget {
  const TokenDataTable({
    super.key,
    required this.view,
    required this.invocations,
  });

  final TokenView view;
  final List<RunUsageInvocation> invocations;

  static const tableKey = Key('token-data-table');

  static Key totalInputKey(String nodeId, int attempt) =>
      Key('token-data-total-input-$nodeId-$attempt');

  static String statusLabel(CacheStatus status) => switch (status) {
    CacheStatus.hit => 'hit',
    CacheStatus.miss => 'miss',
    CacheStatus.coldStartExpected => 'cold',
  };

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    final header = AppTypeScale.sectionLabel.copyWith(color: colors.textMuted);
    Widget headerCell(String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Text(columnHeaderLabel(text), style: header),
    );
    return Table(
      key: tableKey,
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      defaultColumnWidth: const FlexColumnWidth(),
      columnWidths: const {
        0: FlexColumnWidth(2),
        1: FlexColumnWidth(0.6),
        2: FlexColumnWidth(2),
        3: FlexColumnWidth(1.2),
      },
      children: [
        TableRow(
          children: [
            headerCell('Node'),
            headerCell('Attempt'),
            headerCell('Model'),
            headerCell('Total input'),
            headerCell('Input'),
            headerCell('Output'),
            headerCell('Cache write'),
            headerCell('Cache read'),
            headerCell('Cache'),
          ],
        ),
        for (final invocation in invocations)
          _row(context, invocation, view.hueFor(invocation.servedModel)),
      ],
    );
  }

  TableRow _row(BuildContext context, RunUsageInvocation i, ModelHue hue) {
    final colors = context.tokens.colors;
    Widget cell(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: child,
    );
    Widget text(String value) => cell(
      Text(value, style: AppTypeScale.identifier.copyWith(color: colors.text)),
    );
    return TableRow(
      children: [
        // REQ-BUG-021: a fan-out interior call names the item it belonged to.
        text(i.itemKey == null ? i.nodeId : '${i.nodeId} [${i.itemKey}]'),
        text('${i.attempt}'),
        text(i.servedModel),
        cell(
          Text(
            formatTokenCount(i.inputSideTokens),
            key: totalInputKey(i.nodeId, i.attempt),
            style: AppTypeScale.identifier.copyWith(color: colors.text),
          ),
        ),
        cell(
          SwatchedFigure(
            color: hue.shade(TokenKind.input),
            tokens: i.inputTokens,
          ),
        ),
        cell(
          SwatchedFigure(
            color: hue.shade(TokenKind.output),
            tokens: i.outputTokens,
          ),
        ),
        cell(
          SwatchedFigure(
            color: hue.shade(TokenKind.cacheWrite),
            tokens: i.cacheWriteTokens,
          ),
        ),
        cell(
          SwatchedFigure(
            color: hue.shade(TokenKind.cacheRead),
            tokens: i.cacheReadTokens,
          ),
        ),
        cell(
          i.cacheStatus == CacheStatus.miss
              ? const MissLabel()
              : Text(
                  statusLabel(i.cacheStatus),
                  style: AppTypeScale.caption.copyWith(color: colors.textMuted),
                ),
        ),
      ],
    );
  }
}
