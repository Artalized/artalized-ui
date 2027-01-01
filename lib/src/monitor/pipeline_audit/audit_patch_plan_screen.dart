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
import '../../copy/status_labels.dart';
import '../../models/audit_patch.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/error_notice.dart';
import '../../widgets/section_header.dart';
import '../pipeline_monitor_api_service.dart';
import 'audit_patch_card.dart';
import 'audit_patch_text.dart';
import 'audit_widgets.dart';
import 'spending_approval.dart';

// REQ-PIPELINE-109: one patch plan, from its proposal to its patches.
//
// While it is a proposal the screen shows per finding which files a patch may
// change and what writing, replaying and judging it is estimated to cost, and
// lets a person drop findings or lower the cap. The approve button is the only
// thing in the client that starts the paid steps. Once approved the screen
// follows the plan until it ends.
class AuditPatchPlanScreen extends StatefulWidget {
  const AuditPatchPlanScreen({
    super.key,
    required this.source,
    required this.initialPlan,
    this.labels = const AuditEvidenceLabels(),
    this.onOpenRun,
  });

  final MonitorAuditPatchSource source;
  final AuditPatchPlan initialPlan;
  final AuditEvidenceLabels labels;
  final ValueChanged<String>? onOpenRun;

  /// How often an approved plan is read again while it runs.
  static const pollInterval = Duration(seconds: 3);

  static const approveKey = Key('audit-patch-approve');
  static const approveBlockedKey = Key('audit-patch-approve-blocked');
  static const capFieldKey = Key('audit-patch-cap');
  static const estimateKey = Key('audit-patch-estimate');
  static const errorKey = Key('audit-patch-error');
  static const statusKey = Key('audit-patch-status');
  static const spendKey = Key('audit-patch-spend');
  static const emptyPlanKey = Key('audit-patch-empty-plan');
  static const notPatchedKey = Key('audit-patch-not-patched');

  static Key findingKey(String verdictId) => Key('audit-patch-finding-$verdictId');
  static Key includeKey(String verdictId) => Key('audit-patch-include-$verdictId');

  @override
  State<AuditPatchPlanScreen> createState() => _AuditPatchPlanScreenState();
}

class _AuditPatchPlanScreenState extends State<AuditPatchPlanScreen> {
  late AuditPatchPlan _plan = widget.initialPlan;
  final Set<String> _dropped = {};
  late final SpendingCap _cap = SpendingCap(_keptEstimate);
  bool _isBusy = false;
  String? _error;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _schedulePoll();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _cap.dispose();
    super.dispose();
  }

  List<PlannedAuditPatch> get _kept => [
    for (final finding in _plan.findings)
      if (!_dropped.contains(finding.verdictId)) finding,
  ];

  int get _keptEstimate =>
      _kept.fold(0, (sum, finding) => sum + finding.estimateTokens);

  String? get _approveBlockedReason =>
      _kept.isEmpty ? 'Keep at least one finding to patch.' : _cap.problem;

  void _setIncluded(String verdictId, bool isIncluded) {
    setState(() {
      if (isIncluded) {
        _dropped.remove(verdictId);
      } else {
        _dropped.add(verdictId);
      }
      _cap.estimate = _keptEstimate;
    });
  }

  // The only caller of the paid steps, reached only by pressing the button.
  Future<void> _approve() async {
    final cap = _cap.tokens;
    if (_isBusy || cap == null || _approveBlockedReason != null) return;
    setState(() {
      _isBusy = true;
      _error = null;
    });
    try {
      final approved = await widget.source.approveAuditPatches(
        _plan.id,
        drop: _dropped.toList(),
        capTokens: cap,
      );
      if (!mounted) return;
      setState(() => _plan = approved);
      _schedulePoll();
    } catch (error) {
      await _settleFailedApproval(error);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  /// An approval that failed may still have started or failed the plan on the
  /// server (the reply can be lost), so its state is read, never sent again.
  Future<void> _settleFailedApproval(Object error) async {
    AuditPatchPlan? current;
    try {
      current = await widget.source.getAuditPatchPlan(_plan.id);
    } catch (_) {
      current = null;
    }
    if (!mounted) return;
    setState(() {
      _error = auditPatchErrorText(error);
      _plan = current ?? _plan;
    });
    _schedulePoll();
  }

  void _schedulePoll() {
    _poll?.cancel();
    if (_plan.isActive) {
      _poll = Timer(
        AuditPatchPlanScreen.pollInterval,
        () => unawaited(_refresh()),
      );
    }
  }

  Future<void> _refresh() async {
    try {
      final next = await widget.source.getAuditPatchPlan(_plan.id);
      if (!mounted) return;
      setState(() {
        _plan = next;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = auditPatchErrorText(error));
    }
    _schedulePoll();
  }

  @override
  Widget build(BuildContext context) {
    final isProposal = _plan.status == AuditPatchPlanStatus.proposed;
    return Scaffold(
      appBar: AppBar(title: const Text('Patch plan')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_error case final error?)
              ErrorNotice(
                key: AuditPatchPlanScreen.errorKey,
                message: error,
                onRetry: () => unawaited(_refresh()),
              ),
            ...isProposal ? _buildProposal() : _buildOutcome(),
          ],
        ),
      ),
    );
  }

  // -- the proposal ---------------------------------------------------------

  List<Widget> _buildProposal() => [
    const Text(
      'This is a plan. Nothing was spent yet, and nothing is until you approve '
      'it below. A patch is a changed copy of the node; the installed node and '
      'your files stay as they are.',
    ),
    const SizedBox(height: AppSpacing.md),
    if (_plan.findings.isEmpty)
      const Text(
        'None of the chosen findings can be patched, so there is nothing to '
        'approve.',
        key: AuditPatchPlanScreen.emptyPlanKey,
      )
    else ...[
      const SectionHeader(title: 'Findings to patch'),
      const SizedBox(height: AppSpacing.sm),
      for (final finding in _plan.findings) _buildFinding(finding),
    ],
    ..._buildNotPatched(),
    if (_plan.findings.isNotEmpty) ..._buildApproval(),
  ];

  Widget _buildFinding(PlannedAuditPatch finding) {
    final isIncluded = !_dropped.contains(finding.verdictId);
    final proposal = finding.proposal;
    return AuditCard(
      key: AuditPatchPlanScreen.findingKey(finding.verdictId),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Checkbox(
                key: AuditPatchPlanScreen.includeKey(finding.verdictId),
                semanticLabel:
                    'Patch ${finding.scopeLabel} of ${finding.nodeIdentity}',
                value: isIncluded,
                onChanged: _isBusy
                    ? null
                    : (value) => _setIncluded(finding.verdictId, value ?? false),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  finding.nodeIdentity,
                  style: AppTypeScale.identifier,
                ),
              ),
              if (!isIncluded) const AuditCaption('Dropped'),
            ],
          ),
          if (isIncluded) ...[
            Text('${finding.scopeLabel}: ${finding.finding}'),
            if (proposal != null) AuditCaption('Proposal: $proposal'),
            if (!finding.canBeProven)
              Text(
                'This patch can only end unproven, so it would cost tokens and '
                'prove nothing. Consider dropping it.',
                style: TextStyle(color: context.tokens.status.failedText),
              ),
            const SizedBox(height: AppSpacing.sm),
            Text('Files it may change: ${finding.patchableFiles.join(', ')}'),
            const SizedBox(height: AppSpacing.sm),
            Text('Estimated ${formatTokens(finding.estimateTokens)}'),
            for (final step in finding.steps)
              AuditCaption(
                '${step.label}: ${formatTokens(step.tokens)}, '
                '${auditPatchBasisLabel(step.basis)}',
              ),
            const SizedBox(height: AppSpacing.sm),
            AuditCaption(
              'Replayed ${countLabel(finding.samplesPerSide, 'time')} on the '
              'original and on the patched node',
            ),
            for (final execution in finding.executions)
              _buildExecution(execution),
          ],
        ],
      ),
    );
  }

  Widget _buildExecution(AuditPatchExecution execution) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: AppSpacing.sm,
    children: [
      Text('Execution · ${runStatusLabel(execution.status)}'),
      AuditEvidenceLinks(
        source: widget.source,
        nodeRunIds: [execution.nodeRunId],
        labels: widget.labels,
        showsCounts: false,
      ),
      if (execution.replayProblem case final problem?) AuditCaption(problem),
    ],
  );

  List<Widget> _buildNotPatched() {
    if (_plan.notPatched.isEmpty) return const [];
    return [
      const SizedBox(height: AppSpacing.md),
      const SectionHeader(title: 'Cannot be patched'),
      const SizedBox(height: AppSpacing.xs),
      Column(
        key: AuditPatchPlanScreen.notPatchedKey,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final entry in _plan.notPatched) ...[
            Text(
              '${entry.nodeIdentity} · ${entry.scopeLabel}',
              style: AppTypeScale.identifier,
            ),
            Text(auditPatchReasonText(entry.reason)),
          ],
        ],
      ),
    ];
  }

  List<Widget> _buildApproval() => [
    const SizedBox(height: AppSpacing.lg),
    const SectionHeader(title: 'Approve'),
    const SizedBox(height: AppSpacing.sm),
    Text(
      '${countLabel(_kept.length, 'finding')}, estimated '
      '${formatTokens(_keptEstimate)}',
      key: AuditPatchPlanScreen.estimateKey,
    ),
    const SizedBox(height: AppSpacing.md),
    SpendingApproval(
      cap: _cap,
      caption:
          'One cap covers writing, replaying and judging every patch. A step '
          'starts only while its estimate still fits under the cap; a patch '
          'left undecided says so. A replay that has started can use more '
          'than its estimate, so the spend can end above the cap by that much.',
      blockedReason: _approveBlockedReason,
      isBusy: _isBusy,
      onCapChanged: () => setState(() {}),
      onApprove: () => unawaited(_approve()),
      capFieldKey: AuditPatchPlanScreen.capFieldKey,
      approveKey: AuditPatchPlanScreen.approveKey,
      blockedKey: AuditPatchPlanScreen.approveBlockedKey,
    ),
  ];

  // -- the running or finished plan -----------------------------------------

  List<Widget> _buildOutcome() {
    final reason = _plan.statusReason;
    return [
      Row(
        children: [
          if (_plan.isActive) ...[
            const SizedBox.square(
              dimension: AppIconSize.row,
              child: CircularProgressIndicator(strokeWidth: AppStroke.focusRing),
            ),
            const SizedBox(width: AppSpacing.sm),
          ],
          Expanded(
            child: Text(
              [
                _plan.status.label,
                if (reason != null) auditPatchReasonText(reason),
              ].join(': '),
              key: AuditPatchPlanScreen.statusKey,
              style: AppTypeScale.narration,
            ),
          ),
        ],
      ),
      const SizedBox(height: AppSpacing.sm),
      Text(_spendText, key: AuditPatchPlanScreen.spendKey),
      const AuditCaption(
        'A step whose usage was not fully reported counts as at least its '
        'estimate.',
      ),
      if (_plan.dropped.isNotEmpty)
        AuditCaption(
          '${countLabel(_plan.dropped.length, 'finding')} dropped at approval',
        ),
      const SizedBox(height: AppSpacing.md),
      const SectionHeader(title: 'Patches'),
      const SizedBox(height: AppSpacing.sm),
      for (final patch in _plan.patches)
        AuditPatchCard(
          key: AuditPatchCard.cardKey(patch.id),
          patch: patch,
          source: widget.source,
          labels: widget.labels,
          onOpenRun: widget.onOpenRun,
        ),
    ];
  }

  String get _spendText {
    final charged = _plan.chargedTokens;
    final cap = _plan.approvedCapTokens;
    final spent = charged == null
        ? 'No tokens counted yet'
        : '${formatTokens(charged)} counted';
    return cap == null
        ? spent
        : '$spent against an approved cap of ${formatTokens(cap)}';
  }
}
