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

import '../../copy/copy_format.dart';
import '../../models/audit_patch.dart';
import '../../models/deep_audit.dart';
import '../../models/run_audit.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/audit_verdict_badge.dart';
import '../../widgets/error_notice.dart';
import '../../widgets/section_header.dart';
import '../pipeline_monitor_api_service.dart';
import 'audit_patch_card.dart';
import 'audit_patch_plan_screen.dart';
import 'audit_patch_text.dart';
import 'audit_widgets.dart';

// REQ-PIPELINE-109: the patches of a finished deep audit. A person picks
// findings here and asks for a patch plan, which is free; the plan's own screen
// holds the approval. Below that are the patches made so far. A server without
// the calls shows none of it.
class AuditPatchSection extends StatefulWidget {
  const AuditPatchSection({
    super.key,
    required this.source,
    required this.deepAudit,
    this.labels = const AuditEvidenceLabels(),
    this.onOpenRun,
  });

  final MonitorAuditPatchSource source;
  final DeepAudit deepAudit;
  final AuditEvidenceLabels labels;
  final ValueChanged<String>? onOpenRun;

  static const sectionKey = Key('audit-patch-section');
  static const planKey = Key('audit-patch-plan-selected');
  static const errorKey = Key('audit-patch-list-error');
  static const planErrorKey = Key('audit-patch-plan-error');
  static const emptyKey = Key('audit-patch-list-empty');

  static Key selectKey(String verdictId) => Key('audit-patch-select-$verdictId');

  @override
  State<AuditPatchSection> createState() => _AuditPatchSectionState();
}

class _AuditPatchSectionState extends State<AuditPatchSection> {
  /// Null until the server listed them, and for good when it cannot.
  List<AuditPatch>? _patches;
  String? _error;
  final Set<String> _selected = {};
  bool _isBusy = false;
  String? _planError;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  List<DeepVerdict> get _findings => [
    for (final verdict in widget.deepAudit.verdicts)
      if (verdict.id != null &&
          verdict.verdict.verdict == AuditVerdictKind.finding)
        verdict,
  ];

  Future<void> _load() async {
    _poll?.cancel();
    List<AuditPatch>? patches;
    String? failure;
    try {
      patches = await widget.source.listAuditPatches(
        deepAuditId: widget.deepAudit.id,
      );
    } catch (error) {
      failure = auditPatchErrorText(error);
      patches = _patches;
    }
    if (!mounted) return;
    setState(() {
      _patches = patches;
      _error = failure;
      _selected.removeWhere((id) => _blockedReason(id) != null);
    });
    if (patches?.any((patch) => patch.status.isActive) ?? false) {
      _poll = Timer(
        AuditPatchPlanScreen.pollInterval,
        () => unawaited(_load()),
      );
    }
  }

  /// Why the finding [verdictId] cannot be chosen; null when it can.
  String? _blockedReason(String verdictId) {
    final scope = widget.deepAudit.verdicts
        .where((verdict) => verdict.id == verdictId)
        .firstOrNull
        ?.verdict
        .scope;
    final blocking = (_patches ?? const <AuditPatch>[])
        .where((patch) => patch.verdictId == verdictId && patch.blocksAnother)
        .firstOrNull;
    final String? reason;
    if (scope == AuditScope.fit) {
      reason =
          'Cannot be patched: it asks for another node type or pipeline shape, '
          'not for a change to this node.';
    } else if (blocking == null) {
      reason = null;
    } else if (blocking.status.isActive) {
      reason = 'A patch is being made.';
    } else {
      reason = 'It has a proven patch.';
    }
    return reason;
  }

  /// Asks the server for a proposal and shows it. Building one is free.
  Future<void> _planSelected() => _open(
    () => widget.source.planAuditPatches(
      widget.deepAudit.id,
      verdictIds: [
        for (final finding in _findings)
          if (_selected.contains(finding.id)) finding.id!,
      ],
    ),
  );

  Future<void> _open(Future<AuditPatchPlan> Function() read) async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _planError = null;
    });
    AuditPatchPlan? plan;
    try {
      plan = await read();
    } catch (error) {
      if (mounted) setState(() => _planError = auditPatchErrorText(error));
    }
    if (!mounted) return;
    setState(() => _isBusy = false);
    if (plan != null) await _show(plan);
    // Also after a refusal: another client may have patched a finding.
    if (mounted) await _load();
  }

  Future<void> _show(AuditPatchPlan plan) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => AuditPatchPlanScreen(
        source: widget.source,
        initialPlan: plan,
        labels: widget.labels,
        onOpenRun: widget.onOpenRun,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final patches = _patches;
    final error = _error;
    if (patches == null && error == null) return const SizedBox.shrink();
    return Column(
      key: AuditPatchSection.sectionKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: AppSpacing.md),
        const SectionHeader(title: 'Patches'),
        const SizedBox(height: AppSpacing.sm),
        if (error != null)
          ErrorNotice(
            key: AuditPatchSection.errorKey,
            message: error,
            onRetry: () => unawaited(_load()),
          ),
        if (patches != null) ...[
          ..._buildSelection(),
          if (patches.isEmpty)
            const Text(
              'No patches yet.',
              key: AuditPatchSection.emptyKey,
            ),
          // Newest first, so a finding tried again shows its last patch on top.
          for (final patch in patches.reversed)
            AuditPatchCard(
              key: AuditPatchCard.cardKey(patch.id),
              patch: patch,
              source: widget.source,
              labels: widget.labels,
              onOpenRun: widget.onOpenRun,
              onOpenPlan: _isBusy
                  ? null
                  : () => unawaited(
                      _open(() => widget.source.getAuditPatchPlan(patch.planId)),
                    ),
            ),
        ],
      ],
    );
  }

  List<Widget> _buildSelection() {
    final findings = _findings;
    if (findings.isEmpty) return const [];
    final planError = _planError;
    return [
      const AuditCaption(
        'Choose findings to patch. A patch is written for each one and proven '
        'by replaying the executions behind it.',
      ),
      for (final finding in findings) _buildFinding(finding),
      const SizedBox(height: AppSpacing.sm),
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton(
          key: AuditPatchSection.planKey,
          // The default colour is the accent fill, too pale to read as text.
          style: OutlinedButton.styleFrom(
            foregroundColor: context.tokens.colors.text,
          ),
          onPressed: _isBusy || _selected.isEmpty
              ? null
              : () => unawaited(_planSelected()),
          child: Text(
            _selected.isEmpty
                ? 'Plan patches for selected findings'
                : 'Plan patches for '
                      '${countLabel(_selected.length, 'selected finding')}',
          ),
        ),
      ),
      const SizedBox(height: AppSpacing.xs),
      const AuditCaption(
        'A plan is free. It shows what would change and what it would cost, '
        'and nothing starts until you approve it.',
      ),
      if (planError != null)
        Text(
          planError,
          key: AuditPatchSection.planErrorKey,
          style: TextStyle(color: context.tokens.status.failedText),
        ),
      const SizedBox(height: AppSpacing.md),
    ];
  }

  Widget _buildFinding(DeepVerdict finding) {
    final id = finding.id!;
    final judged = finding.verdict;
    final blockedReason = _blockedReason(id);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Checkbox(
          key: AuditPatchSection.selectKey(id),
          semanticLabel: 'Patch ${judged.scope.label} of ${finding.nodeIdentity}',
          value: _selected.contains(id),
          onChanged: _isBusy || blockedReason != null
              ? null
              : (value) => setState(
                  () => value ?? false
                      ? _selected.add(id)
                      : _selected.remove(id),
                ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(finding.nodeIdentity, style: AppTypeScale.identifier),
              Text('${judged.scope.label}: ${judged.reason}'),
              if (blockedReason != null) AuditCaption(blockedReason),
            ],
          ),
        ),
        AuditVerdictBadge(level: AuditVerdictBadge.levelOf(judged)),
      ],
    );
  }
}
