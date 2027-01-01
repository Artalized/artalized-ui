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

import 'dart:convert';

import '../endpoints/run_action_gate.dart';
import 'package:flutter/material.dart';

import '../models/hitl.dart';
import '../shell/unsent_input_store.dart';
import '../theme/app_tokens.dart';
import 'decision_form_view.dart';

// Renders a `type: review` node's pending human decision (REQ-PIPELINE-051
// AC-003/AC-006): the referenced producer node's in-band output and/or its
// declared out-of-band side-effect paths, plus Approve/Reject controls.
//
// Deliberately a *separate* widget from the ordinary reply/accept input area
// (`_buildInputArea` in `NodeThreadView`) rather than a conditional branch
// inside it — AC-006 requires "approve an artifact and proceed" to never be
// presented as the same action as "answer the agent's question". The caller
// (`NodeThreadView`) swaps this panel in for the whole input area when the
// open turn carries [ReviewPromptContent]; the two controls are never shown
// together.
//
// REQ-PIPELINE-129: when the producer declared a decision form, the panel shows
// it ([DecisionFormView]) in place of the plain in-band output and an approval
// carries the reviewer's edited typed output; see [onApprove].
class ReviewDecisionPanel extends StatefulWidget {
  const ReviewDecisionPanel({
    super.key,
    required this.content,
    required this.isDeciding,
    required this.errorText,
    required this.onApprove,
    required this.onReject,
    this.unsentInput,
    this.unsentKey = '',
  });

  final ReviewPromptContent content;
  final bool isDeciding;
  final String? errorText;
  // Receives the full edited typed output when the reviewer changed any
  // decision-form row (only the rows key replaced), or null for a plain
  // approval -- nothing edited, or no decision form.
  final ValueChanged<Object?> onApprove;
  // Feedback is required (validated by the caller/server) before this fires.
  final ValueChanged<String> onReject;

  /// REQ-UI-136: where the feedback and row edits are kept, under [unsentKey],
  /// while the run is not on screen. Null keeps them for this panel's life only.
  final UnsentInputStore? unsentInput;
  final String unsentKey;

  static const panelKey = Key('review-decision-panel');
  static const producerLabelKey = Key('review-decision-producer-label');
  static const inBandOutputKey = Key('review-decision-in-band-output');
  static const outOfBandListKey = Key('review-decision-out-of-band-list');
  static const feedbackFieldKey = Key('review-decision-feedback-field');
  static const approveButtonKey = Key('review-decision-approve');
  static const rejectButtonKey = Key('review-decision-reject');
  static const errorKey = Key('review-decision-error');
  static const decisionFormKey = DecisionFormView.formKey;
  static Key decisionFormRowKey(int index) => DecisionFormView.rowKey(index);
  static Key decisionFormChoiceKey(int index, String choice) =>
      DecisionFormView.choiceKey(index, choice);
  static Key decisionFormTextKey(int index, String field) =>
      DecisionFormView.textKey(index, field);
  static Key decisionFormPictureKey(int index, int picture) =>
      DecisionFormView.pictureKey(index, picture);

  @override
  State<ReviewDecisionPanel> createState() => _ReviewDecisionPanelState();
}

typedef _UnsentReview = ({
  String feedback,
  List<Map<String, dynamic>>? rows,
  String? inBandOutput,
});

class _ReviewDecisionPanelState extends State<ReviewDecisionPanel> {
  final _feedbackController = TextEditingController();

  // The decision form's current rows, and a counter that rebuilds the form
  // from scratch when a new review turn arrives.
  List<Map<String, dynamic>>? _editedRows;
  int _formGeneration = 0;

  @override
  void initState() {
    super.initState();
    final unsent = widget.unsentInput?.read<_UnsentReview>(widget.unsentKey);
    if (unsent == null) return;
    _feedbackController.text = unsent.feedback;
    // Edits belong to the output they were made on; a new turn starts afresh.
    if (unsent.inBandOutput == widget.content.inBandOutput) {
      _editedRows = unsent.rows;
    }
  }

  void _keepUnsent() => widget.unsentInput?.write(widget.unsentKey, (
    feedback: _feedbackController.text,
    rows: _editedRows,
    inBandOutput: widget.content.inBandOutput,
  ));

  @override
  void didUpdateWidget(ReviewDecisionPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.content.inBandOutput != widget.content.inBandOutput) {
      _editedRows = null;
      _formGeneration++;
    }
  }

  @override
  void dispose() {
    _feedbackController.dispose();
    super.dispose();
  }

  // D-8: the full typed output with only the rows key replaced, or null when
  // no row differs from the original (a plain approval).
  Object? _editedOutput() {
    final content = widget.content;
    final form = content.decisionForm;
    final edited = _editedRows;
    final output = content.typedOutput;
    if (form == null ||
        edited == null ||
        output == null ||
        jsonEncode(edited) == jsonEncode(content.formRows)) {
      return null;
    }
    return {...output, form.rowsKey: edited};
  }

  void _approve() => widget.onApprove(_editedOutput());

  // D-9: a rejection sends feedback only; row edits are discarded.
  void _reject() {
    final feedback = _feedbackController.text.trim();
    if (feedback.isEmpty) {
      return;
    }
    widget.onReject(feedback);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final content = widget.content;
    final isBusy = widget.isDeciding;
    final showForm =
        content.decisionForm != null && content.hasReadableDecisionForm;
    final gateAllowed = runActionsAllowed(context);
    // A rejection requires feedback (the server rejects a feedback-less
    // reject, AC-004); an approval never does.
    final feedback = _feedbackController.text.trim();

    final decision = <Widget>[
      if (widget.errorText != null)
        Padding(
          key: ReviewDecisionPanel.errorKey,
          padding: const EdgeInsets.only(top: AppSpacing.sm),
          child: Text(widget.errorText!, style: TextStyle(color: scheme.error)),
        ),
      const SizedBox(height: AppSpacing.sm),
      Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          withRunActionGate(
            context,
            OutlinedButton(
              key: ReviewDecisionPanel.rejectButtonKey,
              onPressed: (!isBusy && feedback.isNotEmpty && gateAllowed)
                  ? _reject
                  : null,
              style: OutlinedButton.styleFrom(foregroundColor: scheme.error),
              child: const Text('Reject'),
            ),
          ),
          const SizedBox(width: 8),
          withRunActionGate(
            context,
            FilledButton(
              key: ReviewDecisionPanel.approveButtonKey,
              onPressed: (isBusy || !gateAllowed) ? null : _approve,
              child: isBusy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Approve'),
            ),
          ),
        ],
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) => _buildPanel(
        context,
        decision,
        isBusy: isBusy,
        showForm: showForm,
        pinDecision: constraints.maxHeight >= _pinnedDecisionMinHeight,
      ),
    );
  }

  // Below this height, such as above a phone's keyboard, pinned buttons would
  // leave no room to see the field being typed in; they scroll along then.
  static const double _pinnedDecisionMinHeight = 160;

  Widget _buildPanel(
    BuildContext context,
    List<Widget> decision, {
    required bool isBusy,
    required bool showForm,
    required bool pinDecision,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final content = widget.content;
    return Container(
      key: ReviewDecisionPanel.panelKey,
      decoration: BoxDecoration(
        color: context.tokens.colors.raised,
        border: Border(top: BorderSide(color: theme.dividerColor)),
      ),
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Everything but the buttons scrolls, so they stay on screen however
          // long the reviewed output is.
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.fact_check,
                        size: 18,
                        color: context.tokens.colors.textMuted,
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Expanded(
                        child: Text(
                          'Review required',
                          key: ReviewDecisionPanel.producerLabelKey,
                          style: theme.textTheme.titleSmall,
                        ),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(
                      top: AppSpacing.xs,
                      bottom: AppSpacing.sm,
                    ),
                    child: Text(
                      "Output of node '${content.producerNodeId}'",
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (showForm) ...[
                    KeyedSubtree(
                      key: ValueKey('decision-form-$_formGeneration'),
                      child: DecisionFormView(
                        form: content.decisionForm!,
                        rows: content.formRows,
                        enabled: !isBusy,
                        initialEdits: _editedRows,
                        onChanged: (rows) {
                          _editedRows = rows;
                          _keepUnsent();
                        },
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                  ] else if (content.inBandOutput != null) ...[
                    ConstrainedBox(
                      key: ReviewDecisionPanel.inBandOutputKey,
                      constraints: const BoxConstraints(maxHeight: 160),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(AppSpacing.sm),
                        decoration: BoxDecoration(
                          color: context.tokens.colors.surface,
                          border: Border.all(color: theme.dividerColor),
                          borderRadius: BorderRadius.circular(AppRadius.badge),
                        ),
                        child: SingleChildScrollView(
                          child: SelectableText(
                            content.inBandOutput!,
                            style: AppTypeScale.identifier.copyWith(
                              color: context.tokens.colors.text,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                  ],
                  if (content.outOfBandPaths.isNotEmpty) ...[
                    Text(
                      'Files changed:',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    Padding(
                      key: ReviewDecisionPanel.outOfBandListKey,
                      padding: const EdgeInsets.only(
                        top: AppSpacing.xs,
                        bottom: AppSpacing.sm,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final path in content.outOfBandPaths)
                            Text(
                              path,
                              style: AppTypeScale.identifier.copyWith(
                                color: context.tokens.colors.text,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  if (content.inBandOutput == null &&
                      content.outOfBandPaths.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                      child: Text(
                        'The reviewed node has not produced anything yet.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  TextField(
                    key: ReviewDecisionPanel.feedbackFieldKey,
                    controller: _feedbackController,
                    enabled: !isBusy,
                    maxLines: 3,
                    minLines: 1,
                    decoration: const InputDecoration(
                      hintText: 'Feedback (required to reject)…',
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                        vertical: AppSpacing.sm,
                      ),
                    ),
                    onChanged: (_) {
                      _keepUnsent();
                      setState(() {});
                    },
                  ),
                  if (!pinDecision) ...decision,
                ],
              ),
            ),
          ),
          if (pinDecision) ...decision,
        ],
      ),
    );
  }
}
