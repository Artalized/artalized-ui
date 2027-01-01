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
import '../../../theme/app_tokens.dart';
import '../../../theme/token_palette.dart';
import 'token_swatch.dart';
import 'token_view.dart';

// REQ-PIPELINE-090 AC-003 / AC-005: one stacked bar per invocation. Every
// size is relative to the space the chart is given: the label column and the
// bar column split the row by flex, and each segment's width is its share of
// the largest invocation's total, so the chart fills any panel width with no
// fixed pixel dimension. Hue = model, shade = token kind, bottom-to-top reads
// output (lightest) .. input (darkest) left to right.
class TokenChart extends StatelessWidget {
  const TokenChart({super.key, required this.view, required this.invocations});

  final TokenView view;
  final List<RunUsageInvocation> invocations;

  static const chartKey = Key('token-chart');
  static const labelFlex = 3;
  static const barFlex = 7;

  static Key barKey(int index) => Key('token-chart-bar-$index');

  // The per-bar tooltip: the total input-side figure first, then the raw
  // breakdown it is made of, then output.
  static String barTooltip(RunUsageInvocation invocation) =>
      'Total input ${formatTokenCount(invocation.inputSideTokens)} '
      '(input ${formatTokenCount(invocation.inputTokens)} + '
      'cache write ${formatTokenCount(invocation.cacheWriteTokens)} + '
      'cache read ${formatTokenCount(invocation.cacheReadTokens)})\n'
      'Output ${formatTokenCount(invocation.outputTokens)}';

  @override
  Widget build(BuildContext context) {
    if (invocations.isEmpty) {
      return const SizedBox.shrink();
    }
    final largest = invocations
        .map((i) => i.totalTokens)
        .reduce((a, b) => a > b ? a : b);
    return Column(
      key: chartKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < invocations.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
            child: _TokenChartRow(
              key: barKey(i),
              invocation: invocations[i],
              hue: view.hueFor(invocations[i].servedModel),
              largestTotal: largest,
            ),
          ),
      ],
    );
  }
}

class _TokenChartRow extends StatelessWidget {
  const _TokenChartRow({
    super.key,
    required this.invocation,
    required this.hue,
    required this.largestTotal,
  });

  final RunUsageInvocation invocation;
  final ModelHue hue;
  final int largestTotal;

  // Left-to-right: output (lightest) then cache write, cache read, input.
  int _tokensFor(TokenKind kind) => switch (kind) {
    TokenKind.output => invocation.outputTokens,
    TokenKind.cacheWrite => invocation.cacheWriteTokens,
    TokenKind.cacheRead => invocation.cacheReadTokens,
    TokenKind.input => invocation.inputTokens,
  };

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    final isMiss = invocation.cacheStatus == CacheStatus.miss;
    final total = invocation.totalTokens;
    final remainder = largestTotal - total;
    final bar = SizedBox(
      height: AppSpacing.xl,
      child: Row(
        children: [
          Expanded(
            flex: total == 0 ? 1 : total,
            child: Container(
              decoration: BoxDecoration(borderRadius: AppRadius.badgeRadius),
              clipBehavior: Clip.antiAlias,
              child: Row(
                children: [
                  for (final kind in TokenKind.values)
                    if (_tokensFor(kind) > 0)
                      Expanded(
                        flex: _tokensFor(kind),
                        child: ColoredBox(
                          key: Key('token-segment-${kind.name}'),
                          color: hue.shade(kind),
                          child: const SizedBox.expand(),
                        ),
                      ),
                ],
              ),
            ),
          ),
          if (remainder > 0) Spacer(flex: remainder),
        ],
      ),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          flex: TokenChart.labelFlex,
          child: Padding(
            padding: const EdgeInsets.only(right: AppSpacing.md),
            child: Text(
              '${invocation.nodeId}'
              '${invocation.itemKey == null ? '' : ' [${invocation.itemKey}]'}'
              ' #${invocation.attempt} · '
              '${invocation.servedModel} · '
              '${formatTokenCount(invocation.inputSideTokens)} in',
              style: AppTypeScale.identifier.copyWith(color: colors.text),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        Expanded(
          flex: TokenChart.barFlex,
          child: Row(
            children: [
              Expanded(
                child: Tooltip(
                  message: TokenChart.barTooltip(invocation),
                  child: isMiss
                      ? CustomPaint(
                          foregroundPainter: DashedOutlinePainter(
                            color: context.tokens.status.failed,
                          ),
                          child: bar,
                        )
                      : bar,
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: AppSpacing.sm),
                child: SizedBox(
                  width: AppSpacing.xxl,
                  child: switch (invocation.cacheStatus) {
                    CacheStatus.miss => const MissLabel(
                      key: MissLabel.chartKey,
                    ),
                    CacheStatus.coldStartExpected => const ColdLabel(
                      key: ColdLabel.chartKey,
                    ),
                    CacheStatus.hit => const SizedBox.shrink(),
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// The chart's legend, drawn from the same [ModelHue] shades the bars use:
// one row per model with its four token-kind shades, plus the miss and cold
// markers.
class TokenLegend extends StatelessWidget {
  const TokenLegend({super.key, required this.view, required this.models});

  final TokenView view;
  final List<String> models;

  static const legendKey = Key('token-legend');

  @override
  Widget build(BuildContext context) {
    final muted = AppTypeScale.caption.copyWith(
      color: context.tokens.colors.textMuted,
    );
    return Column(
      key: legendKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final model in models)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
            child: ModelShadeLegendRow(model: model, hue: view.hueFor(model)),
          ),
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.xs),
          child: Wrap(
            spacing: AppSpacing.lg,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const MissMarkerSwatch(),
                  const SizedBox(width: AppSpacing.xs),
                  const MissLabel(),
                  const SizedBox(width: AppSpacing.xs),
                  Text('cache miss', style: muted),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const ColdLabel(),
                  const SizedBox(width: AppSpacing.xs),
                  Text('expected cold start', style: muted),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
