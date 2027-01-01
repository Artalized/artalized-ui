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

import '../../config/feature_flags.dart';
import '../../models/incident.dart';
import '../../monitor/pipeline_monitor_api_service.dart';
import '../../monitor/pipeline_monitor_controller.dart';
import '../../shell/collapsed_edge_bar.dart';
import '../../shell/resizable_splitter.dart';
import '../../shell/workbench_preferences.dart';
import '../../theme/app_breakpoints.dart';
import '../../tooltips/app_tooltips.dart';
import '../../widgets/canvas_dag_renderer.dart';
import '../../widgets/dag_renderer.dart';
import '../../widgets/error_notice.dart';
import '../pipeline_monitor_screen.dart';
import 'monitor_inspector.dart';
import 'monitor_run_header.dart';
import 'monitor_scope_bar.dart';
import 'monitor_validation_errors_panel.dart';

// REQ-UI-083 task-05: the monitor's layout -- run header, DAG pane and the
// tabbed inspector -- extracted unchanged (loadState checks, focus-clearing
// Listener, DAG/detail split) from the former `_PipelineMonitorScreenState._buildBody`.
class MonitorCockpitBody extends StatelessWidget {
  const MonitorCockpitBody({
    super.key,
    required this.controller,
    required this.service,
    this.workspacePath,
    this.chatUnreadByNode = const {},
    // REQ-UI-083 task-08 (AC-005): the run header's Run/Pause/Stop/Restart
    // controls, forwarded unchanged to `MonitorRunHeader.controlsSlot`. Built
    // one level up (in `PipelineMonitorScreen`), which is where the `Project`
    // /`Pipeline` the launcher dialog needs are available.
    this.controlsSlot,
    // REQ-UI-091 AC 3: the run-header actions row (Open in editor, Run test
    // cases, renderer toggle, chat icon) that used to live on this screen's
    // own `AppBar`. Built one level up in `PipelineMonitorScreen`, forwarded
    // unchanged to `MonitorRunHeader.actionsSlot`.
    this.actionsSlot,
    // REQ-UI-125 AC-003: the project whose workbench blob persists the
    // inspector width. Null (a standalone mount) keeps the width in memory.
    this.projectId,
    this.runFixScope,
  });

  final PipelineMonitorController controller;
  final PipelineMonitorApiService? service;
  final String? workspacePath;

  /// REQ-UI-134: puts its child under the scope that offers the failed-run
  /// helper. Null offers none.
  final Widget Function(Widget child)? runFixScope;
  final Map<String, bool> chatUnreadByNode;
  final Widget? controlsSlot;
  final Widget? actionsSlot;
  final String? projectId;

  /// REQ-PLATFORM-075 AC 4: the panel listing why a run refused to start, and
  /// the row for the error at an index.
  static const validationErrorsPanelKey = Key('monitor-validation-errors');
  static Key validationErrorRowKey(int index) =>
      Key('monitor-validation-error-$index');

  static const inspectorSheetKey = Key('monitor-inspector-sheet');
  static const inspectorSheetCloseKey = Key('monitor-inspector-sheet-close');

  /// REQ-UI-100 AC-002: the medium-width inspector sheet's floor and share of
  /// the window.
  static const double inspectorSheetMinWidth = 320;
  static const double inspectorSheetWidthFraction = 0.4;

  /// REQ-UI-125: the desktop inspector's drag handle, divider, collapse
  /// control, collapsed edge bar and pane (the width-bearing box that holds
  /// the collapse control and the inspector).
  static const inspectorSplitterKey = Key('monitor-inspector-splitter');
  static const inspectorDividerKey = Key('monitor-inspector-divider');
  static const inspectorCollapseKey = Key('monitor-inspector-collapse');
  static const inspectorExpandKey = Key('monitor-inspector-expand');
  static const inspectorDockKey = Key('monitor-inspector-dock');

  /// REQ-UI-125 AC-003: the clamp bounds. The inspector never narrows below
  /// the editor inspector's 240; the canvas never narrows below 320.
  static const double inspectorMinWidth = 240;
  static const double canvasMinWidth = 320;

  /// REQ-UI-125 AC-002: the share of the body the inspector takes the first
  /// time it opens in a project, so the canvas keeps two thirds by default.
  static const double inspectorDefaultFraction = 1 / 3;

  /// REQ-UI-100 AC-005: the phone inspector, pushed as a full-screen page.
  static const inspectorPageKey = Key('monitor-inspector-page');
  static const inspectorPageBackKey = Key('monitor-inspector-page-back');

  // REQ-UI-087 task-03: the DAG pane, built once and shared by both the
  // expanded `Row` layout and the compact canvas -- neither layout
  // constructs its own copy of `_DagOverviewPane`.
  Widget _buildDagPane(DagRenderer renderer) {
    // Listener clears any active text-field focus (e.g. the HITL inline
    // input) the moment a pointer touches the canvas, before Flutter's
    // gesture arena runs. Without this, Flutter's focus management can
    // consume the first tap to dismiss the keyboard, leaving the user
    // unable to tap other nodes.
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => FocusManager.instance.primaryFocus?.unfocus(),
      child: _DagOverviewPane(
        key: PipelineMonitorScreen.dagOverviewViewKey,
        controller: controller,
        renderer: renderer,
        nodeUnreadChat: chatUnreadByNode,
        onNodeTap: (nodeId) => controller.selectNode(nodeId),
        onBackgroundTap: () => controller.clearNodeSelection(),
      ),
    );
  }

  // The public test-finder key sits on the KeyedSubtree so the private
  // GlobalKey can address the pane's state directly.
  Widget _buildInspectorPane() {
    return KeyedSubtree(
      key: PipelineMonitorScreen.nodeDetailViewKey,
      // Scoped on its own: on a phone the pane is a pushed page, outside this
      // widget's subtree.
      child: _inRunFixScope(
        MonitorNodeDetailPane(
          controller: controller,
          service: service,
          workspacePath: workspacePath,
        ),
      ),
    );
  }

  Widget _inRunFixScope(Widget child) => runFixScope?.call(child) ?? child;

  @override
  Widget build(BuildContext context) {
    if (controller.loadState == MonitorLoadState.loading) {
      return const Center(
        key: PipelineMonitorScreen.loadingKey,
        child: CircularProgressIndicator(),
      );
    }
    if (controller.loadState == MonitorLoadState.error) {
      final runNotInProject = controller.runNotInProjectMessage;
      return Center(
        key: PipelineMonitorScreen.errorKey,
        child: ErrorNotice(
          message: runNotInProject ?? 'Could not load this run.',
          onRetry: () => controller.initialize(),
          details: runNotInProject == null ? controller.error : null,
        ),
      );
    }

    final flags = context.watch<FeatureFlags>();
    final DagRenderer renderer = flags.useCanvasRenderer
        ? const CanvasDagRenderer()
        : const ListDagRenderer();

    final dagPane = _buildDagPane(renderer);
    final inspectorPane = _buildInspectorPane();
    final widthClass = context.widthClass;
    final isCompact = widthClass == AppWidthClass.compact;

    final body = Column(
      children: [
        MonitorRunHeader(
          runs: controller.runs,
          selectedRun: controller.selectedRun,
          onChanged: (run) => controller.selectRun(run),
          controller: controller,
          service: service,
          controlsSlot: controlsSlot,
          actionsSlot: actionsSlot,
        ),
        MonitorScopeBar(controller: controller),
        if (MonitorValidationErrorsPanel.appliesTo(controller.selectedRun))
          MonitorValidationErrorsPanel(
            key: validationErrorsPanelKey,
            run: controller.selectedRun!,
            rowKey: validationErrorRowKey,
          ),
        Expanded(
          child: isCompact
              ? _CompactMonitor(
                  controller: controller,
                  dagPane: dagPane,
                  inspectorPane: inspectorPane,
                )
              : widthClass == AppWidthClass.medium
              ? _buildMediumStack(context, dagPane, inspectorPane)
              : _ExpandedMonitor(
                  controller: controller,
                  projectId: projectId,
                  dagPane: dagPane,
                  inspectorPane: inspectorPane,
                ),
        ),
      ],
    );
    return _inRunFixScope(body);
  }

  // REQ-UI-100 AC-002: at medium width the canvas keeps the full body width
  // and the inspector opens as an end-side sheet over it while a node is
  // selected, never narrower than [inspectorSheetMinWidth].
  Widget _buildMediumStack(
    BuildContext context,
    Widget dagPane,
    Widget inspectorPane,
  ) {
    final windowWidth = MediaQuery.sizeOf(context).width;
    return LayoutBuilder(
      builder: (context, constraints) {
        final sheetWidth = (windowWidth * inspectorSheetWidthFraction)
            .clamp(inspectorSheetMinWidth, double.infinity)
            .clamp(0.0, constraints.maxWidth);
        return Stack(
          children: [
            Positioned.fill(child: dagPane),
            if (controller.selectedNodeId != null)
              Positioned(
                top: 0,
                bottom: 0,
                right: 0,
                width: sheetWidth,
                child: Material(
                  key: inspectorSheetKey,
                  elevation: 8,
                  color: Theme.of(context).colorScheme.surface,
                  child: Column(
                    children: [
                      Align(
                        alignment: Alignment.centerRight,
                        child: IconButton(
                          key: inspectorSheetCloseKey,
                          icon: const Icon(Icons.close),
                          tooltip: 'Close inspector',
                          onPressed: controller.clearNodeSelection,
                        ),
                      ),
                      Expanded(child: inspectorPane),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

// REQ-UI-125: the desktop (expanded-width) layout. The DAG canvas takes the
// whole body; the inspector appears beside it only while a node is selected,
// at the width the user last set for this project (one third of the body the
// first time), behind a drag handle, and can be put away to an edge bar. The
// fixed 50/50 split this replaces is gone, not kept behind a flag.
class _ExpandedMonitor extends StatefulWidget {
  const _ExpandedMonitor({
    required this.controller,
    required this.projectId,
    required this.dagPane,
    required this.inspectorPane,
  });

  final PipelineMonitorController controller;
  final String? projectId;
  final Widget dagPane;
  final Widget inspectorPane;

  @override
  State<_ExpandedMonitor> createState() => _ExpandedMonitorState();
}

class _ExpandedMonitorState extends State<_ExpandedMonitor> {
  // The splitter handle (6) plus the 1px divider beside the inspector.
  static const double _splitterThickness = 6;
  static const double _dividerThickness = 1;
  static const double _collapseControlExtent = 28;

  WorkbenchPreferences? _preferences;

  // False only while a persisted width is still being read, so the inspector
  // never opens at the one-third default and then jumps to the saved width.
  bool _widthLoaded = false;

  // The persisted or dragged width; null until the user sets one.
  double? _width;

  @override
  void initState() {
    super.initState();
    _loadWidth();
  }

  // A feature-detect so a standalone mount (a test with no workbench shell
  // above it) keeps the in-memory default instead of throwing.
  Future<void> _loadWidth() async {
    final projectId = widget.projectId;
    final WorkbenchPreferences preferences;
    try {
      preferences = context.read<WorkbenchPreferences>();
    } on ProviderNotFoundException {
      _widthLoaded = true;
      return;
    }
    if (projectId == null) {
      _widthLoaded = true;
      return;
    }
    _preferences = preferences;
    final state = await preferences.load(projectId);
    if (!mounted) return;
    setState(() {
      _width ??= state.monitorInspectorWidth;
      _widthLoaded = true;
    });
  }

  // Read-modify-write against the freshest persisted state, called only on
  // drag end (never per drag frame: a shared_preferences write per pointer
  // move visibly jars the drag on the Linux desktop engine), so a concurrent
  // shell write of the sidebar or bottom panel geometry is never clobbered.
  Future<void> _persistWidth(double width) async {
    final preferences = _preferences;
    final projectId = widget.projectId;
    if (preferences == null || projectId == null) return;
    await preferences.update(
      projectId,
      (current) => current.copyWith(monitorInspectorWidth: width),
    );
  }

  double _maxWidth(double bodyWidth) {
    final room =
        bodyWidth -
        MonitorCockpitBody.canvasMinWidth -
        _splitterThickness -
        _dividerThickness;
    return room < MonitorCockpitBody.inspectorMinWidth
        ? MonitorCockpitBody.inspectorMinWidth
        : room;
  }

  double _displayWidth(double bodyWidth) {
    final wanted =
        _width ?? bodyWidth * MonitorCockpitBody.inspectorDefaultFraction;
    return wanted.clamp(
      MonitorCockpitBody.inspectorMinWidth,
      _maxWidth(bodyWidth),
    );
  }

  Widget _buildInspectorDock(BuildContext context, double width) {
    return SizedBox(
      key: MonitorCockpitBody.inspectorDockKey,
      width: width,
      child: Column(
        children: [
          // A slim header: the inspector's lazily built tab content is
          // height-sensitive, so the control costs 28 px rather than a
          // full-size icon button row.
          Align(
            alignment: Alignment.centerRight,
            child: IconButton(
              key: MonitorCockpitBody.inspectorCollapseKey,
              icon: const Icon(Icons.keyboard_double_arrow_right),
              iconSize: 18,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(
                width: _collapseControlExtent,
                height: _collapseControlExtent,
              ),
              visualDensity: VisualDensity.compact,
              tooltip: AppTooltips.monitor.collapseInspector,
              onPressed: widget.controller.collapseInspector,
            ),
          ),
          Expanded(child: widget.inspectorPane),
        ],
      ),
    );
  }

  // The widgets that sit after the canvas: nothing with no selection (or
  // while the persisted width loads), the edge bar while collapsed, otherwise
  // the splitter, divider and inspector dock.
  List<Widget> _buildInspectorSide(BuildContext context, double bodyWidth) {
    final controller = widget.controller;
    if (controller.selectedNodeId == null || !_widthLoaded) {
      return const <Widget>[];
    }
    if (controller.inspectorCollapsed) {
      return [
        CollapsedEdgeBar(
          key: MonitorCockpitBody.inspectorExpandKey,
          label: 'Inspector',
          expandIcon: Icons.chevron_left,
          tooltip: AppTooltips.monitor.expandInspector,
          onTap: controller.expandInspector,
        ),
      ];
    }
    final width = _displayWidth(bodyWidth);
    return [
      ResizableSplitter(
        key: MonitorCockpitBody.inspectorSplitterKey,
        axis: Axis.horizontal,
        extent: width,
        minExtent: MonitorCockpitBody.inspectorMinWidth,
        maxExtent: _maxWidth(bodyWidth),
        thickness: _splitterThickness,
        // The handle sits on the inspector's left edge, so dragging it left
        // (a negative dx) grows the inspector.
        invert: true,
        onChanged: (value) => setState(() => _width = value),
        onDragEnd: (value) {
          setState(() => _width = value);
          unawaited(_persistWidth(value));
        },
      ),
      const VerticalDivider(
        key: MonitorCockpitBody.inspectorDividerKey,
        width: _dividerThickness,
      ),
      _buildInspectorDock(context, width),
    ];
  }

  // The canvas is always the Row's first child, so selecting a node, resizing
  // or collapsing never remounts it and its pan and zoom survive.
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: widget.dagPane),
          ..._buildInspectorSide(context, constraints.maxWidth),
        ],
      ),
    );
  }
}

// REQ-UI-100 AC-005: at compact width the canvas fills the body alone and
// selecting a node pushes the inspector as a full-screen page on the nearest
// `Navigator` (inside `CompactShell`, its content host's nested navigator, so
// the bottom nav bar stays). Replaces the REQ-UI-087 two-page `PageView`:
// with no page-swipe physics left, horizontal canvas drags always reach the
// `InteractiveViewer`. Popping the page clears the node selection.
class _CompactMonitor extends StatefulWidget {
  const _CompactMonitor({
    required this.controller,
    required this.dagPane,
    required this.inspectorPane,
  });

  final PipelineMonitorController controller;
  final Widget dagPane;
  final Widget inspectorPane;

  @override
  State<_CompactMonitor> createState() => _CompactMonitorState();
}

class _CompactMonitorState extends State<_CompactMonitor> {
  Route<void>? _inspectorRoute;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_scheduleSync);
    // Deep link (`initialNodeId`): the selection already exists on first build.
    _scheduleSync();
  }

  @override
  void didUpdateWidget(_CompactMonitor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_scheduleSync);
      widget.controller.addListener(_scheduleSync);
      _scheduleSync();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_scheduleSync);
    super.dispose();
  }

  void _scheduleSync() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncInspectorPage());
  }

  void _syncInspectorPage() {
    if (!mounted) return;
    final route = _inspectorRoute;
    final hasSelection = widget.controller.selectedNodeId != null;
    if (hasSelection && route == null) {
      _pushInspectorPage();
    } else if (!hasSelection && route != null) {
      _inspectorRoute = null;
      if (route.isActive) Navigator.of(context).removeRoute(route);
    }
  }

  static const double _lowPageHeight = 240;

  /// Whether the page's title bar makes room for the field being typed in.
  static bool _yieldsToKeyboard(BuildContext context, double pageHeight) {
    // An enclosing Scaffold has already taken the keyboard off the page's
    // height, and then hides its inset from MediaQuery but not from the view.
    final overlap = MediaQuery.viewInsetsOf(context).bottom;
    return pageHeight - overlap < _lowPageHeight &&
        View.of(context).viewInsets.bottom > 0;
  }

  void _pushInspectorPage() {
    final route = MaterialPageRoute<void>(
      builder: (_) => LayoutBuilder(
        builder: (pageContext, constraints) => Scaffold(
          key: MonitorCockpitBody.inspectorPageKey,
          appBar: _yieldsToKeyboard(pageContext, constraints.maxHeight)
              ? null
              : AppBar(
                  leading: BackButton(
                    key: MonitorCockpitBody.inspectorPageBackKey,
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  title: const Text('Inspector'),
                ),
          body: widget.inspectorPane,
        ),
      ),
    );
    _inspectorRoute = route;
    Navigator.of(context).push(route).whenComplete(() {
      if (_inspectorRoute == route) {
        _inspectorRoute = null;
        if (mounted) widget.controller.clearNodeSelection();
      }
    });
  }

  @override
  Widget build(BuildContext context) => widget.dagPane;
}

class _DagOverviewPane extends StatelessWidget {
  const _DagOverviewPane({
    super.key,
    required this.controller,
    required this.renderer,
    required this.onNodeTap,
    this.nodeUnreadChat = const {},
    this.onBackgroundTap,
  });

  final PipelineMonitorController controller;
  final DagRenderer renderer;
  final ValueChanged<String> onNodeTap;
  // Maps nodeId → true for nodes with at least one unread chat message.
  final Map<String, bool> nodeUnreadChat;
  // Called when the user taps empty canvas space (deselects the active node).
  final VoidCallback? onBackgroundTap;

  @override
  Widget build(BuildContext context) {
    final flags = context.watch<FeatureFlags>();
    final view = controller.dagViewWith(showSkipped: flags.showSkippedNodes);
    if (view == null) {
      // REQ-PLATFORM-075 AC 4: a run refused at startup may have no recorded
      // graph; the errors panel above says why, so this is not the bare
      // "no data" notice of a run whose data failed to load.
      if (MonitorValidationErrorsPanel.appliesTo(controller.selectedRun)) {
        return const Center(
          child: Text('The pipeline did not start, so no graph was recorded.'),
        );
      }
      return const Center(child: Text('No pipeline data available.'));
    }

    final answerRequest = controller.answerRequest;
    final dag = renderer.render(
      view: view,
      selectedNodeId: controller.selectedNodeId,
      onNodeTap: onNodeTap,
      onGroupToggle: controller.toggleGroup,
      showSkipped: flags.showSkippedNodes,
      onShowSkippedChanged: (value) => flags.showSkippedNodes = value,
      nodeUnreadChat: nodeUnreadChat,
      nodeRecoveredByWatchdog: _buildRecoveredMap(),
      nodeWatchdogAttemptedRecovery: _buildWatchdogAttemptedMap(),
      nodeWatchdogNotAttempted: _buildWatchdogNotAttemptedMap(),
      // REQ-UI-096 AC2/AC3: an answer request centres its node.
      centerRequest: answerRequest == null
          ? null
          : DagCenterRequest(
              nodeId: answerRequest.nodeId,
              sequence: answerRequest.sequence,
            ),
    );

    final bgTap = onBackgroundTap;
    if (bgTap == null) return dag;

    // GestureDetector with translucent behaviour sits behind nodes in the
    // gesture arena: node taps win (deeper recognizer), background taps fire
    // only when no node is under the pointer.
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: bgTap,
      child: dag,
    );
  }

  // REQ-UI-078 AC-001: nodeId → true for every node whose folded output
  // carries the Agent Watchdog's recovered marker.
  Map<String, bool> _buildRecoveredMap() {
    final result = <String, bool>{};
    for (final entry in controller.nodeOutputs.entries) {
      if (entry.value.recoveredByWatchdog) {
        result[entry.key] = true;
      }
    }
    return result;
  }

  // REQ-UI-078 AC-003: nodeId → true for every failed node whose correlated
  // incident carries a genuine Agent Watchdog recovery attempt.
  Map<String, bool> _buildWatchdogAttemptedMap() {
    final result = <String, bool>{};
    for (final incident in controller.incidents) {
      final nodeId = incident.nodeId;
      if (nodeId == null) continue;
      if (incident.attemptedRecoveryNote != null) {
        result[nodeId] = true;
      }
    }
    return result;
  }

  // REQ-UI-115 AC-002: nodeId -> the reason an enabled Agent Watchdog did not
  // attempt recovery of the failed node, as the server derived it.
  Map<String, WatchdogNotAttempted> _buildWatchdogNotAttemptedMap() {
    final result = <String, WatchdogNotAttempted>{};
    for (final incident in controller.incidents) {
      final nodeId = incident.nodeId;
      final notAttempted = incident.watchdogNotAttempted;
      if (nodeId == null || notAttempted == null) continue;
      result[nodeId] = notAttempted;
    }
    return result;
  }
}
