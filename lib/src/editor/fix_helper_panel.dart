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

import '../theme/app_tokens.dart';
import '../models/fix_helper.dart';
import '../widgets/unified_diff_view.dart';
import 'fix_helper_controller.dart';
import 'fix_helper_diff.dart';

// REQ-UI-104: the helper's dialog. It shows the error, the proposed diff, the
// Edit / Approve / Reject controls and the post-apply outcome. Nothing here
// writes anything: Approve and the edit round trip go through the controller
// to the pack pipeline.

/// Opens the panel and, when it closes with a proposal still pending,
/// abandons the run (AC-002: nothing is written).
Future<void> showFixHelperPanel(
    BuildContext context, FixHelperController controller) async {
  await showDialog<void>(
    context: context,
    builder: (_) => FixHelperPanel(controller: controller),
  );
  await controller.cancel();
  controller.reset();
}

class FixHelperPanel extends StatefulWidget {
  const FixHelperPanel({super.key, required this.controller});

  final FixHelperController controller;

  static const panelKey = Key('fix-helper-panel');
  static const progressKey = Key('fix-helper-progress');
  static const errorKey = Key('fix-helper-error');
  static const fileKey = Key('fix-helper-file');
  static const fieldKey = Key('fix-helper-field');
  static const summaryKey = Key('fix-helper-summary');
  static const rationaleKey = Key('fix-helper-rationale');
  static const diffKey = Key('fix-helper-diff');
  static const writeNoteKey = Key('fix-helper-write-note');
  static const editKey = Key('fix-helper-edit');
  static const editFieldKey = Key('fix-helper-edit-field');
  static const editPreviewKey = Key('fix-helper-edit-preview');
  static const submitEditKey = Key('fix-helper-submit-edit');
  static const approveKey = Key('fix-helper-approve');
  static const rejectKey = Key('fix-helper-reject');
  static const outcomeKey = Key('fix-helper-outcome');
  static const closeKey = Key('fix-helper-close');

  @override
  State<FixHelperPanel> createState() => _FixHelperPanelState();
}

class _FixHelperPanelState extends State<FixHelperPanel> {
  bool _editing = false;
  late final TextEditingController _editController = TextEditingController();

  FixHelperController get _controller => widget.controller;

  @override
  void dispose() {
    _editController.dispose();
    super.dispose();
  }

  void _startEditing() {
    _editController.text = _controller.editedContent;
    setState(() => _editing = true);
  }

  Future<void> _submitEdit() async {
    setState(() => _editing = false);
    await _controller.submitEdit();
  }

  Future<void> _reject() async {
    await _controller.cancel();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final state = _controller.state;
        final applying = state == FixHelperState.applying ||
            state == FixHelperState.revalidating;
        return PopScope(
          canPop: !applying,
          child: AlertDialog(
            key: FixHelperPanel.panelKey,
            title: const Text('AI fix helper'),
            content: SizedBox(
              width: 640,
              child: SingleChildScrollView(child: _body(context, state)),
            ),
            actions: _actions(state),
          ),
        );
      },
    );
  }

  Widget _body(BuildContext context, FixHelperState state) {
    final theme = Theme.of(context);
    final request = _controller.request;
    final proposal = _controller.proposal;
    final children = <Widget>[
      if (request != null) ...[
        Text('Error', style: theme.textTheme.labelMedium),
        SelectableText(request.errorMessage,
            key: FixHelperPanel.errorKey,
            style: TextStyle(color: theme.colorScheme.error)),
        const SizedBox(height: AppSpacing.sm),
        Text('File: ${request.targetPath}', key: FixHelperPanel.fileKey),
        if (_fieldLabel(request, proposal).isNotEmpty)
          Text('Field: ${_fieldLabel(request, proposal)}',
              key: FixHelperPanel.fieldKey),
        const SizedBox(height: AppSpacing.md),
      ],
      switch (state) {
        FixHelperState.starting ||
        FixHelperState.proposing =>
          const Row(
            key: FixHelperPanel.progressKey,
            children: [
              SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2)),
              SizedBox(width: AppSpacing.sm),
              Text('Waiting for the proposal...'),
            ],
          ),
        FixHelperState.proposalReady when proposal != null =>
          _proposalBody(context, proposal),
        FixHelperState.applying ||
        FixHelperState.revalidating =>
          const Row(
            key: FixHelperPanel.progressKey,
            children: [
              SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2)),
              SizedBox(width: AppSpacing.sm),
              Text('Applying the fix and re-checking...'),
            ],
          ),
        _ => _outcomeBody(context, state),
      },
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  // AC-001: the field comes from the proposal once it arrives (the schema
  // class has no field in the request), else from the finding's own hint.
  String _fieldLabel(FixHelperRequest request, FixProposal? proposal) {
    final proposed = proposal?.field ?? '';
    return proposed.isNotEmpty ? proposed : request.fieldHint;
  }

  Widget _proposalBody(BuildContext context, FixProposal proposal) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(proposal.summary,
            key: FixHelperPanel.summaryKey, style: theme.textTheme.titleSmall),
        if (proposal.rationale.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child:
                Text(proposal.rationale, key: FixHelperPanel.rationaleKey),
          ),
        const SizedBox(height: AppSpacing.md),
        UnifiedDiffView(
            key: FixHelperPanel.diffKey, lines: parseUnifiedDiff(proposal.diff)),
        if (proposal.writeDiff != proposal.diff)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Text(
              'The write also includes your unsaved edits.',
              key: FixHelperPanel.writeNoteKey,
              style: theme.textTheme.bodySmall,
            ),
          ),
        if (_editing) ...[
          const SizedBox(height: AppSpacing.md),
          TextField(
            key: FixHelperPanel.editFieldKey,
            controller: _editController,
            maxLines: 12,
            minLines: 6,
            style: AppTypeScale.code,
            decoration: const InputDecoration(border: OutlineInputBorder()),
            onChanged: _controller.updateEditedContent,
          ),
          const SizedBox(height: AppSpacing.sm),
          Text('Changes relative to the proposal',
              style: theme.textTheme.labelMedium),
          UnifiedDiffView(
            key: FixHelperPanel.editPreviewKey,
            lines: lineDiff(proposal.proposedContent, _controller.editedContent)
                .where((line) => line.kind != DiffLineKind.context)
                .toList(),
          ),
        ],
      ],
    );
  }

  Widget _outcomeBody(BuildContext context, FixHelperState state) {
    final scheme = Theme.of(context).colorScheme;
    final status = context.tokens.status;
    final (String text, Color color) = switch (state) {
      FixHelperState.resolved => (
          'Resolved: validation now passes',
          status.succeededText,
        ),
      FixHelperState.notResolved => (
          'Fix applied but the error is still reported: '
              '${_controller.message ?? ''}',
          scheme.error,
        ),
      FixHelperState.failed => (
          'The fix helper could not finish: ${_controller.message ?? ''}',
          scheme.error,
        ),
      FixHelperState.cancelled => (
          'Cancelled. Nothing was written.',
          scheme.onSurface,
        ),
      FixHelperState.unavailable => (
          'The AI fix helper is not available.',
          scheme.onSurface,
        ),
      _ => ('', scheme.onSurface),
    };
    return Text(text, key: FixHelperPanel.outcomeKey, style: TextStyle(color: color));
  }

  List<Widget> _actions(FixHelperState state) {
    if (state == FixHelperState.proposalReady) {
      return [
        TextButton(
          key: FixHelperPanel.rejectKey,
          onPressed: _reject,
          child: const Text('Reject'),
        ),
        if (_editing)
          TextButton(
            key: FixHelperPanel.submitEditKey,
            onPressed: _submitEdit,
            child: const Text('Submit edit'),
          )
        else
          TextButton(
            key: FixHelperPanel.editKey,
            onPressed: _startEditing,
            child: const Text('Edit'),
          ),
        FilledButton(
          key: FixHelperPanel.approveKey,
          onPressed: _editing ? null : _controller.approve,
          child: const Text('Approve'),
        ),
      ];
    }
    final busy = state == FixHelperState.starting ||
        state == FixHelperState.proposing;
    if (busy) {
      return [
        TextButton(
          key: FixHelperPanel.rejectKey,
          onPressed: _reject,
          child: const Text('Cancel'),
        ),
      ];
    }
    if (state == FixHelperState.applying ||
        state == FixHelperState.revalidating) {
      return const [];
    }
    return [
      FilledButton(
        key: FixHelperPanel.closeKey,
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Close'),
      ),
    ];
  }
}
