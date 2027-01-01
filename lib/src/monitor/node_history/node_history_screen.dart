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
import 'package:provider/provider.dart';

import '../../copy/status_labels.dart';
import '../../models/node_analytics.dart';
import '../../models/node_history.dart';
import '../../models/node_replay.dart';
import '../../models/pipeline.dart';
import '../../models/deep_audit.dart';
import '../../models/run_audit.dart';
import '../../theme/app_tokens.dart';
import '../../shell/open_run_monitor.dart';
import '../../shell/workbench_page_controller.dart';
import '../../widgets/audit_verdict_badge.dart';
import '../pipeline_audit/deep_audit_screen.dart';
import '../pipeline_monitor_api_service.dart';
import 'node_compare_view.dart';
import 'node_replay_dialog.dart';
import 'node_stats_view.dart';
import 'node_trend_view.dart';

// REQ-SERVER-039 AC-004: the node-centred history of one node identity -- a
// filter bar covering every AC-002 filter, a paged execution list, and the
// selected execution's inputs, output, diagnostic and per-turn token table.
// Every figure comes from the server's `node_history.*` messages.
/// The leading characters of a definition hash shown on each history row.
///
/// The server matches the definition-hash filter as a prefix, so this short
/// form can be typed straight back into the filter field.
const int shortDefinitionHashLength = 12;

/// Returns the short display form of [hash] (see [shortDefinitionHashLength]).
String shortDefinitionHash(String hash) => hash.length <= shortDefinitionHashLength
    ? hash
    : hash.substring(0, shortDefinitionHashLength);

class NodeHistoryScreen extends StatefulWidget {
  const NodeHistoryScreen({
    super.key,
    required this.source,
    required this.identity,
    this.initialNodeRunId,
    this.initialReplayComparisonId,
    this.replayDefinitionLoader,
    this.onReplayLaunched,
  });

  final MonitorNodeHistorySource source;
  final String identity;

  // REQ-PIPELINE-108: opens on the Compare tab with this stored replay
  // comparison selected (a replay run links to the comparison it produced).
  final String? initialReplayComparisonId;

  // REQ-PIPELINE-108: prefills the replay dialog's patch editors; null leaves
  // them empty.
  final NodeReplayDefinitionLoader? replayDefinitionLoader;

  // REQ-PIPELINE-108: called after a replay launched, to take the user to the
  // replay run. Null uses the workbench's run-monitor page.
  final void Function(BuildContext context, NodeReplayLaunch launch)?
      onReplayLaunched;

  // REQ-PIPELINE-107: opens with this execution already selected (a finding
  // links to the execution it judged).
  final String? initialNodeRunId;

  static const filterBarKey = Key('node-history-filter-bar');
  static const applyKey = Key('node-history-apply');
  static const listKey = Key('node-history-list');
  static const emptyKey = Key('node-history-empty');
  static const errorKey = Key('node-history-error');
  static const loadMoreKey = Key('node-history-load-more');
  static const detailKey = Key('node-history-detail');
  static const turnTableKey = Key('node-history-turn-table');
  static const prefixCompositionKey = Key('node-history-prefix-composition');
  // REQ-PIPELINE-107: the audit verdicts of the selected execution.
  static const auditVerdictsKey = Key('node-history-audit-verdicts');
  static Key auditVerdictKey(String scope) =>
      Key('node-history-audit-verdict-$scope');
  static const auditCostKey = Key('node-history-audit-cost');
  // REQ-UI-138: the deep audit verdicts resting on the selected execution.
  static const deepVerdictsKey = Key('node-history-deep-verdicts');
  static Key openDeepAuditKey(String deepAuditId) =>
      Key('node-history-open-deep-audit-$deepAuditId');

  // REQ-UI-112: analytics tabs and views, present only when the source serves
  // `MonitorNodeAnalyticsSource`.
  static const nodeStatsKey = Key('node-history-stats');
  static const nodeTrendKey = Key('node-history-trend');
  static const nodeCompareKey = Key('node-history-compare');
  static const compareReasonKey = Key('node-history-compare-reason');
  static const analyticsErrorKey = Key('node-history-analytics-error');
  static const compareButtonKey = Key('node-history-compare-button');
  static const compareHashAKey = Key('node-history-compare-hash-a');
  static const compareHashBKey = Key('node-history-compare-hash-b');
  static const compareMinSampleKey = Key('node-history-compare-min-sample');
  static const compareTableKey = Key('node-history-compare-table');
  static const seriesTruncatedKey = Key('node-history-series-truncated');

  // REQ-PIPELINE-108: replay launch, include filter and the before/after
  // section.
  static const replayButtonKey = Key('node-history-replay');
  static const includeReplaysKey = Key('node-history-include-replays');
  static const replaySectionKey = Key('node-history-replay-section');
  static const replayErrorKey = Key('node-history-replay-error');
  static const replayEmptyKey = Key('node-history-replay-empty');
  static const replayDetailKey = Key('node-history-replay-detail');
  static const replayRefusalKey = Key('node-history-replay-refusal');
  static const replayDiffKey = Key('node-history-replay-diff');
  static const replayDistributionKey = Key('node-history-replay-distribution');
  static const replayFidelityKey = Key('node-history-replay-fidelity');
  static Key replayRowKey(String comparisonId) =>
      Key('node-history-replay-row-$comparisonId');
  static Key replayOutcomesKey(String side) =>
      Key('node-history-replay-outcomes-$side');

  /// The server returns at most this many newest executions in the series.
  static const int seriesLimit = 500;

  /// Tab names: `executions`, `stats`, `trend`, `compare`.
  static Key tabKey(String name) => Key('node-history-tab-$name');
  static Key hashMarkerKey(String nodeRunId) =>
      Key('node-history-hash-marker-$nodeRunId');
  static Key trendMetricKey(String name) => Key('node-history-trend-$name');
  static Key statsMetricKey(String label) => Key('node-history-stat-$label');

  static Key filterFieldKey(String serverName) =>
      Key('node-history-filter-$serverName');
  static Key rowKey(String nodeRunId) => Key('node-history-row-$nodeRunId');

  // Server filter name -> label, in display order. Numeric filters are sent as
  // numbers; the rest as the text the user typed.
  static const filterLabels = <String, String>{
    'status': 'Status',
    'started_after': 'Since',
    'started_before': 'Until',
    'definition_hash': 'Definition hash',
    'pack_revision': 'Pack revision',
    'served_model': 'Model',
    'binding_profile': 'Binding profile',
    'run_id': 'Run',
    'sub_run_depth': 'Depth',
    'min_duration_seconds': 'Min duration (s)',
    'max_duration_seconds': 'Max duration (s)',
    'min_tokens': 'Min tokens',
    'max_tokens': 'Max tokens',
  };
  static const _integerFilters = {'sub_run_depth', 'min_tokens', 'max_tokens'};
  static const _decimalFilters = {
    'min_duration_seconds',
    'max_duration_seconds',
  };

  // Converts the typed text to the wire value, or null when blank or invalid.
  static Object? parseFilterValue(String serverName, String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    if (_integerFilters.contains(serverName)) {
      return int.tryParse(trimmed);
    }
    if (_decimalFilters.contains(serverName)) {
      return double.tryParse(trimmed);
    }
    return trimmed;
  }

  @override
  State<NodeHistoryScreen> createState() => _NodeHistoryScreenState();
}

class _NodeHistoryScreenState extends State<NodeHistoryScreen>
    with SingleTickerProviderStateMixin {
  static const _tabNames = ['executions', 'stats', 'trend', 'compare'];
  static const _tabLabels = ['Executions', 'Stats', 'Trend', 'Compare'];

  final _controllers = {
    for (final name in NodeHistoryScreen.filterLabels.keys)
      name: TextEditingController(),
  };
  final _executions = <NodeExecutionSummary>[];
  String? _nextCursor;
  bool _loading = false;
  Object? _error;
  String? _selectedId;
  NodeExecutionDetail? _detail;
  Object? _detailError;
  NodeAnalytics? _analytics;
  Object? _analyticsError;
  bool _analyticsLoading = false;
  int _analyticsSeq = 0;
  TabController? _tabController;
  bool _includeReplays = false;

  MonitorNodeReplaySource? get _replaySource {
    final source = widget.source;
    return source is MonitorNodeReplaySource
        ? source as MonitorNodeReplaySource
        : null;
  }

  MonitorNodeAnalyticsSource? get _analyticsSource {
    final source = widget.source;
    return source is MonitorNodeAnalyticsSource
        ? source as MonitorNodeAnalyticsSource
        : null;
  }

  @override
  void initState() {
    super.initState();
    if (_analyticsSource != null) {
      _tabController = TabController(
        length: _tabNames.length,
        vsync: this,
        initialIndex: widget.initialReplayComparisonId != null
            ? _tabNames.indexOf('compare')
            : 0,
      )..addListener(() => setState(() {}));
    }
    final initialNodeRunId = widget.initialNodeRunId;
    _load(reset: true).then((_) {
      if (mounted && initialNodeRunId != null) {
        _selectId(initialNodeRunId);
      }
    });
  }

  @override
  void dispose() {
    _tabController?.dispose();
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Map<String, Object> _filters() {
    final filters = <String, Object>{};
    _controllers.forEach((name, controller) {
      final value = NodeHistoryScreen.parseFilterValue(name, controller.text);
      if (value != null) {
        filters[name] = value;
      }
    });
    if (_includeReplays) {
      filters['include_replays'] = true;
    }
    return filters;
  }

  // Loads the aggregates and series over the same filter map the listing uses,
  // so the figures describe the listed set. A failure stays in this load's
  // state and never touches the listing or the other tabs.
  Future<void> _loadAnalytics() async {
    final source = _analyticsSource;
    if (source == null) {
      return;
    }
    final sequence = ++_analyticsSeq;
    setState(() {
      _analyticsLoading = true;
      _analyticsError = null;
    });
    try {
      final analytics =
          await source.getNodeAnalytics(widget.identity, filters: _filters());
      if (!mounted || sequence != _analyticsSeq) return;
      setState(() => _analytics = analytics);
    } catch (error) {
      if (mounted && sequence == _analyticsSeq) {
        setState(() {
          _analytics = null;
          _analyticsError = error;
        });
      }
    } finally {
      if (mounted && sequence == _analyticsSeq) {
        setState(() => _analyticsLoading = false);
      }
    }
  }

  Future<void> _load({required bool reset}) async {
    if (reset) {
      unawaited(_loadAnalytics());
    }
    setState(() {
      _loading = true;
      _error = null;
      if (reset) {
        _executions.clear();
        _nextCursor = null;
        _selectedId = null;
        _detail = null;
      }
    });
    try {
      final page = await widget.source.listNodeHistory(
        widget.identity,
        filters: _filters(),
        cursor: reset ? null : _nextCursor,
      );
      if (!mounted) return;
      setState(() {
        _executions.addAll(page.executions);
        _nextCursor = page.nextCursor;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _select(NodeExecutionSummary execution) =>
      _selectId(execution.nodeRunId);

  Future<void> _selectId(String nodeRunId) async {
    setState(() {
      _selectedId = nodeRunId;
      _detail = null;
      _detailError = null;
    });
    try {
      final detail = await widget.source.getNodeExecution(nodeRunId);
      if (!mounted || _selectedId != nodeRunId) return;
      setState(() => _detail = detail);
    } catch (error) {
      if (mounted && _selectedId == nodeRunId) {
        setState(() => _detailError = error);
      }
    }
  }

  Future<void> _openReplay(String nodeRunId) async {
    final source = _replaySource;
    if (source == null) {
      return;
    }
    final launch = await showNodeReplayDialog(
      context,
      source: source,
      nodeRunId: nodeRunId,
      nodeIdentity: widget.identity,
      definitionLoader: widget.replayDefinitionLoader,
    );
    if (launch == null || !mounted) {
      return;
    }
    final handler = widget.onReplayLaunched ?? _openReplayRunInMonitor;
    handler(context, launch);
  }

  // The pipeline segment of `<pack>:<pipeline>/<node>`.
  String get _pipelineIdOfIdentity {
    final afterPack = widget.identity.substring(
      widget.identity.indexOf(':') + 1,
    );
    final slash = afterPack.indexOf('/');
    return slash < 0 ? afterPack : afterPack.substring(0, slash);
  }

  // Closes this screen and opens the replay run's monitor page. Without a
  // workbench (an isolated host) the run id is reported instead.
  void _openReplayRunInMonitor(BuildContext context, NodeReplayLaunch launch) {
    WorkbenchPageController? tabs;
    try {
      tabs = context.read<WorkbenchPageController>();
    } on ProviderNotFoundException {
      tabs = null;
    }
    if (tabs == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Replay started: run ${launch.replayRunId}')),
      );
      return;
    }
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    }
    openRunMonitorPage(
      tabs,
      pipeline: Pipeline.standIn(id: _pipelineIdOfIdentity, status: 'unknown'),
      runId: launch.replayRunId,
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = _tabController;
    return Scaffold(
      appBar: AppBar(title: Text('Node history · ${widget.identity}')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildFilterBar(),
            const SizedBox(height: AppSpacing.lg),
            if (controller == null)
              ..._buildExecutions()
            else ...[
              _buildTabBar(controller),
              const SizedBox(height: AppSpacing.lg),
              ..._buildTabbedBody(controller),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _buildExecutions() => [
        _buildList(),
        if (_selectedId != null) ...[
          const SizedBox(height: AppSpacing.lg),
          _buildDetail(),
        ],
      ];

  Widget _buildTabBar(TabController controller) {
    return TabBar(
      controller: controller,
      tabs: [
        for (var index = 0; index < _tabNames.length; index++)
          Tab(
            key: NodeHistoryScreen.tabKey(_tabNames[index]),
            text: _tabLabels[index],
          ),
      ],
    );
  }

  // Every page body stays mounted (its state survives a tab switch); only the
  // selected one takes space.
  List<Widget> _buildTabbedBody(TabController controller) {
    final source = _analyticsSource!;
    final bodies = <Widget>[
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _buildExecutions(),
      ),
      NodeStatsView(
        analytics: _analytics,
        error: _analyticsError,
        loading: _analyticsLoading,
      ),
      NodeTrendView(
        analytics: _analytics,
        error: _analyticsError,
        loading: _analyticsLoading,
      ),
      NodeCompareView(
        source: source,
        identity: widget.identity,
        analytics: _analytics,
        filters: _filters,
        initialReplayComparisonId: widget.initialReplayComparisonId,
      ),
    ];
    return [
      for (var index = 0; index < bodies.length; index++)
        Visibility(
          visible: controller.index == index,
          maintainState: true,
          child: bodies[index],
        ),
    ];
  }

  Widget _buildFilterBar() {
    return Column(
      key: NodeHistoryScreen.filterBarKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: AppSpacing.md,
          runSpacing: AppSpacing.md,
          children: [
            for (final entry in NodeHistoryScreen.filterLabels.entries)
              SizedBox(
                width: 180,
                child: TextField(
                  key: NodeHistoryScreen.filterFieldKey(entry.key),
                  controller: _controllers[entry.key],
                  decoration: InputDecoration(
                    labelText: entry.value,
                    isDense: true,
                  ),
                  onSubmitted: (_) => _load(reset: true),
                ),
              ),
          ],
        ),
        if (_replaySource != null) ...[
          const SizedBox(height: AppSpacing.md),
          // REQ-PIPELINE-108: replay runs are experiments, left out of the
          // listing and every analytics scope unless asked for.
          FilterChip(
            key: NodeHistoryScreen.includeReplaysKey,
            label: const Text('Include replays'),
            selected: _includeReplays,
            onSelected: (value) {
              setState(() => _includeReplays = value);
              _load(reset: true);
            },
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        FilledButton(
          key: NodeHistoryScreen.applyKey,
          onPressed: _loading ? null : () => _load(reset: true),
          child: const Text('Apply filters'),
        ),
      ],
    );
  }

  Widget _buildList() {
    if (_error != null) {
      return Text(
        'Node history could not be loaded: $_error',
        key: NodeHistoryScreen.errorKey,
      );
    }
    if (_executions.isEmpty) {
      return _loading
          ? const Center(child: CircularProgressIndicator())
          : const Text(
              'No executions recorded for this node.',
              key: NodeHistoryScreen.emptyKey,
            );
    }
    return Column(
      key: NodeHistoryScreen.listKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final execution in _executions)
          ListTile(
            key: NodeHistoryScreen.rowKey(execution.nodeRunId),
            dense: true,
            selected: execution.nodeRunId == _selectedId,
            title: Text(
              '${runStatusLabel(execution.status)} · ${execution.startedAt ?? '-'}',
              style: AppTypeScale.identifier,
            ),
            subtitle: Text(
              [
                'run ${execution.runId}',
                if (execution.attempt != null) 'attempt ${execution.attempt}',
                if (execution.durationSeconds != null)
                  '${execution.durationSeconds}s',
                if (execution.servedModel != null) execution.servedModel!,
                if (execution.totalTokens != null)
                  '${execution.totalTokens} tokens',
                if (execution.definitionHash != null)
                  'hash ${shortDefinitionHash(execution.definitionHash!)}',
              ].join(' · '),
              style: AppTypeScale.caption,
            ),
            onTap: () => _select(execution),
          ),
        if (_nextCursor != null)
          TextButton(
            key: NodeHistoryScreen.loadMoreKey,
            onPressed: _loading ? null : () => _load(reset: false),
            child: const Text('Load more'),
          ),
      ],
    );
  }

  Widget _buildDetail() {
    if (_detailError != null) {
      return Text('Execution could not be loaded: $_detailError');
    }
    final detail = _detail;
    if (detail == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final pruned = detail.inputs == null;
    return Column(
      key: NodeHistoryScreen.detailKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Execution ${detail.summary.nodeRunId} · '
          '${runStatusLabel(detail.summary.status)}',
          style: AppTypeScale.identifier,
        ),
        Text(
          'retries: ${detail.retries ?? 0} · watchdog recoveries: '
          '${detail.watchdogRecoveries ?? 0}',
          style: AppTypeScale.caption,
        ),
        if (_replaySource != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: NodeHistoryScreen.replayButtonKey,
              icon: const Icon(Icons.replay),
              label: const Text('Replay'),
              onPressed: () => _openReplay(detail.summary.nodeRunId),
            ),
          ),
        const SizedBox(height: AppSpacing.md),
        if (pruned)
          const Text('Inputs and output were pruned to stay under the size cap.')
        else ...[
          const Text('Inputs'),
          for (final entry in detail.inputs!.entries)
            Text('${entry.key}: ${entry.value}'),
          const SizedBox(height: AppSpacing.md),
          const Text('Output'),
          Text(detail.output ?? '-'),
        ],
        if (detail.failureReason != null) ...[
          const SizedBox(height: AppSpacing.md),
          Text('Failure: ${detail.failureReason}'),
        ],
        if (detail.failureDiagnostic != null) ...[
          const SizedBox(height: AppSpacing.xs),
          Text('Diagnostic: ${detail.failureDiagnostic}'),
        ],
        if (detail.turns.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          _buildTurnTable(detail.turns),
        ],
        if (detail.prefixComposition != null) ...[
          const SizedBox(height: AppSpacing.md),
          _buildPrefixComposition(detail.prefixComposition!),
        ],
        if (detail.auditVerdicts.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          _buildAuditVerdicts(detail.auditVerdicts, detail.auditTokens),
        ],
        if (detail.deepVerdicts.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          _buildDeepVerdicts(detail.deepVerdicts),
        ],
      ],
    );
  }

  // REQ-PIPELINE-107 AC-005: each verdict recorded for this execution and the
  // audit's own token cost of the execution, shown once: one auditor session
  // judged every scope, so the cost is never a verdict's. A cost the audit never
  // measured (every verdict cached or unauditable, or a binding that reports no
  // usage) reads "not measured", never 0.
  Widget _buildAuditVerdicts(List<AuditVerdict> verdicts, AuditTokens? cost) {
    return Column(
      key: NodeHistoryScreen.auditVerdictsKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Audit', style: AppTypeScale.narration),
        Text(
          cost?.total != null
              ? 'Audit cost: ${cost!.total} tokens'
              : 'Audit cost: not measured',
          key: NodeHistoryScreen.auditCostKey,
          style: AppTypeScale.caption,
        ),
        const SizedBox(height: AppSpacing.xs),
        for (final verdict in verdicts)
          Padding(
            key: NodeHistoryScreen.auditVerdictKey(verdict.scope.wireName),
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AuditVerdictBadge(level: AuditVerdictBadge.levelOf(verdict)),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${verdict.scope.label}: ${verdict.verdictLabel}'
                        '${verdict.severity != null ? ' (${verdict.severity!.label})' : ''}',
                        style: AppTypeScale.identifier,
                      ),
                      Text(verdict.reason),
                      if (verdict.origin != null || verdict.handbookRule != null)
                        Text(
                          [
                            if (verdict.origin != null) 'origin ${verdict.origin}',
                            if (verdict.handbookRule != null)
                              'rule ${verdict.handbookRule}',
                          ].join(' · '),
                          style: AppTypeScale.caption,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  // REQ-UI-138: grouped by the deep audit that wrote them, which opens from
  // here. That is also how one approved on another device is found.
  Widget _buildDeepVerdicts(List<DeepVerdict> verdicts) {
    final deepAuditIds = {for (final verdict in verdicts) verdict.deepAuditId};
    final canOpen = widget.source is MonitorDeepAuditSource;
    return Column(
      key: NodeHistoryScreen.deepVerdictsKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final deepAuditId in deepAuditIds) ...[
          const Text(
            'Deep audit, which read this execution as evidence',
            style: AppTypeScale.narration,
          ),
          const SizedBox(height: AppSpacing.xs),
          for (final verdict in verdicts)
            if (verdict.deepAuditId == deepAuditId)
              DeepVerdictTile(verdict: verdict),
          if (canOpen)
            TextButton(
              key: NodeHistoryScreen.openDeepAuditKey(deepAuditId),
              onPressed: () => unawaited(
                openDeepAudit(
                  context,
                  widget.source,
                  deepAuditId,
                  pipelineName: _pipelineIdOfIdentity,
                ),
              ),
              child: const Text('Open the deep audit'),
            ),
        ],
      ],
    );
  }

  // REQ-PIPELINE-111: a component the backend could not measure shows
  // `unknown`, never 0.
  Widget _buildPrefixComposition(NodePrefixComposition composition) {
    String tokens(int? value) => value?.toString() ?? 'unknown';
    final rows = <(String, int?, String?)>[
      ('Total', composition.totalTokens, composition.derivation['total']),
      (
        'Assistant base',
        composition.assistantBaseTokens,
        composition.derivation['assistant_base'],
      ),
      (
        'MCP tool schemas',
        composition.mcpToolSchemaTokens,
        composition.derivation['mcp_tool_schemas'],
      ),
      (
        'Instruction files',
        composition.instructionFileTokens,
        composition.derivation['instruction_files'],
      ),
      (
        'Skill and agent listings',
        composition.listingTokens,
        composition.derivation['listings'],
      ),
      (
        'Node prompt',
        composition.nodePromptTokens,
        composition.derivation['node_prompt'],
      ),
      ('Unattributed', composition.unattributedTokens, null),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Prefix composition', style: AppTypeScale.narration),
        const SizedBox(height: AppSpacing.xs),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            key: NodeHistoryScreen.prefixCompositionKey,
            columns: const [
              DataColumn(label: Text('Component')),
              DataColumn(label: Text('Tokens'), numeric: true),
              DataColumn(label: Text('Derivation')),
            ],
            rows: [
              for (final row in rows)
                DataRow(
                  cells: [
                    DataCell(Text(row.$1)),
                    DataCell(Text(tokens(row.$2))),
                    DataCell(Text(row.$3 ?? '-')),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }

  // REQ-PIPELINE-119: a sub-agent's turns are listed directly under the
  // main-agent turn that dispatched it, labelled as the sub-agent's.
  List<NodeHistoryTurn> _turnsWithSubAgentsGrouped(List<NodeHistoryTurn> turns) {
    final mainTurns = turns.where((turn) => !turn.isSubAgent);
    final subAgentTurns = turns.where((turn) => turn.isSubAgent).toList();
    return [
      for (final turn in mainTurns) ...[
        turn,
        ...subAgentTurns.where(
          (sub) => sub.subAgentParentTurnIndex == turn.turnIndex,
        ),
      ],
      ...subAgentTurns.where(
        (sub) => !mainTurns.any(
          (turn) => turn.turnIndex == sub.subAgentParentTurnIndex,
        ),
      ),
    ];
  }

  Widget _buildTurnTable(List<NodeHistoryTurn> turns) {
    String cell(int? value) => value?.toString() ?? '-';
    String turnLabel(NodeHistoryTurn turn) => turn.isSubAgent
        ? '${turn.subAgentParentTurnIndex ?? '-'}.${turn.turnIndex + 1}'
        : '${turn.turnIndex}';
    String kindLabel(NodeHistoryTurn turn) => turn.isSubAgent
        ? 'sub-agent: ${turn.subAgentType ?? 'agent'}'
        : turn.turnKind ?? '-';
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        key: NodeHistoryScreen.turnTableKey,
        columns: const [
          DataColumn(label: Text('Turn')),
          DataColumn(label: Text('Kind')),
          DataColumn(label: Text('Source / tool')),
          DataColumn(label: Text('Input'), numeric: true),
          DataColumn(label: Text('Output'), numeric: true),
          DataColumn(label: Text('Cache read'), numeric: true),
          DataColumn(label: Text('Cache write'), numeric: true),
        ],
        rows: [
          for (final turn in _turnsWithSubAgentsGrouped(turns))
            DataRow(
              cells: [
                DataCell(Text(turnLabel(turn))),
                DataCell(Text(kindLabel(turn))),
                DataCell(Text(turn.source ?? '-')),
                DataCell(Text(cell(turn.inputTokens))),
                DataCell(Text(cell(turn.outputTokens))),
                DataCell(Text(cell(turn.cacheReadTokens))),
                DataCell(Text(cell(turn.cacheWriteTokens))),
              ],
            ),
        ],
      ),
    );
  }
}

// Opens the history screen for [identity] when [service] serves it; returns
// false (and opens nothing) for a service that does not. [initialNodeRunId]
// opens it with that execution already selected (REQ-UI-127).
bool openNodeHistory(
  BuildContext context,
  Object? service,
  String identity, {
  String? initialNodeRunId,
}) {
  if (service is! MonitorNodeHistorySource) {
    return false;
  }
  unawaited(
    openNodeHistoryAndWait(
      context,
      service,
      identity,
      initialNodeRunId: initialNodeRunId,
    ),
  );
  return true;
}

// REQ-PIPELINE-107: opens the history of the node a finding judged, with that
// very execution selected. The identity is read from the execution itself
// (`node_history.get`), so a finding inside a sub-run opens without the
// caller knowing the node's pack and pipeline.
Future<void> openNodeHistoryForExecution(
  BuildContext context,
  Object? service,
  String nodeRunId,
) async {
  if (service is! MonitorNodeHistorySource) {
    return;
  }
  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final String? identity;
  try {
    identity = (await service.getNodeExecution(nodeRunId)).summary.nodeIdentity;
  } catch (error) {
    messenger?.showSnackBar(
      SnackBar(content: Text('Execution could not be loaded: $error')),
    );
    return;
  }
  if (identity == null) {
    return;
  }
  final resolvedIdentity = identity;
  await navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => NodeHistoryScreen(
        source: service,
        identity: resolvedIdentity,
        initialNodeRunId: nodeRunId,
      ),
    ),
  );
}

// Same as [openNodeHistory] but completes when the screen is popped, so a
// caller that owns the service can dispose it afterwards.
Future<void> openNodeHistoryAndWait(
  BuildContext context,
  Object? service,
  String identity, {
  NodeReplayDefinitionLoader? replayDefinitionLoader,
  String? initialNodeRunId,
}) async {
  if (service is! MonitorNodeHistorySource) {
    return;
  }
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => NodeHistoryScreen(
        source: service,
        identity: identity,
        initialNodeRunId: initialNodeRunId,
        replayDefinitionLoader: replayDefinitionLoader,
      ),
    ),
  );
}

// REQ-PIPELINE-108: opens the before/after view of [identity] on the stored
// replay comparison [comparisonId], the one a replay run produced. Returns
// false (and opens nothing) for a service that does not serve node analytics
// and replay.
bool openReplayComparison(
  BuildContext context,
  Object? service,
  String identity,
  String comparisonId,
) {
  if (service is! MonitorNodeHistorySource ||
      service is! MonitorNodeAnalyticsSource ||
      service is! MonitorNodeReplaySource) {
    return false;
  }
  unawaited(
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NodeHistoryScreen(
          source: service,
          identity: identity,
          initialReplayComparisonId: comparisonId,
        ),
      ),
    ),
  );
  return true;
}
