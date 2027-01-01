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

import '../models/hitl.dart';
import '../monitor/pipeline_monitor_api_service.dart';
import '../shell/unsent_input_store.dart';
import '../theme/app_breakpoints.dart';
import '../theme/app_icons.dart';
import '../theme/app_tokens.dart';
import '../widgets/draft_output_panel.dart';
import '../widgets/error_notice.dart';
import '../widgets/review_decision_panel.dart';
import 'node_thread_controller.dart';
import 'show_reasoning_preferences.dart';

// The unified node thread (REQ-UI-050). A single chronological thread for one
// node run that is state-aware:
//   - while the node is `running`, it renders the agent's output chunks as a
//     read-only log (no input field);
//   - when the node pauses for human input (`hitl_needed`), the current HITL
//     prompt is loaded and rendered below the prior output, and a multi-line
//     input + Accept control appear;
//   - reply/accept send `hitl.respond.message` / `hitl.respond.accept`; after an
//     accept the controls disappear and the output log resumes below the
//     completed exchange (multi-turn pauses append in order);
//   - on a terminal state (`succeeded`/`failed`) the full history is read-only.
//
// This widget owns its `NodeThreadController` and the input/scroll controllers,
// so it can be embedded anywhere a single node's thread should appear: the
// monitor screen's node detail pane (AC-020, inline, sharing the monitor's run
// subscription) and the drawer-pushed `NodeDetailScreen` (standalone, managing
// its own subscription). Both surfaces render identical output + conversation,
// so node output and the HITL dialogue are never split across screens.
class NodeThreadView extends StatefulWidget {
  const NodeThreadView({
    super.key,
    required this.runId,
    required this.nodeId,
    required this.monitorService,
    this.initialStatus = NodeRunStatus.running,
    this.initialPending,
    this.manageSubscription = true,
    this.promptRole = 'Agent',
    this.showTranscript = true,
    this.separateReasoning = false,
    this.showReasoningPreferences,
    this.focusInputRequest,
    this.onFocusInputRequestHandled,
    this.showComposer = true,
    this.onAnswerElsewhere,
    this.variableScope,
  });

  // REQ-UI-113 AC-002: the sub-run scope shown by a drilled-in monitor; null
  // at the top level.
  final String? variableScope;

  final String runId;
  final String nodeId;
  final PipelineMonitorApiService monitorService;

  // REQ-UI-033 AC-004: when false, the thread never renders the agent
  // output/thinking transcript -- only the HITL prompt/reply turns and the
  // response controls. False for interactive **script** nodes; true
  // (default) for interactive **agent** nodes.
  final bool showTranscript;

  // REQ-PIPELINE-059 AC-003: when true (an interactive agent node --
  // `DagNode.separatesReasoning`), the agent's reasoning/tool-call output is
  // held out of the interleaved conversation timeline and rendered instead in
  // a separate, de-emphasized panel gated by the per-user "Show reasoning"
  // toggle (AC-004: the toggle itself only appears once the node run has
  // actually emitted reasoning). False (default) preserves REQ-PIPELINE-058's
  // unconditional interleaved rendering for a non-interactive agent node.
  final bool separateReasoning;

  // Injection point for tests; defaults to the real shared_preferences-backed
  // store.
  final ShowReasoningPreferences? showReasoningPreferences;

  // REQ-UI-096 AC2/AC3: a token asking this view to focus its reply input.
  // Each distinct value is honoured once, as soon as the input exists (the
  // thread may still be loading, or not yet awaiting input, when the request
  // arrives); [onFocusInputRequestHandled] then reports the token back.
  final int? focusInputRequest;
  final ValueChanged<int>? onFocusInputRequestHandled;

  // REQ-UI-096 AC1: false renders the thread read-only even while the node
  // waits for input -- the bottom-panel All threads pane, which links to the
  // inspector's composer instead of offering one.
  // While the node waits, [onAnswerElsewhere] (when set) is offered as an
  // "Answer in inspector" link in place of the input.
  final bool showComposer;
  final VoidCallback? onAnswerElsewhere;

  // REQ-UI-058 bug-008: the label shown on a HITL prompt turn's author line,
  // derived from the node's actual kind by the caller (e.g. 'Approval' for a
  // dedicated gate, 'Script' for an interactive script, 'Agent' otherwise).
  // Previously every prompt was hardcoded 'Agent', mislabelling non-agent
  // HITL nodes.
  final String promptRole;

  // The node-run status known at construction, so the view renders the correct
  // mode before the first live transition arrives.
  final NodeRunStatus initialStatus;

  // When the node is already paused as the view appears, the pending item that
  // carries the node-run id and open turn index.
  final HitlPendingItem? initialPending;

  // Whether the view's controller opens its own run subscription. False when
  // embedded in a surface that already owns the subscription (the monitor pane).
  final bool manageSubscription;

  static const loadingKey = Key('node-thread-loading');
  static const errorKey = Key('node-thread-error');
  static const threadListKey = Key('node-thread-list');
  static const outputBlockKey = Key('node-thread-output-block');
  static const thinkingBlockKey = Key('node-thread-thinking-block');
  static const promptBlockKey = Key('node-thread-prompt-block');
  static const replyBlockKey = Key('node-thread-reply-block');
  static const inputAreaKey = Key('node-thread-input-area');
  static Key choiceKey(String value) => Key('node_thread_choice_$value');
  static const inputFieldKey = Key('node-thread-input-field');
  static const sendButtonKey = Key('node-thread-send');
  static const acceptButtonKey = Key('node-thread-accept');
  static const draftPanelKey = Key('node-thread-draft');
  static const sendErrorKey = Key('node-thread-send-error');
  // REQ-UI-096 AC1: the link a read-only thread shows instead of an input.
  static const answerElsewhereKey = Key('node-thread-answer-elsewhere');
  static const cannotAnswerKey = Key('node-thread-cannot-answer');
  static const showReasoningToggleKey = Key('node-thread-show-reasoning-toggle');
  static const reasoningPanelKey = Key('node-thread-reasoning-panel');

  @override
  State<NodeThreadView> createState() => NodeThreadViewState();
}

class NodeThreadViewState extends State<NodeThreadView> {
  late final NodeThreadController _controller;
  late final ShowReasoningPreferences _reasoningPreferences =
      widget.showReasoningPreferences ?? ShowReasoningPreferences();
  final _inputController = TextEditingController();
  final _scrollController = ScrollController();
  final _inputFocusNode = FocusNode();

  // REQ-UI-136: what the user typed survives leaving the run. Null outside the
  // workbench shell, and for a read-only thread, which has no input.
  UnsentInputStore? _unsentInput;
  String get _unsentKey =>
      UnsentInputStore.keyFor(widget.runId, widget.variableScope, widget.nodeId);

  // REQ-UI-096: the last [NodeThreadView.focusInputRequest] honoured.
  int? _handledFocusRequest;

  // REQ-PIPELINE-059 AC-003: the per-user "Show reasoning" preference,
  // loaded asynchronously on open. Collapsed/OFF until the load resolves, so
  // the panel never flashes open before the persisted choice is known.
  bool _showReasoning = false;

  @override
  void initState() {
    super.initState();
    if (widget.showComposer) {
      _unsentInput = context.read<UnsentInputStore?>();
      _inputController.text = _unsentInput?.read<String>(_unsentKey) ?? '';
      _inputController.addListener(_keepUnsentInput);
    }
    _controller = NodeThreadController(
      service: widget.monitorService,
      runId: widget.runId,
      nodeId: widget.nodeId,
      initialStatus: widget.initialStatus,
      manageSubscription: widget.manageSubscription,
      showTranscript: widget.showTranscript,
      separateReasoning: widget.separateReasoning,
      variableScope: widget.variableScope,
    );
    _controller.addListener(_onControllerChanged);
    _controller.initialize(initialPending: widget.initialPending);
    if (widget.separateReasoning) {
      unawaited(_loadShowReasoningPreference());
    }
  }

  void _keepUnsentInput() {
    final text = _inputController.text;
    _unsentInput?.write(_unsentKey, text.isEmpty ? null : text);
  }

  Future<void> _loadShowReasoningPreference() async {
    final value = await _reasoningPreferences.load();
    if (mounted) {
      setState(() => _showReasoning = value);
    }
  }

  Future<void> _setShowReasoning(bool value) async {
    setState(() => _showReasoning = value);
    await _reasoningPreferences.save(value);
  }

  void _onControllerChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    _inputController.dispose();
    _scrollController.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  // REQ-UI-096 AC2/AC3: called from [build] whenever the input area is part
  // of the tree, so a request that arrived before the input existed is
  // honoured on the first frame that builds it.
  void _scheduleFocusRequest() {
    final request = widget.focusInputRequest;
    if (request == null || request == _handledFocusRequest) {
      return;
    }
    _handledFocusRequest = request;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_keyboardWouldHideQuestion()) _inputFocusNode.requestFocus();
      widget.onFocusInputRequestHandled?.call(request);
    });
  }

  /// On a low phone screen the on-screen keyboard leaves room for the reply
  /// field only, so the user reads the question first and taps the field.
  bool _keyboardWouldHideQuestion() {
    final platform = Theme.of(context).platform;
    final opensKeyboard =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    return opensKeyboard &&
        MediaQuery.sizeOf(context).height < _lowScreenHeight;
  }

  static const double _lowScreenHeight = 760;

  Future<void> _send() async {
    await _controller.sendReply(_inputController.text);
    if (_controller.sendError == null && mounted) {
      _inputController.clear();
    }
  }

  Future<void> _submitInput() async {
    await _controller.submitInputAndResume(_inputController.text);
    if (_controller.sendError == null && mounted) {
      _inputController.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_controller.loadState == NodeThreadLoadState.loading ||
        _controller.loadState == NodeThreadLoadState.idle) {
      return const Center(
        key: NodeThreadView.loadingKey,
        child: CircularProgressIndicator(),
      );
    }
    if (_controller.loadState == NodeThreadLoadState.error) {
      return Center(
        key: NodeThreadView.errorKey,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: ErrorNotice(
            message: "Could not load this node's thread.",
            onRetry: () => _controller.initialize(),
            details: _controller.loadError,
          ),
        ),
      );
    }

    final reviewContent = _controller.reviewContent;
    // REQ-PIPELINE-059 AC-003/AC-004: the toggle (and its panel, when ON)
    // render above the conversation timeline, never interleaved with it, and
    // only once the node run has actually produced reasoning to show.
    final showReasoningAffordance =
        widget.separateReasoning && _controller.hasReasoning;
    // REQ-UI-096: the composer's draft preview shrinks with the pane so the
    // reply field and its buttons always stay on screen (see
    // [_draftMaxHeightFor]).
    return LayoutBuilder(
      builder: (context, constraints) => _buildBody(
        reviewContent,
        showReasoningAffordance,
        constraints.biggest,
      ),
    );
  }

  Widget _buildBody(
    ReviewPromptContent? reviewContent,
    bool showReasoningAffordance,
    Size paneSize,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showReasoningAffordance) _buildShowReasoningToggle(),
        if (showReasoningAffordance && _showReasoning) _buildReasoningPanel(),
        Expanded(child: _buildThread()),
        if (_controller.isAwaitingInput && !_controller.mayAnswer) ...[
          const Divider(height: 1),
          _buildCannotAnswerNotice(),
        ] else if (_controller.isAwaitingInput && !widget.showComposer) ...[
          if (widget.onAnswerElsewhere != null) ...[
            const Divider(height: 1),
            _buildAnswerElsewhereLink(widget.onAnswerElsewhere!),
          ],
        ] else if (_controller.isAwaitingInput && reviewContent != null) ...[
          const Divider(height: 1),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: _reviewMaxHeightFor(
                paneSize.height,
                showReasoningAffordance: showReasoningAffordance,
              ),
            ),
            child: _buildReviewDecisionArea(reviewContent),
          ),
        ] else if (_controller.isAwaitingInput) ...[
          const Divider(height: 1),
          _buildInputArea(paneSize),
        ],
      ],
    );
  }

  /// The height the review panel may take of a pane [paneHeight] high. A tall
  /// pane keeps part of the thread in view; a short one, such as a phone's run
  /// card, gives the panel all that the reasoning above it leaves.
  double _reviewMaxHeightFor(
    double paneHeight, {
    required bool showReasoningAffordance,
  }) {
    var available = paneHeight - _dividerHeight;
    if (showReasoningAffordance) available -= _reasoningToggleHeight;
    if (showReasoningAffordance && _showReasoning) {
      available -= _reasoningPanelHeight;
    }
    if (paneHeight >= _tallPaneHeight) available -= _threadHeightBesideReview;
    return available < 0 ? 0 : available;
  }

  static const double _dividerHeight = 1;
  static const double _reasoningToggleHeight = 60;
  static const double _reasoningPanelMaxHeight = 240;
  static const double _reasoningPanelHeight =
      _reasoningPanelMaxHeight + AppSpacing.sm;
  static const double _tallPaneHeight = 560;
  static const double _threadHeightBesideReview = 120;

  // REQ-PIPELINE-059 AC-003: the collapsed/OFF-by-default control that gates
  // the separate reasoning panel below. Only ever rendered when reasoning
  // actually exists for this node run (AC-004).
  Widget _buildShowReasoningToggle() {
    final theme = Theme.of(context);
    final subdued = theme.colorScheme.onSurfaceVariant;
    return Padding(
      key: NodeThreadView.showReasoningToggleKey,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        0,
      ),
      child: InkWell(
        onTap: () => _setShowReasoning(!_showReasoning),
        borderRadius: BorderRadius.circular(AppRadius.control),
        child: Row(
          children: [
            Icon(Icons.psychology_outlined, size: 16, color: subdued),
            const SizedBox(width: AppSpacing.xs),
            Text(
              'Show reasoning',
              style: theme.textTheme.labelMedium?.copyWith(color: subdued),
            ),
            const Spacer(),
            Switch(value: _showReasoning, onChanged: _setShowReasoning),
          ],
        ),
      ),
    );
  }

  // REQ-PIPELINE-059 AC-003/AC-005: a separate, visually distinct,
  // de-emphasized region holding the agent's reasoning/tool-call output --
  // never interleaved inline with the HITL conversation bubbles below.
  // Available at a HITL decision point exactly like anywhere else, since it
  // renders the node run's full reasoning stream so far (Open Question 2:
  // continuous per-node stream, not turn-scoped).
  Widget _buildReasoningPanel() {
    final theme = Theme.of(context);
    final segments = _controller.reasoningSegments;
    return Container(
      key: NodeThreadView.reasoningPanelKey,
      margin: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        0,
      ),
      constraints: const BoxConstraints(maxHeight: _reasoningPanelMaxHeight),
      decoration: BoxDecoration(
        color: context.tokens.colors.raised,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: ListView.separated(
        padding: const EdgeInsets.all(AppSpacing.sm),
        shrinkWrap: true,
        itemCount: segments.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, index) => _buildSegment(segments[index]),
      ),
    );
  }

  // A colleague follows the run but the server refuses their answers, so this
  // takes the place of the reply controls (REQ-SERVER-013).
  Widget _buildCannotAnswerNotice() {
    final theme = Theme.of(context);
    return Padding(
      key: NodeThreadView.cannotAnswerKey,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "You can follow this run, but you can't answer the agent.",
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            "Only the server's owner, and people they allow to, can answer. "
            'Use Run Notes to talk to the others.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  // REQ-UI-096 AC1: a read-only thread mentions the wait and links to the one
  // reply composer instead of offering an input of its own.
  Widget _buildAnswerElsewhereLink(VoidCallback onAnswer) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      // A Wrap, not a Row: a narrow pane can be as small as 240 px, where the
      // label and the link no longer fit side by side.
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: AppSpacing.sm,
        children: [
          Text('Waiting for your reply', style: theme.textTheme.bodySmall),
          TextButton.icon(
            key: NodeThreadView.answerElsewhereKey,
            onPressed: onAnswer,
            icon: const Icon(AppIcons.reply, size: 18),
            label: const Text('Answer in inspector'),
          ),
        ],
      ),
    );
  }

  // REQ-PIPELINE-051 AC-006: a review node's pending decision renders
  // [ReviewDecisionPanel] instead of [_buildInputArea] — a structurally
  // separate surface from the ordinary reply/accept control, never shown
  // alongside it, so "approve an artifact and proceed" is never presented as
  // the same action as "answer the agent's question".
  Widget _buildReviewDecisionArea(ReviewPromptContent content) {
    return ReviewDecisionPanel(
      content: content,
      isDeciding: _controller.isDecidingReview,
      errorText: _controller.sendError,
      unsentInput: _unsentInput,
      unsentKey: _unsentReviewKey,
      onApprove: (editedOutput) =>
          unawaited(_decide('approved', editedOutput: editedOutput)),
      onReject: (feedback) =>
          unawaited(_decide('rejected', feedback: feedback)),
    );
  }

  String get _unsentReviewKey => '$_unsentKey/review';

  Future<void> _decide(
    String decision, {
    String? feedback,
    Object? editedOutput,
  }) async {
    await _controller.decideReview(
      decision: decision,
      feedback: feedback,
      editedOutput: editedOutput,
    );
    if (_controller.sendError == null) {
      _unsentInput?.write(_unsentReviewKey, null);
    }
  }

  Widget _buildThread() {
    // REQ-UI-033 AC-004: the render/hide decision for a non-transcript node's
    // Output/Thinking segments lives here, not in the controller -- the
    // controller is told `showTranscript` only so it can drop those chunks at
    // the source (bug-017) and never puts an Output/Thinking segment into
    // `.segments` for a node this filter would hide anyway. The filter stays
    // as the defensive, authoritative display-policy check regardless.
    final segments = widget.showTranscript
        ? _controller.segments
        : _controller.segments
            .where((segment) =>
                segment is! OutputSegment && segment is! ThinkingSegment)
            .toList();
    if (segments.isEmpty) {
      return const Center(child: Text('No activity yet.'));
    }
    return ListView.separated(
      key: NodeThreadView.threadListKey,
      controller: _scrollController,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      itemCount: segments.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) => _buildSegment(segments[index]),
    );
  }

  Widget _buildSegment(ThreadSegment segment) {
    return switch (segment) {
      ThinkingSegment() => _ThinkingBlock(text: segment.text),
      OutputSegment() => _OutputBlock(text: segment.text),
      PromptSegment() => _PromptBlock(text: segment.text, role: widget.promptRole),
      ReplySegment() =>
        _ReplyBlock(text: segment.text, author: segment.author),
    };
  }

  // The draft preview's tallest allowed height in a [paneHeight] tall view:
  // what is left after the reply field, its buttons and a sliver of thread,
  // capped at the preview's own 160 px. Null when too little is left for a
  // legible preview, which is then left out rather than squeezing the reply
  // field off screen (REQ-UI-096: a short inspector with the bottom panel
  // open overflowed by 84 px).
  double? _draftMaxHeightFor(double paneHeight, {required bool stacked}) {
    const fullHeight = 160.0;
    const minimumHeight = 40.0;
    // Reply field, buttons and paddings, plus a sliver of thread above.
    final reserve = stacked ? 188.0 : 144.0;
    if (!paneHeight.isFinite) {
      return fullHeight;
    }
    final available = (paneHeight - reserve).clamp(0.0, fullHeight);
    return available < minimumHeight ? null : available;
  }

  // Below this composer width Send/Accept stack under the reply field, even
  // in an expanded window -- an inspector squeezed beside an open sidebar is
  // narrower than the window class suggests (REQ-UI-096).
  static const double _sideBySideMinWidth = 360;

  // One button per option of a `choice` question. Scrolls past three rows so a
  // long list never pushes the reply field off screen.
  Widget _buildChoices(
    List<HitlChoiceOption> choices, {
    required bool isBusy,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 144),
        child: SingleChildScrollView(
          child: Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            children: [
              for (final choice in choices)
                OutlinedButton(
                  key: NodeThreadView.choiceKey(choice.value),
                  onPressed: isBusy
                      ? null
                      : () => _controller.answerWithChoice(choice),
                  child: Text(choice.label),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInputArea(Size paneSize) {
    _scheduleFocusRequest();
    final theme = Theme.of(context);
    final draft = _controller.draft;
    final isBusy = _controller.isSending || _controller.isAccepting;
    // The interaction branches on what the human is actually gating (arch-006):
    //   - an *input request* (no artifact under review) is answered with a
    //     single submit-and-resume control — there is nothing of the agent's to
    //     approve, so submitting the reply resolves the turn and resumes;
    //   - an *artifact approval* (a draft is present) keeps Send=iterate vs
    //     Accept=approve-and-proceed.
    // The presence of a draft is the discriminator.
    final isInputRequest = draft == null;
    // For an artifact approval Accept is always available (a draft is present).
    final canAccept = !isBusy;

    // Ctrl+Enter submits via the currently-active primary control (AC-022):
    // submit-and-resume for an input request, Send for an artifact approval.
    // Accept stays a deliberate pointer action and has no shortcut. The binding
    // is dropped while a send/accept is in flight so the shortcut mirrors the
    // disabled button.
    final submitAction = isInputRequest ? _submitInput : _send;

    // At medium/compact widths, or in a narrow pane, buttons stack
    // vertically to avoid overflow.
    final isMediumOrCompact = context.widthClass != AppWidthClass.expanded ||
        paneSize.width < _sideBySideMinWidth;
    final draftMaxHeight = _draftMaxHeightFor(
      paneSize.height,
      stacked: isMediumOrCompact,
    );

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        if (!isBusy)
          const SingleActivator(LogicalKeyboardKey.enter, control: true): () {
            submitAction();
          },
      },
      child: Padding(
        key: NodeThreadView.inputAreaKey,
        padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (draft != null && draftMaxHeight != null)
            ConstrainedBox(
              key: NodeThreadView.draftPanelKey,
              constraints: BoxConstraints(maxHeight: draftMaxHeight),
              child: DraftOutputPanel(draft: draft),
            ),
          if (_controller.sendError != null)
            Padding(
              key: NodeThreadView.sendErrorKey,
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Text(
                _controller.sendError!,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          if (_controller.choices.isNotEmpty)
            _buildChoices(_controller.choices, isBusy: isBusy),
          if (isMediumOrCompact)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: NodeThreadView.inputFieldKey,
                  controller: _inputController,
                  focusNode: _inputFocusNode,
                  enabled: !isBusy,
                  maxLines: 4,
                  minLines: 1,
                  decoration: InputDecoration(
                    hintText: isInputRequest
                        ? 'Type your answer…'
                        : 'Reply to the agent…',
                    border: const OutlineInputBorder(),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: AppSpacing.sm,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                if (isInputRequest)
                  FilledButton(
                    key: NodeThreadView.sendButtonKey,
                    onPressed: isBusy ? null : _submitInput,
                    child: isBusy
                        ? const _ButtonSpinner()
                        : const Text('Send'),
                  )
                else
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton(
                          key: NodeThreadView.sendButtonKey,
                          onPressed: isBusy ? null : _send,
                          child: _controller.isSending
                              ? const _ButtonSpinner()
                              : const Text('Send'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.tonal(
                          key: NodeThreadView.acceptButtonKey,
                          onPressed: canAccept ? _controller.accept : null,
                          child: _controller.isAccepting
                              ? const _ButtonSpinner()
                              : const Text('Accept'),
                        ),
                      ),
                    ],
                  ),
              ],
            )
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    key: NodeThreadView.inputFieldKey,
                    controller: _inputController,
                    focusNode: _inputFocusNode,
                    enabled: !isBusy,
                    maxLines: 4,
                    minLines: 1,
                    decoration: InputDecoration(
                      hintText: isInputRequest
                          ? 'Type your answer…'
                          : 'Reply to the agent…',
                      border: const OutlineInputBorder(),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                        vertical: AppSpacing.sm,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (isInputRequest)
                  FilledButton(
                    key: NodeThreadView.sendButtonKey,
                    onPressed: isBusy ? null : _submitInput,
                    child: isBusy
                        ? const _ButtonSpinner()
                        : const Text('Send'),
                  )
                else ...[
                  FilledButton(
                    key: NodeThreadView.sendButtonKey,
                    onPressed: isBusy ? null : _send,
                    child: _controller.isSending
                        ? const _ButtonSpinner()
                        : const Text('Send'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    key: NodeThreadView.acceptButtonKey,
                    onPressed: canAccept ? _controller.accept : null,
                    child: _controller.isAccepting
                        ? const _ButtonSpinner()
                        : const Text('Accept'),
                  ),
                ],
              ],
            ),
        ],
        ),
      ),
    );
  }
}

class _ButtonSpinner extends StatelessWidget {
  const _ButtonSpinner();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 18,
      height: 18,
      child: CircularProgressIndicator(strokeWidth: 2),
    );
  }
}

// Read-only agent output. Rendered as a styled log block (preserves whitespace
// and structure of the agent output).
class _OutputBlock extends StatelessWidget {
  const _OutputBlock({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: NodeThreadView.outputBlockKey,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: context.tokens.colors.raised,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: SelectableText(
        text,
        style: AppTypeScale.code.copyWith(
          color: context.tokens.colors.text,
          height: 1.4,
        ),
      ),
    );
  }
}

// The agent's extended-thinking (reasoning) output. Rendered as a subdued,
// italicized block with a "Thinking" label so reasoning reads as distinct from
// the agent's answer output and tool activity (arch-005).
class _ThinkingBlock extends StatelessWidget {
  const _ThinkingBlock({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subdued = theme.colorScheme.onSurfaceVariant;
    return Container(
      key: NodeThreadView.thinkingBlockKey,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: context.tokens.colors.card,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border(
          left: BorderSide(color: subdued.withValues(alpha: 0.5), width: 4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.psychology_outlined, size: 16, color: subdued),
              const SizedBox(width: 6),
              Text(
                'Thinking',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: subdued,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          SelectableText(
            text,
            style: AppTypeScale.code.copyWith(
              fontStyle: FontStyle.italic,
              color: subdued,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

class _PromptBlock extends StatelessWidget {
  const _PromptBlock({required this.text, this.role = 'Agent'});

  final String text;
  // REQ-UI-058 bug-008: prompt author label, derived from the node's kind by
  // the caller instead of a hardcoded 'Agent'.
  final String role;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      key: NodeThreadView.promptBlockKey,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border(
          left: BorderSide(color: theme.colorScheme.secondary, width: 4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.front_hand,
                  size: 16, color: theme.colorScheme.secondary),
              const SizedBox(width: 6),
              Text(role, style: theme.textTheme.labelMedium),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            text.isEmpty ? 'Loading prompt…' : text,
            style: theme.textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}

class _ReplyBlock extends StatelessWidget {
  const _ReplyBlock({required this.text, this.author});

  final String text;

  // The name of someone else who replied; null for the user's own reply.
  final String? author;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // REQ-UI-095 AC-002: `labelMedium`'s themed `textMuted` colour fails
    // 4.5:1 against `primaryContainer` in the dark theme, so both the 'You'
    // label and the body pin their foreground to `onPrimaryContainer`
    // (measured to clear AA in both themes) instead of inheriting the
    // ambient text-style colours tuned for an untinted surface.
    final onPrimaryContainer = theme.colorScheme.onPrimaryContainer;
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        key: NodeThreadView.replyBlockKey,
        padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
        decoration: BoxDecoration(
          // accent: the human's own reply bubble, set apart from agent output
          color: theme.colorScheme.primaryContainer,
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              author ?? 'You',
              style: theme.textTheme.labelMedium?.copyWith(
                color: onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: onPrimaryContainer,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
