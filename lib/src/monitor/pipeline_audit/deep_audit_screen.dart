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

import '../../copy/copy_format.dart';
import '../../copy/status_labels.dart';
import '../../models/deep_audit.dart';
import '../../shell/open_run_monitor.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/audit_verdict_badge.dart';
import '../../widgets/error_notice.dart';
import '../../widgets/section_header.dart';
import '../pipeline_monitor_api_service.dart';
import 'audit_patch_section.dart';
import 'audit_widgets.dart';
import 'deep_audit_store.dart';
import 'spending_approval.dart';

// REQ-UI-138: one deep audit, from its plan to its verdicts.
//
// While it is a proposal the screen shows what would be read, by which sessions
// and at what estimated cost, and lets a person drop nodes or lower the cap.
// The approve button is the only thing in the client that starts the paid
// step. Once approved the screen follows the audit until it ends.
class DeepAuditScreen extends StatefulWidget {
  const DeepAuditScreen({
    super.key,
    required this.source,
    required this.pipelineId,
    required this.pipelineName,
    required this.initialAudit,
    this.labels = const AuditEvidenceLabels(),
    this.store = const DeepAuditStore(),
    this.onOpenRun,
  });

  final MonitorDeepAuditSource source;
  final String pipelineId;
  final String pipelineName;
  final DeepAudit initialAudit;
  final AuditEvidenceLabels labels;
  final DeepAuditStore store;

  /// REQ-PIPELINE-109: leaves the audit for a run's monitor, whichever pipeline
  /// the run is of; null where there is none to open.
  final ValueChanged<String>? onOpenRun;

  /// How often an approved audit is read again while it runs.
  static const pollInterval = Duration(seconds: 3);

  static const approveKey = Key('deep-audit-approve');
  static const approveBlockedKey = Key('deep-audit-approve-blocked');
  static const capFieldKey = Key('deep-audit-cap');
  static const estimateKey = Key('deep-audit-estimate');
  static const rebuiltNoticeKey = Key('deep-audit-rebuilt');
  static const errorKey = Key('deep-audit-error');
  static const statusKey = Key('deep-audit-status');
  static const spendKey = Key('deep-audit-spend');
  static const emptyPlanKey = Key('deep-audit-empty-plan');
  static const notCoveredKey = Key('deep-audit-not-covered');

  static Key nodeKey(String identity) => Key('deep-audit-node-$identity');
  static Key includeKey(String identity) => Key('deep-audit-include-$identity');
  static Key rejudgeKey(String identity) => Key('deep-audit-rejudge-$identity');
  static Key verdictKey(String identity, String scope) =>
      Key('deep-audit-verdict-$identity-$scope');

  @override
  State<DeepAuditScreen> createState() => _DeepAuditScreenState();
}

class _DeepAuditScreenState extends State<DeepAuditScreen> {
  late DeepAudit _audit = widget.initialAudit;
  final Set<String> _dropped = {};
  late final SpendingCap _cap = SpendingCap(_keptEstimate);
  bool _wasRebuilt = false;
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

  List<DeepAuditPlanNode> get _keptNodes => [
    for (final node in _audit.nodes)
      if (!_dropped.contains(node.nodeIdentity)) node,
  ];

  int get _keptEstimate =>
      _keptNodes.fold(0, (sum, node) => sum + node.estimateTokens);

  /// Why the plan cannot be approved as it stands; null when it can.
  String? get _approveBlockedReason =>
      _keptNodes.isEmpty ? 'Keep at least one node to judge.' : _cap.problem;

  void _setIncluded(String identity, bool isIncluded) {
    setState(() {
      if (isIncluded) {
        _dropped.remove(identity);
      } else {
        _dropped.add(identity);
      }
      _cap.estimate = _keptEstimate;
    });
  }

  /// Shows [replacement], a new proposal, in place of the current one. What the
  /// person dropped or lowered carries over, so nothing they took out returns.
  void _showReplacement(DeepAudit replacement, {required bool wasRebuilt}) {
    final previousId = _audit.id;
    setState(() {
      _audit = replacement;
      _wasRebuilt = wasRebuilt;
      _dropped.retainAll({
        for (final node in replacement.nodes) node.nodeIdentity,
      });
      _cap.estimate = _keptEstimate;
    });
    unawaited(_replaceInStore(previousId, replacement.id));
  }

  Future<void> _replaceInStore(String previousId, String nextId) async {
    await widget.store.forget(widget.pipelineId, previousId);
    await widget.store.remember(widget.pipelineId, nextId);
  }

  // The only caller of the paid step, reached only by pressing the button.
  Future<void> _approve() async {
    final cap = _cap.tokens;
    if (_isBusy || cap == null || _approveBlockedReason != null) return;
    setState(() {
      _isBusy = true;
      _error = null;
    });
    try {
      final approval = await widget.source.approveDeepAudit(
        _audit.id,
        drop: _dropped.toList(),
        capTokens: cap,
      );
      if (!mounted) return;
      if (approval.wasSuperseded) {
        _showReplacement(approval.audit, wasRebuilt: true);
      } else {
        setState(() => _audit = approval.audit);
        _schedulePoll();
      }
    } catch (error) {
      await _settleFailedApproval(error);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  /// An approval that failed may still have started or failed the audit on the
  /// server (the reply can be lost), so its state is read, never sent again.
  Future<void> _settleFailedApproval(Object error) async {
    DeepAudit? current;
    try {
      current = await widget.source.getDeepAudit(_audit.id);
    } catch (_) {
      current = null;
    }
    if (!mounted) return;
    setState(() {
      _error = auditErrorText(error, feature: 'the deep audit');
      _audit = current ?? _audit;
    });
    _schedulePoll();
  }

  Future<void> _judgeAgain(String identity) async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _error = null;
    });
    try {
      final plan = await widget.source.planDeepAudit(
        nodes: _audit.requestedNodes.isNotEmpty
            ? _audit.requestedNodes
            : [
                for (final node in _audit.nodes) node.nodeIdentity,
                ..._audit.alreadyJudged,
              ],
        rejudge: {..._audit.requestedRejudge, identity}.toList(),
        lastRuns: _audit.requestedLastRuns,
      );
      if (!mounted) return;
      _showReplacement(plan, wasRebuilt: false);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = auditErrorText(error, feature: 'the deep audit'));
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  void _schedulePoll() {
    _poll?.cancel();
    if (_audit.isActive) {
      _poll = Timer(DeepAuditScreen.pollInterval, () => unawaited(_refresh()));
    }
  }

  Future<void> _refresh() async {
    try {
      final next = await widget.source.getDeepAudit(_audit.id);
      if (!mounted) return;
      setState(() {
        _audit = next;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = auditErrorText(error, feature: 'the deep audit'));
    }
    _schedulePoll();
  }

  @override
  Widget build(BuildContext context) {
    final isProposal = _audit.status == DeepAuditStatus.proposed;
    return Scaffold(
      appBar: AppBar(title: Text('Deep audit · ${widget.pipelineName}')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_error case final error?)
              ErrorNotice(
                key: DeepAuditScreen.errorKey,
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
    if (_wasRebuilt)
      const Padding(
        padding: EdgeInsets.only(bottom: AppSpacing.md),
        child: Text(
          'The runs, a node or its files changed since you looked at the plan, '
          'so nothing was started. This is the rebuilt plan: check it and '
          'approve it again.',
          key: DeepAuditScreen.rebuiltNoticeKey,
          style: AppTypeScale.narration,
        ),
      ),
    const Text(
      'This is a plan. Nothing was spent yet, and nothing is until you approve '
      'it below.',
    ),
    const SizedBox(height: AppSpacing.md),
    if (_audit.nodes.isEmpty)
      const Text(
        'There is nothing to judge, so there is nothing to approve.',
        key: DeepAuditScreen.emptyPlanKey,
      )
    else ...[
      SectionHeader(
        title: 'Nodes to judge',
        subtitle:
            'Evidence from the newest '
            '${countLabel(_audit.auditedRunCount, 'finished run')}',
      ),
      const SizedBox(height: AppSpacing.sm),
      for (final node in _audit.nodes) _buildPlanNode(node),
    ],
    if (_audit.alreadyJudged.isNotEmpty) ...[
      const SizedBox(height: AppSpacing.md),
      const SectionHeader(title: 'Already judged'),
      const AuditCaption(
        'Their definition did not change since they were judged, so no new '
        'session is planned for them.',
      ),
      for (final identity in _audit.alreadyJudged) _buildAlreadyJudged(identity),
    ],
    ..._buildNotCovered(),
    if (_audit.canBeApproved) ..._buildApproval(),
  ];

  Widget _buildPlanNode(DeepAuditPlanNode node) {
    final identity = node.nodeIdentity;
    final isIncluded = !_dropped.contains(identity);
    return AuditCard(
      key: DeepAuditScreen.nodeKey(identity),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Checkbox(
                key: DeepAuditScreen.includeKey(identity),
                semanticLabel: 'Judge $identity',
                value: isIncluded,
                onChanged: _isBusy
                    ? null
                    : (value) => _setIncluded(identity, value ?? false),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: Text(identity, style: AppTypeScale.identifier)),
              if (!isIncluded) const AuditCaption('Dropped'),
            ],
          ),
          if (isIncluded) ...[
            Text(
              '${countLabel(node.sessions, 'session')} on the '
              '${node.modelTier} tier · estimated '
              '${formatTokens(node.estimateTokens)}',
            ),
            AuditCaption(
              'Estimate based on the ${deepAuditBasisLabel(node.estimateBasis)}',
            ),
            ..._buildWithheldScopes(identity),
            const SizedBox(height: AppSpacing.sm),
            const AuditCaption('Evidence to be read'),
            for (final source in node.sources) Text(_sourceLine(source)),
            for (final execution in node.executions) _buildExecution(execution),
          ],
        ],
      ),
    );
  }

  static String _sourceLine(DeepAuditSource source) => [
    [deepAuditSourceLabel(source.kind), ?source.path].join(' '),
    source.isCut
        ? 'first ${source.size} of ${source.fullSize} characters'
        : countLabel(source.size, 'character'),
    if (source.changedSinceRun ?? false) 'changed since the judged runs',
  ].join(' · ');

  Widget _buildExecution(DeepAuditExecution execution) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: AppSpacing.sm,
    children: [
      Text(
        'Execution, ${deepAuditReasonLabel(execution.reason)} · '
        '${runStatusLabel(execution.status)} · '
        '${countLabel(execution.evidenceSize, 'character')}',
      ),
      AuditEvidenceLinks(
        source: widget.source,
        nodeRunIds: [execution.nodeRunId],
        labels: widget.labels,
        showsCounts: false,
      ),
      if (execution.missingEvidence.isNotEmpty)
        AuditCaption('Not recorded: ${execution.missingEvidence.join(', ')}'),
    ],
  );

  List<Widget> _buildWithheldScopes(String identity) => [
    for (final withheld
        in _audit.withheldScopes[identity] ??
            const <DeepAuditWithheldScope>[])
      AuditCaption('${withheld.scope.label} not judged: ${withheld.reason}'),
  ];

  Widget _buildAlreadyJudged(String identity) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(identity, style: AppTypeScale.identifier),
            if (_audit.beingJudged.contains(identity))
              const AuditCaption('Another deep audit is judging it now.'),
            ..._buildWithheldScopes(identity),
          ],
        ),
      ),
      TextButton(
        key: DeepAuditScreen.rejudgeKey(identity),
        onPressed: _isBusy ? null : () => unawaited(_judgeAgain(identity)),
        child: const Text('Plan it again'),
      ),
    ],
  );

  List<Widget> _buildApproval() {
    final sessions = _keptNodes.fold(0, (sum, node) => sum + node.sessions);
    return [
      const SizedBox(height: AppSpacing.lg),
      const SectionHeader(title: 'Approve'),
      const SizedBox(height: AppSpacing.sm),
      Text(
        '${countLabel(_keptNodes.length, 'node')}, '
        '${countLabel(sessions, 'session')}, estimated '
        '${formatTokens(_keptEstimate)}',
        key: DeepAuditScreen.estimateKey,
      ),
      const SizedBox(height: AppSpacing.md),
      SpendingApproval(
        cap: _cap,
        caption:
            'A session starts only while its estimate still fits under the '
            'cap; a node whose session does not start is reported as not '
            'covered. One session can use more than its estimate, so the spend '
            'can end above the cap by that much.',
        blockedReason: _approveBlockedReason,
        isBusy: _isBusy,
        onCapChanged: () => setState(() {}),
        onApprove: () => unawaited(_approve()),
        capFieldKey: DeepAuditScreen.capFieldKey,
        approveKey: DeepAuditScreen.approveKey,
        blockedKey: DeepAuditScreen.approveBlockedKey,
      ),
    ];
  }

  // -- the running or finished audit ----------------------------------------

  List<Widget> _buildOutcome() {
    final reason = _audit.statusReason;
    final uncovered = {
      for (final entry in _audit.allNotCovered) entry.nodeIdentity,
    };
    return [
      Row(
        children: [
          if (_audit.isActive) ...[
            const SizedBox.square(
              dimension: AppIconSize.row,
              child: CircularProgressIndicator(strokeWidth: AppStroke.focusRing),
            ),
            const SizedBox(width: AppSpacing.sm),
          ],
          Expanded(
            child: Text(
              [_audit.status.label, ?reason].join(': '),
              key: DeepAuditScreen.statusKey,
              style: AppTypeScale.narration,
            ),
          ),
        ],
      ),
      const SizedBox(height: AppSpacing.sm),
      if (_audit.status == DeepAuditStatus.superseded)
        const Text('Nothing was started or spent for this plan.')
      else ...[
        ..._buildSpend(),
        ..._buildNotCovered(),
        ..._buildVerdictSection(uncovered),
        ..._buildPatches(),
      ],
    ];
  }

  // REQ-PIPELINE-109: only an ended audit has all its findings.
  List<Widget> _buildPatches() {
    final Object source = widget.source;
    return [
      if (_audit.hasEnded && source is MonitorAuditPatchSource)
        AuditPatchSection(
          source: source,
          deepAudit: _audit,
          labels: widget.labels,
          onOpenRun: widget.onOpenRun,
        ),
    ];
  }

  List<Widget> _buildVerdictSection(Set<String> uncovered) => [
      const SizedBox(height: AppSpacing.md),
      const SectionHeader(title: 'Verdicts'),
      const SizedBox(height: AppSpacing.sm),
      for (final node in _audit.nodes)
        if (!uncovered.contains(node.nodeIdentity)) _buildVerdicts(node),
  ];

  List<Widget> _buildSpend() {
    final measured = _audit.measuredTokens;
    final cap = _audit.approvedCapTokens;
    final capText = cap == null
        ? 'no approved cap'
        : 'an approved cap of ${formatTokens(cap)}';
    final String spend;
    if (measured != null) {
      spend = '${formatTokens(measured)} measured against $capText';
    } else if (_audit.isActive) {
      spend =
          'Spend not measured yet, under $capText. The server reports it when '
          'the audit has ended.';
    } else {
      spend = 'Spend not measured, under $capText. No session reported usage.';
    }
    final isAboveCap = measured != null && cap != null && measured > cap;
    return [
      Text(spend, key: DeepAuditScreen.spendKey),
      if (measured != null && cap != null && cap > 0) ...[
        const SizedBox(height: AppSpacing.xs),
        LinearProgressIndicator(
          value: (measured / cap).clamp(0, 1).toDouble(),
          semanticsLabel: 'Measured spend of the approved cap',
          color: isAboveCap ? context.tokens.status.waitingForHuman : null,
        ),
      ],
      if (isAboveCap)
        AuditCaption(
          '${formatTokens(measured - cap)} above the cap: a session used more '
          'than its estimate. No session started after that.',
        ),
    ];
  }

  List<Widget> _buildNotCovered() {
    final entries = _audit.allNotCovered;
    if (entries.isEmpty) return const [];
    return [
      const SizedBox(height: AppSpacing.md),
      const SectionHeader(title: 'Not covered'),
      const SizedBox(height: AppSpacing.xs),
      Column(
        key: DeepAuditScreen.notCoveredKey,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final entry in entries)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xs),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: entry.nodeIdentity,
                      style: AppTypeScale.identifier,
                    ),
                    TextSpan(text: ': ${entry.reason}'),
                    // A session can spend tokens and still leave no verdict.
                    if (_audit.measuredByNode[entry.nodeIdentity]
                        case final spent?)
                      TextSpan(text: ' (${formatTokens(spent)} measured)'),
                  ],
                ),
              ),
            ),
        ],
      ),
    ];
  }

  Widget _buildVerdicts(DeepAuditPlanNode node) {
    final verdicts = _audit.verdictsOf(node.nodeIdentity);
    final measured = _audit.measuredByNode[node.nodeIdentity];
    return AuditCard(
      key: DeepAuditScreen.nodeKey(node.nodeIdentity),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(node.nodeIdentity, style: AppTypeScale.identifier),
          if (measured != null)
            AuditCaption(
              '${formatTokens(measured)} measured, '
              '${formatTokens(node.estimateTokens)} estimated',
            ),
          if (verdicts.isEmpty)
            Text(
              _audit.isActive ? 'No verdict yet.' : 'No verdict was recorded.',
            )
          else ...[
            AuditEvidenceLinks(
              source: widget.source,
              nodeRunIds: verdicts.first.executionNodeRunIds,
              labels: widget.labels,
            ),
            const SizedBox(height: AppSpacing.sm),
            for (final verdict in verdicts)
              DeepVerdictTile(
                key: DeepAuditScreen.verdictKey(
                  node.nodeIdentity,
                  verdict.verdict.scope.wireName,
                ),
                verdict: verdict,
              ),
          ],
        ],
      ),
    );
  }
}

/// One verdict: its scope, outcome and reason, and for a finding where its
/// cause lies, the handbook rule it cites and the proposed change.
class DeepVerdictTile extends StatelessWidget {
  const DeepVerdictTile({super.key, required this.verdict});

  final DeepVerdict verdict;

  @override
  Widget build(BuildContext context) {
    final judged = verdict.verdict;
    final severity = judged.severity;
    final origin = judged.origin;
    final rule = judged.handbookRule;
    final proposal = judged.proposal;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AuditVerdictBadge(level: AuditVerdictBadge.levelOf(judged)),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${judged.scope.label}: ${judged.verdictLabel}'
                  '${severity == null ? '' : ' (${severity.label})'}',
                  style: AppTypeScale.narration,
                ),
                Text(judged.reason),
                if (origin != null)
                  AuditCaption('Origin: ${auditOriginLabel(origin)}'),
                if (rule != null)
                  AuditCaption('Pipeline authoring handbook: $rule'),
                if (proposal != null) ...[
                  const SizedBox(height: AppSpacing.xs),
                  const AuditCaption('Proposal'),
                  Text(proposal),
                  TextButton.icon(
                    icon: const Icon(Icons.copy, size: AppIconSize.row),
                    label: const Text('Copy proposal'),
                    onPressed: () => unawaited(
                      Clipboard.setData(ClipboardData(text: proposal)),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Opens the deep audit [deepAuditId] when [service] serves it, and remembers
/// it for the pipeline it belongs to.
Future<void> openDeepAudit(
  BuildContext context,
  Object? service,
  String deepAuditId, {
  required String pipelineName,
}) async {
  if (service is! MonitorDeepAuditSource) {
    return;
  }
  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final openRun = runOpenerOf(context);
  final DeepAudit audit;
  try {
    audit = await service.getDeepAudit(deepAuditId);
  } catch (error) {
    messenger?.showSnackBar(
      SnackBar(
        content: Text(auditErrorText(error, feature: 'the deep audit')),
      ),
    );
    return;
  }
  await const DeepAuditStore().remember(audit.pipelineId, audit.id);
  await navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => DeepAuditScreen(
        source: service,
        pipelineId: audit.pipelineId,
        pipelineName: pipelineName,
        initialAudit: audit,
        onOpenRun: openRun,
      ),
    ),
  );
}
