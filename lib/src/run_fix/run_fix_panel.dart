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
import 'package:flutter/services.dart';

import '../editor/fix_helper_diff.dart';
import '../models/pipeline.dart';
import '../models/run_fix.dart';
import '../theme/app_breakpoints.dart';
import '../theme/app_tokens.dart';
import '../widgets/unified_diff_view.dart';
import 'run_fix_api_service.dart';
import 'run_fix_session.dart';
import 'run_fix_sessions.dart';

/// A run the panel leaves for. [endsSession] is false for the helper's own
/// run, which keeps the hand-over open.
typedef _RunToOpen = ({Pipeline pipeline, String runId, bool endsSession});

/// REQ-UI-134: shows [session] until the person closes it. Closing declines an
/// undecided proposal, so nothing is applied; leaving for the helper's own run
/// keeps it open.
Future<void> showRunFixPanel(
  BuildContext context, {
  required RunFixSessions sessions,
  required RunFixSession session,
  required Pipeline failedPipeline,
  required void Function(Pipeline pipeline, String runId) onOpenRun,
}) async {
  // Read before the wait: the page that opened the panel may be gone after it.
  final messenger = ScaffoldMessenger.maybeOf(context);
  final next = await showDialog<_RunToOpen>(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        RunFixPanel(session: session, failedPipeline: failedPipeline),
  );
  if (next == null) {
    final cancelFailure = await session.decline();
    sessions.release(session);
    if (cancelFailure != null) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            'Nothing was applied, but the helper run could not be cancelled: '
            '$cancelFailure',
          ),
        ),
      );
    }
    return;
  }
  if (next.endsSession) sessions.finish(session);
  onOpenRun(next.pipeline, next.runId);
}

class RunFixPanel extends StatefulWidget {
  const RunFixPanel({
    super.key,
    required this.session,
    required this.failedPipeline,
  });

  final RunFixSession session;
  final Pipeline failedPipeline;

  static const panelKey = Key('run-fix-panel');
  static const progressKey = Key('run-fix-progress');
  static const labelKey = Key('run-fix-label');
  static const causeKey = Key('run-fix-cause');
  static const summaryKey = Key('run-fix-summary');
  static const fileKey = Key('run-fix-file');
  static const diffKey = Key('run-fix-diff');
  static const inputsKey = Key('run-fix-inputs');
  static const commandKey = Key('run-fix-command');
  static const copyCommandKey = Key('run-fix-copy-command');
  static const incompleteKey = Key('run-fix-incomplete');
  static const editFieldKey = Key('run-fix-edit-field');
  static const editKey = Key('run-fix-edit');
  static const discardEditKey = Key('run-fix-discard-edit');
  static const submitEditKey = Key('run-fix-submit-edit');
  static const approveKey = Key('run-fix-approve');
  static const rejectKey = Key('run-fix-reject');
  static const closeKey = Key('run-fix-close');
  static const openHelperRunKey = Key('run-fix-open-helper-run');
  static const outcomeKey = Key('run-fix-outcome');
  static const errorKey = Key('run-fix-error');
  static const continueKey = Key('run-fix-continue');
  static const startNewRunKey = Key('run-fix-start-new-run');
  static Key nodeChoiceKey(String nodeId) => Key('run-fix-node-$nodeId');

  @override
  State<RunFixPanel> createState() => _RunFixPanelState();
}

class _RunFixPanelState extends State<RunFixPanel> {
  final TextEditingController _editController = TextEditingController();
  bool _editing = false;

  RunFixSession get _session => widget.session;

  @override
  void dispose() {
    _editController.dispose();
    super.dispose();
  }

  void _startEditing(RunFixDiffRemedy remedy) {
    _editController.text = remedy.proposedContent;
    setState(() => _editing = true);
  }

  Future<void> _submitEdit() {
    setState(() => _editing = false);
    return _session.submitEdit(_editController.text);
  }

  void _close() => Navigator.of(context).pop();

  void _leaveFor(Pipeline pipeline, String runId, {bool endsSession = true}) =>
      Navigator.of(
        context,
      ).pop((pipeline: pipeline, runId: runId, endsSession: endsSession));

  Future<void> _continueRun() async {
    final runId = await _session.continueRun();
    if (runId != null && mounted) _leaveFor(widget.failedPipeline, runId);
  }

  Future<void> _startNewRun(RunFixNewTrigger trigger) async {
    final started = await _session.startNewRun(trigger);
    if (started != null && mounted) {
      _leaveFor(started.pipeline, started.runId);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _session,
      builder: (context, _) {
        final content = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(context),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _buildBody(context),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: OverflowBar(
                alignment: MainAxisAlignment.end,
                overflowAlignment: OverflowBarAlignment.end,
                spacing: AppSpacing.sm,
                overflowSpacing: AppSpacing.sm,
                children: _buildActions(),
              ),
            ),
          ],
        );
        return context.isCompact
            ? Dialog.fullscreen(
                key: RunFixPanel.panelKey,
                child: SafeArea(child: content),
              )
            : Dialog(
                key: RunFixPanel.panelKey,
                // As wide as the widest compact layout, which it shares.
                constraints: const BoxConstraints(
                  maxWidth: AppBreakpoints.compactMax,
                ),
                child: content,
              );
      },
    );
  }

  Widget _buildHeader(BuildContext context) {
    final nodeId = _session.nodeId;
    final helperRunId = _session.helperRunId;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              nodeId == null || nodeId.isEmpty
                  ? 'AI helper'
                  : 'AI helper: $nodeId',
              style: Theme.of(context).textTheme.titleMedium,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (helperRunId != null)
            TextButton(
              key: RunFixPanel.openHelperRunKey,
              onPressed: () => _leaveFor(
                _session.helperPipeline,
                helperRunId,
                endsSession: false,
              ),
              child: const Text('Open helper run'),
            ),
        ],
      ),
    );
  }

  List<Widget> _buildBody(BuildContext context) {
    final message = _session.message;
    final failed = _session.state == RunFixState.failed;
    return [
      ...switch (_session.state) {
        RunFixState.working ||
        RunFixState.applying => [_buildProgress(context)],
        RunFixState.choosingNode => _buildNodeChoice(),
        RunFixState.proposal => _buildProposal(context, _session.proposal),
        RunFixState.explained => _buildProposal(context, _session.proposal),
        RunFixState.applied => _buildResult(context, _session.result),
        RunFixState.failed => [
          const Text(
            'The AI helper could not finish.',
            key: RunFixPanel.outcomeKey,
          ),
        ],
        RunFixState.cancelled => [
          const Text(
            'The helper run was cancelled. Nothing was applied.',
            key: RunFixPanel.outcomeKey,
          ),
        ],
      },
      if (message != null) ...[
        SizedBox(height: failed ? AppSpacing.sm : AppSpacing.md),
        SelectableText(
          message,
          key: RunFixPanel.errorKey,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ],
    ];
  }

  Widget _buildProgress(BuildContext context) {
    final text = _session.reconnecting
        ? 'Connection lost. Reconnecting...'
        : switch (_session.step) {
            RunFixStep.starting => 'Starting the helper...',
            RunFixStep.readingFailure => 'Reading the failure...',
            RunFixStep.explaining => 'Working out the cause...',
            RunFixStep.preparing => 'Preparing the proposal...',
            RunFixStep.applying => 'Applying the fix...',
          };
    return Row(
      key: RunFixPanel.progressKey,
      children: [
        const SizedBox.square(
          dimension: AppIconSize.row,
          child: CircularProgressIndicator(strokeWidth: AppStroke.focusRing),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(child: Text(text)),
      ],
    );
  }

  List<Widget> _buildNodeChoice() => [
    const Text('Several nodes failed. Which one should the helper look at?'),
    const SizedBox(height: AppSpacing.sm),
    for (final nodeId in _session.failedNodes)
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          key: RunFixPanel.nodeChoiceKey(nodeId),
          onPressed: () => _session.chooseNode(nodeId),
          child: Text(nodeId),
        ),
      ),
  ];

  List<Widget> _buildProposal(BuildContext context, RunFixDocument? proposal) {
    if (proposal == null) {
      return const [
        Text(
          'The helper made a proposal this client cannot read, so it cannot be '
          'approved here.',
          key: RunFixPanel.incompleteKey,
        ),
      ];
    }
    final remedy = proposal.remedy;
    return [
      ..._buildCause(context, proposal),
      if (proposal.isFixProposed) ...[
        const SizedBox(height: AppSpacing.lg),
        if (remedy != null) ..._buildRemedy(context, remedy),
        if (proposal.edited) ...[
          const SizedBox(height: AppSpacing.sm),
          const Text('This is your edited version of the fix.'),
        ],
        if (!proposal.canApprove) ...[
          const SizedBox(height: AppSpacing.sm),
          const Text(
            'This client cannot show the whole proposal, so it cannot be '
            'approved here.',
            key: RunFixPanel.incompleteKey,
          ),
        ],
      ],
    ];
  }

  List<Widget> _buildCause(BuildContext context, RunFixDocument document) {
    final theme = Theme.of(context);
    return [
      Text(
        document.isFixProposed ? 'Fix proposed' : 'Explanation only',
        key: RunFixPanel.labelKey,
        style: theme.textTheme.titleSmall,
      ),
      const SizedBox(height: AppSpacing.sm),
      SelectableText(document.cause, key: RunFixPanel.causeKey),
    ];
  }

  List<Widget> _buildRemedy(BuildContext context, RunFixRemedy remedy) => [
    if (remedy.summary.isNotEmpty) ...[
      Text(
        remedy.summary,
        key: RunFixPanel.summaryKey,
        style: Theme.of(context).textTheme.titleSmall,
      ),
      const SizedBox(height: AppSpacing.sm),
    ],
    ...switch (remedy) {
      RunFixDiffRemedy() => [
        SelectableText('File: ${remedy.file}', key: RunFixPanel.fileKey),
        const SizedBox(height: AppSpacing.sm),
        if (_editing)
          TextField(
            key: RunFixPanel.editFieldKey,
            controller: _editController,
            minLines: 8,
            maxLines: 16,
            style: AppTypeScale.code,
            decoration: const InputDecoration(border: OutlineInputBorder()),
          )
        else
          UnifiedDiffView(
            key: RunFixPanel.diffKey,
            lines: parseUnifiedDiff(remedy.diff),
          ),
      ],
      RunFixInputsRemedy(:final inputs) => [
        const Text('Corrected input values:'),
        _buildInputs(inputs),
        const SizedBox(height: AppSpacing.sm),
        const Text(
          'Approving changes no file. It lets you start a new run with these '
          'values.',
        ),
      ],
      RunFixGrantRemedy() => [
        Text(
          'Pack ${remedy.pack} needs the ${remedy.capability} capability. '
          'Approving does not grant it: the owner runs this command.',
        ),
        _buildCommand(remedy.command),
      ],
      RunFixUnknownRemedy(:final kind) => [Text('Remedy: $kind')],
    },
  ];

  Widget _buildInputs(Map<String, dynamic> inputs) => Column(
    key: RunFixPanel.inputsKey,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final MapEntry(:key, :value) in inputs.entries)
        SelectableText(
          '$key = ${runFixInputText(value)}',
          style: AppTypeScale.code,
        ),
    ],
  );

  Widget _buildCommand(String command) => Row(
    children: [
      Expanded(
        child: SelectableText(
          command,
          key: RunFixPanel.commandKey,
          style: AppTypeScale.code,
        ),
      ),
      IconButton(
        key: RunFixPanel.copyCommandKey,
        tooltip: 'Copy command',
        icon: const Icon(Icons.copy, size: AppIconSize.row),
        onPressed: () => Clipboard.setData(ClipboardData(text: command)),
      ),
    ],
  );

  List<Widget> _buildResult(BuildContext context, RunFixDocument? result) {
    if (result == null) return const [];
    final remedy = result.remedy;
    final followup = result.followup;
    return [
      Text(
        result.applied
            ? 'Fix applied to ${result.file}.'
            : 'Approved. No file was changed.',
        key: RunFixPanel.outcomeKey,
        style: Theme.of(context).textTheme.titleSmall,
      ),
      if (remedy is RunFixGrantRemedy) ...[
        const SizedBox(height: AppSpacing.sm),
        const Text('The owner grants the capability with this command first:'),
        _buildCommand(remedy.command),
      ],
      const SizedBox(height: AppSpacing.sm),
      ...switch (followup) {
        RunFixContinue(:final expectedDifference) => [
          Text(
            'Continuing reuses the nodes that completed. It accepts the '
            'workspace as it is now, including the change to '
            '${expectedDifference.isEmpty ? result.file : expectedDifference}.',
          ),
        ],
        RunFixNewTrigger(:final pipelineConfig, :final inputs) => [
          Text(
            'The failed run cannot pick this up by continuing. Start a new '
            'run of $pipelineConfig${inputs.isEmpty ? '.' : ' with:'}',
          ),
          if (inputs.isNotEmpty) _buildInputs(inputs),
        ],
        null => const [],
      },
    ];
  }

  List<Widget> _buildActions() => switch (_session.state) {
    RunFixState.working => [_dismissButton('Cancel', RunFixPanel.rejectKey)],
    RunFixState.proposal => _buildDecisionActions(),
    RunFixState.applied => [
      _dismissButton('Close', RunFixPanel.closeKey),
      ?_buildFollowupAction(),
    ],
    RunFixState.choosingNode ||
    RunFixState.explained ||
    RunFixState.applying ||
    RunFixState.failed ||
    RunFixState.cancelled => [_dismissButton('Close', RunFixPanel.closeKey)],
  };

  Widget _dismissButton(String label, Key key) => TextButton(
    key: key,
    onPressed: _session.startingRun ? null : _close,
    child: Text(label),
  );

  List<Widget> _buildDecisionActions() {
    final proposal = _session.proposal;
    final remedy = proposal?.remedy;
    if (_editing) {
      return [
        TextButton(
          key: RunFixPanel.discardEditKey,
          onPressed: () => setState(() => _editing = false),
          child: const Text('Discard edit'),
        ),
        FilledButton(
          key: RunFixPanel.submitEditKey,
          onPressed: _submitEdit,
          child: const Text('Submit edit'),
        ),
      ];
    }
    return [
      _dismissButton('Reject', RunFixPanel.rejectKey),
      if (remedy is RunFixDiffRemedy && remedy.proposedContent.isNotEmpty)
        TextButton(
          key: RunFixPanel.editKey,
          onPressed: () => _startEditing(remedy),
          child: const Text('Edit'),
        ),
      if (proposal != null && proposal.canApprove)
        FilledButton(
          key: RunFixPanel.approveKey,
          onPressed: _session.approve,
          child: const Text('Approve'),
        ),
    ];
  }

  Widget? _buildFollowupAction() {
    final startingRun = _session.startingRun;
    return switch (_session.result?.followup) {
      RunFixContinue() => FilledButton(
        key: RunFixPanel.continueKey,
        onPressed: startingRun ? null : _continueRun,
        child: Text(startingRun ? 'Starting...' : 'Continue run'),
      ),
      final RunFixNewTrigger trigger => FilledButton(
        key: RunFixPanel.startNewRunKey,
        onPressed: startingRun ? null : () => _startNewRun(trigger),
        child: Text(startingRun ? 'Starting...' : 'Start a new run'),
      ),
      null => null,
    };
  }
}
