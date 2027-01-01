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
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../models/pipeline.dart';
import '../../models/project.dart';
import '../../models/run_audit.dart';
import '../../monitor/node_history/node_history_screen.dart';
import '../../monitor/pipeline_monitor_controller.dart';
import '../../pipelines/pipeline_api_service.dart';
import '../../theme/app_tokens.dart';
import '../pipeline_launcher_screen.dart';
import '../../widgets/audit_verdict_badge.dart';

// REQ-PIPELINE-107 AC-006: the run monitor's "Audit findings" pane -- the
// selected run's audit verdicts, filterable by scope, node and verdict. A row
// opens the node history on the audited execution; a fit finding also offers
// the pipeline-generator hand-off, which only prepares the launcher (it never
// starts a run and never edits a pipeline).
class AuditFindingsPane extends StatefulWidget {
  const AuditFindingsPane({
    super.key,
    required this.controller,
    required this.project,
    required this.service,
  });

  final PipelineMonitorController controller;
  final Project project;

  // The monitor's API service; the node history opens only when it serves it.
  final Object? service;

  static const listKey = Key('audit-findings-list');
  static const emptyKey = Key('audit-findings-empty');
  static const statusKey = Key('audit-findings-status');
  static const scopeFilterKey = Key('audit-filter-scope');
  static const nodeFilterKey = Key('audit-filter-node');
  static const verdictFilterKey = Key('audit-filter-verdict');
  static const handoffNoteKey = Key('audit-generator-handoff-note');
  static const handoffRetryKey = Key('audit-generator-handoff-retry');
  static Key rowKey(AuditVerdict verdict) =>
      Key('audit-finding-${verdict.nodeRunId}-${verdict.scope.wireName}');
  static Key proposalKey(AuditVerdict verdict) =>
      Key('audit-proposal-${verdict.nodeRunId}');
  static Key generatorButtonKey(AuditVerdict verdict) =>
      Key('audit-open-generator-${verdict.nodeRunId}');

  // The generator pipeline a fit proposal is handed to.
  static const generatorPipelineName = 'artalized-pipeline-generator';
  static const generatorPack = 'artalized/artalized';

  // The verdict filter's choices: 'findings' is the default view.
  static const verdictFilterAll = 'all';
  static const verdictFilterFindings = 'findings';

  @override
  State<AuditFindingsPane> createState() => _AuditFindingsPaneState();
}

class _AuditFindingsPaneState extends State<AuditFindingsPane> {
  AuditScope? _scope;
  String? _nodeLabel;
  String _verdictFilter = AuditFindingsPane.verdictFilterFindings;
  String? _handoffNote;
  // Set when the generator lookup itself failed, so the note offers a retry.
  AuditVerdict? _handoffRetryVerdict;

  bool _matchesVerdict(AuditVerdict verdict) {
    if (_verdictFilter == AuditFindingsPane.verdictFilterAll) return true;
    if (_verdictFilter == AuditFindingsPane.verdictFilterFindings) {
      return verdict.isFinding;
    }
    return verdict.verdict.wireName == _verdictFilter;
  }

  List<AuditVerdict> _visible(RunAudit audit) => [
    for (final verdict in audit.verdicts)
      if ((_scope == null || verdict.scope == _scope) &&
          (_nodeLabel == null || verdict.nodeLabel == _nodeLabel) &&
          _matchesVerdict(verdict))
        verdict,
  ];

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final audit = widget.controller.runAudit;
        if (audit == null) {
          return const Center(
            key: AuditFindingsPane.emptyKey,
            child: Text('This run was launched without an audit.'),
          );
        }
        final rows = _visible(audit);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.sm,
                AppSpacing.lg,
                0,
              ),
              child: Text(
                RunAuditSummary.line(audit),
                key: AuditFindingsPane.statusKey,
                style: AppTypeScale.caption,
              ),
            ),
            _buildFilters(audit),
            Expanded(
              child: rows.isEmpty
                  ? Center(
                      key: AuditFindingsPane.emptyKey,
                      child: Text(
                        audit.verdicts.isEmpty
                            ? 'No verdicts yet.'
                            : 'No verdicts match these filters.',
                      ),
                    )
                  : SingleChildScrollView(
                      key: AuditFindingsPane.listKey,
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_handoffNote != null)
                            Padding(
                              padding: const EdgeInsets.only(
                                bottom: AppSpacing.sm,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      _handoffNote!,
                                      key: AuditFindingsPane.handoffNoteKey,
                                      style: AppTypeScale.caption,
                                    ),
                                  ),
                                  if (_handoffRetryVerdict case final retry?)
                                    TextButton(
                                      key: AuditFindingsPane.handoffRetryKey,
                                      onPressed: () => unawaited(
                                        _openGenerator(context, retry),
                                      ),
                                      child: const Text('Retry'),
                                    ),
                                ],
                              ),
                            ),
                          for (final verdict in rows)
                            _buildRow(context, verdict),
                        ],
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildFilters(RunAudit audit) {
    final nodeLabels = <String>{
      for (final verdict in audit.verdicts) verdict.nodeLabel,
    }.toList()..sort();
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      child: Wrap(
        spacing: AppSpacing.md,
        runSpacing: AppSpacing.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _filter<AuditScope?>(
            key: AuditFindingsPane.scopeFilterKey,
            label: 'Scope',
            value: _scope,
            choices: {
              null: 'All scopes',
              for (final scope in audit.scopes) scope: scope.label,
            },
            onChanged: (value) => setState(() => _scope = value),
          ),
          _filter<String?>(
            key: AuditFindingsPane.nodeFilterKey,
            label: 'Node',
            value: nodeLabels.contains(_nodeLabel) ? _nodeLabel : null,
            choices: {
              null: 'All nodes',
              for (final label in nodeLabels) label: label,
            },
            onChanged: (value) => setState(() => _nodeLabel = value),
          ),
          _filter<String>(
            key: AuditFindingsPane.verdictFilterKey,
            label: 'Verdict',
            value: _verdictFilter,
            choices: {
              AuditFindingsPane.verdictFilterFindings: 'Findings',
              AuditFindingsPane.verdictFilterAll: 'All verdicts',
              for (final kind in AuditVerdictKind.values)
                if (kind != AuditVerdictKind.finding) kind.wireName: kind.label,
            },
            onChanged: (value) => setState(
              () => _verdictFilter =
                  value ?? AuditFindingsPane.verdictFilterFindings,
            ),
          ),
        ],
      ),
    );
  }

  Widget _filter<T>({
    required Key key,
    required String label,
    required T value,
    required Map<T, String> choices,
    required ValueChanged<T?> onChanged,
  }) {
    return SizedBox(
      width: 200,
      child: DropdownButtonFormField<T>(
        key: key,
        // ignore: deprecated_member_use
        value: value,
        isExpanded: true,
        isDense: true,
        decoration: InputDecoration(labelText: label, isDense: true),
        items: [
          for (final entry in choices.entries)
            DropdownMenuItem<T>(value: entry.key, child: Text(entry.value)),
        ],
        onChanged: onChanged,
      ),
    );
  }

  Widget _buildRow(BuildContext context, AuditVerdict verdict) {
    final detail = [
      verdict.scope.label,
      if (verdict.subRunDepth > 0) 'sub-run depth ${verdict.subRunDepth}',
      if (verdict.origin != null) 'origin ${verdict.origin}',
      if (verdict.handbookRule != null) 'rule ${verdict.handbookRule}',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: AuditFindingsPane.rowKey(verdict),
            onTap: () => unawaited(_openExecution(context, verdict)),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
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
                          '${verdict.nodeLabel} · ${verdict.verdictLabel}'
                          '${verdict.severity != null ? ' (${verdict.severity!.label})' : ''}',
                          style: AppTypeScale.identifier,
                        ),
                        Text(detail, style: AppTypeScale.caption),
                        Text(verdict.reason),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (verdict.proposal != null) ...[
            Padding(
              padding: const EdgeInsets.only(left: AppSpacing.xl),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    verdict.proposal!,
                    key: AuditFindingsPane.proposalKey(verdict),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: AuditFindingsPane.generatorButtonKey(verdict),
                      icon: const Icon(Icons.auto_fix_high, size: 16),
                      label: const Text('Open in pipeline generator'),
                      onPressed: () =>
                          unawaited(_openGenerator(context, verdict)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _openExecution(
    BuildContext context,
    AuditVerdict verdict,
  ) async {
    await openNodeHistoryForExecution(
      context,
      widget.service,
      verdict.nodeRunId,
    );
  }

  // Copies the proposal and opens the generator's launcher; the run itself is
  // always the user's to start.
  Future<void> _openGenerator(
    BuildContext context,
    AuditVerdict verdict,
  ) async {
    final pipelineApi = context.read<PipelineApiService>();
    await Clipboard.setData(ClipboardData(text: verdict.proposal ?? ''));
    Pipeline? generator;
    String? lookupFailure;
    try {
      final pipelines = await pipelineApi.listPipelines(widget.project.id);
      for (final pipeline in pipelines) {
        if (pipeline.name == AuditFindingsPane.generatorPipelineName &&
            pipeline.pack == AuditFindingsPane.generatorPack) {
          generator = pipeline;
          break;
        }
      }
    } catch (error) {
      lookupFailure = _lookupFailureReason(error);
    }
    if (!mounted || !context.mounted) return;
    // REQ-PIPELINE-107 bug-012: "not installed" is claimed only when the
    // lookup answered and the generator is genuinely absent; a lookup that
    // failed or timed out says so and offers a retry.
    if (lookupFailure != null) {
      setState(() {
        _handoffNote =
            'Proposal copied. The pipeline generator could not be looked up '
            '($lookupFailure), so it was not opened.';
        _handoffRetryVerdict = verdict;
      });
      return;
    }
    if (generator == null) {
      setState(() {
        _handoffNote =
            'Proposal copied. The artalized/artalized pack is not installed '
            'in this project, so the pipeline generator cannot be opened.';
        _handoffRetryVerdict = null;
      });
      return;
    }
    setState(() {
      _handoffNote =
          'Proposal copied to the clipboard; paste it into the generator.';
      _handoffRetryVerdict = null;
    });
    await _showGeneratorLauncher(context, generator);
  }

  static String _lookupFailureReason(Object error) {
    if (error is TimeoutException) {
      return 'the server did not answer in time';
    }
    if (error is PipelineApiException) {
      return error.message;
    }
    return error.toString();
  }

  // The generator is opened in the launcher's embedded form: unlike the
  // standalone dialog form, it never launches an input-free pipeline merely
  // because it was opened, so the user always starts the run themselves.
  Future<void> _showGeneratorLauncher(
    BuildContext context,
    Pipeline generator,
  ) {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(title: Text(generator.name)),
          body: PipelineLauncherScreen(
            project: widget.project,
            pipeline: generator,
            embedded: true,
            onLaunched: () => Navigator.of(dialogContext).pop(),
          ),
        ),
      ),
    );
  }
}

// The one-line audit status shared by the run header and the findings pane.
class RunAuditSummary {
  const RunAuditSummary._();

  static String line(RunAudit audit) {
    switch (audit.status) {
      case RunAuditStatus.pending:
        return 'Audit pending';
      case RunAuditStatus.running:
        return 'Auditing ${audit.done}/${audit.total}';
      case RunAuditStatus.completed:
        final findings = audit.findingCount;
        final cached = audit.cachedFindingCount;
        return 'Audit complete: $findings '
            '${findings == 1 ? 'finding' : 'findings'}'
            '${cached > 0 ? ' ($cached cached)' : ''}';
      case RunAuditStatus.failed:
        return 'Audit failed'
            '${audit.statusReason != null ? ': ${audit.statusReason}' : ''}';
      case RunAuditStatus.unavailable:
        return 'Audit unavailable'
            '${audit.statusReason != null ? ': ${audit.statusReason}' : ''}';
    }
  }
}
