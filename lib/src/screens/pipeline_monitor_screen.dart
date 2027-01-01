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

import '../auth/auth_controller.dart';
import '../chat/chat_indicator_controller.dart';
import '../chat/thread_list_drawer.dart' show showRunNotes;
import '../config/feature_flags.dart';
import '../models/chat_thread.dart';
import '../models/pipeline.dart';
import '../models/project.dart';
import '../monitor/pipeline_audit/pipeline_audit_screen.dart';
import '../monitor/pipeline_monitor_api_service.dart';
import '../monitor/pipeline_monitor_controller.dart';
import '../run_fix/run_fix_scope.dart';
import '../run_fix/run_fix_sessions.dart';
import '../shortcuts/app_shortcuts.dart';
import '../shortcuts/shortcut_action_registry.dart';
import '../shell/open_run_monitor.dart';
import '../shell/workbench_bottom_panel_controller.dart';
import '../shell/workbench_page.dart';
import '../shell/workbench_page_controller.dart';
import '../tooltips/app_tooltips.dart';
import '../window/window_title.dart';
import 'monitor/audit_findings_pane.dart';
import 'monitor/audit_patches_pane.dart';
import 'monitor/monitor_bottom_panel_panes.dart';
import 'monitor/tokens/tokens_pane.dart';
import '../models/dag_snapshot.dart';
import 'monitor/monitor_cockpit_body.dart';
import '../theme/app_breakpoints.dart';
import 'monitor/monitor_run_controls.dart';
import 'monitor/run_threads_page.dart';
import '../editor/editor_right_panel.dart';
import '../theme/app_tokens.dart';

// REQ-UI-083 task-05: this screen is the thin public entry the fleet of
// integration tests addresses by key. The former 2427-line monolith now
// delegates its layout to `screens/monitor/` -- see MonitorCockpitBody for
// the run header / DAG pane / tabbed inspector, and monitor_detail_sections
// .dart for the REQ-UI-036 sub-section builders the inspector's tabs share.
// Every key below is unchanged: 19 test files address the monitor purely
// through this class's static Keys, regardless of which file now builds the
// widget carrying one.
class PipelineMonitorScreen extends StatefulWidget {
  const PipelineMonitorScreen({
    super.key,
    required this.project,
    required this.pipeline,
    this.initialRunId,
    this.initialNodeId,
    this.monitorService,
  });

  final Project project;
  final Pipeline pipeline;

  // When set, the monitor controller opens this run on startup instead of
  // the most-recently indexed one. Supplied by the active-run indicator so
  // tapping a specific run from the picker opens that run, not runs.first.
  final String? initialRunId;

  // REQ-UI-070: when set, the monitor selects this node on startup so the
  // screen opens directly on its detail pane. Supplied by the incidents
  // backlog view so a row lands on the failing node's Failure Detail
  // Incidents block rather than the bare DAG overview.
  final String? initialNodeId;

  // Optional injection for tests. When null the screen creates a real
  // WebSocketPipelineMonitorApiService from context providers.
  final PipelineMonitorApiService? monitorService;

  // Widget keys for finders in integration tests.
  static const runSelectorKey = Key('monitor-run-selector');
  static const nodeDetailViewKey = Key('monitor-node-detail-view');
  static const dagOverviewViewKey = Key('monitor-dag-overview-view');
  static const rendererToggleKey = Key('monitor-renderer-toggle');
  static const loadingKey = Key('monitor-loading');
  static const errorKey = Key('monitor-error');
  // REQ-UI-040: chat icon + unread badge in the AppBar.
  static const chatIconKey = Key('monitor-chat-icon');
  static const chatUnreadBadgeKey = Key('monitor-chat-unread-badge');
  // REQ-UI-023 FB-009: failure banner shown above the DAG view when the
  // selected run transitioned to the terminal `failed` status. Carries
  // the engine's `failure_reason` text so users can distinguish a failed
  // run from a not-yet-started one.
  static const runFailureBannerKey = Key('monitor-run-failure-banner');
  // REQ-PIPELINE-112: the banner for a run that ended `incomplete`.
  static const runIncompleteBannerKey = Key('monitor-run-incomplete-banner');
  // REQ-PIPELINE-057: keys for the logic-node decision surface and the explicit
  // no-output state, so tests can assert reasoning and the "produced no output"
  // case independently of the placeholder.
  static const logicBranchKey = Key('monitor-node-logic-branch');
  static const logicRationaleKey = Key('monitor-node-logic-rationale');
  static const noOutputKey = Key('monitor-node-no-output');
  // REQ-UI-058 bug-010: the completion metadata band (status icon + node
  // label, Duration, Exit code, Resource line) that renders above ANY
  // completed node's output, so a node that produced output still shows its
  // success/duration/exit-code metadata.
  static const completionHeaderKey = Key('monitor-node-completion-header');
  // REQ-UI-058 bug-011: the labelled "Final result" section framing an agent
  // node's captured result, so its detail pane reads as a structured
  // execution summary rather than a bare result blob.
  static const agentResultSectionKey = Key('monitor-node-agent-result');
  // REQ-UI-058 bug-009: the read-only detail card shown for an un-taken
  // (skipped) branch node — no live input controls, no prompt fetch.
  static const skippedKey = Key('monitor-node-skipped');
  // REQ-UI-058 arch-002: a converge-form merge node's surfaced pass-through
  // output (the resolving branch's output), distinct from a pure sync barrier.
  static const mergePassThroughKey = Key('monitor-node-merge-passthrough');
  // REQ-PIPELINE-057 bug-001: the routed channel a routing script node matched,
  // shown alongside the script's real stdout/stderr.
  static const scriptRoutedChannelKey = Key('monitor-node-script-routed-channel');
  // REQ-UI-058 bug-006: header labels above the STDOUT/STDERR sections of a
  // script node's output pane, so tests can assert the structured layout
  // (distinct sections) rather than the old single concatenated blob.
  static const scriptStdoutSectionKey = Key('monitor-node-script-stdout-section');
  static const scriptStderrSectionKey = Key('monitor-node-script-stderr-section');
  // REQ-PLATFORM-018: beaker button to open the test runner dialog.
  static const testRunnerButtonKey = Key('monitor-test-runner-button');
  // REQ-UI-036: the node detail panel's structured sub-sections.
  static const configurationSectionKey = Key('monitor-node-configuration');
  static const sourceSectionKey = Key('monitor-node-source');
  static const sourceInlinePromptKey = Key('monitor-node-source-inline-prompt');
  static const sourceOpenSkillKey = Key('monitor-node-source-open-skill');
  static const sourceOpenScriptKey = Key('monitor-node-source-open-script');
  // REQ-UI-037 AC-004: full prompt text in the Configuration section.
  static const configPromptKey = Key('monitor-node-config-prompt');
  static const sourceLinkKey = Key('monitor-node-source-link');
  // REQ-BUG-031: the contract as declared, shown until `skill.read` resolves it.
  static const sourceDeclaredKey = Key('monitor-node-source-declared');
  static const sourceCopyButtonKey = Key('monitor-node-source-copy');
  static const resolvedInputsSectionKey = Key('monitor-node-resolved-inputs');
  static const statusTimelineSectionKey = Key('monitor-node-status-timeline');
  static const failureDetailSectionKey = Key('monitor-node-failure-detail');
  // REQ-PIPELINE-072: the declared-contract-vs-observed diagnostic
  // sub-section inside Failure Detail.
  static const failureDiagnosticSectionKey =
      Key('monitor-node-failure-diagnostic');
  static const outputPreviewSectionKey = Key('monitor-node-output-preview');
  // REQ-PIPELINE-076: the run header's server-computed total usage badge.
  static const runUsageTotalKey = Key('monitor-run-usage-total');
  // REQ-SERVER-028 AC-005: incident surfacing inside the Failure Detail
  // sub-section — per-incident occurrence count, resolved/open state chip,
  // and the Resolve action.
  static const incidentSectionKey = Key('monitor-incident-section');
  static Key incidentOccurrenceKey(int incidentId) =>
      Key('monitor-incident-occurrence-$incidentId');
  static Key incidentStateChipKey(int incidentId) =>
      Key('monitor-incident-state-$incidentId');
  static Key incidentResolveButtonKey(int incidentId) =>
      Key('monitor-incident-resolve-$incidentId');
  // REQ-UI-078 AC-002: the "recovered by Agent Watchdog" label + confidence
  // score rendered above a recovered node's regular output.
  static const recoveredByWatchdogBadgeKey =
      Key('monitor-recovered-by-watchdog-badge');
  // REQ-PIPELINE-123 AC-006: the patch integration link / status chip under
  // the recovered badge of a node whose proven repair the server acted on.
  static const integrationLinkKey = Key('monitor-integration-link');
  // REQ-PIPELINE-135 AC-004: the callee ending a `pipeline` node captured.
  static const capturedEndingKey = Key('monitor-captured-ending');
  // REQ-UI-064 AC-003: the "Mock"/"Real" badge next to the run selector,
  // reflecting the binding profile the selected run was actually triggered
  // with (server truth, never the pipeline's declared default).
  static const bindingProfileBadgeKey = Key('monitor-binding-profile-badge');
  // REQ-PIPELINE-107 AC-006: the audit progress / outcome badge in the run
  // header, present only for a run launched with an audit.
  static const runAuditBadgeKey = Key('monitor-run-audit-badge');
  // REQ-UI-138: opens the audit of this pipeline.
  static const pipelineAuditKey = Key('monitor-pipeline-audit');
  // REQ-UI-078 AC-003: the watchdog diagnosis/action note rendered inside an
  // incident row whose failure carries a genuine recovery attempt.
  static Key incidentWatchdogNoteKey(int incidentId) =>
      Key('monitor-incident-watchdog-note-$incidentId');
  // REQ-UI-115 AC-003: the not-attempted reason note rendered inside an
  // incident row whose failure an enabled Agent Watchdog did not attempt.
  static Key incidentWatchdogNotAttemptedKey(int incidentId) =>
      Key('monitor-incident-watchdog-not-attempted-$incidentId');

  @override
  State<PipelineMonitorScreen> createState() => _PipelineMonitorScreenState();
}

class _PipelineMonitorScreenState extends State<PipelineMonitorScreen> {
  PipelineMonitorController? _controller;
  PipelineMonitorApiService? _service;
  ChatIndicatorController? _chatIndicator;
  String? _currentUserId;

  // REQ-UI-083 task-06 (AC-003): the shell's bottom-panel host and this
  // screen's own page id within it, resolved once in
  // [_registerBottomPanelContent]. Null when this screen was constructed
  // outside the workbench shell (no [WorkbenchBottomPanelController]
  // ancestor to register into -- e.g. a standalone widget test), in which
  // case the output stream is simply never offered.
  WorkbenchBottomPanelController? _bottomPanelController;
  String? _bottomPanelPageId;

  // REQ-UI-099 bug-007: the shell's page controller, resolved once in
  // [_registerNodeSync] so this page's persisted `nodeId` follows the
  // node selection. Null outside the workbench shell.
  WorkbenchPageController? _pageController;

  // REQ-UI-134: null outside the app, where no helper is offered.
  RunFixSessions? _runFixSessions;

  // The failed run the server was last asked about.
  String? _runFixCheckedRunId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _initController());
  }

  void _initController() {
    if (!mounted) {
      return;
    }
    final authController = context.read<AuthController>();
    _currentUserId = authController.userId;

    final service = widget.monitorService ??
        context.read<MonitorServiceFactory>()(
          widget.project.id,
          widget.pipeline.id,
        );
    _service = service;

    final chatIndicator = ChatIndicatorController(
      service: service,
      currentUserId: _currentUserId,
    );
    _chatIndicator = chatIndicator;
    chatIndicator.addListener(_onControllerUpdate);
    // REQ-UI-091 AC 4: the bottom panel's Threads pane count tracks
    // `_chatIndicator.threads.length`, so a change there (e.g. the run's
    // thread list finishing its load) must re-register the panes too.
    chatIndicator.addListener(_updateBottomPanelContent);

    final controller = PipelineMonitorController(
      service: service,
      projectId: widget.project.id,
      projectName: widget.project.name,
      pipelineId: widget.pipeline.id,
      initialRunId: widget.initialRunId,
      initialNodeId: widget.initialNodeId,
    );
    setState(() => _controller = controller);
    controller.addListener(_onControllerUpdate);
    controller.addListener(_onRunChanged);
    _registerRunFix(controller);
    controller.initialize();
    _registerBottomPanelContent();
    _registerNodeSync();
  }

  void _registerRunFix(PipelineMonitorController controller) {
    try {
      _runFixSessions = context.read<RunFixSessions>();
    } on ProviderNotFoundException {
      return;
    }
    controller.addListener(_checkRunFixAvailability);
  }

  // REQ-UI-134: asks the server for the failed-run helper only once a failed
  // run is on screen.
  void _checkRunFixAvailability() {
    final controller = _controller;
    final runId = controller?.selectedRun?.id;
    if (controller == null ||
        !controller.hasFailedRun ||
        runId == _runFixCheckedRunId) {
      return;
    }
    _runFixCheckedRunId = runId;
    unawaited(_runFixSessions?.refreshAvailability(widget.project.id));
  }

  // On a phone the inspector is a page above this one; it goes first, so that
  // the shell closes this page and not the inspector when it opens the run.
  void _openOtherRun(Pipeline pipeline, String runId) {
    if (!mounted) return;
    final ownRoute = ModalRoute.of(context);
    Navigator.of(context).popUntil((route) => route == ownRoute);
    final pages = _pageController;
    if (pages != null) {
      openRunMonitorPage(pages, pipeline: pipeline, runId: runId);
    }
  }

  Widget _inRunFixScope(Widget child) {
    final sessions = _runFixSessions;
    final controller = _controller;
    return sessions == null || controller == null
        ? child
        : RunFixScope(
            sessions: sessions,
            controller: controller,
            project: widget.project,
            pipeline: widget.pipeline,
            onOpenRun: _openOtherRun,
            child: child,
          );
  }

  // REQ-UI-129 AC-002/AC-003: the chat icon and the toggle-threads shortcut
  // open the run's thread list. With the shell's bottom panel on screen that
  // is its All threads pane, which the shell expands when collapsed; at
  // compact width, where the shell has no bottom panel, it is the same list
  // pushed as a full-screen page. Open-only: collapsing stays with the
  // panel's own collapse control.
  void _openRunThreads() {
    final panelController = _bottomPanelController;
    final pageId = _bottomPanelPageId;
    if (panelController != null && pageId != null && !context.isCompact) {
      panelController.requestOpenPane(pageId, RunThreadsPane.paneId);
      return;
    }
    _pushRunThreadsPage();
  }

  void _pushRunThreadsPage() {
    final controller = _controller;
    final service = _service;
    final chatIndicator = _chatIndicator;
    if (controller == null || service == null || chatIndicator == null) {
      return;
    }
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => RunThreadsPage(
            controller: controller,
            indicatorController: chatIndicator,
            project: widget.project,
            monitorService: service,
            currentUserId: _currentUserId,
          ),
        ),
      ),
    );
  }

  // REQ-UI-083 task-06 (AC-003): registers the selected node's streamed
  // output into the shell's `WorkbenchBottomPanelController`, keyed by this
  // screen's own page id, so `WorkbenchBottomPanel` renders it while this
  // page is shown. The page id is derived the same way `WorkbenchPage.idFor`
  // derives it for a `runMonitor` page -- `widget.initialRunId` is the run
  // this screen was opened for (the page body builder never constructs this
  // screen without one; see `WorkbenchPageBodyBuilder._buildRunMonitor`).
  //
  // A screen constructed outside the workbench shell (unit tests that mount
  // `PipelineMonitorScreen` directly) has no `WorkbenchBottomPanelController`
  // ancestor to register into -- caught below and treated as "no bottom
  // panel exists here", not a crash, mirroring the feature-detection style
  // already used for optional service capabilities elsewhere in this screen.
  void _registerBottomPanelContent() {
    final controller = _controller;
    if (controller == null) {
      return;
    }
    final WorkbenchBottomPanelController panelController;
    try {
      panelController = context.read<WorkbenchBottomPanelController>();
    } on ProviderNotFoundException {
      return;
    }
    _bottomPanelController = panelController;
    _bottomPanelPageId = WorkbenchPage.idFor(
      kind: WorkbenchPageKind.runMonitor,
      runId: widget.initialRunId,
    );
    controller.addListener(_updateBottomPanelContent);
    _updateBottomPanelContent();
  }

  // REQ-UI-099 bug-007: a page reopens on its persisted `nodeId`
  // alone. Writing every selection change back to the page is what lets a
  // relaunch restore the selection the page was left with. Outside the
  // workbench shell there is no page to write to.
  void _registerNodeSync() {
    final controller = _controller;
    if (controller == null) {
      return;
    }
    try {
      _pageController = context.read<WorkbenchPageController>();
    } on ProviderNotFoundException {
      return;
    }
    controller.addListener(_syncNodeId);
    _pageController!.addListener(_consumePendingThread);
    controller.addListener(_consumePendingThread);
  }

  // REQ-UI-096 AC3: a Needs-you entry point leaves a pending answer for this
  // page (`openRunToAnswer`) before opening it. It is consumed
  // only once the run is loaded -- selecting a run clears any answer request
  // -- and re-checked on every page-controller change, so re-activating an
  // already-open page from a Needs-you row lands answer-focused again.
  //
  // REQ-BUG-026: a run-level thread row of the Threads destination leaves a
  // pending request for the run's notes the same way (`openRunThread`).
  void _consumePendingThread() {
    final pageController = _pageController;
    final controller = _controller;
    if (pageController == null ||
        controller == null ||
        controller.loadState != MonitorLoadState.ready) {
      return;
    }
    final nodeId = pageController.consumeAnswer(_pageId);
    if (nodeId != null) {
      unawaited(_showThreadOfOwnRun(controller, nodeId));
    }
    if (pageController.consumeRunNotes(_pageId)) {
      // Not from here: this runs inside a controller notification, which may
      // arrive during a build.
      WidgetsBinding.instance.addPostFrameCallback((_) => _openRunNotes());
    }
  }

  // The request is for the run this page was opened for; the user may have
  // switched the run selector to another one since.
  Future<void> _showThreadOfOwnRun(
    PipelineMonitorController controller,
    String nodeId,
  ) async {
    final ownRun = controller.runs
        .where((run) => run.id == widget.initialRunId)
        .firstOrNull;
    if (ownRun != null && ownRun.id != controller.selectedRun?.id) {
      await controller.selectRun(ownRun);
      if (!mounted) return;
    }
    controller.requestAnswer(nodeId);
  }

  void _openRunNotes() {
    final runId = widget.initialRunId;
    final service = _service;
    if (!mounted || runId == null || service == null) {
      return;
    }
    for (final thread in _chatIndicator?.threads ?? const <ChatThread>[]) {
      if (thread.isRunLevel) _chatIndicator!.markThreadRead(thread.threadKey);
    }
    unawaited(
      showRunNotes(
        context,
        runId: runId,
        monitorService: service,
        currentUserId: _currentUserId,
      ),
    );
  }

  void _syncNodeId() {
    final pageController = _pageController;
    final controller = _controller;
    // Only a settled monitor's selection is the user's: while loading, the
    // selection is still empty and must not overwrite the persisted node
    // that `initialize` is about to restore.
    if (pageController == null ||
        controller == null ||
        controller.loadState != MonitorLoadState.ready) {
      return;
    }
    pageController.setNodeId(_pageId, controller.selectedNodeId);
  }

  // Re-registers the bottom-panel content whenever the controller notifies
  // (run switch, incident/thread counts changing) so the pane badges stay
  // current.
  //
  // REQ-UI-096 AC5: every pane is run-scoped -- Run log, All incidents, All
  // threads, Tokens follow `controller.selectedRun` and never the selected
  // node, whose output, incidents and thread live in the inspector.
  // Registration therefore needs a run only, and the run-scope panes are
  // named apart from the inspector's tabs. Run log leads: it is the pane the
  // panel opens on, and it renders from the snapshot already held, with no
  // fetch of its own.
  void _updateBottomPanelContent() {
    final panelController = _bottomPanelController;
    final pageId = _bottomPanelPageId;
    final controller = _controller;
    final service = _service;
    if (panelController == null || pageId == null || controller == null || service == null) {
      return;
    }
    final run = controller.selectedRun;
    if (run == null) {
      panelController.unregister(pageId);
      return;
    }
    final runId = run.id;
    final incidentsCount = controller.incidents.length;
    final threadsCount = _chatIndicator?.threads.length ?? 0;
    panelController.register(
      pageId,
      title: 'Run ${run.displayLabel}',
      // Registered as the run opens: the panel keeps whatever collapsed or
      // expanded state the user left it in rather than opening over the
      // canvas and inspector (the reply composer's home).
      expandOnFirstRegistration: false,
      panes: [
        WorkbenchBottomPanelPane(
          id: 'run-log',
          label: 'Run log',
          builder: (context) => RunLogPane(controller: controller),
        ),
        WorkbenchBottomPanelPane(
          id: 'incidents',
          label: 'All incidents',
          count: incidentsCount,
          builder: (context) => RunIncidentsPane(controller: controller),
        ),
        WorkbenchBottomPanelPane(
          id: RunThreadsPane.paneId,
          label: 'All threads',
          count: threadsCount,
          builder: (context) => RunThreadsPane(
            run: run,
            project: widget.project,
            monitorService: service,
            indicatorController: _chatIndicator!,
            currentUserId: _currentUserId,
            dag: controller.dag,
            onAnswer: controller.requestAnswer,
            variableScope:
                controller.isInSubPipeline ? controller.activeScope : null,
          ),
        ),
        // REQ-PIPELINE-107 AC-006: only a run launched with an audit has
        // findings to list.
        if (controller.runAudit != null)
          WorkbenchBottomPanelPane(
            id: 'audit-findings',
            label: 'Audit findings',
            count: controller.runAudit!.findingCount,
            builder: (context) => AuditFindingsPane(
              controller: controller,
              project: widget.project,
              service: service,
            ),
          ),
        // REQ-PIPELINE-109: only a run some patched finding rests on.
        if (controller.runAuditPatches.isNotEmpty)
          WorkbenchBottomPanelPane(
            id: AuditPatchesPane.paneId,
            label: 'Audit patches',
            count: controller.runAuditPatches.length,
            builder: (context) => AuditPatchesPane(
              controller: controller,
              service: service,
              pipelineName: widget.pipeline.name,
              onOpenRun: runOpenerOf(context),
            ),
          ),
        WorkbenchBottomPanelPane(
          id: 'tokens',
          label: 'Tokens',
          builder: (context) => TokensPane(
            key: ValueKey('monitor-tokens-$runId'),
            service: service,
            runId: runId,
            refreshOn: controller,
            completedNodeCount: () => (controller.dag?.nodes ?? const <DagNode>[])
                .where((n) => n.state == DagNodeState.completed)
                .length,
          ),
        ),
      ],
    );
  }

  void _onRunChanged() {
    final runId = _controller?.selectedRun?.id;
    if (runId != null) {
      _chatIndicator?.loadForRun(runId);
    }
  }

  void _onControllerUpdate() {
    if (mounted) {
      setState(() {});
    }
  }

  // REQ-PLATFORM-018 AC-003: show the test-cases affordance for pipelines in
  // a state where testing is meaningful (registered or paused).
  bool _isTestable(String status) {
    return status == 'registered' || status == 'paused';
  }

  // REQ-UI-092: opens the pipeline's editor page with the Test cases tab
  // active -- the standalone `TestRunnerDialog` entry point this monitor
  // screen used to open directly (REQ-PLATFORM-018) is superseded by the
  // in-editor Test cases tab; this button and shortcut now route there
  // instead of duplicating the execution surface.
  void _openEditorTestCases(BuildContext context) {
    final pageController = context.read<WorkbenchPageController>();
    pageController.requestEditorTabIndex(
      widget.pipeline.id,
      EditorRightPanel.testCasesTabIndex,
    );
    pageController.open(
      WorkbenchPage(
        id: WorkbenchPage.idFor(
          kind: WorkbenchPageKind.pipelineEditor,
          pipelineId: widget.pipeline.id,
        ),
        kind: WorkbenchPageKind.pipelineEditor,
        title: widget.pipeline.name,
        pipelineId: widget.pipeline.id,
      ),
    );
  }

  // REQ-UI-082: this page's own stable id -- mirrors the same derivation
  // `WorkbenchPageBodyBuilder._buildRunMonitor`/
  // `_registerBottomPanelContent` above already use for a `runMonitor` page.
  String get _pageId => WorkbenchPage.idFor(
        kind: WorkbenchPageKind.runMonitor,
        runId: widget.initialRunId,
      );

  // REQ-UI-085 AC-003: every monitor toolbar action, keyed by the ids
  // `AppShortcuts` catalogues for the `Run monitor` surface. F5/Shift+F5
  // reuse the exact dialogs the Run/Restart and Stop buttons open
  // (`MonitorRunControls.openLauncher`/`confirmAndStop`), not a second
  // code path.
  Map<String, VoidCallback?> _shortcutActions(BuildContext context) {
    final controller = _controller;
    if (controller == null) return const {};
    return <String, VoidCallback?>{
      AppShortcuts.monitor.editPipeline.id: () =>
          context.read<WorkbenchPageController>().open(
                WorkbenchPage(
                  id: WorkbenchPage.idFor(
                    kind: WorkbenchPageKind.pipelineEditor,
                    pipelineId: widget.pipeline.id,
                  ),
                  kind: WorkbenchPageKind.pipelineEditor,
                  title: widget.pipeline.name,
                  pipelineId: widget.pipeline.id,
                ),
              ),
      AppShortcuts.monitor.runTestCases.id: _isTestable(widget.pipeline.status)
          ? () => _openEditorTestCases(context)
          : null,
      AppShortcuts.monitor.toggleRenderer.id: () {
        final flags = context.read<FeatureFlags>();
        flags.useCanvasRenderer = !flags.useCanvasRenderer;
      },
      AppShortcuts.monitor.toggleThreads.id: _openRunThreads,
      AppShortcuts.monitor.startRun.id:
          MonitorRunControls.canLaunch(controller, widget.pipeline)
          ? () => MonitorRunControls.openLauncher(
                context,
                project: widget.project,
                pipeline: widget.pipeline,
              )
          : null,
      AppShortcuts.monitor.stopRun.id: controller.canStopRun
          ? () => unawaited(MonitorRunControls.confirmAndStop(context, controller))
          : null,
    };
  }

  // REQ-UI-085: cached by `build()` (via `syncSurfaceShortcuts`'s return
  // value) so `dispose()` can release this instance's shortcut
  // registrations without reading `context` mid-teardown.
  ShortcutActionRegistry? _shortcutRegistry;

  @override
  void dispose() {
    final panelController = _bottomPanelController;
    final pageId = _bottomPanelPageId;
    if (panelController != null && pageId != null) {
      panelController.unregister(pageId);
    }
    _shortcutRegistry?.deactivate(this);
    _controller?.removeListener(_updateBottomPanelContent);
    _controller?.removeListener(_checkRunFixAvailability);
    _controller?.removeListener(_syncNodeId);
    _controller?.removeListener(_consumePendingThread);
    _pageController?.removeListener(_consumePendingThread);
    _controller?.removeListener(_onControllerUpdate);
    _controller?.removeListener(_onRunChanged);
    _controller?.dispose();
    _chatIndicator?.removeListener(_onControllerUpdate);
    _chatIndicator?.removeListener(_updateBottomPanelContent);
    _chatIndicator?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    _shortcutRegistry = syncSurfaceShortcuts(
      context: context,
      owner: this,
      pageId: _pageId,
      buildActions: () => _shortcutActions(context),
    );

    final unreadCount = _chatIndicator?.unreadThreadCount ?? 0;

    // REQ-UI-091 AC 3: this page body no longer carries its own `AppBar` --
    // the breadcrumb above it already names the page, and the actions this
    // AppBar used to hold now render inside the run header
    // (`MonitorRunHeader.actionsSlot`), never through a pushed route, so no
    // automatic back arrow is introduced.
    // REQ-UI-088 AC-001: the OS window title tracks the open project.
    return ProjectTitleScope(
      controller: readWindowTitleController(context),
      projectName: widget.project.name,
      child: Scaffold(
        body: controller == null
            ? const Center(
                key: PipelineMonitorScreen.loadingKey,
                child: CircularProgressIndicator(),
              )
            : MonitorCockpitBody(
                controller: controller,
                service: _service,
                workspacePath: widget.project.workspacePath,
                projectId: widget.project.id,
                chatUnreadByNode: _buildNodeUnreadMap(),
                controlsSlot: MonitorRunControls(
                  controller: controller,
                  project: widget.project,
                  pipeline: widget.pipeline,
                  overflowActions: _overflowActions(context),
                ),
                actionsSlot: _buildActionsSlot(context, unreadCount),
                runFixScope: _inRunFixScope,
              ),
      ),
    );
  }

  // REQ-UI-091 AC 3: the actions relocated from the former screen-level
  // `AppBar` -- Open in editor and Run test cases as labelled buttons (the
  // AC wording), the renderer toggle and the chat icon unchanged. Keeps the
  // original keys (`testRunnerButtonKey`, `rendererToggleKey`, `chatIconKey`)
  // so existing tests and shortcuts keep resolving.
  Widget? _buildActionsSlot(BuildContext context, int unreadCount) {
    if (_controller == null) {
      return null;
    }
    // REQ-UI-100 AC-004: at compact width Open in editor, Run test cases and
    // the renderer toggle live in the run controls' overflow menu
    // ([_overflowActions]); only the chat icon stays on the header row.
    final chatIcon = Stack(
      alignment: Alignment.center,
      children: [
        IconButton(
          key: PipelineMonitorScreen.chatIconKey,
          icon: const Icon(Icons.chat_bubble_outline),
          tooltip: AppTooltips.monitor.chatThreads,
          onPressed: _openRunThreads,
        ),
        if (unreadCount > 0)
          Positioned(
            top: 6,
            right: 6,
            child: _ChatUnreadBadge(count: unreadCount),
          ),
      ],
    );
    if (context.isCompact) {
      return chatIcon;
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: AppTooltips.monitor.editPipeline,
          child: TextButton.icon(
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: const Text('Open in editor'),
            onPressed: () =>
                context.read<WorkbenchPageController>().open(
                  WorkbenchPage(
                    id: WorkbenchPage.idFor(
                      kind: WorkbenchPageKind.pipelineEditor,
                      pipelineId: widget.pipeline.id,
                    ),
                    kind: WorkbenchPageKind.pipelineEditor,
                    title: widget.pipeline.name,
                    pipelineId: widget.pipeline.id,
                  ),
                ),
          ),
        ),
        // REQ-PLATFORM-018 AC-003 / REQ-UI-092: test-cases button visible when
        // the pipeline is in registered or paused state. It routes to the
        // editor's Test cases tab -- the standalone `TestRunnerDialog` this
        // used to open is removed rather than kept as a second, divergent
        // execution surface, matching the keyboard shortcut's own target.
        if (_isTestable(widget.pipeline.status))
          Tooltip(
            message: AppTooltips.monitor.runTestCases,
            child: OutlinedButton.icon(
              key: PipelineMonitorScreen.testRunnerButtonKey,
              icon: const Icon(Icons.science_outlined, size: 18),
              label: const Text('Run test cases'),
              onPressed: () => _openEditorTestCases(context),
            ),
          ),
        if (_service is MonitorPipelineAuditSource)
          IconButton(
            key: PipelineMonitorScreen.pipelineAuditKey,
            icon: const Icon(Icons.analytics_outlined),
            tooltip: AppTooltips.monitor.pipelineAudit,
            onPressed: () => unawaited(_openPipelineAudit()),
          ),
        _RendererToggle(key: PipelineMonitorScreen.rendererToggleKey),
        // REQ-UI-040 / REQ-UI-083 task-09: chat icon with unread thread
        // count badge -- also the thread dock's own collapse/expand toggle.
        chatIcon,
      ],
    );
  }

  // REQ-UI-138: a deep audit may have been approved there, so the graph's
  // verdict badges are read again on the way back.
  Future<void> _openPipelineAudit() async {
    await openPipelineAudit(context, _service, pipeline: widget.pipeline);
    if (mounted) await _controller?.refreshDeepVerdicts();
  }

  // REQ-UI-100 AC-004: the secondary header actions as data, listed in the
  // compact run-controls overflow menu.
  List<MonitorOverflowAction> _overflowActions(BuildContext context) {
    final flags = context.watch<FeatureFlags>();
    final isCanvas = flags.useCanvasRenderer;
    return [
      MonitorOverflowAction(
        id: 'edit',
        label: 'Open in editor',
        icon: Icons.edit_outlined,
        onPressed: () => context.read<WorkbenchPageController>().open(
          WorkbenchPage(
            id: WorkbenchPage.idFor(
              kind: WorkbenchPageKind.pipelineEditor,
              pipelineId: widget.pipeline.id,
            ),
            kind: WorkbenchPageKind.pipelineEditor,
            title: widget.pipeline.name,
            pipelineId: widget.pipeline.id,
          ),
        ),
      ),
      if (_isTestable(widget.pipeline.status))
        MonitorOverflowAction(
          id: 'test-cases',
          label: 'Run test cases',
          icon: Icons.science_outlined,
          onPressed: () => _openEditorTestCases(context),
        ),
      if (_service is MonitorPipelineAuditSource)
        MonitorOverflowAction(
          id: 'pipeline-audit',
          label: 'Pipeline audit',
          icon: Icons.analytics_outlined,
          onPressed: () => unawaited(_openPipelineAudit()),
        ),
      MonitorOverflowAction(
        id: 'renderer',
        label: isCanvas ? 'Switch to list view' : 'Switch to canvas view',
        icon: isCanvas ? Icons.grid_view : Icons.account_tree_outlined,
        onPressed: () => flags.useCanvasRenderer = !isCanvas,
      ),
    ];
  }

  // Builds a nodeId → hasUnread map for canvas badge rendering (AC-001).
  Map<String, bool> _buildNodeUnreadMap() {
    final indicator = _chatIndicator;
    if (indicator == null) return const {};
    final result = <String, bool>{};
    for (final t in indicator.threads) {
      if (t.kind == 'node' && t.nodeId != null && t.unreadCount > 0) {
        result[t.nodeId!] = true;
      }
    }
    return result;
  }
}

// Toggles [FeatureFlags.useCanvasRenderer] at runtime (AC-005).
class _RendererToggle extends StatelessWidget {
  const _RendererToggle({super.key});

  @override
  Widget build(BuildContext context) {
    final flags = context.watch<FeatureFlags>();
    final isCanvas = flags.useCanvasRenderer;

    return IconButton(
      icon: Icon(isCanvas ? Icons.grid_view : Icons.account_tree_outlined),
      tooltip: isCanvas
          ? AppTooltips.monitor.switchToListRenderer
          : AppTooltips.monitor.switchToCanvasRenderer,
      onPressed: () => flags.useCanvasRenderer = !isCanvas,
    );
  }
}

// REQ-UI-040: small numeric badge overlaid on the chat icon in the AppBar.
class _ChatUnreadBadge extends StatelessWidget {
  const _ChatUnreadBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: PipelineMonitorScreen.chatUnreadBadgeKey,
      constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
      decoration: BoxDecoration(
        color: scheme.error,
        borderRadius: AppRadius.cardRadius,
      ),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxs),
      alignment: Alignment.center,
      child: Text(
        count > 9 ? '9+' : '$count',
        style: TextStyle(
          color: scheme.onError,
          fontSize: AppTypeScale.caption.fontSize,
          fontWeight: FontWeight.w700,
          height: 1,
        ),
      ),
    );
  }
}
