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

import '../../copy/copy_format.dart';
import '../../models/deep_audit.dart';
import '../../models/pipeline.dart';
import '../../models/pipeline_audit.dart';
import '../../shell/open_run_monitor.dart';
import '../../shell/workbench_page_controller.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/error_notice.dart';
import '../../widgets/relative_time.dart';
import '../../widgets/section_header.dart';
import '../node_history/node_history_screen.dart';
import '../pipeline_monitor_api_service.dart';
import 'audit_widgets.dart';
import 'audited_node_tile.dart';
import 'deep_audit_screen.dart';
import 'deep_audit_store.dart';

/// Which recorded runs are audited.
enum AuditSelection {
  lastRuns('Last runs'),
  timeWindow('Time window');

  const AuditSelection(this.label);

  final String label;
}

// REQ-UI-138: the free audit of one pipeline over its recorded runs. The server
// computes every figure, finding and rank; this screen shows them, links each
// finding to the runs and executions it rests on, and lets a person pick nodes
// to plan a deep audit for. It spends nothing.
class PipelineAuditScreen extends StatefulWidget {
  const PipelineAuditScreen({
    super.key,
    required this.source,
    required this.pipelineId,
    required this.pipelineName,
    this.onOpenRun,
    this.onOpenOtherRun,
    this.store = const DeepAuditStore(),
  });

  final MonitorPipelineAuditSource source;
  final String pipelineId;
  final String pipelineName;

  /// Leaves the audit for a run's monitor; null where there is none to open.
  final ValueChanged<String>? onOpenRun;

  /// The same for a run of another pipeline, such as the one that merged a
  /// patch.
  final ValueChanged<String>? onOpenOtherRun;
  final DeepAuditStore store;

  static const errorKey = Key('pipeline-audit-error');
  static const emptyKey = Key('pipeline-audit-empty');
  static const tooFewRunsKey = Key('pipeline-audit-too-few-runs');
  static const runCountKey = Key('pipeline-audit-run-count');
  static const lastRunsKey = Key('pipeline-audit-last-runs');
  static const windowKey = Key('pipeline-audit-window');
  static const planSelectedKey = Key('pipeline-audit-plan-selected');
  static const planSuspectsKey = Key('pipeline-audit-plan-suspects');
  static const planErrorKey = Key('pipeline-audit-plan-error');
  static const openIdFieldKey = Key('pipeline-audit-open-id');
  static const openIdButtonKey = Key('pipeline-audit-open-id-button');

  static Key selectionKey(AuditSelection selection) =>
      Key('pipeline-audit-selection-${selection.name}');
  static Key findingKey(int index) => Key('pipeline-audit-finding-$index');
  static Key suspectKey(int rank) => Key('pipeline-audit-suspect-$rank');
  static Key deepAuditKey(String id) => Key('pipeline-audit-deep-audit-$id');

  /// How many of the newest finished runs can be chosen. The first entry the
  /// screen opens on is the server's own default.
  static const lastRunsChoices = [10, defaultLastRuns, 50, 100];
  static const defaultLastRuns = 20;

  /// Days back from now, and what to call them.
  static const windowChoices = <int, String>{
    1: 'Last 24 hours',
    7: 'Last 7 days',
    30: 'Last 30 days',
    90: 'Last 90 days',
  };

  @override
  State<PipelineAuditScreen> createState() => _PipelineAuditScreenState();
}

class _PipelineAuditScreenState extends State<PipelineAuditScreen> {
  AuditSelection _selection = AuditSelection.lastRuns;
  int _lastRuns = PipelineAuditScreen.defaultLastRuns;
  int _windowDays = 7;

  PipelineAudit? _audit;
  Object? _error;
  bool _isLoading = false;
  int _requestSequence = 0;

  final Set<String> _selected = {};
  bool _isPlanning = false;
  Object? _planError;

  List<DeepAuditSummary> _deepAudits = const [];

  /// Whether the server listed [_deepAudits], or this device remembered them;
  /// null until they are read.
  bool? _isListedByServer;
  final TextEditingController _openId = TextEditingController();

  MonitorDeepAuditSource? get _deepSource {
    final Object source = widget.source;
    return source is MonitorDeepAuditSource && !isUnsupported(_planError)
        ? source
        : null;
  }

  AuditEvidenceLabels get _labels => AuditEvidenceLabels.of(_audit);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_loadDeepAudits());
  }

  @override
  void dispose() {
    _openId.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final sequence = ++_requestSequence;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    PipelineAudit? audit;
    Object? failure;
    try {
      audit = await switch (_selection) {
        AuditSelection.lastRuns => widget.source.getPipelineAudit(
          lastRuns: _lastRuns,
        ),
        AuditSelection.timeWindow => widget.source.getPipelineAudit(
          startedAfter: DateTime.now()
              .toUtc()
              .subtract(Duration(days: _windowDays))
              .toIso8601String(),
        ),
      };
    } catch (error) {
      failure = error;
    }
    if (!mounted || sequence != _requestSequence) return;
    setState(() {
      _isLoading = false;
      _audit = audit;
      _error = failure;
      _selected.retainAll({
        for (final node in audit?.nodes ?? const <AuditedNode>[])
          node.nodeIdentity,
      });
    });
  }

  /// Reads the pipeline's deep audits from the server, or, when it cannot list
  /// them, those this device knows.
  Future<void> _loadDeepAudits() async {
    final source = _deepSource;
    if (source == null) return;
    DeepAuditList? listed;
    try {
      listed = await source.listDeepAudits();
    } on PipelineMonitorApiException {
      listed = null;
    }
    final deepAudits = listed?.audits ?? await _readKnownDeepAudits(source);
    if (!mounted) return;
    setState(() {
      _deepAudits = deepAudits;
      _isListedByServer = listed != null;
    });
  }

  /// One the server cannot serve is left out; its id stays known.
  Future<List<DeepAuditSummary>> _readKnownDeepAudits(
    MonitorDeepAuditSource source,
  ) async {
    final ids = await widget.store.load(widget.pipelineId);
    final deepAudits = <DeepAuditSummary>[];
    for (final id in ids) {
      try {
        deepAudits.add(DeepAuditSummary.of(await source.getDeepAudit(id)));
      } on PipelineMonitorApiException {
        continue;
      }
    }
    return deepAudits;
  }

  /// Asks the server for a proposal and shows it. Building one is free.
  Future<void> _plan(List<String> nodes) => _open(
    (source) => source.planDeepAudit(
      nodes: nodes,
      lastRuns: _selection == AuditSelection.lastRuns ? _lastRuns : null,
    ),
  );

  Future<void> _openById(String id) => id.isEmpty
      ? Future<void>.value()
      : _open((source) => source.getDeepAudit(id));

  Future<void> _open(
    Future<DeepAudit> Function(MonitorDeepAuditSource source) read,
  ) async {
    final source = _deepSource;
    if (source == null || _isPlanning) return;
    setState(() {
      _isPlanning = true;
      _planError = null;
    });
    DeepAudit? deepAudit;
    try {
      deepAudit = await read(source);
      if (deepAudit.pipelineId.isNotEmpty &&
          deepAudit.pipelineId != widget.pipelineId) {
        deepAudit = null;
        throw PipelineMonitorApiException(
          'That deep audit belongs to another pipeline. Open it from there.',
        );
      }
      await widget.store.remember(
        widget.pipelineId,
        deepAudit.id,
      );
    } catch (error) {
      if (mounted) setState(() => _planError = error);
    }
    if (!mounted) return;
    setState(() => _isPlanning = false);
    if (deepAudit != null) await _show(source, deepAudit);
  }

  Future<void> _show(MonitorDeepAuditSource source, DeepAudit deepAudit) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DeepAuditScreen(
          source: source,
          pipelineId: widget.pipelineId,
          pipelineName: widget.pipelineName,
          initialAudit: deepAudit,
          labels: _labels,
          store: widget.store,
          onOpenRun: widget.onOpenOtherRun,
        ),
      ),
    );
    if (mounted) await _loadDeepAudits();
  }

  void _choose(VoidCallback change) {
    setState(change);
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Pipeline audit · ${widget.pipelineName}')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildSelection(),
            const SizedBox(height: AppSpacing.lg),
            ..._buildResult(),
            ..._buildDeepAudits(),
          ],
        ),
      ),
    );
  }

  Widget _buildSelection() => Wrap(
    spacing: AppSpacing.md,
    runSpacing: AppSpacing.sm,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      SegmentedButton<AuditSelection>(
        segments: [
          for (final selection in AuditSelection.values)
            ButtonSegment(
              value: selection,
              label: Text(
                selection.label,
                key: PipelineAuditScreen.selectionKey(selection),
              ),
            ),
        ],
        selected: {_selection},
        onSelectionChanged: (chosen) =>
            _choose(() => _selection = chosen.first),
      ),
      switch (_selection) {
        AuditSelection.lastRuns => DropdownButton<int>(
          key: PipelineAuditScreen.lastRunsKey,
          value: _lastRuns,
          items: [
            for (final count in PipelineAuditScreen.lastRunsChoices)
              DropdownMenuItem(value: count, child: Text('$count runs')),
          ],
          onChanged: (count) => _choose(() => _lastRuns = count ?? _lastRuns),
        ),
        AuditSelection.timeWindow => DropdownButton<int>(
          key: PipelineAuditScreen.windowKey,
          value: _windowDays,
          items: [
            for (final entry in PipelineAuditScreen.windowChoices.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ],
          onChanged: (days) => _choose(() => _windowDays = days ?? _windowDays),
        ),
      },
    ],
  );

  List<Widget> _buildResult() {
    final audit = _audit;
    final error = _error;
    final List<Widget> result;
    if (error != null) {
      result = [
        ErrorNotice(
          key: PipelineAuditScreen.errorKey,
          message: auditErrorText(error, feature: 'the pipeline audit'),
          onRetry: () => unawaited(_load()),
        ),
      ];
    } else if (audit == null || _isLoading) {
      result = const [Center(child: CircularProgressIndicator())];
    } else if (audit.runs.isEmpty) {
      result = const [
        Text(
          'No finished run in this selection, so there is nothing to audit.',
          key: PipelineAuditScreen.emptyKey,
        ),
      ];
    } else {
      result = _buildAudit(audit);
    }
    return result;
  }

  List<Widget> _buildAudit(PipelineAudit audit) => [
    Text(
      '${countLabel(audit.runs.length, 'finished run')} audited',
      key: PipelineAuditScreen.runCountKey,
    ),
    if (audit.hasTooFewRuns)
      Padding(
        padding: const EdgeInsets.only(top: AppSpacing.xs),
        child: Text(
          'Too few runs to judge. A node needs ${audit.minSample} executions '
          'before its trend and consistency are judged; choose more runs, or '
          'come back after more have finished.',
          key: PipelineAuditScreen.tooFewRunsKey,
          style: AppTypeScale.narration,
        ),
      ),
    const SizedBox(height: AppSpacing.lg),
    const SectionHeader(title: 'Suspects'),
    const SizedBox(height: AppSpacing.sm),
    if (audit.suspects.isEmpty)
      Text(
        audit.hasTooFewRuns
            ? 'No suspects. Most checks were not made.'
            : 'No suspects: nothing in these runs stands out.',
      ),
    for (final suspect in audit.suspects) _buildSuspect(suspect),
    ..._buildPlanActions(audit),
    if (audit.findings.isNotEmpty) ...[
      const SizedBox(height: AppSpacing.lg),
      const SectionHeader(title: 'Findings'),
      const SizedBox(height: AppSpacing.sm),
      for (final (index, finding) in audit.findings.indexed)
        _buildFinding(index, finding),
    ],
    const SizedBox(height: AppSpacing.lg),
    const SectionHeader(title: 'Nodes'),
    const SizedBox(height: AppSpacing.sm),
    for (final node in audit.nodes) _buildNode(audit, node),
  ];

  static String _categoryLabel(AuditFindingCategory? category) =>
      category?.label ?? 'Finding';

  Widget _buildSuspect(PipelineAuditSuspect suspect) => Padding(
    key: PipelineAuditScreen.suspectKey(suspect.rank),
    padding: const EdgeInsets.only(bottom: AppSpacing.xs),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('${suspect.rank}.', style: AppTypeScale.narration),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(suspect.nodeIdentity, style: AppTypeScale.identifier),
              AuditCaption(
                [
                  _categoryLabel(suspect.category),
                  auditFindingKindLabel(suspect.kind),
                  countLabel(suspect.nodeRunIds.length, 'execution'),
                ].join(' · '),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  List<Widget> _buildPlanActions(PipelineAudit audit) {
    final error = _planError;
    if (_deepSource == null && error == null) return const [];
    final selected = [
      for (final node in audit.nodes)
        if (_selected.contains(node.nodeIdentity)) node.nodeIdentity,
    ];
    final suspects = audit.suspectIdentities;
    // The outlined button's default colour is the accent fill, which is too
    // pale to read as text.
    final buttonStyle = OutlinedButton.styleFrom(
      foregroundColor: context.tokens.colors.text,
    );
    return [
      const SizedBox(height: AppSpacing.md),
      if (_deepSource != null) ...[
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            OutlinedButton(
              key: PipelineAuditScreen.planSuspectsKey,
              style: buttonStyle,
              onPressed: _isPlanning || suspects.isEmpty
                  ? null
                  : () => unawaited(_plan(suspects)),
              child: const Text('Plan a deep audit of the suspects'),
            ),
            OutlinedButton(
              key: PipelineAuditScreen.planSelectedKey,
              style: buttonStyle,
              onPressed: _isPlanning || selected.isEmpty
                  ? null
                  : () => unawaited(_plan(selected)),
              child: Text(
                selected.isEmpty
                    ? 'Plan a deep audit of selected nodes'
                    : 'Plan a deep audit of '
                          '${countLabel(selected.length, 'selected node')}',
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        AuditCaption(
          'A plan is free. It shows what would be read and what it would cost, '
          'and nothing starts until you approve it.'
          '${_selection == AuditSelection.timeWindow ? ' It reads the newest '
                    '${PipelineAuditScreen.defaultLastRuns} runs, not this '
                    'time window.' : ''}',
        ),
      ],
      if (error != null)
        Text(
          auditErrorText(error, feature: 'the deep audit'),
          key: PipelineAuditScreen.planErrorKey,
          style: TextStyle(color: context.tokens.status.failedText),
        ),
    ];
  }

  Widget _buildFinding(int index, PipelineAuditFinding finding) => AuditCard(
    key: PipelineAuditScreen.findingKey(index),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${_categoryLabel(finding.category)}: '
          '${auditFindingKindLabel(finding.kind)}',
          style: AppTypeScale.narration,
        ),
        Text(finding.nodeIdentity, style: AppTypeScale.identifier),
        Text(finding.summary),
        AuditEvidenceLinks(
          source: widget.source,
          nodeRunIds: finding.nodeRunIds,
          runIds: finding.runIds,
          labels: _labels,
          onOpenRun: widget.onOpenRun,
        ),
      ],
    ),
  );

  Widget _buildNode(PipelineAudit audit, AuditedNode node) {
    final identity = node.nodeIdentity;
    return AuditedNodeTile(
      node: node,
      minSample: audit.minSample,
      isSelected: _selected.contains(identity),
      onSelected: _deepSource == null
          ? null
          : (isSelected) => setState(
              () => isSelected
                  ? _selected.add(identity)
                  : _selected.remove(identity),
            ),
      onOpenHistory:
          widget.source is MonitorNodeHistorySource && node.byTime.isNotEmpty
          ? () => openNodeHistory(context, widget.source, identity)
          : null,
    );
  }

  // -- deep audits ----------------------------------------------------------

  List<Widget> _buildDeepAudits() {
    if (_deepSource == null) return const [];
    final isListedByServer = _isListedByServer;
    return [
      const SizedBox(height: AppSpacing.lg),
      const SectionHeader(title: 'Deep audits'),
      const SizedBox(height: AppSpacing.xs),
      if (isListedByServer != null)
        AuditCaption(
          isListedByServer
              ? 'The newest plans and audits of this pipeline. An older one '
                    'opens by its plan id.'
              : 'The plans and audits opened on this device. One started '
                    'elsewhere opens by its plan id, and is listed here after '
                    'that.',
        ),
      for (final deepAudit in _deepAudits)
        ListTile(
          key: PipelineAuditScreen.deepAuditKey(deepAudit.id),
          title: Text(
            '${deepAudit.status.label} · '
            '${countLabel(deepAudit.nodeCount, 'node')}',
          ),
          subtitle: _buildDeepAuditSubtitle(deepAudit),
          onTap: _isPlanning
              ? null
              : () => unawaited(_openById(deepAudit.id)),
        ),
      Row(
        children: [
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppSpacing.sidebarWidth,
              ),
              child: TextField(
                key: PipelineAuditScreen.openIdFieldKey,
                controller: _openId,
                decoration: const InputDecoration(labelText: 'Plan id'),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          TextButton(
            key: PipelineAuditScreen.openIdButtonKey,
            onPressed: _isPlanning
                ? null
                : () => unawaited(_openById(_openId.text.trim())),
            child: const Text('Open'),
          ),
        ],
      ),
    ];
  }

  Widget _buildDeepAuditSubtitle(DeepAuditSummary deepAudit) {
    final createdAt = deepAudit.createdAt;
    return Wrap(
      spacing: AppSpacing.sm,
      children: [
        Text(deepAudit.id, style: AppTypeScale.identifier),
        if (createdAt != null) RelativeTimestamp(createdAt),
        if (deepAudit.measuredTokens case final measured?)
          Text('${formatTokens(measured)} measured'),
      ],
    );
  }
}

/// Opens the audit of [pipeline] and completes when it is left, so a caller
/// that owns [service] can dispose it afterwards. Opens nothing for a service
/// that serves no pipeline audit.
Future<void> openPipelineAudit(
  BuildContext context,
  Object? service, {
  required Pipeline pipeline,
}) async {
  if (service is! MonitorPipelineAuditSource) {
    return;
  }
  final navigator = Navigator.of(context);
  final openedFrom = ModalRoute.of(context);
  WorkbenchPageController? pages;
  try {
    pages = context.read<WorkbenchPageController>();
  } on ProviderNotFoundException {
    // Outside the workbench there is no run page to open.
    pages = null;
  }
  final workbenchPages = pages;
  final openOtherRun = runOpenerOf(context);
  await navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => PipelineAuditScreen(
        source: service,
        pipelineId: pipeline.id,
        pipelineName: pipeline.name,
        onOpenRun: workbenchPages == null || openedFrom == null
            ? null
            : (runId) {
                navigator.popUntil((route) => route == openedFrom);
                openRunMonitorPage(
                  workbenchPages,
                  pipeline: pipeline,
                  runId: runId,
                );
              },
        onOpenOtherRun: openOtherRun,
      ),
    ),
  );
}
