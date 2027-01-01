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

import '../../copy/copy_format.dart';
import '../../models/audit_patch.dart';
import '../../models/node_analytics.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/relative_time.dart';
import '../node_history/node_compare_view.dart';
import '../node_history/node_history_screen.dart';
import '../pipeline_monitor_api_service.dart';
import 'audit_patch_text.dart';
import 'audit_widgets.dart';

// REQ-PIPELINE-109: one audit patch: whether it is proven and why, the replays
// that show it, how far its merge got and what the merge did to the node's
// metrics. Every figure is the server's.
class AuditPatchCard extends StatelessWidget {
  const AuditPatchCard({
    super.key,
    required this.patch,
    required this.source,
    this.labels = const AuditEvidenceLabels(),
    this.onOpenRun,
    this.onOpenPlan,
  });

  final AuditPatch patch;

  /// The monitor service; executions and comparisons open when it serves them.
  final Object source;
  final AuditEvidenceLabels labels;

  /// Opens the patch-integration run; null where a run cannot be opened.
  final ValueChanged<String>? onOpenRun;

  /// Opens the plan the patch belongs to; null when that is on screen.
  final VoidCallback? onOpenPlan;

  static Key cardKey(String patchId) => Key('audit-patch-$patchId');
  static Key comparisonKey(String comparisonId) =>
      Key('audit-patch-comparison-$comparisonId');
  static Key integrationRunKey(String patchId) =>
      Key('audit-patch-integration-run-$patchId');
  static Key openPlanKey(String patchId) => Key('audit-patch-plan-$patchId');

  @override
  Widget build(BuildContext context) {
    final reason = patch.reason;
    return AuditCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _StatusIcon(status: patch.status),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  '${patch.status.label} · ${patch.scopeLabel}',
                  style: AppTypeScale.narration,
                ),
              ),
            ],
          ),
          Text(patch.nodeIdentity, style: AppTypeScale.identifier),
          if (reason != null) Text(auditPatchReasonText(reason)),
          if (patch.changedFiles.isNotEmpty)
            AuditCaption('Changed: ${patch.changedFiles.join(', ')}'),
          if (patch.changeSummary case final summary?) AuditCaption(summary),
          ..._buildEvidence(context),
          ..._buildIntegration(),
          ..._buildMetrics(),
          ..._buildCosts(),
          if (onOpenPlan case final openPlan?)
            TextButton(
              key: openPlanKey(patch.id),
              onPressed: openPlan,
              child: const Text('Open the patch plan'),
            ),
        ],
      ),
    );
  }

  // -- the replays ------------------------------------------------------------

  List<Widget> _buildEvidence(BuildContext context) {
    final test = patch.test;
    return [
      if (patch.evidence.isNotEmpty || patch.comparisonIds.isNotEmpty) ...[
        const SizedBox(height: AppSpacing.sm),
        const AuditCaption('Replay, original against patched'),
      ],
      for (final evidence in patch.evidence) ...[
        _buildReplayed([evidence.nodeRunId], [?evidence.comparisonId], context),
        Text(_sideLine('Original', evidence.original)),
        Text(_sideLine('Patched', evidence.patched)),
      ],
      // Without a decision only the comparisons made so far are known.
      if (patch.evidence.isEmpty)
        _buildReplayed(patch.executionNodeRunIds, patch.comparisonIds, context),
      if (test != null)
        Text(
          'Regression test: ${_testWord(test.passedOnInstalled)} on the '
          'original files, ${_testWord(test.passedOnPatched)} on the patched '
          'files',
        ),
    ];
  }

  Widget _buildReplayed(
    List<String> nodeRunIds,
    List<String> comparisonIds,
    BuildContext context,
  ) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: AppSpacing.sm,
    children: [
      AuditEvidenceLinks(
        source: source,
        nodeRunIds: nodeRunIds,
        labels: labels,
      ),
      if (source is MonitorNodeReplaySource)
        for (final comparisonId in comparisonIds)
          TextButton(
            key: comparisonKey(comparisonId),
            onPressed: () => openReplayComparison(
              context,
              source,
              patch.nodeIdentity,
              comparisonId,
            ),
            child: const Text('Open the comparison'),
          ),
    ],
  );

  static String _testWord(bool passed) => passed ? 'passes' : 'fails';

  static String _sideLine(String side, AuditPatchSide figures) {
    final tokens = figures.medianTokens;
    final verdict = figures.verdict;
    final severity = figures.severity;
    return figures.samples == 0
        ? '$side: no samples'
        : [
            '$side: ${figures.completed} of '
                '${countLabel(figures.samples, 'sample')} completed',
            tokens == null
                ? 'tokens not measured'
                : 'median ${formatTokens(tokens)}',
            verdict == null
                ? 'not judged'
                : 'judged: ${verdict.label.toLowerCase()}'
                      '${severity == null ? '' : ' (${severity.label.toLowerCase()})'}',
          ].join(' · ');
  }

  // -- the merge --------------------------------------------------------------

  List<Widget> _buildIntegration() {
    final integration = patch.integration;
    final path = patch.findingPath;
    if (integration == null && path == null) return const [];
    final reason = integration?.reason;
    final mergedAt = integration?.mergedAt;
    return [
      const SizedBox(height: AppSpacing.sm),
      if (integration != null) ...[
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AppSpacing.sm,
          children: [
            Text(
              reason == null
                  ? integration.label
                  : '${integration.label}: ${auditPatchReasonText(reason)}',
            ),
            if (integration.commit case final commit?)
              SelectableText('commit $commit', style: AppTypeScale.identifier),
            if (mergedAt != null) RelativeTimestamp(mergedAt),
          ],
        ),
        if (integration.runId case final runId?) _buildIntegrationRun(runId),
      ],
      if (path != null && !(integration?.isMerged ?? false))
        AuditCaption('Repair finding on the server: $path'),
    ];
  }

  Widget _buildIntegrationRun(String runId) {
    final open = onOpenRun;
    return open == null
        ? AuditCaption('Patch integration run $runId')
        : TextButton(
            key: integrationRunKey(patch.id),
            onPressed: () => open(runId),
            child: const Text('Open the patch integration run'),
          );
  }

  // -- before and after the merge ---------------------------------------------

  List<Widget> _buildMetrics() {
    final metrics = patch.metrics;
    if (metrics == null) return const [];
    final reason = metrics.reason;
    final afterHash = metrics.afterHash;
    return [
      const SizedBox(height: AppSpacing.sm),
      const AuditCaption('Before and after the merge'),
      if (afterHash != null)
        AuditCaption(
          'Definition ${shortDefinitionHash(metrics.beforeHash)}, now '
          '${shortDefinitionHash(afterHash)}. Other changes to the node since '
          'the merge count too.',
        ),
      for (final metric in comparedMetrics)
        ?_metricLine(metric.key, metric.value, metrics),
      if (reason != null) Text('No change shown yet: $reason'),
    ];
  }

  /// Null for a metric that neither side measured.
  static Widget? _metricLine(
    String label,
    String path,
    AuditPatchMetrics metrics,
  ) {
    double? valueOf(NodeAggregates? aggregates) =>
        aggregates == null ? null : comparedMetricValue(aggregates, path);
    final before = valueOf(metrics.before);
    final after = valueOf(metrics.after);
    if (before == null && after == null) return null;
    final change = relativeDeltaText(metrics.delta?[path]);
    return Text(
      '$label: ${_number(before)} before, ${_number(after)} after'
      '${change == '-' ? '' : ' ($change)'}',
    );
  }

  static String _number(double? value) {
    final String text;
    if (value == null) {
      text = 'not measured';
    } else if (value == value.roundToDouble()) {
      text = value.toStringAsFixed(0);
    } else {
      text = value.toStringAsFixed(2);
    }
    return text;
  }

  // -- what it cost -----------------------------------------------------------

  List<Widget> _buildCosts() => [
    if (patch.costs.isNotEmpty) ...[
      const SizedBox(height: AppSpacing.sm),
      const AuditCaption('Cost by step'),
    ],
    for (final cost in patch.costs) Text(_costLine(cost)),
  ];

  static String _costLine(AuditPatchCost cost) {
    final measured = cost.measuredTokens;
    final charged = cost.chargedTokens;
    return [
      measured == null
          ? '${cost.label}: not measured'
          : '${cost.label}: ${formatTokens(measured)} measured',
      '${formatTokens(cost.estimateTokens)} estimated',
      if (charged != null && charged != measured)
        '${formatTokens(charged)} counted',
    ].join(' · ');
  }
}

/// The status as a glyph, so it never relies on its words or colour alone.
class _StatusIcon extends StatelessWidget {
  const _StatusIcon({required this.status});

  final AuditPatchStatus status;

  @override
  Widget build(BuildContext context) {
    final palette = context.tokens.status;
    final (icon, color) = switch (status) {
      AuditPatchStatus.proven => (Icons.check_circle, palette.succeeded),
      AuditPatchStatus.unproven => (
        Icons.warning_amber_outlined,
        palette.waitingForHuman,
      ),
      AuditPatchStatus.notPatched => (
        Icons.remove_circle_outline,
        palette.skipped,
      ),
      AuditPatchStatus.unknown => (Icons.help_outline, palette.skipped),
      AuditPatchStatus.authoring ||
      AuditPatchStatus.replaying ||
      AuditPatchStatus.judging => (Icons.hourglass_empty_outlined, palette.skipped),
    };
    return Icon(icon, color: color, size: AppIconSize.row);
  }
}
