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

import '../../../theme/app_tokens.dart';
import '../../../theme/token_palette.dart';

// REQ-PIPELINE-090: the small visual vocabulary shared by the Tokens tab and
// the inspector Interactions tab -- a colour swatch, the dashed outline that
// marks a cache miss, and the legend rows -- so a legend swatch is by
// construction the colour the chart draws.
String tokenKindLabel(TokenKind kind) => switch (kind) {
  TokenKind.output => 'Output',
  TokenKind.cacheWrite => 'Cache write',
  TokenKind.cacheRead => 'Cache read',
  TokenKind.input => 'Input',
};

String formatTokenCount(int tokens) {
  final digits = tokens.toString();
  final grouped = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) {
      grouped.write(',');
    }
    grouped.write(digits[i]);
  }
  return grouped.toString();
}

class TokenSwatch extends StatelessWidget {
  const TokenSwatch({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: AppSpacing.md,
      height: AppSpacing.md,
      decoration: BoxDecoration(
        color: color,
        borderRadius: AppRadius.badgeRadius,
      ),
    );
  }
}

// A number cell carrying the swatch of its token kind in the row's model hue.
class SwatchedFigure extends StatelessWidget {
  const SwatchedFigure({super.key, required this.color, required this.tokens});

  final Color color;
  final int tokens;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TokenSwatch(color: color),
        const SizedBox(width: AppSpacing.xs),
        Text(formatTokenCount(tokens), style: AppTypeScale.identifier),
      ],
    );
  }
}

// Paints a dashed rectangle outline -- the cache-miss marker. An outline
// rather than a fill pattern, which would read as a strikethrough.
class DashedOutlinePainter extends CustomPainter {
  const DashedOutlinePainter({required this.color});

  final Color color;

  static const double _strokeWidth = 1.5;
  static const double _dashLength = 5;
  static const double _gapLength = 3;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Offset.zero & size,
          AppRadius.badgeRadius.topLeft,
        ),
      );
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        canvas.drawPath(
          metric.extractPath(distance, distance + _dashLength),
          paint,
        );
        distance += _dashLength + _gapLength;
      }
    }
  }

  @override
  bool shouldRepaint(DashedOutlinePainter oldDelegate) =>
      oldDelegate.color != color;
}

class MissMarkerSwatch extends StatelessWidget {
  const MissMarkerSwatch({super.key});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      foregroundPainter: DashedOutlinePainter(
        color: context.tokens.status.failed,
      ),
      child: const SizedBox(width: AppSpacing.lg, height: AppSpacing.md),
    );
  }
}

class MissLabel extends StatelessWidget {
  const MissLabel({super.key});

  // Applied to the chart's labels only, so a test finds the per-bar markers
  // and not the legend's.
  static const chartKey = Key('token-miss-label');

  @override
  Widget build(BuildContext context) {
    return Text(
      'MISS',
      style: AppTypeScale.sectionLabel.copyWith(
        color: context.tokens.status.failed,
      ),
    );
  }
}

class ColdLabel extends StatelessWidget {
  const ColdLabel({super.key});

  static const chartKey = Key('token-cold-label');

  @override
  Widget build(BuildContext context) {
    return Text(
      'cold',
      style: AppTypeScale.caption.copyWith(
        color: context.tokens.colors.textFaint,
      ),
    );
  }
}

// One legend row: the model's four token-kind shades in the chart's colours,
// each labelled. [prefix] leads the row (a model name, or nothing when the row
// is a single node's).
class ModelShadeLegendRow extends StatelessWidget {
  const ModelShadeLegendRow({
    super.key,
    required this.model,
    required this.hue,
  });

  final String model;
  final ModelHue hue;

  @override
  Widget build(BuildContext context) {
    final muted = AppTypeScale.caption.copyWith(
      color: context.tokens.colors.textMuted,
    );
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: AppSpacing.md,
      runSpacing: AppSpacing.xs,
      children: [
        Text(model, style: AppTypeScale.identifier),
        for (final kind in TokenKind.values)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TokenSwatch(color: hue.shade(kind)),
              const SizedBox(width: AppSpacing.xs),
              Text(tokenKindLabel(kind), style: muted),
            ],
          ),
      ],
    );
  }
}
