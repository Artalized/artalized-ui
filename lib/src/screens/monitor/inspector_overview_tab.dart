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

import '../../models/dag_snapshot.dart';
import '../../models/node_output.dart';
import '../../models/node_run_detail.dart';
import '../../models/node_usage.dart';
import '../../models/pipeline_run.dart';
import '../../skills/skill_api_service.dart';
import '../../widgets/section_header.dart';
import 'inspector_item_runs_section.dart';
import 'monitor_detail_sections.dart';
import '../../theme/app_tokens.dart';

// REQ-UI-083 AC-002: the inspector's Overview tab. Two layers, both reusing
// existing REQ-UI-036 wire data with nothing re-derived:
//
// 1. A fixed "at a glance" row for every field the AC names by name (node
//    type, contract, binding profile, model, start/end timestamps, resolved
//    inputs, declared outputs) -- each row always renders, with an explicit
//    placeholder when the payload omits the field, per the task's own
//    placeholder rule.
// 2. The existing Configuration / Source / Status Timeline sub-sections
//    (REQ-UI-036), moved here unchanged -- same keys, same gating -- so the
//    structured per-kind detail they carry (condition type, script/contract
//    link, exit code, branch fired, ...) is not lost.
class InspectorOverviewTab extends StatelessWidget {
  const InspectorOverviewTab({
    super.key,
    required this.node,
    required this.detail,
    required this.selectedRun,
    this.workspacePath,
    this.skillBinding,
    this.offerOpenSkill = true,
    this.itemDetails = const {},
    this.itemOutputs = const {},
    this.onOpenRepairRun,
  });

  final DagNode node;
  final NodeRunDetail? detail;

  // REQ-BUG-021: the run's timing and output maps, indexed by storage key, that
  // the per-item executions of a fan-out interior node open from.
  final Map<String, NodeRunDetail> itemDetails;
  final Map<String, NodeOutput> itemOutputs;
  final PipelineRun? selectedRun;
  final String? workspacePath;

  // REQ-UI-116: opens one Agent Watchdog repair run of [node] by scope. Null
  // hides the open buttons (a service that cannot serve a scoped DAG).
  final void Function(String scope)? onOpenRepairRun;

  // REQ-UI-117: the pipeline and binding profile the node's contract resolves
  // through when 'Open skill' is pressed.
  final SkillBinding? skillBinding;

  // REQ-BUG-031: false for a node of a called pipeline with no node run, whose
  // pipeline the server cannot be told; its contract is shown as declared.
  final bool offerOpenSkill;

  static const summaryKey = Key('monitor-inspector-overview-summary');
  // REQ-PIPELINE-076: per-node usage/cost/served-model sub-section.
  static const usageSectionKey = Key('monitor-node-usage');
  // REQ-PIPELINE-089: the "Cache lapsed" line inside the usage section.
  static const cacheLapseKey = Key('monitor-node-cache-lapse');
  // REQ-PIPELINE-082 AC-004: per-attempt invocation breakdown sub-section.
  static const invocationsSectionKey = Key('monitor-node-invocations');
  // REQ-UI-116: the node's Agent Watchdog repair runs, one open button each,
  // and the recovery invocations' final outputs, shown apart from the node's
  // own output.
  static const repairRunsSectionKey = Key('monitor-node-repair-runs');
  static Key repairRunOpenKey(int attempt) =>
      Key('monitor-node-repair-run-open-$attempt');
  static const recoveryOutputsSectionKey = Key('monitor-node-recovery-outputs');
  static Key recoveryOutputKey(int attempt) =>
      Key('monitor-node-recovery-output-$attempt');

  @override
  Widget build(BuildContext context) {
    final started =
        node.state != DagNodeState.idle && node.state != DagNodeState.skipped;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildSummary(context),
          // REQ-BUG-021 AC-002: one entry per fan-out item the node ran for.
          if (node.itemRuns.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xl),
            InspectorItemRunsSection(
              node: node,
              details: itemDetails,
              outputs: itemOutputs,
            ),
          ],
          const SizedBox(height: AppSpacing.xl),
          MonitorDetailSections.buildConfigurationSection(context, node),
          const SizedBox(height: AppSpacing.xl),
          MonitorDetailSections.buildSourceSection(
            context,
            node,
            workspacePath: workspacePath,
            skillBinding: skillBinding,
            offerOpenSkill: offerOpenSkill,
          ),
          if (started) ...[
            const SizedBox(height: AppSpacing.xl),
            MonitorDetailSections.buildStatusTimelineSection(
              context,
              node,
              detail,
              null,
            ),
          ],
          // REQ-PIPELINE-076 AC-003/AC-004/AC-006: Usage — once the node has
          // started, showing per-figure "not reported"/"measuring…" rather
          // than a false zero (a completed node with nothing reported still
          // shows "not reported", never a blank section, so the distinction
          // from a running node with nothing YET reported stays visible).
          if (started) ...[
            const SizedBox(height: AppSpacing.xl),
            _buildUsageSection(context),
          ],
          // REQ-PIPELINE-082 AC-004: per-attempt breakdown, only when the
          // node has ledger rows to show -- a node whose payload predates
          // the fields (or that has not started) shows no empty section.
          if (node.invocations.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xl),
            _buildInvocationsSection(context),
          ],
          // REQ-UI-116 AC-004: the recovery invocation's final output, beside
          // the watchdog_recovery usage row and apart from the node output.
          if (detail != null && detail!.recoveryOutputs.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xl),
            _buildRecoveryOutputsSection(context, detail!.recoveryOutputs),
          ],
          // REQ-UI-116 AC-002: the Agent Watchdog repair runs of a failed node.
          if (node.repairRuns.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xl),
            _buildRepairRunsSection(context),
          ],
        ],
      ),
    );
  }

  Widget _buildRecoveryOutputsSection(
    BuildContext context,
    List<RecoveryOutput> outputs,
  ) {
    return Column(
      key: recoveryOutputsSectionKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SectionHeader(title: 'Recovery output'),
        const SizedBox(height: AppSpacing.sm),
        for (final recovery in outputs)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Column(
              key: recoveryOutputKey(recovery.attempt),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                MonitorDetailSections.kvRow(
                  context,
                  'Recovery attempt ${recovery.attempt}',
                  recovery.output.isEmpty ? '(no output)' : recovery.output,
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildRepairRunsSection(BuildContext context) {
    final open = onOpenRepairRun;
    return Column(
      key: repairRunsSectionKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SectionHeader(title: 'Agent Watchdog repair runs'),
        const SizedBox(height: AppSpacing.sm),
        for (final repair in node.repairRuns)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: repairRunOpenKey(repair.attempt),
              onPressed: open == null ? null : () => open(repair.scope),
              icon: const Icon(Icons.handyman, size: 16),
              label: Text(repair.label),
            ),
          ),
      ],
    );
  }

  Widget _buildUsageSection(BuildContext context) {
    final usage = node.usage;
    // REQ-UI-114: an Agent Watchdog recovery is still spending tokens.
    final isRunning =
        node.state == DagNodeState.running ||
        node.state == DagNodeState.recovering;
    String figure(int? value) {
      if (value != null) return '$value';
      return isRunning ? 'measuring…' : 'not reported';
    }

    return Column(
      key: InspectorOverviewTab.usageSectionKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SectionHeader(title: 'Usage'),
        const SizedBox(height: AppSpacing.sm),
        MonitorDetailSections.kvRow(
          context,
          'Input tokens',
          figure(usage.inputTokens),
        ),
        MonitorDetailSections.kvRow(
          context,
          'Output tokens',
          figure(usage.outputTokens),
        ),
        MonitorDetailSections.kvRow(
          context,
          'Cache creation tokens',
          figure(usage.cacheCreationTokens),
        ),
        MonitorDetailSections.kvRow(
          context,
          'Cache read tokens',
          figure(usage.cacheReadTokens),
        ),
        MonitorDetailSections.kvRow(
          context,
          'Thinking tokens',
          figure(usage.thinkingTokens),
        ),
        MonitorDetailSections.kvRow(
          context,
          'Reported cost',
          usage.reportedCost != null
              ? '\$${usage.reportedCost!.toStringAsFixed(4)}'
              : (isRunning ? 'measuring…' : 'not reported'),
        ),
        MonitorDetailSections.kvRow(
          context,
          'Served model',
          node.servedModel ?? (isRunning ? 'measuring…' : 'not reported'),
        ),
        if (usage.cacheLapse != null)
          _buildCacheLapseLine(context, usage.cacheLapse!),
      ],
    );
  }

  // REQ-PIPELINE-089: names the idle predecessor with elapsed vs TTL so a
  // cache-lapse write is told apart from a normal cache write. Plain text
  // weight only -- the accent is reserved for selected/focused/primary.
  Widget _buildCacheLapseLine(BuildContext context, CacheLapse lapse) {
    final elapsed = lapse.elapsedSeconds.round();
    return Padding(
      key: InspectorOverviewTab.cacheLapseKey,
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Text(
        'Cache lapsed: predecessor ${lapse.predecessor} idle ${elapsed}s > '
        'TTL ${lapse.effectiveTtlSeconds}s',
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
      ),
    );
  }

  // REQ-PIPELINE-082 AC-004: one row per `node_run_usage` ledger row, oldest
  // first -- attempt number, invocation kind, outcome, tokens, cost, model.
  // A figure the AI tool never reported for that attempt renders as "—", not
  // "0", so a genuine measured zero stays distinguishable (same absent-vs-
  // zero contract [NodeUsage.hasAnyFigure] enforces for the summed usage
  // section above, applied per-attempt here).
  Widget _buildInvocationsSection(BuildContext context) {
    String figure(int? value) => value != null ? '$value' : '—';
    String cost(NodeUsage usage) => usage.reportedCost != null
        ? '\$${usage.reportedCost!.toStringAsFixed(4)}'
        : '—';

    return Column(
      key: InspectorOverviewTab.invocationsSectionKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SectionHeader(title: 'Invocations'),
        const SizedBox(height: AppSpacing.sm),
        for (final invocation in node.invocations)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                MonitorDetailSections.kvRow(
                  context,
                  'Attempt ${invocation.attemptNumber}',
                  '${invocation.invocationKind} · ${invocation.outcomeStatus}',
                ),
                MonitorDetailSections.kvRow(
                  context,
                  'Tokens (in/out/cache-create/cache-read/thinking)',
                  invocation.usageReported
                      ? '${figure(invocation.usage.inputTokens)}/'
                            '${figure(invocation.usage.outputTokens)}/'
                            '${figure(invocation.usage.cacheCreationTokens)}/'
                            '${figure(invocation.usage.cacheReadTokens)}/'
                            '${figure(invocation.usage.thinkingTokens)}'
                      : '— (not reported)',
                ),
                MonitorDetailSections.kvRow(
                  context,
                  'Cost / model',
                  '${cost(invocation.usage)} / '
                      '${invocation.servedModel ?? '—'}',
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildSummary(BuildContext context) {
    final config = node.config;
    final resolvedInputs = detail?.resolvedInputs ?? const {};
    return Column(
      key: summaryKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SectionHeader(title: 'Overview'),
        const SizedBox(height: AppSpacing.sm),
        MonitorDetailSections.kvRow(
          context,
          'Type',
          MonitorDetailSections.kindLabel(
            node.kind,
            interactive: node.interactive,
          ),
        ),
        MonitorDetailSections.kvRow(
          context,
          'Contract',
          config.contract ?? 'not declared',
        ),
        // AC-002: binding profile is the RUN-level field -- the DAG
        // snapshot's NodeConfig carries no per-node binding, and none is
        // invented here.
        MonitorDetailSections.kvRow(
          context,
          'Binding profile (run)',
          selectedRun?.bindingProfile ?? 'not set',
        ),
        MonitorDetailSections.kvRow(
          context,
          'Model',
          config.model ?? 'not declared',
        ),
        MonitorDetailSections.kvRow(
          context,
          'Started',
          // The analyzer cannot promote a widget field's nullability across
          // a ternary branch, so `detail!` is repeated explicitly rather
          // than relying on the `detail?.startedAt != null` guard above.
          detail?.startedAt != null && detail!.startedAt!.isNotEmpty
              ? MonitorDetailSections.humanTime(detail!.startedAt!)
              : 'not started',
        ),
        MonitorDetailSections.kvRow(
          context,
          'Ended',
          detail?.endedAt != null && detail!.endedAt!.isNotEmpty
              ? MonitorDetailSections.humanTime(detail!.endedAt!)
              : 'not ended',
        ),
        // Full per-parameter values live in the Inputs tab; this row is an
        // at-a-glance presence check.
        MonitorDetailSections.kvRow(
          context,
          'Resolved inputs',
          resolvedInputs.isEmpty
              ? 'not resolved (node did not run)'
              : resolvedInputs.keys.join(', '),
        ),
        MonitorDetailSections.kvRow(
          context,
          'Declared outputs',
          config.outputs != null
              ? MonitorDetailSections.prettyPrintValue(config.outputs!)
              : 'not declared',
        ),
      ],
    );
  }
}
