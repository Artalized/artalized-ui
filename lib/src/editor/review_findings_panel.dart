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

import '../models/review_report.dart';
import '../theme/app_tokens.dart';
import '../theme/contrast.dart';
import 'fix_helper_requests.dart';

// AppSpacing/AppRadius tokens are referenced directly (not via `context.
// tokens`, which only carries the brightness-dependent colour/status/kind/
// code members) -- see `app_tokens.dart`'s doc comment on why spacing/radius
// stay as plain static classes.

// REQ-PIPELINE-013 AC-007 / REQ-UI-084 AC-003: renders the latest pipeline
// review report as bottom-panel content. Previously a fixed 320px right-hand
// column with its own header; now it fills the width the shell's
// WorkbenchBottomPanel gives it and draws no header of its own -- the shell
// already draws one (title + collapse affordance) from the host's
// registration (task-10), so a second full-width header here would stack
// two headers. The fatal/warning/info counts collapse into a compact summary
// row instead of a title bar. Findings still group by severity
// (fatal -> warning -> info).
class ReviewFindingsPanel extends StatelessWidget {
  const ReviewFindingsPanel({
    super.key,
    required this.report,
    required this.inFlight,
    this.error,
    this.onJumpToNode,
    this.onJumpToLine,
    this.onAskHelper,
  });

  final ReviewReport? report;
  final bool inFlight;
  final String? error;

  /// Jumps the canvas selection to the finding's node. Supplied by the host
  /// screen (task-10), which knows which view is showing and owns the
  /// id-mapping the panel itself has no access to. `null` when unset; a row
  /// whose finding has no `node_id` renders the affordance disabled
  /// regardless of whether this callback is set.
  final void Function(ReviewFinding finding)? onJumpToNode;

  /// Jumps the YAML view to the finding's resolved line. Supplied by the
  /// host screen the same way as [onJumpToNode]; both are optional so this
  /// widget still mounts standalone in a widget test with neither wired.
  final void Function(ReviewFinding finding)? onJumpToLine;

  /// REQ-UI-104: opens the AI fix helper for a finding it can handle (a fatal
  /// malformed mapping.json or invalid edge target). `null` when the helper
  /// is unavailable or disabled, in which case no row offers it.
  final void Function(ReviewFinding finding)? onAskHelper;

  static Key askHelperKey(int index) => Key('editor-review-ask-helper-$index');

  static const panelKey = Key('editor-review-findings-panel');
  static const noFindingsKey = Key('editor-review-no-findings');
  static const inFlightKey = Key('editor-review-in-flight');

  static Key jumpToNodeKey(int index) => Key('editor-review-jump-to-node-$index');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      key: panelKey,
      color: context.tokens.colors.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SummaryRow(report: report, inFlight: inFlight),
          if (error != null)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.sm,
              ),
              child: Text(
                'Review error: $error',
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          Expanded(child: _body(context)),
        ],
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (report == null && inFlight) {
      return const Center(
        key: inFlightKey,
        child: Padding(
          padding: EdgeInsets.all(AppSpacing.xl),
          child: CircularProgressIndicator(),
        ),
      );
    }
    if (report == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(AppSpacing.xl),
          child: Text('No review findings yet.'),
        ),
      );
    }
    final findings = report!.findings;
    if (findings.isEmpty) {
      return const Center(
        key: noFindingsKey,
        child: Padding(
          padding: EdgeInsets.all(AppSpacing.xl),
          child: Text('No findings.'),
        ),
      );
    }
    final ordered = [...findings]
      ..sort((a, b) => _severityRank(a.severity).compareTo(_severityRank(b.severity)));
    return ListView.separated(
      itemCount: ordered.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) => _FindingTile(
        finding: ordered[index],
        rowIndex: index,
        onJumpToNode: onJumpToNode,
        onJumpToLine: onJumpToLine,
        onAskHelper: onAskHelper,
      ),
    );
  }

  static int _severityRank(ReviewSeverity severity) {
    switch (severity) {
      case ReviewSeverity.fatal:
        return 0;
      case ReviewSeverity.warning:
        return 1;
      case ReviewSeverity.info:
        return 2;
      case ReviewSeverity.unknown:
        return 3;
    }
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({required this.report, required this.inFlight});

  final ReviewReport? report;
  final bool inFlight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = report == null
        ? 'Pipeline review'
        : '${report!.fatalCount} fatal, '
            '${report!.warningCount} warning, '
            '${report!.infoCount} info';
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(summary, style: theme.textTheme.labelMedium),
          ),
          if (inFlight)
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
        ],
      ),
    );
  }
}

class _FindingTile extends StatelessWidget {
  const _FindingTile({
    required this.finding,
    required this.rowIndex,
    required this.onJumpToNode,
    required this.onJumpToLine,
    required this.onAskHelper,
  });

  final ReviewFinding finding;
  final int rowIndex;
  final void Function(ReviewFinding finding)? onJumpToNode;
  final void Function(ReviewFinding finding)? onJumpToLine;
  final void Function(ReviewFinding finding)? onAskHelper;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = context.tokens;
    final color = severityColor(finding.severity, tokens);
    final hasNode = finding.nodeId != null;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Level.
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.xxs,
              ),
              decoration: BoxDecoration(
                color: color,
                borderRadius: AppRadius.badgeRadius,
              ),
              child: Text(
                _severityLabel(finding.severity),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: _severityLabelColor(color, tokens.colors),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            // Rule.
            SizedBox(
              width: 140,
              child: Text(finding.category, style: theme.textTheme.labelMedium),
            ),
            const SizedBox(width: AppSpacing.md),
            // Location.
            SizedBox(
              width: 180,
              child: Text(finding.path, style: theme.textTheme.bodySmall),
            ),
            const SizedBox(width: AppSpacing.md),
            // Message.
            SizedBox(
              width: 320,
              child: Text(finding.message, style: theme.textTheme.bodyMedium),
            ),
            const SizedBox(width: AppSpacing.md),
            Tooltip(
              message: hasNode
                  ? 'Jump to node'
                  : 'This finding has no associated node',
              child: TextButton.icon(
                key: ReviewFindingsPanel.jumpToNodeKey(rowIndex),
                onPressed: !hasNode
                    ? null
                    : () {
                        onJumpToNode?.call(finding);
                        onJumpToLine?.call(finding);
                      },
                icon: const Icon(Icons.gps_fixed, size: 14),
                label: const Text('Jump to node'),
              ),
            ),
            if (onAskHelper != null &&
                fixHelperRequestForFinding(finding, pipelineConfig: '') !=
                    null)
              TextButton.icon(
                key: ReviewFindingsPanel.askHelperKey(rowIndex),
                onPressed: () => onAskHelper!(finding),
                icon: const Icon(Icons.auto_fix_high, size: 14),
                label: const Text('Ask AI helper'),
              ),
          ],
        ),
      ),
    );
  }
}

// REQ-UI-081 AC-001/AC-003: the fifth colour mapping the spec's final note
// calls out. Keyed on [ReviewSeverity], not run state, so it stays a
// separate function rather than folding into StatusPalette — but its values
// are sourced from tokens rather than raw literals.
Color severityColor(ReviewSeverity severity, AppTokens tokens) {
  switch (severity) {
    case ReviewSeverity.fatal:
      return tokens.status.failed;
    case ReviewSeverity.warning:
      return tokens.status.waitingForHuman;
    case ReviewSeverity.info:
      return tokens.colors.textMuted;
    case ReviewSeverity.unknown:
      return tokens.colors.textFaint;
  }
}

/// REQ-UI-097 AC-008: the glyph that pairs with [severityColor], so a
/// finding's severity never reads by colour alone.
IconData severityIcon(ReviewSeverity severity) {
  switch (severity) {
    case ReviewSeverity.fatal:
      return Icons.error_outline;
    case ReviewSeverity.warning:
      return Icons.warning_amber_outlined;
    case ReviewSeverity.info:
      return Icons.info_outline;
    case ReviewSeverity.unknown:
      return Icons.help_outline;
  }
}

// The severity chip's fill varies by severity and by theme brightness, and
// no single fixed ramp tone clears WCAG AA (4.5:1, AC-004) against every
// combination (verified with [contrastRatio]: e.g. `onAccent` alone fails
// against the light theme's `failed`/`waitingForHuman` fills at ~3.5:1,
// while a fixed light tone fails against the dark theme's `accent` fill at
// ~2.7:1) — pick whichever of the ramp's two extreme tones actually
// contrasts better against this particular fill. `AppColorRamp.light.card`
// is referenced directly (not via `context.tokens`) purely as a known-white
// constant, the same way `onAccent` is always near-black in both ramps.
// Sentence-case word for the severity chip; the raw enum name must never
// reach the UI (REQ-UI-098 AC-002/AC-003).
String _severityLabel(ReviewSeverity severity) => switch (severity) {
      ReviewSeverity.fatal => 'Fatal',
      ReviewSeverity.warning => 'Warning',
      ReviewSeverity.info => 'Info',
      ReviewSeverity.unknown => 'Unknown',
    };

Color _severityLabelColor(Color background, AppColorRamp ramp) {
  final white = AppColorRamp.light.card;
  final dark = ramp.onAccent;
  return contrastRatio(dark, background) >= contrastRatio(white, background)
      ? dark
      : white;
}
