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

import '../endpoints/run_action_gate.dart';
import '../copy/status_labels.dart';
import '../editor/editor_dag_canvas.dart';
import '../editor/editor_right_panel.dart';
import '../editor/editor_skeleton.dart';
import '../editor/fix_helper_api_service.dart';
import '../editor/fix_helper_controller.dart';
import '../editor/fix_helper_panel.dart';
import '../editor/fix_helper_preferences.dart';
import '../editor/fix_helper_requests.dart';
import '../editor/pipeline_editor_api_service.dart';
import '../monitor/node_history/node_history_screen.dart';
import '../monitor/pipeline_audit/pipeline_audit_screen.dart';
import '../monitor/pipeline_monitor_api_service.dart';
import '../editor/pipeline_editor_controller.dart';
import '../editor/pipeline_yaml_editor_widget.dart';
import '../editor/reference_suggestions.dart';
import '../editor/review_finding_line_resolver.dart';
import '../editor/review_findings_panel.dart';
import '../editor/workspace_file_browser_dialog.dart';
import '../models/dag_snapshot.dart';
import '../models/editor_pipeline.dart';
import '../models/fix_helper.dart';
import '../models/node_replay.dart';
import '../models/pipeline.dart';
import '../models/project.dart';
import '../models/review_report.dart';
import '../models/stub_run_report.dart';
import '../pipelines/pipeline_overview_controller.dart';
import '../shell/resizable_splitter.dart';
import '../shell/workbench_bottom_panel_controller.dart';
import '../shell/workbench_preferences.dart';
import '../shortcuts/app_shortcuts.dart';
import '../shortcuts/shortcut_action_registry.dart';
import '../shell/workbench_page.dart';
import '../shell/workbench_page_controller.dart';
import '../theme/app_icons.dart';
import '../theme/app_tokens.dart';
import '../tooltips/app_tooltips.dart';
import '../widgets/error_notice.dart';
import '../widgets/relative_time.dart';
import '../window/window_title.dart';
import 'pipeline_launcher_screen.dart';

// Modes the editor can be in.
enum _EditorView { canvas, yaml }

/// Which of the toolbar's Save/Run actions is the single primary
/// (`FilledButton`) action -- the other renders as a secondary
/// (`OutlinedButton`). See [_primaryActionFor].
enum _EditorPrimaryAction { save, run }

/// REQ-UI-102 AC-3: pure rule deciding the toolbar's single primary action.
///
/// - Read-only: Run is always primary -- there is nothing to save, and the
///   read-only banner's Copy to workspace is the page's real call to
///   action.
/// - Clean (not dirty): Run is primary -- nothing to save yet.
/// - Dirty and writable: Save is primary -- the next meaningful step is to
///   persist the edit before running it.
_EditorPrimaryAction _primaryActionFor({
  required bool dirty,
  required bool readOnly,
}) {
  if (!readOnly && dirty) return _EditorPrimaryAction.save;
  return _EditorPrimaryAction.run;
}

// Pipeline editor screen with dual-view (visual canvas / YAML editor)
// and a property panel for selected nodes (AC-001 through AC-008).
class PipelineEditorScreen extends StatefulWidget {
  const PipelineEditorScreen({
    super.key,
    required this.project,
    this.pipelineConfig,
    this.pipeline,
    this.editorService,
    this.overviewController,
    this.onDirtyChanged,
    this.onSaveHandlerChanged,
  });

  final Project project;
  final String? pipelineConfig;
  // REQ-UI-031 AC-002: the registered [Pipeline] forwarded by the caller (the
  // overview tile or the monitor's Edit affordance). Carries the
  // server-authoritative `pipeline.id` that `trigger_pipeline` /
  // `pipeline.scan_hitl` expect — distinct from the YAML's local
  // `pipeline.id` field, which the registry does not key on. Null for new
  // pipelines that have not been persisted yet (the Run button stays disabled
  // in that case via [_runDisabledReason]).
  final Pipeline? pipeline;
  final PipelineEditorApiService? editorService;
  // REQ-UI-031 AC-003: the editor reads live running-state from the overview
  // screen's controller when reached from that screen. When null, the Run
  // button is enabled regardless of running-state (the editor has no live
  // signal of its own); the caller is responsible for passing the controller
  // when running-state should gate the button.
  final PipelineOverviewController? overviewController;

  // REQ-UI-082: reports [PipelineEditorController.dirty] transitions, so the
  // workbench can mark the page and ask before it is left without inferring
  // unsaved state itself. An optional callback rather than a provider lookup
  // keeps this screen constructible standalone.
  final ValueChanged<bool>? onDirtyChanged;

  // REQ-UI-082 (DEV-009): registers this screen's save action with the
  // workbench, so the question asked on leaving can save without holding a
  // reference to `PipelineEditorController` -- called once with a handler in
  // `initState` and again with `null` in `dispose`.
  final ValueChanged<Future<bool> Function()?>? onSaveHandlerChanged;

  static const toggleKey = Key('editor-view-toggle');
  static const saveButtonKey = Key('editor-save-button');
  static const addNodeButtonKey = Key('editor-add-node-button');
  static const runButtonKey = Key('editor-run-button');
  static const saveAndRunDialogKey = Key('editor-save-and-run-dialog');
  static const saveAndRunCancelKey = Key('editor-save-and-run-cancel');
  static const saveAndRunConfirmKey = Key('editor-save-and-run-confirm');
  static const canvasViewKey = Key('editor-canvas-view');
  static const yamlViewKey = Key('editor-yaml-view');
  static const parseErrorKey = Key('editor-parse-error');
  static const settingsButtonKey = Key('editor-settings-button');
  static const auditActionKey = Key('editor-pipeline-audit-button');
  static const autoStartSwitchKey = Key('editor-auto-start-switch');
  // REQ-UI-048 AC-004: toolbar undo/redo buttons.
  static const undoButtonKey = Key('editor-undo-button');
  static const redoButtonKey = Key('editor-redo-button');
  // REQ-UI-056 AC-001/AC-002/AC-003: active-run indicator in the toolbar.
  static const activeRunIndicatorKey = Key('editor-active-run-indicator');
  // REQ-UI-056 AC-003: picker dialog listing multiple active runs.
  static const activeRunPickerKey = Key('editor-active-run-picker');
  // REQ-UI-016 AC-003: inline cycle-rejection banner (matches the YAML
  // editor's error styling; tap to dismiss).
  static const linkErrorBannerKey = Key('editor-link-error-banner');
  // REQ-UI-023 AC-004: inline save-rejection banner shown when a save() is
  // blocked because a script node's outputs block violates the cross-node
  // schema invariants (dangling downstream reference, duplicate name,
  // reserved-word in the wrong mode).
  static const saveValidationErrorBannerKey =
      Key('editor-save-validation-error-banner');
  // bug-011: inline banner shown when a save() attempt is rejected by the
  // server (e.g. a schema-validation error) or, before this fix existed, an
  // `initialize()` failure would otherwise leave no way back into the
  // editor. Dismissible so a rejected save never wedges the editor screen.
  static const saveErrorBannerKey = Key('editor-save-error-banner');
  // REQ-PIPELINE-071 AC-011 (UI surface): on-demand stub run action, its
  // result dialog, and the implicit-trigger warning banner.
  static const stubRunButtonKey = Key('editor-stub-run-button');
  static const stubRunResultDialogKey = Key('editor-stub-run-result-dialog');
  static const stubRunWarningBannerKey =
      Key('editor-stub-run-warning-banner');
  // REQ-UI-079: actionable banner offered when a save is refused because the
  // pipeline belongs to a first-party pack, plus the overwrite-confirmation
  // dialog it can lead to.
  static const firstPartyCopyBannerKey = Key('editor-first-party-copy-banner');
  // REQ-UI-102 AC-1: banner shown whenever the controller reports a
  // read-only document (the server's `read_only` field). Takes precedence
  // over [firstPartyCopyBannerKey], which stays only as a fallback for a
  // server predating that field.
  static const readOnlyBannerKey = Key('editor-read-only-banner');
  // REQ-UI-104: "Ask AI helper" entry points.
  static const askHelperSchemaKey = Key('editor-ask-helper-schema');
  static const askHelperReadOnlyKey = Key('editor-ask-helper-read-only');
  static const copyIntoWorkspaceButtonKey =
      Key('editor-copy-into-workspace-button');
  static const copyOfferDismissKey = Key('editor-copy-offer-dismiss');
  // REQ-UI-107: one entry per file the combined overwrite dialog lists.
  static Key overwriteTargetPathKey(String path) =>
      ValueKey('pipeline-editor-overwrite-target-$path');
  static const overwriteConfirmDialogKey =
      Key('editor-overwrite-confirm-dialog');
  static const overwriteConfirmKey = Key('editor-overwrite-confirm');
  static const overwriteCancelKey = Key('editor-overwrite-cancel');
  // REQ-UI-084 task-09: drag handle immediately left of the inspector.
  static const inspectorSplitterKey = Key('editor-inspector-splitter');

  @override
  State<PipelineEditorScreen> createState() => _PipelineEditorScreenState();
}

class _PipelineEditorScreenState extends State<PipelineEditorScreen> {
  late PipelineEditorController _controller;
  late PipelineEditorApiService _service;
  _EditorView _view = _EditorView.canvas;

  // Local mirror of [_controller.selectedNodeId]. The controller is the source
  // of truth (REQ-PIPELINE-013 AC-003' triggers the reviewer on focus loss);
  // the screen reads through the controller and uses [setSelectedNode] to
  // mutate so the controller can fire review on every change.
  String? get _selectedNodeId => _controller.selectedNodeId;

  // REQ-UI-082: mirrors the last value reported to [PipelineEditorScreen.
  // onDirtyChanged] so that callback only fires on an actual transition,
  // matching WorkbenchPageController.markDirty's own no-op-when-unchanged
  // contract.
  bool _lastReportedDirty = false;

  // REQ-UI-084 task-09: the inspector's resizable width, persisted per
  // project through the same `WorkbenchPreferences` blob the shell's own
  // regions and the monitor's thread dock already use -- not a second
  // preferences store. `null` until loaded (or when this screen is mounted
  // standalone, outside the workbench shell) means "use the widget default".
  static const double _inspectorMinWidth = 240;
  static const double _inspectorMaxWidth = 560;
  double _inspectorWidth = 320;
  WorkbenchPreferences? _inspectorPreferences;

  // REQ-UI-084 task-10: drives PipelineYamlEditorWidget's jump-to-line from
  // either view -- a jump-to-node tap in the (canvas-view-mounted) findings
  // panel still needs to pre-seed the YAML view's target line so switching
  // views later lands on the right line, and a jump while already in the
  // YAML view scrolls immediately.
  final ValueNotifier<int?> _yamlJumpToLine = ValueNotifier<int?>(null);

  WorkbenchBottomPanelController? _bottomPanelController;
  String? _bottomPanelPageId;

  // REQ-UI-104: the AI fix helper. Offered only when the server has the
  // `editor-fix-helper` pipeline registered and the user has not switched the
  // setting off; otherwise no entry point renders and every editor flow is
  // untouched (AC-005). A screen mounted without a [FixHelperApiService]
  // provider has no helper.
  FixHelperApiService? _fixHelperService;
  String? _helperPipelineId;
  bool _helperEnabled = true;

  bool get _helperAvailable => _helperPipelineId != null && _helperEnabled;

  @override
  void initState() {
    super.initState();
    _initController();
    unawaited(_resolveFixHelper());
    widget.onSaveHandlerChanged?.call(_handleSaveAndExit);
    unawaited(_loadInspectorWidth());
    // REQ-UI-084 task-10: deferred to a post-frame callback -- registering
    // synchronously in initState calls WorkbenchBottomPanelController.register,
    // whose notifyListeners() marks the ancestor _InheritedProviderScope as
    // needing a rebuild while this widget's own subtree is still being built,
    // throwing "setState() or markNeedsBuild() called during build". Mirrors
    // pipeline_monitor_screen.dart's identical deferral for the same reason.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _registerBottomPanelContent(),
    );
  }

  Future<void> _resolveFixHelper() async {
    final FixHelperApiService service;
    try {
      service = context.read<FixHelperApiService>();
    } on ProviderNotFoundException {
      return;
    }
    _fixHelperService = service;
    final enabled = await FixHelperPreferences().load();
    String? pipelineId;
    try {
      pipelineId = await service.findHelperPipelineId(widget.project.id);
    } catch (_) {
      pipelineId = null;
    }
    if (!mounted) return;
    setState(() {
      _helperEnabled = enabled;
      _helperPipelineId = pipelineId;
    });
    _updateBottomPanelContent();
  }

  // REQ-UI-104: runs one helper session in its dialog. Every call is an
  // explicit user action; nothing opens the helper on its own.
  Future<void> _openFixHelper(FixHelperRequest request,
      {String findingCategory = ''}) async {
    final service = _fixHelperService;
    final pipelineId = _helperPipelineId;
    if (service == null || pipelineId == null) return;
    final helper = FixHelperController(
      service: service,
      pipelineId: pipelineId,
      editor: _controller,
    );
    unawaited(helper.open(request, findingCategory: findingCategory));
    await showFixHelperPanel(context, helper);
    helper.dispose();
  }

  void _askHelperAboutSchemaError() {
    final request = fixHelperRequestForSchemaError(
      _controller.lastErrorDetails,
      pipelineConfig: _controller.pipelineConfig ?? '',
      document: _controller.yamlText,
    );
    if (request != null) unawaited(_openFixHelper(request));
  }

  void _askHelperAboutFinding(ReviewFinding finding) {
    final request = fixHelperRequestForFinding(
      finding,
      pipelineConfig: _controller.pipelineConfig ?? '',
    );
    if (request != null) {
      unawaited(_openFixHelper(request, findingCategory: finding.category));
    }
  }

  // REQ-UI-104 AC-003: the read-only pack guard. The existing one-click copy
  // runs first, from the pack's own bytes, behind the same overwrite
  // confirmation; only then does the helper open, targeting the copy. The
  // pack file is never a target.
  Future<void> _askHelperAboutReadOnlyPack() async {
    final target = _controller.workspaceCopyTargetPath;
    final baseline = _controller.baselineText;
    if (target == null || baseline == null) return;
    final message = _controller.firstPartyWriteRefusal ??
        _controller.readOnlyReason ??
        'This pipeline is read-only.';
    final refused = _controller.firstPartyWriteRefusal != null;
    final document = refused ? _controller.yamlText : baseline;
    await _copyIntoWorkspace(content: baseline);
    if (!mounted || !_controller.retargetedToWorkspaceCopy) return;
    await _openFixHelper(fixHelperRequestForReadOnlyPack(
      message: message,
      copyTargetPath: target,
      document: document,
    ));
  }

  // A feature-detect so a standalone mount (this screen's own integration
  // tests, which have no workbench shell above them) keeps the in-memory
  // default instead of throwing.
  Future<void> _loadInspectorWidth() async {
    final WorkbenchPreferences preferences;
    try {
      preferences = context.read<WorkbenchPreferences>();
    } on ProviderNotFoundException {
      return;
    }
    _inspectorPreferences = preferences;
    final state = await preferences.load(widget.project.id);
    if (!mounted) return;
    setState(() => _inspectorWidth = state.editorInspectorWidth);
  }

  // Read-modify-write against the freshest persisted state, called only in
  // onDragEnd (never per drag frame -- a shared_preferences write per
  // pointer move visibly jars the drag on the Linux desktop engine) so a
  // concurrent shell write of sidebarWidth/bottomPanelHeight is never
  // clobbered.
  Future<void> _persistInspectorWidth(double width) async {
    final preferences = _inspectorPreferences;
    if (preferences == null) return;
    await preferences.update(
      widget.project.id,
      (current) => current.copyWith(editorInspectorWidth: width),
    );
  }

  void _initController() {
    _service = widget.editorService ?? context.read<PipelineEditorApiService>();
    _controller = PipelineEditorController(
      service: _service,
      workspace: widget.project.workspacePath,
      pipelineConfig: widget.pipelineConfig,
      projectId: widget.project.id,
    );
    _controller.addListener(_onChanged);
    _controller.initialize();
  }

  void _onChanged() {
    if (_controller.dirty != _lastReportedDirty) {
      _lastReportedDirty = _controller.dirty;
      widget.onDirtyChanged?.call(_lastReportedDirty);
    }
    // REQ-UI-084 task-10: re-registers on every controller notification (not
    // only on review completion) so the bottom-panel title's finding counts
    // never go stale -- mirrors pipeline_monitor_screen.dart's own
    // `_updateBottomPanelContent` re-registration on every controller tick.
    _updateBottomPanelContent();
    if (mounted) setState(() {});
  }

  // REQ-UI-084 task-10: registers the findings panel into the shell's
  // WorkbenchBottomPanelController, keyed by this editor's own page id --
  // derived the same way WorkbenchPageBodyBuilder._buildPipelineEditor
  // derived it when it opened this page. A screen constructed outside the
  // workbench shell (this screen's own widget/integration tests) has no
  // such controller ancestor; caught below as "no bottom panel exists
  // here", matching _loadInspectorWidth's feature-detect above.
  void _registerBottomPanelContent() {
    if (!mounted) return;
    final pipelineId = widget.pipeline?.id;
    if (pipelineId == null) return;
    final WorkbenchBottomPanelController controller;
    try {
      controller = context.read<WorkbenchBottomPanelController>();
    } on ProviderNotFoundException {
      return;
    }
    _bottomPanelController = controller;
    _bottomPanelPageId = WorkbenchPage.idFor(
      kind: WorkbenchPageKind.pipelineEditor,
      pipelineId: pipelineId,
    );
    _updateBottomPanelContent();
  }

  void _updateBottomPanelContent() {
    final controller = _bottomPanelController;
    final pageId = _bottomPanelPageId;
    if (controller == null || pageId == null) return;
    final report = _controller.reviewReport;
    final title = report == null
        ? 'Review'
        : 'Review — ${report.fatalCount} fatal, '
            '${report.warningCount} warning, ${report.infoCount} info';
    // REQ-UI-091 AC 4: the bottom panel takes an ordered set of panes rather
    // than a single builder. The editor contributes exactly one -- the review
    // findings -- so the pane label stays generic and `title` above keeps
    // carrying REQ-UI-084's fatal/warning/info breakdown.
    controller.register(
      pageId,
      title: title,
      panes: [
        WorkbenchBottomPanelPane(
          id: 'review',
          label: 'Review',
          builder: (context) => ReviewFindingsPanel(
            report: report,
            inFlight: _controller.reviewInFlight,
            error: _controller.reviewError,
            onJumpToNode: _jumpToFindingNode,
            onJumpToLine: _jumpToFindingLine,
            onAskHelper: _helperAvailable ? _askHelperAboutFinding : null,
          ),
        ),
      ],
    );
  }

  // REQ-UI-084 task-10: `ReviewFinding.nodeId` is the YAML map key (e.g.
  // `build`), while the canvas and `setSelectedNode` are keyed by the
  // internal node id -- the same id -> mapKey relation the inspector's
  // Input field already builds at nodeNamesById is inverted here rather
  // than passing `nodeId` straight through, which would silently select
  // nothing. The jump targets whichever view is currently shown (per the
  // spec's recorded default: view-dependent, not a dual action), and never
  // switches the view for the user.
  void _jumpToFindingNode(ReviewFinding finding) {
    final nodeId = finding.nodeId;
    if (nodeId == null) return;
    if (_view != _EditorView.canvas) return;
    final internalId = _controller.nodes
        .where((n) => n.mapKey == nodeId)
        .map((n) => n.id)
        .firstOrNull;
    if (internalId == null) return;
    _controller.setSelectedNode(internalId);
  }

  void _jumpToFindingLine(ReviewFinding finding) {
    if (_view != _EditorView.yaml) return;
    final line = resolveFindingLine(
      yamlText: _controller.yamlText,
      nodeId: finding.nodeId,
    );
    if (line == null) return;
    _yamlJumpToLine.value = line;
  }

  // REQ-UI-085: cached by `build()` (via `syncSurfaceShortcuts`'s return
  // value) so `dispose()` can release this instance's shortcut
  // registrations without reading `context` mid-teardown.
  ShortcutActionRegistry? _shortcutRegistry;

  @override
  void dispose() {
    widget.onSaveHandlerChanged?.call(null);
    final controller = _bottomPanelController;
    final pageId = _bottomPanelPageId;
    if (controller != null && pageId != null) {
      controller.unregister(pageId);
    }
    _yamlJumpToLine.dispose();
    _shortcutRegistry?.deactivate(this);
    _controller.removeListener(_onChanged);
    _controller.dispose();
    super.dispose();
  }

  // REQ-UI-048 AC-007's original save-then-exit contract, now reached
  // through [onSaveHandlerChanged] rather than the removed PopScope guard
  // (DEV-009): awaits save(), then reports success as `!controller.dirty`.
  // A failed save leaves the controller dirty with its own error /
  // save-validation banner already visible (set by [save] itself) -- the
  // caller (askAboutUnsavedChanges) keeps the page open in that
  // case rather than surfacing a second error UI.
  Future<bool> _handleSaveAndExit() async {
    await _controller.save();
    return !_controller.dirty;
  }

  /// Save button: primary ([FilledButton]) when Save is the computed
  /// primary action, secondary ([OutlinedButton]) otherwise. Enabled logic
  /// and the save-and-run dialog trigger are unchanged from before this
  /// task -- only the button's visual weight moves.
  Widget _buildSaveButton() {
    final icon = Icon(AppIcons.save);
    // Enabled whenever there is a loaded, writable document -- NOT gated on
    // `dirty`. An explicit Save must still be reachable on a clean document
    // (e.g. REQ-UI-028 AC-005: forcing the cross-node validation pass that
    // surfaces a dangling-reference error) -- only the button's primary vs.
    // secondary *styling* (below) is dirty-dependent, not its enablement.
    final onPressed = _controller.state == null || _controller.readOnly
        ? null
        : _controller.save;
    if (_primaryActionFor(dirty: _controller.dirty, readOnly: _controller.readOnly) ==
        _EditorPrimaryAction.save) {
      return FilledButton.icon(
        key: PipelineEditorScreen.saveButtonKey,
        onPressed: onPressed,
        icon: icon,
        label: const Text('Save'),
      );
    }
    return OutlinedButton.icon(
      key: PipelineEditorScreen.saveButtonKey,
      onPressed: onPressed,
      icon: icon,
      label: const Text('Save'),
    );
  }

  /// Run button: primary ([FilledButton]) when Run is the computed primary
  /// action, secondary ([OutlinedButton]) when Save is primary instead
  /// (the document is dirty and writable). Enabled logic and the
  /// save-and-run dialog trigger are unchanged from before this task.
  Widget _buildRunButton({required bool enabled}) {
    const icon = Icon(Icons.play_arrow);
    const label = Text('Run');
    final onPressed = enabled && runActionsAllowed(context) ? _onRunPressed : null;
    if (_primaryActionFor(dirty: _controller.dirty, readOnly: _controller.readOnly) ==
        _EditorPrimaryAction.run) {
      return FilledButton.icon(
        key: PipelineEditorScreen.runButtonKey,
        onPressed: onPressed,
        icon: icon,
        label: label,
      );
    }
    return OutlinedButton.icon(
      key: PipelineEditorScreen.runButtonKey,
      onPressed: onPressed,
      icon: icon,
      label: label,
    );
  }

  void _toggleView() {
    setState(() {
      if (_view == _EditorView.canvas) {
        // Canvas -> YAML: serialise current graph (AC-005).
        _controller.toYaml();
        _view = _EditorView.yaml;
      } else {
        // YAML -> Canvas: parse current YAML (AC-007).
        final error = _controller.fromYaml(_controller.yamlText);
        if (error == null) {
          _view = _EditorView.canvas;
          _controller.setSelectedNode(null);
        }
        // If error, stay in YAML view — parseError is shown.
      }
    });
  }

  // REQ-UI-102 AC-8: reason the toolbar Add node button is disabled, or
  // null when it is enabled. Read-only always wins; otherwise the button
  // is disabled only while the YAML view currently has a parse error --
  // there is no parsed graph yet to add a node to.
  String? get _addNodeDisabledReason {
    if (_controller.readOnly) return AppTooltips.editor.addNodeDisabledReadOnly;
    if (_view == _EditorView.yaml && _controller.parseError != null) {
      return AppTooltips.editor.addNodeDisabledParseError;
    }
    return null;
  }

  // REQ-UI-102 AC-8: toolbar entry point for Add node, now reachable from
  // both views. From the YAML view it first runs the same parse the
  // Canvas/YAML toggle runs (switching to Canvas on success) before
  // opening the add-node flow; [_addNodeDisabledReason] already keeps this
  // unreachable while the YAML does not parse.
  Future<void> _onAddNodePressed() async {
    if (_view == _EditorView.yaml) _toggleView();
    if (_view != _EditorView.canvas) return; // parse error — stayed in YAML
    await _addNode();
  }

  Future<void> _addNode() async {
    final kind = await showDialog<DagNodeKind>(
      context: context,
      builder: (_) => const _NodeTypePickerDialog(),
    );
    if (kind == null || !mounted) return;
    _addNodeOfKind(kind);
  }

  // Shared insertion path used by both the AppBar `+` flow (touch-only
  // entry point per REQ-UI-017 AC-004) and the canvas right-click menu
  // (REQ-UI-017 AC-001/AC-003).
  void _addNodeOfKind(DagNodeKind kind) {
    final id = _controller.nextNodeId();
    _controller.addNode(EditorNode(id: id, type: kind));
  }

  // REQ-UI-022 AC-001: Opens the server-backed workspace file browser dialog.
  // Returns the chosen workspace-relative file path, or null if the user
  // cancels or the dialog is dismissed without a selection.
  Future<String?> _openFileBrowser(BuildContext ctx) {
    return showDialog<String>(
      context: ctx,
      builder: (_) => WorkspaceFileBrowserDialog(
        projectId: widget.project.id,
        browse: _service.browseWorkspace,
      ),
    );
  }

  // REQ-UI-031 AC-001/AC-003: returns the tooltip message to show when Run
  // should be disabled, or null when the button is enabled. Reasons:
  //  - The pipeline has not been persisted yet (no [widget.pipeline] from
  //    the caller — trigger_pipeline has no registered target to dispatch
  //    against).
  //  - The editor's state is still loading.
  //  - The overview controller reports a live run for this pipeline_id.
  String? get _runDisabledReason {
    final pipeline = widget.pipeline;
    if (pipeline == null) {
      return 'Save the pipeline before running';
    }
    // REQ-UI-079 AC-004: after a successful copy-into-workspace,
    // widget.pipeline still names the registered pack pipeline the user just
    // stopped editing — trigger_pipeline would silently run a different
    // pipeline than the one on screen. Block Run until the copy is
    // registered.
    if (_controller.retargetedToWorkspaceCopy) {
      // bug-006: the copy is now registered automatically by the server, so
      // it is already selectable from the pipeline list -- the tab just
      // stays retargeted at the pack pipeline the user stopped editing.
      return 'Open the copied pipeline from the pipeline list to run it';
    }
    if (_controller.state == null) {
      return 'Loading pipeline…';
    }
    final overview = widget.overviewController;
    if (overview != null &&
        overview.runningRuns.any((r) => r.pipelineId == pipeline.id)) {
      return 'Pipeline already running';
    }
    // bug-003: the engine's Fail Fast startup check rejects a pipeline whose
    // saved file has fatal review findings (e.g. an agent node with neither
    // contract nor prompt), so gate the Run action here instead of letting
    // the launch fail in the monitor.
    //
    // bug-005: the review report reflects the LAST-SAVED state, so it only
    // gates Run while the editor is clean. When the editor is dirty the
    // unsaved edits may already correct the fatal finding — Run stays enabled
    // and the save-and-run path in [_onRunPressed] is the gate: it re-reviews
    // the just-saved file and aborts the launch if fatal findings persist.
    final review = _controller.reviewReport;
    if (!_controller.dirty && review != null && review.fatalCount > 0) {
      return 'Fix fatal review findings before running';
    }
    return null;
  }

  // REQ-UI-031 AC-002/AC-004: press handler for the toolbar Run button. When
  // the editor is dirty, opens the "Save and run?" confirmation dialog and
  // routes accept → save → trigger; cancel returns to the editor without
  // saving. When clean, navigates straight to the launcher (HITL pre-launch
  // flow + trigger_pipeline dispatch live there, identical to the per-project
  // overview launcher per AC-002).
  Future<void> _onRunPressed() async {
    if (_controller.dirty) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (_) => const _SaveAndRunDialog(),
      );
      if (accepted != true) return;
      await _controller.save();
      if (_controller.error != null) return;
      if (_controller.saveValidationError != null) return;
      // bug-003: the save fired the reviewer against the just-written file;
      // wait for it to settle and abort the launch when the saved pipeline
      // has fatal findings. The rebuilt (now disabled) Run button's tooltip
      // and the findings panel explain why.
      await _controller.reviewSettled;
      if (!mounted) return;
      final review = _controller.reviewReport;
      if (review != null && review.fatalCount > 0) return;
    }
    if (!mounted) return;
    _navigateToLauncher();
  }

  // REQ-UI-082 AC-005: shown as a modal dialog, not a shell page -- see
  // `PipelineLauncherScreen`'s own doc comment on why it cannot seed a
  // runMonitor page for the run it starts.
  void _navigateToLauncher() {
    final pipeline = widget.pipeline;
    if (pipeline == null) return;
    // REQ-UI-102 AC-5: captured here (before the dialog opens) in case the
    // dialog's own context cannot reach the provider.
    WorkbenchPageController? pageController;
    try {
      pageController = context.read<WorkbenchPageController>();
    } on ProviderNotFoundException {
      pageController = null;
    }
    showDialog<void>(
      context: context,
      builder: (_) => Dialog.fullscreen(
        child: PipelineLauncherScreen(
          project: widget.project,
          pipeline: pipeline,
          pageController: pageController,
        ),
      ),
    );
  }

  // REQ-UI-056 AC-001/AC-004: returns the active runs (running or paused)
  // for the pipeline being edited, filtered from the overview controller.
  // Empty when no overview controller is set or the pipeline is not registered.
  List<RunningRunView> get _activeRuns {
    final pipeline = widget.pipeline;
    final overview = widget.overviewController;
    if (pipeline == null || overview == null) return const [];
    return overview.runningRuns
        .where((r) => r.pipelineId == pipeline.id)
        .toList(growable: false);
  }

  // REQ-UI-056 AC-002/AC-003: handles a tap on the active-run indicator.
  // One run → navigate directly; two or more → open a picker.
  Future<void> _onActiveRunIndicatorTapped() async {
    final runs = _activeRuns;
    if (runs.isEmpty) return;
    if (runs.length == 1) {
      _navigateToRunDetail(runs.first);
      return;
    }
    // Multiple runs: open a picker dialog (AC-003).
    await _showActiveRunPicker(runs);
  }

  void _navigateToRunDetail(RunningRunView run) {
    // Prefer the pipeline object carried by the run (populated by the overview
    // controller). Fall back to the widget's own pipeline, which is guaranteed
    // non-null whenever the active-run indicator is reachable — the indicator
    // is only shown when widget.pipeline != null.
    final pipeline = run.pipeline ?? widget.pipeline!;
    context.read<WorkbenchPageController>().open(
      WorkbenchPage(
        id: WorkbenchPage.idFor(
          kind: WorkbenchPageKind.runMonitor,
          runId: run.run.id,
        ),
        kind: WorkbenchPageKind.runMonitor,
        title: pipeline.name,
        pipelineId: pipeline.id,
        runId: run.run.id,
      ),
    );
  }

  Future<void> _showActiveRunPicker(List<RunningRunView> runs) async {
    final selected = await showDialog<RunningRunView>(
      context: context,
      builder: (dialogContext) => _ActiveRunPickerDialog(runs: runs),
    );
    if (selected == null || !mounted) return;
    _navigateToRunDetail(selected);
  }

  // Opens the pipeline-level settings dialog (REQ-PIPELINE-015 AC-006).
  // Currently exposes the auto_start toggle; future pipeline-wide settings
  // can extend this same dialog.
  Future<void> _openPipelineSettings() async {
    final state = _controller.state;
    if (state == null) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _PipelineSettingsDialog(
        autoStart: state.autoStart,
        onAutoStartChanged: _controller.setAutoStart,
      ),
    );
  }

  // REQ-PIPELINE-071 AC-011: press handler for the toolbar Stub Run action.
  // Invokes the on-demand `stub_run_pipeline` verb (same terms as the CLI's
  // `stub-run` subcommand and the CI enumeration gate) and shows the result
  // -- pass/fail path counts, unreachable branches, non-derivable fan-outs,
  // or the invocation error -- in a dialog. The controller state
  // (`stubRunReport`/`stubRunActionError`) is cleared once the dialog closes
  // so a later invocation starts clean.
  Future<void> _onStubRunPressed() async {
    await _controller.runStubRun();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => _StubRunResultDialog(
        report: _controller.stubRunReport,
        error: _controller.stubRunActionError,
        onRetry: () {
          Navigator.of(dialogContext).pop();
          unawaited(_onStubRunPressed());
        },
      ),
    );
    _controller.clearStubRunAction();
  }

  // REQ-UI-079 AC-002/AC-003: presses "Copy into workspace and edit". Probes
  // the target first so an existing file prompts for overwrite confirmation
  // (AC-003) before anything is written; a dismissed/declined confirmation
  // writes nothing.
  Future<void> _copyIntoWorkspace({String? content}) async {
    final existingTargets = await _controller.existingWorkspaceCopyTargets();
    if (!mounted) return;
    if (existingTargets.isNotEmpty) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (_) => _OverwriteConfirmDialog(
          targetPaths: existingTargets,
        ),
      );
      if (confirmed != true || !mounted) return; // AC-003: nothing written
    }
    await _controller.copyIntoWorkspace(content: content);
    // bug-006: the server now auto-registers the copy, but the shell-level
    // overview only fetches its pipeline list once at initialize() -- ask it
    // to refresh so the copy is selectable immediately, with no restart or
    // project switch. Unawaited: a slow or failed refresh must not block the
    // editor.
    if (_controller.retargetedToWorkspaceCopy) {
      unawaited(widget.overviewController?.refreshPipelines());
    }
  }

  // Creates and initializes a monitor service for this pipeline, runs [open]
  // with it and disposes it afterwards. Nothing opens when the service fails
  // to initialize or the editor was closed meanwhile.
  Future<void> _withMonitorService(
    Future<void> Function(PipelineMonitorApiService service) open,
  ) async {
    final service = context.read<MonitorServiceFactory>()(
      widget.project.id,
      widget.pipeline!.id,
    );
    try {
      await service.initialize(widget.project.id, widget.pipeline!.id);
    } catch (_) {
      service.dispose();
      return;
    }
    if (!mounted) {
      service.dispose();
      return;
    }
    try {
      await open(service);
    } finally {
      service.dispose();
    }
  }

  // REQ-SERVER-039 AC-004: opens the history of [nodeId] across every run of
  // this pipeline. The identity is `<pack>:<pipeline>/<node_id>`, the key the
  // engine stamps on each node run (bare pack name; `workspace` when pack-less).
  Future<void> _openNodeHistory(String nodeId) async {
    final pipeline = widget.pipeline;
    final pipelineName = _controller.state?.pipelineId;
    if (pipeline == null || pipelineName == null || pipelineName.isEmpty) {
      return;
    }
    final identity = pipeline.nodeHistoryIdentity(pipelineName, nodeId);
    final definition = _replayDefinitionOf(nodeId);
    await _withMonitorService(
      (service) => openNodeHistoryAndWait(
        context,
        service,
        identity,
        replayDefinitionLoader: () async => definition,
      ),
    );
  }

  // REQ-PIPELINE-108: what the replay dialog prefills its patch editors from,
  // read from the node as the editor holds it. A script node offers its
  // script path as the asset to patch (its text lives in the pack, which the
  // editor does not read, so the editor starts empty).
  NodeReplayDefinition _replayDefinitionOf(String nodeId) {
    final node = _controller.state?.nodes
        .where((candidate) => candidate.id == nodeId)
        .firstOrNull;
    if (node == null) {
      return const NodeReplayDefinition();
    }
    final script = node.script;
    final isScript = node.type == DagNodeKind.script;
    return NodeReplayDefinition(
      nodeType: node.toYamlMap()['type'] as String?,
      prompt: node.prompt,
      assets: {
        if (isScript && script != null && script.isNotEmpty) script: '',
      },
    );
  }

  // REQ-UI-138: opens the audit of this pipeline over its recorded runs.
  Future<void> _openPipelineAudit() async {
    final pipeline = widget.pipeline;
    if (pipeline == null) {
      return;
    }
    await _withMonitorService(
      (service) => openPipelineAudit(context, service, pipeline: pipeline),
    );
  }

  @override
  Widget build(BuildContext context) {
    _shortcutRegistry = syncSurfaceShortcuts(
      context: context,
      owner: this,
      pageId: _pageId,
      buildActions: _shortcutActions,
    );
    // REQ-UI-091 AC 3: this page body no longer carries its own `AppBar` --
    // the breadcrumb above it already names the page, so the title is
    // dropped rather than relocated. Its actions move into an in-body
    // header row (`_buildHeaderRow`, first child of `_buildBody`'s Column),
    // never through a pushed route, so no automatic back arrow is
    // introduced. The REQ-UI-048 AC-007 unsaved-changes question is asked by
    // `WorkbenchPageController.leaveGuard`, on every way out of this page
    // (REQ-UI-136).
    // REQ-UI-088 AC-001: the OS window title tracks the open project.
    return ProjectTitleScope(
      controller: readWindowTitleController(context),
      projectName: widget.project.name,
      child: Scaffold(
        body: _buildBody(),
      ),
    );
  }

  Widget _buildHeaderRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.sm),
      child: Row(
        children: [
          // REQ-UI-102 AC-8: the left-hand toolbar cluster (toggle, Add
          // node, undo/redo, settings, stub run, Save) scrolls horizontally
          // at narrow widths instead of overflowing -- `Expanded` gives it
          // the leftover width after the right-pinned Run/active-run block
          // below claims its own, and `SingleChildScrollView` absorbs
          // anything that still does not fit.
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // REQ-UI-084 AC-004: a segmented control replaces the
                  // toggle button so both destinations are visible at once,
                  // rather than the previous single label reading as a
                  // state readout. Selecting the active segment is a no-op
                  // (multiSelectionEnabled: false), never a toggle back.
                  // REQ-UI-102 AC-8: wrapped in a min-width constraint so
                  // the `SegmentedButton` never drops or ellipsizes either
                  // label, even at the minimum editor width -- the
                  // enclosing scroll view (not label shrinkage) absorbs any
                  // remaining overflow.
                  Tooltip(
                    message: _view == _EditorView.canvas
                        ? AppTooltips.editor.toggleToYaml
                        : AppTooltips.editor.toggleToCanvas,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 168),
                      child: SegmentedButton<_EditorView>(
                        key: PipelineEditorScreen.toggleKey,
                        segments: const [
                          ButtonSegment(
                            value: _EditorView.canvas,
                            label: Text('Canvas'),
                          ),
                          ButtonSegment(
                            value: _EditorView.yaml,
                            label: Text('YAML'),
                          ),
                        ],
                        selected: {_view},
                        multiSelectionEnabled: false,
                        showSelectedIcon: false,
                        // Only two segments exist, so "select the other
                        // one" is exactly _toggleView()'s existing
                        // directional behaviour (canvas -> YAML serialises
                        // the graph; YAML -> canvas parses it and stays on
                        // YAML on a parse error) -- re-tapping the
                        // already-selected segment is therefore correctly
                        // a no-op.
                        onSelectionChanged: (selection) {
                          if (selection.first == _view) return;
                          _toggleView();
                        },
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // REQ-UI-102 AC-8: Add node is now visible in both the
                  // canvas and YAML views -- pressing it while in YAML view
                  // runs the same parse as the toggle first (falling
                  // through to the canvas-only add-node flow), and stays
                  // disabled when read-only or the YAML does not parse.
                  IconButton(
                    key: PipelineEditorScreen.addNodeButtonKey,
                    icon: const Icon(Icons.add),
                    tooltip: _addNodeDisabledReason ?? AppTooltips.editor.addNode,
                    onPressed:
                        _addNodeDisabledReason == null ? _onAddNodePressed : null,
                  ),
                  IconButton(
                    key: PipelineEditorScreen.undoButtonKey,
                    icon: const Icon(Icons.undo),
                    tooltip: AppTooltips.editor.undo,
                    onPressed: !_controller.readOnly && _controller.canUndo
                        ? _controller.undo
                        : null,
                  ),
                  IconButton(
                    key: PipelineEditorScreen.redoButtonKey,
                    icon: const Icon(Icons.redo),
                    tooltip: AppTooltips.editor.redo,
                    onPressed: !_controller.readOnly && _controller.canRedo
                        ? _controller.redo
                        : null,
                  ),
                  IconButton(
                    key: PipelineEditorScreen.settingsButtonKey,
                    icon: const Icon(Icons.settings_outlined),
                    tooltip: AppTooltips.editor.pipelineSettings,
                    onPressed:
                        _controller.readOnly ? null : _openPipelineSettings,
                  ),
                  // REQ-UI-138: the audit of this pipeline's recorded runs.
                  IconButton(
                    key: PipelineEditorScreen.auditActionKey,
                    icon: const Icon(Icons.analytics_outlined),
                    tooltip: AppTooltips.monitor.pipelineAudit,
                    onPressed: widget.pipeline == null
                        ? null
                        : _openPipelineAudit,
                  ),
                  // REQ-PIPELINE-071 AC-011: on-demand stub run -- reachable
                  // from the UI on the same terms as the CLI's `stub-run`
                  // subcommand and the CI enumeration gate. Disabled until
                  // the pipeline has been persisted (mirrors the Run
                  // button's own save-first gate): the server drives this
                  // mode by reading the saved file from disk.
                  IconButton(
                    key: PipelineEditorScreen.stubRunButtonKey,
                    icon: _controller.stubRunInFlight
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.alt_route),
                    tooltip: _controller.pipelineConfig == null
                        ? AppTooltips.editor.stubRunDisabled
                        : AppTooltips.editor.stubRun,
                    onPressed: _controller.pipelineConfig == null ||
                            _controller.stubRunInFlight
                        ? null
                        : _onStubRunPressed,
                  ),
                  // REQ-UI-102 AC-3: only one of Save/Run is the toolbar's
                  // primary (`FilledButton`) action at a time, computed by
                  // [_primaryActionFor] -- Save when the document is dirty
                  // and writable, Run otherwise (including read-only,
                  // where Save has nothing to do and the read-only banner's
                  // Copy to workspace is the real call to action).
                  // REQ-UI-084 AC-004's "two labelled filled actions"
                  // assertion is superseded by this rule.
                  Padding(
                    padding: const EdgeInsets.only(right: AppSpacing.sm),
                    child: Tooltip(
                      // bug-013: gate Save on a parsed graph (mirroring
                      // [_runDisabledReason]). With no parsed state there is
                      // nothing to serialize; saving the raw parse-error
                      // text only re-triggers the server rejection and
                      // wedges the editor. Recover via the YAML view and
                      // the Canvas toggle, which re-parses.
                      message: _controller.state == null
                          ? AppTooltips.editor.saveDisabled
                          : AppTooltips.editor.save,
                      child: _buildSaveButton(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          // A single ListenableBuilder covers both the active-run indicator
          // (AC-001/AC-004/AC-005) and the Run button (REQ-UI-031 AC-001).
          // Both subtrees need to react to the same overview-controller
          // notifications; wrapping them in one builder avoids registering
          // two independent listeners for identical state changes.
          ListenableBuilder(
            listenable: widget.overviewController ?? const _NullListenable(),
            builder: (context, _) {
              final runs = _activeRuns;
              final reason = _runDisabledReason;
              final enabled = reason == null;
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Active-run indicator — absent when no runs are active (AC-004).
                  if (runs.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(right: AppSpacing.xs),
                      child: Tooltip(
                        message: AppTooltips.editor.activeRun(runs.length),
                        child: OutlinedButton.icon(
                          key: PipelineEditorScreen.activeRunIndicatorKey,
                          onPressed: _onActiveRunIndicatorTapped,
                          icon: const Icon(Icons.bolt, size: 16),
                          label: Text(
                            runs.length == 1
                                ? '1 active'
                                : '${runs.length} active',
                          ),
                        ),
                      ),
                    ),
                  // Run button — right-most action in the AppBar. Primary
                  // (filled) unless Save is the primary action.
                  Padding(
                    padding: const EdgeInsets.only(right: AppSpacing.sm),
                    child: Tooltip(
                      message: AppTooltips.editor.runPipeline(reason),
                      child: withRunActionGate(context, _buildRunButton(enabled: enabled)),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  // REQ-UI-082: this page's own stable id, matching how
  // `WorkbenchPageBodyBuilder`/`pipeline_overview_screen.dart` derive it when
  // opening a `pipelineEditor` page -- the key `syncSurfaceShortcuts` (below)
  // compares against `WorkbenchPageController.activePage` to decide whether
  // THIS instance currently owns the editor's shared shortcuts.
  String get _pageId => WorkbenchPage.idFor(
        kind: WorkbenchPageKind.pipelineEditor,
        pipelineId: widget.pipeline?.id,
      );

  // REQ-UI-085 AC-003: every editor toolbar action, keyed by the ids
  // `AppShortcuts` catalogues for the `Pipeline editor` surface -- undo and
  // redo included, subsuming the local `Shortcuts`/`Actions` block this
  // used to be a genuinely separate REQ-UI-048 binding layer (see that
  // requirement's prior art note this task started from). A null value
  // means the action is currently disabled -- omitted from the registry
  // entirely, per `ShortcutActionRegistry.sync`'s contract.
  Map<String, VoidCallback?> _shortcutActions() => <String, VoidCallback?>{
        // REQ-UI-102 AC-1: mutating shortcuts are null when the document is
        // read-only -- the controller guard is defense in depth, not the
        // only line of defense.
        AppShortcuts.editor.undo.id: !_controller.readOnly && _controller.canUndo
            ? _controller.undo
            : null,
        AppShortcuts.editor.redo.id: !_controller.readOnly && _controller.canRedo
            ? _controller.redo
            : null,
        AppShortcuts.editor.save.id:
            _controller.state == null || _controller.readOnly
                ? null
                : _controller.save,
        AppShortcuts.editor.addNode.id: _addNodeDisabledReason == null
            ? () => unawaited(_onAddNodePressed())
            : null,
        AppShortcuts.editor.toggleView.id: _toggleView,
        AppShortcuts.editor.pipelineSettings.id:
            _controller.state == null || _controller.readOnly
                ? null
                : () => unawaited(_openPipelineSettings()),
        AppShortcuts.editor.stubRun.id:
            (_controller.pipelineConfig == null || _controller.stubRunInFlight)
                ? null
                : () => unawaited(_onStubRunPressed()),
        AppShortcuts.editor.run.id:
            _runDisabledReason == null ? () => unawaited(_onRunPressed()) : null,
      };

  // REQ-UI-018 AC-002: returns the typed pinned-positions map for the canvas.
  // Delegates entirely to [EditorPipelineState.pinnedPositionsMap] so the
  // layout-map decoding is not duplicated here.
  Map<String, Offset>? _buildPinnedPositions() =>
      _controller.state?.pinnedPositionsMap;

  Widget _buildBody() {
    if (_controller.loading) {
      // REQ-UI-102 AC-8: skeleton chrome instead of a bare spinner while
      // `initialize()` is in flight -- the view toggle default is canvas,
      // so the canvas variant matches what appears next.
      return const EditorSkeleton();
    }
    // bug-011: [PipelineEditorController.error] is set by two very different
    // failures. A failed `initialize()` leaves [state] null — there is
    // nothing to render, so the dead-end message below is the correct (and
    // only) option. A failed `save()` leaves [state] fully intact (the
    // in-memory edits are untouched), so the canvas/YAML view must keep
    // rendering with a dismissible banner instead of replacing the whole
    // editor with static text the user cannot retry, discard, or navigate
    // away from without an app restart.
    if (_controller.error != null && _controller.state == null) {
      return Center(child: Text('Error: ${_controller.error}'));
    }

    return Column(
      children: [
        _buildHeaderRow(),
        const Divider(height: 1),
        // REQ-UI-102 AC-1: shown above every other banner, in both the
        // canvas and the YAML view -- permanent state for this document,
        // not dismissible.
        if (_controller.readOnly)
          _ReadOnlyBanner(
            key: PipelineEditorScreen.readOnlyBannerKey,
            reason: _controller.readOnlyReason,
            targetPath: _controller.workspaceCopyTargetPath,
            onCopy:
                _controller.canCopyIntoWorkspace ? _copyIntoWorkspace : null,
            onAskHelper: _helperAvailable && _controller.canCopyIntoWorkspace
                ? _askHelperAboutReadOnlyPack
                : null,
          ),
        // REQ-UI-079: placed above the generic save-error banner (and in
        // _buildBody rather than _buildEditorView) so it is visible in both
        // the canvas and the YAML view — a save can be triggered from
        // either. REQ-UI-102 AC-1: suppressed while the read-only banner
        // above already covers the same situation (a server predating
        // `read_only` never sets [readOnly], so this stays reachable there).
        if (_controller.firstPartyWriteRefusal != null && !_controller.readOnly)
          _FirstPartyCopyBanner(
            message: _controller.firstPartyWriteRefusal!,
            targetPath: _controller.workspaceCopyTargetPath,
            onCopy: _controller.canCopyIntoWorkspace
                ? _copyIntoWorkspace
                : null,
            onDismiss: _controller.dismissFirstPartyWriteRefusal,
            onAskHelper: _helperAvailable && _controller.canCopyIntoWorkspace
                ? _askHelperAboutReadOnlyPack
                : null,
          ),
        if (_controller.error != null)
          _SaveErrorBanner(
            message: _controller.error!,
            details: _controller.lastErrorDetails,
            onRetry: () => unawaited(_controller.save()),
            onDismiss: _controller.clearError,
            onAskHelper: _helperAvailable &&
                    isSchemaValidationFailure(_controller.lastErrorDetails)
                ? _askHelperAboutSchemaError
                : null,
          ),
        // REQ-PIPELINE-071 AC-011/AC-012: the implicit open/save trigger's
        // best-effort stub-run warning. Shown regardless of view (canvas or
        // YAML) so the signal reaches the person who can act on it wherever
        // they are looking, per the requirement's own stated rationale.
        if (_controller.stubRunWarning != null)
          _StubRunWarningBanner(
            message: _controller.stubRunWarning!,
            onDismiss: _controller.dismissStubRunWarning,
          ),
        Expanded(child: _buildEditorView()),
      ],
    );
  }

  Widget _buildEditorView() {
    if (_view == _EditorView.yaml) {
      return Container(
        key: PipelineEditorScreen.yamlViewKey,
        child: PipelineYamlEditorWidget(
          yamlText: _controller.yamlText,
          onChanged: _controller.updateYamlText,
          findings: _controller.reviewReport?.findings ?? const [],
          jumpToLine: _yamlJumpToLine,
          readOnly: _controller.readOnly,
        ),
      );
    }

    // Canvas view
    if (_controller.parseError != null) {
      return Center(
        key: PipelineEditorScreen.parseErrorKey,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Text(
            'Parse error: ${_controller.parseError}',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      );
    }

    final selectedNode = _selectedNodeId != null
        ? _controller.nodes
            .where((n) => n.id == _selectedNodeId)
            .firstOrNull
        : null;

    return Row(
      key: PipelineEditorScreen.canvasViewKey,
      // REQ-UI-084 task-09: without an explicit stretch, a Row gives each
      // non-Expanded child only a LOOSE cross-axis (height) constraint, and
      // the inspector splitter's inner ColoredBox -- childless, so it sizes
      // to `constraints.smallest` -- resolves to zero height under a loose
      // constraint, leaving nothing for a pointer to hit-test against (the
      // same gotcha `WorkbenchShell`'s own sidebar splitter documents). A
      // tight (stretched) constraint pins that smallest-equals-biggest to
      // the Row's real height instead.
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Column(
            children: [
              if (_controller.linkError != null)
                _LinkErrorBanner(
                  message: _controller.linkError!,
                  onDismiss: _controller.clearLinkError,
                ),
              if (_controller.saveValidationError != null)
                _SaveValidationErrorBanner(
                  message: _controller.saveValidationError!,
                  onDismiss: _controller.clearSaveValidationError,
                ),
              Expanded(
                child: EditorDagCanvas(
                  nodes: _controller.nodes,
                  edges: _controller.edges,
                  selectedNodeId: _selectedNodeId,
                  onNodeTap: (id) => _controller.setSelectedNode(id),
                  onTapEmptyCanvas: () => _controller.setSelectedNode(null),
                  // REQ-UI-102 AC-1: every mutating callback is null for a
                  // read-only document, so the canvas hides the affordance
                  // outright rather than wiring it to a no-op. Selection
                  // (onNodeTap/onTapEmptyCanvas above) stays wired either
                  // way -- inspection is always allowed.
                  onDeleteNode: _controller.readOnly
                      ? null
                      : (id) {
                          _controller.removeNode(id);
                          if (_selectedNodeId == id) {
                            _controller.setSelectedNode(null);
                          }
                        },
                  onAddNode: _controller.readOnly ? null : _addNodeOfKind,
                  // REQ-UI-038: connected quick-add — creates a downstream node
                  // wired to the source with a single inbound edge and selects
                  // it. Branch-aware attachment lives in the controller.
                  // REQ-SERVER-039 AC-004: 'Node history' in the node menu,
                  // for a registered pipeline only (history is per identity).
                  onNodeHistory:
                      widget.pipeline == null ? null : _openNodeHistory,
                  onQuickAddNode: _controller.readOnly
                      ? null
                      : (sourceId, kind) => _controller
                          .addConnectedNode(sourceId: sourceId, kind: kind),
                  onLinkRequested: _controller.readOnly
                      ? null
                      : (source, target) =>
                          _controller.tryCreateEdge(source, target),
                  // REQ-UI-049: delegates to the existing removeEdge method so
                  // undo and YAML sync are handled by the controller (AC-003/004).
                  onRemoveEdge: _controller.readOnly
                      ? null
                      : (source, target) =>
                          _controller.removeEdge(source, target),
                  // REQ-UI-018 AC-002/AC-003: supply current pinned positions
                  // and wire repositioning to the controller's pin method.
                  pinnedPositions: _buildPinnedPositions(),
                  onNodeRepositioned:
                      _controller.readOnly ? null : _controller.pinNodePosition,
                  // REQ-UI-018 AC-004: show reset button only when at least
                  // one node has a pinned position.
                  onResetLayout: !_controller.readOnly &&
                          (_controller.state?.layout?.isNotEmpty ?? false)
                      ? _controller.resetLayout
                      : null,
                ),
              ),
            ],
          ),
        ),
        // REQ-UI-092 AC-001/AC-002 with REQ-UI-084 AC-004: the right panel is
        // always shown -- not only when a node is selected -- because its Test
        // cases tab is a pipeline-level surface. The splitter is therefore
        // ungated too: a permanently visible panel that could only be resized
        // while a node happened to be selected would strand its own width.
        ResizableSplitter(
          key: PipelineEditorScreen.inspectorSplitterKey,
          axis: Axis.horizontal,
          extent: _inspectorWidth,
          minExtent: _inspectorMinWidth,
          maxExtent: _inspectorMaxWidth,
          // The handle sits on the inspector's left edge, so dragging it
          // left (a negative dx) must grow the panel -- the same
          // right-hand-region case `invert` exists for (see the monitor's
          // thread dock).
          invert: true,
          onChanged: (value) => setState(() => _inspectorWidth = value),
          onDragEnd: (value) {
            setState(() => _inspectorWidth = value);
            unawaited(_persistInspectorWidth(value));
          },
        ),
        // REQ-UI-097 AC-009: the inspector follows the ambient text scale; it
        // no longer forces its own 0.85 scale.
        EditorRightPanel(
            width: _inspectorWidth,
            project: widget.project,
            pipeline: widget.pipeline,
            selectedNode: selectedNode,
            selectedNodeOverlay: selectedNode == null
                ? null
                : _controller.overlayFor(selectedNode.mapKey),
            readOnly: _controller.readOnly,
            onUpdate: (updated, {coalesceKey}) =>
                _controller.updateNodeProperties(
              updated.id,
              updated,
              coalesceKey: coalesceKey,
            ),
            onDelete: selectedNode == null
                ? null
                : () {
                    _controller.removeNode(selectedNode.id);
                    _controller.setSelectedNode(null);
                  },
            // REQ-UI-139 AC-001: the agent panel's prompt-file field
            // uses the same Pick file picker as the script field.
            onBrowseScript: selectedNode != null &&
                    (selectedNode.type == DagNodeKind.script ||
                        selectedNode.type == DagNodeKind.agent)
                ? () => _openFileBrowser(context)
                : null,
            // REQ-UI-026 AC-001/AC-004: load models from config on panel open.
            onLoadModels: () =>
                _service.readArtializedModels(widget.project.workspacePath),
            // REQ-UI-042: load gateable config keys (with detected types) for
            // the conditional-execution section on panel open.
            onLoadConfigKeys: () =>
                _service.readArtializedConfigKeys(widget.project.workspacePath),
            // REQ-UI-068 AC-001: load the workspace's available contracts for
            // the Contract field's filterable dropdown.
            onLoadContracts: () =>
                _service.readWorkspaceContracts(widget.project.workspacePath),
            skillWorkspacePath: widget.project.workspacePath,
            // REQ-UI-023 AC-004: gather the channel names downstream nodes
            // reference for this source so the outputs section can block
            // removal of a referenced output with an inline error.
            referencedOutputs: selectedNode == null
                ? const <String>{}
                : _controller.referencedChannelsFor(selectedNode.id),
            // REQ-PIPELINE-078 AC-006 / REQ-PIPELINE-079 AC-007: valid
            // upstream agent nodes for the base-session "specific" dropdown.
            // Passed unconditionally -- a `pipeline` node uses the same
            // candidate list as an agent node's shared-context chain.
            upstreamAgentNodes: selectedNode == null
                ? const <EditorNode>[]
                : _controller.validBaseSessionNodesFor(selectedNode.id),
            // REQ-UI-028 AC-003: hand the panel a uuid → node-id (mapKey)
            // lookup so the Input field renders the fully-qualified
            // `<node-id>.<output-name>` reference — the exact string a user
            // types in `${nodes.<id>.<channel>}` — instead of the canonical
            // `<uuid>.<channel>` form the canvas stores internally. The
            // friendly `name` is deliberately not used here: the reference
            // identifier is the node-id, not the display label.
            nodeNamesById: {
              for (final n in _controller.nodes) n.id: n.mapKey,
            },
            // REQ-UI-067 AC-002/AC-004: the full reference-suggestion list
            // for the selected node -- every other node's output channels
            // except the node's own descendants (referencing one would
            // close a cycle `validate_pipeline_startup` rejects), plus the
            // pipeline's declared variables and inputs. Built once per
            // rebuild here, where the controller's graph already lives, and
            // handed down as a plain list so the panel stays a presentation
            // widget.
            referenceSuggestions: selectedNode == null
                ? const <ReferenceSuggestion>[]
                : buildReferenceSuggestions(
                    editedNodeId: selectedNode.id,
                    nodes: _controller.nodes,
                    edges: _controller.edges,
                    variables: _controller.state?.variables,
                    pipelineInputs: _controller.state?.inputs,
                  ),
        ),
      ],
    );
  }
}

// REQ-UI-016 AC-003: inline error banner shown when [tryCreateEdge]
// rejects a drag because it would introduce a cycle. Styling mirrors
// [PipelineYamlEditorWidget]'s validation banner so the user
// experiences a single visual treatment for both validation surfaces.
class _LinkErrorBanner extends StatelessWidget {
  const _LinkErrorBanner({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      key: PipelineEditorScreen.linkErrorBannerKey,
      onTap: onDismiss,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpacing.md),
        color: scheme.errorContainer,
        child: Row(
          children: [
            Icon(Icons.error_outline, color: scheme.onErrorContainer, size: 18),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                message,
                style: TextStyle(
                  color: scheme.onErrorContainer,
                  fontSize: AppTypeScale.body.fontSize,
                ),
              ),
            ),
            Icon(Icons.close, color: scheme.onErrorContainer, size: 16),
          ],
        ),
      ),
    );
  }
}

// REQ-UI-023 AC-004: inline error banner shown when a save() is rejected
// because a node's outputs block violates the cross-node schema invariants
// (dangling downstream reference, duplicate name, reserved-word in the wrong
// mode). Styling mirrors [_LinkErrorBanner] so the editor has a single
// visual treatment for blocking validation errors.
class _SaveValidationErrorBanner extends StatelessWidget {
  const _SaveValidationErrorBanner({
    required this.message,
    required this.onDismiss,
  });

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      key: PipelineEditorScreen.saveValidationErrorBannerKey,
      onTap: onDismiss,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpacing.md),
        color: scheme.errorContainer,
        child: Row(
          children: [
            Icon(Icons.error_outline, color: scheme.onErrorContainer, size: 18),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                message,
                style: TextStyle(
                  color: scheme.onErrorContainer,
                  fontSize: AppTypeScale.body.fontSize,
                ),
              ),
            ),
            Icon(Icons.close, color: scheme.onErrorContainer, size: 16),
          ],
        ),
      ),
    );
  }
}

// bug-011: inline error banner shown when a save() attempt fails — a
// server-rejected schema validation, a dropped connection, or any other
// [PipelineEditorController.error]. Styling mirrors [_SaveValidationErrorBanner]
// so the editor has one visual treatment for save-time failures; unlike the
// old dead-end full-screen error text, this keeps the canvas/YAML view
// rendered underneath so the user can retry, keep editing, or navigate away.
class _SaveErrorBanner extends StatelessWidget {
  const _SaveErrorBanner({
    required this.message,
    required this.details,
    required this.onRetry,
    required this.onDismiss,
    this.onAskHelper,
  });

  final String message;
  final Object? details;
  final VoidCallback onRetry;
  final VoidCallback onDismiss;
  final VoidCallback? onAskHelper;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: PipelineEditorScreen.saveErrorBannerKey,
      width: double.infinity,
      color: scheme.errorContainer,
      child: Row(
        children: [
          Expanded(
            child: ErrorNotice(
              message: message,
              onRetry: onRetry,
              details: details,
              compact: true,
              onErrorContainer: true,
            ),
          ),
          if (onAskHelper != null)
            TextButton(
              key: PipelineEditorScreen.askHelperSchemaKey,
              onPressed: onAskHelper,
              child: const Text('Ask AI helper'),
            ),
          IconButton(
            icon: Icon(Icons.close, color: scheme.onErrorContainer, size: 16),
            onPressed: onDismiss,
          ),
        ],
      ),
    );
  }
}

// REQ-PIPELINE-071 AC-011/AC-012: banner surfacing the implicit open/save
// trigger's best-effort `stub_run_warning`. A distinct amber "warning" tone
// (not the error-red the other inline banners above use) since this is
// advisory -- the open/save/install action it accompanies already
// succeeded (AC-010); it is never a rejection.
class _StubRunWarningBanner extends StatelessWidget {
  const _StubRunWarningBanner({
    required this.message,
    required this.onDismiss,
  });

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final status = context.tokens.status;
    return InkWell(
      key: PipelineEditorScreen.stubRunWarningBannerKey,
      onTap: onDismiss,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpacing.md),
        color: status.waitingForHuman.withValues(alpha: 0.12),
        child: Row(
          children: [
            Icon(Icons.warning_amber_outlined, color: status.waitingText, size: 18),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                message,
                style: TextStyle(color: status.waitingText, fontSize: AppTypeScale.body.fontSize),
              ),
            ),
            Icon(Icons.close, color: status.waitingText, size: 16),
          ],
        ),
      ),
    );
  }
}

// REQ-UI-102 AC-1: permanent banner for a first-party pack pipeline the
// server marked read-only. Unlike [_FirstPartyCopyBanner] (a save-time
// refusal the user can dismiss) this state holds for as long as the
// document is open, so there is no dismiss action -- only the offer to
// copy it into the workspace and make it editable in place.
class _ReadOnlyBanner extends StatelessWidget {
  const _ReadOnlyBanner({
    super.key,
    required this.reason,
    required this.targetPath,
    required this.onCopy,
    this.onAskHelper,
  });

  final String? reason;
  final String? targetPath;
  final VoidCallback? onCopy;
  final VoidCallback? onAskHelper;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      color: scheme.surfaceContainerHighest,
      child: Row(
        children: [
          Icon(Icons.lock_outline, color: scheme.onSurfaceVariant, size: 18),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              reason ?? 'This pipeline is read-only.',
              style: AppTypeScale.body.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          if (onCopy != null) ...[
            const SizedBox(width: AppSpacing.sm),
            Tooltip(
              message: targetPath != null
                  ? AppTooltips.editor.copyIntoWorkspace(targetPath!)
                  : '',
              child: FilledButton(
                key: PipelineEditorScreen.copyIntoWorkspaceButtonKey,
                onPressed: onCopy,
                child: const Text('Copy to workspace'),
              ),
            ),
          ],
          if (onAskHelper != null) ...[
            const SizedBox(width: AppSpacing.sm),
            OutlinedButton(
              key: PipelineEditorScreen.askHelperReadOnlyKey,
              onPressed: onAskHelper,
              child: const Text('Ask AI helper'),
            ),
          ],
        ],
      ),
    );
  }
}

// REQ-UI-079 AC-001: actionable banner shown when a save is refused because
// the pipeline belongs to a first-party pack. Unlike its sibling banners,
// the container itself is NOT a whole-surface InkWell — a stray tap must not
// dismiss an offer the user was reaching for (AC-005). Same
// errorContainer/onErrorContainer treatment as the other save-time banners
// so the editor keeps one visual language, but with three children instead
// of a bare tap-to-dismiss row.
class _FirstPartyCopyBanner extends StatelessWidget {
  const _FirstPartyCopyBanner({
    required this.message,
    required this.targetPath,
    required this.onCopy,
    required this.onDismiss,
    this.onAskHelper,
  });

  final String message;
  final String? targetPath;
  final VoidCallback? onCopy;
  final VoidCallback onDismiss;
  final VoidCallback? onAskHelper;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: PipelineEditorScreen.firstPartyCopyBannerKey,
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      color: scheme.errorContainer,
      child: Row(
        children: [
          Icon(Icons.error_outline, color: scheme.onErrorContainer, size: 18),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              // The server's own wording — do not re-word it.
              message,
              style: TextStyle(color: scheme.onErrorContainer, fontSize: AppTypeScale.body.fontSize),
            ),
          ),
          if (onCopy != null) ...[
            const SizedBox(width: AppSpacing.sm),
            Tooltip(
              message: targetPath != null
                  ? AppTooltips.editor.copyIntoWorkspace(targetPath!)
                  : '',
              child: TextButton(
                key: PipelineEditorScreen.copyIntoWorkspaceButtonKey,
                onPressed: onCopy,
                child: const Text('Copy to workspace'),
              ),
            ),
          ],
          if (onAskHelper != null)
            TextButton(
              key: PipelineEditorScreen.askHelperReadOnlyKey,
              onPressed: onAskHelper,
              child: const Text('Ask AI helper'),
            ),
          Tooltip(
            message: AppTooltips.editor.dismissCopyOffer,
            child: IconButton(
              key: PipelineEditorScreen.copyOfferDismissKey,
              icon: Icon(Icons.close, color: scheme.onErrorContainer, size: 16),
              onPressed: onDismiss,
            ),
          ),
        ],
      ),
    );
  }
}

// REQ-PIPELINE-071 AC-011: result dialog for the on-demand "Stub Run"
// toolbar action. Shows the invocation error when the CLI subprocess
// itself failed, otherwise a summary of the [StubRunReport]: overall
// pass/fail, per-path outcomes, unreachable branches, and non-derivable
// fan-outs -- the same signal the CLI's `stub-run` subcommand and the CI
// enumeration gate already report on.
class _StubRunResultDialog extends StatelessWidget {
  const _StubRunResultDialog({
    required this.report,
    required this.error,
    required this.onRetry,
  });

  final StubRunReport? report;
  final String? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      key: PipelineEditorScreen.stubRunResultDialogKey,
      title: const Text('Stub run'),
      content: SizedBox(
        width: 360,
        child: _buildContent(context, scheme),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  Widget _buildContent(BuildContext context, ColorScheme scheme) {
    if (error != null) {
      return ErrorNotice(
        message: 'The stub run did not complete.',
        onRetry: onRetry,
        details: error,
        compact: true,
      );
    }
    final report = this.report;
    if (report == null) {
      return const Text('Stub run produced no report.');
    }
    final failing = report.failingPaths;
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                report.isClean ? Icons.check_circle : Icons.error_outline,
                color: report.isClean
                    ? context.tokens.status.succeeded
                    : scheme.error,
                size: 18,
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                '${report.coveredPathCount}/${report.pathCount} paths covered',
              ),
            ],
          ),
          if (failing.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Text('Failing paths', style: Theme.of(context).textTheme.titleSmall),
            for (final path in failing)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  '${path.pathId}: ${path.error ?? "failed"}',
                  style: TextStyle(color: scheme.error, fontSize: AppTypeScale.label.fontSize),
                ),
              ),
          ],
          if (report.unreachableBranches.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Text('Unreachable branches',
                style: Theme.of(context).textTheme.titleSmall),
            for (final branch in report.unreachableBranches)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  '${branch.nodeId}.${branch.channel}',
                  style: TextStyle(fontSize: AppTypeScale.label.fontSize),
                ),
              ),
          ],
          if (report.nonDerivableFanouts.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Text('Non-derivable fan-outs',
                style: Theme.of(context).textTheme.titleSmall),
            for (final fanout in report.nonDerivableFanouts)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  fanout,
                  style: TextStyle(fontSize: AppTypeScale.label.fontSize),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

// REQ-UI-079 AC-003: confirmation dialog shown when the copy-into-workspace
// target already exists. Returns `true` via Navigator.pop when the user
// chooses to overwrite; `false`/null (dismissed) when the user cancels —
// both treated as decline, matching the convention _ExitAction already uses.
class _OverwriteConfirmDialog extends StatelessWidget {
  const _OverwriteConfirmDialog({required this.targetPaths});

  final List<String> targetPaths;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: PipelineEditorScreen.overwriteConfirmDialogKey,
      title: Text(targetPaths.length > 1
          ? 'Overwrite existing files?'
          : 'Overwrite existing pipeline?'),
      content: targetPaths.length > 1
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('These files already exist and would be overwritten:'),
                for (final path in targetPaths)
                  Text(path, key: PipelineEditorScreen.overwriteTargetPathKey(path)),
              ],
            )
          : Text(
              'A pipeline already exists at ${targetPaths.single}. Overwrite it with this copy?',
            ),
      actions: [
        Tooltip(
          message: AppTooltips.editor.cancelDialog,
          child: TextButton(
            key: PipelineEditorScreen.overwriteCancelKey,
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
        ),
        Tooltip(
          message: AppTooltips.editor.confirmOverwrite,
          child: FilledButton(
            key: PipelineEditorScreen.overwriteConfirmKey,
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Overwrite'),
          ),
        ),
      ],
    );
  }
}

// Dialog that lets the user pick a node type before adding it to the canvas.
class _NodeTypePickerDialog extends StatelessWidget {
  const _NodeTypePickerDialog();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Select node type'),
      content: SizedBox(
        width: 280,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final kind in creatableDagNodeKinds)
              _buildOption(context, kind),
          ],
        ),
      ),
      actions: [
        Tooltip(
          message: AppTooltips.editor.pickNodeType,
          child: TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
        ),
      ],
    );
  }

  Widget _buildOption(BuildContext context, DagNodeKind kind) {
    final style = EditorNodeStyle.forKind(kind, context.tokens.kind);
    return Tooltip(
      message: AppTooltips.canvas.kindTooltip(kind),
      child: ListTile(
        leading: Icon(style.icon, color: style.color),
        title: Text(style.label),
        onTap: () => Navigator.of(context).pop(kind),
      ),
    );
  }
}

// Pipeline-level settings dialog (REQ-PIPELINE-015 AC-006).
class _PipelineSettingsDialog extends StatefulWidget {
  const _PipelineSettingsDialog({
    required this.autoStart,
    required this.onAutoStartChanged,
  });

  final bool autoStart;
  final ValueChanged<bool> onAutoStartChanged;

  @override
  State<_PipelineSettingsDialog> createState() =>
      _PipelineSettingsDialogState();
}

// REQ-UI-031 AC-004: confirmation dialog shown when the user presses Run
// while the editor has unsaved edits. Returns `true` via Navigator.pop when
// the user chooses to save and run; `false` (or null when the dialog is
// dismissed via barrier tap) when the user cancels.
class _SaveAndRunDialog extends StatelessWidget {
  const _SaveAndRunDialog();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: PipelineEditorScreen.saveAndRunDialogKey,
      title: const Text('Save and run?'),
      content: const Text(
        'The pipeline has unsaved edits. Save the changes and run the pipeline?',
      ),
      actions: [
        Tooltip(
          message: AppTooltips.editor.cancelDialog,
          child: TextButton(
            key: PipelineEditorScreen.saveAndRunCancelKey,
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
        ),
        Tooltip(
          message: AppTooltips.editor.saveAndRun,
          child: FilledButton(
            key: PipelineEditorScreen.saveAndRunConfirmKey,
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Save and run'),
          ),
        ),
      ],
    );
  }
}

// Placeholder Listenable used when the editor was constructed without an
// overview controller (REQ-UI-031). ListenableBuilder requires a non-null
// listenable; this no-op never fires notifications, so the button rebuilds
// only via the editor's own setState path.
class _NullListenable extends Listenable {
  const _NullListenable();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

// REQ-UI-056 AC-003: dialog picker shown when two or more active runs exist
// for the pipeline being edited. Lists each run with its identifier and start
// timestamp; selecting an entry returns the chosen [RunningRunView] so the
// caller can navigate to the run detail screen.
class _ActiveRunPickerDialog extends StatelessWidget {
  const _ActiveRunPickerDialog({required this.runs});

  final List<RunningRunView> runs;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: PipelineEditorScreen.activeRunPickerKey,
      title: const Text('Select active run'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final run in runs)
              ListTile(
                leading: const Icon(Icons.play_circle_outline),
                title: Text(run.shortRunId),
                // REQ-UI-089 AC-004: routed through the one shared formatter
                // (this dialog's own `_formatStartedAt` duplicated the same
                // second/minute/hour/day bucketing `relative_time.dart` now
                // owns) so the picker's timestamp also carries the absolute
                // ISO value in a tooltip, like every other rendering site.
                subtitle: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('${runStatusLabel(run.run.status)} · '),
                    RelativeTimestamp(run.run.startedAt),
                  ],
                ),
                onTap: () => Navigator.of(context).pop(run),
              ),
          ],
        ),
      ),
      actions: [
        Tooltip(
          message: AppTooltips.editor.cancelDialog,
          child: TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
        ),
      ],
    );
  }
}

class _PipelineSettingsDialogState extends State<_PipelineSettingsDialog> {
  late bool _autoStart = widget.autoStart;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Pipeline settings'),
      content: SizedBox(
        width: 360,
        child: SwitchListTile(
          key: PipelineEditorScreen.autoStartSwitchKey,
          title: const Text('Auto-start'),
          // Shown as a permanently-visible subtitle rather than a hover
          // tooltip: this dialog has room for it, and a hover tooltip would
          // just duplicate text already on screen at all times.
          subtitle: Text(AppTooltips.editor.autoStart),
          value: _autoStart,
          onChanged: (value) {
            setState(() => _autoStart = value);
            widget.onAutoStartChanged(value);
          },
        ),
      ),
      actions: [
        Tooltip(
          message: AppTooltips.editor.closeDialog,
          child: TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ),
      ],
    );
  }
}
