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
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../incidents/incidents_api_service.dart';
import '../incidents/incidents_controller.dart';
import '../models/project.dart';
import '../monitor/pipeline_monitor_api_service.dart';
import '../projects/project_list_controller.dart';
import '../pipelines/pipeline_api_service.dart';
import '../pipelines/pipeline_overview_api_service.dart';
import '../pipelines/pipeline_overview_controller.dart';
import '../running/launched_runs_registry.dart';
import '../running/project_attention_controller.dart';
import '../running/running_pipelines_api_service.dart';
import '../running/running_pipelines_controller.dart';
import '../theme/app_breakpoints.dart';
import '../theme/app_tokens.dart';
import '../widgets/run_event_toast.dart';
import 'collapsed_edge_bar.dart';
import 'compact/compact_shell.dart';
import 'resizable_splitter.dart';
import 'unsaved_changes.dart';
import 'unsent_input_store.dart';
import 'workbench_activity_controller.dart';
import 'workbench_bottom_panel.dart';
import 'workbench_bottom_panel_controller.dart';
import 'workbench_breadcrumbs.dart';
import 'workbench_preferences.dart';
import 'workbench_project_actions.dart';
import 'workbench_rail.dart';
import 'workbench_region_focus.dart';
import 'workbench_sidebar.dart';
import 'workbench_shortcuts_host.dart';
import 'workbench_status_bar.dart';
import 'workbench_page.dart';
import 'workbench_page_body_builder.dart';
import 'workbench_page_controller.dart';
import 'workbench_page_host.dart';
import 'workbench_thread_unread_source.dart';

// REQ-UI-082: the persistent workbench shell that replaces the pushed-route
// stack. Lays out six fixed regions -- rail, sidebar, breadcrumbs, page host,
// bottom panel and status bar -- none of which is reached through a back
// affordance (AC-005), so the `Scaffold` below carries no `AppBar`: an
// `AppBar` is exactly what supplies Flutter's automatic `BackButton`.
//
// Composition root: every controller a shell region depends on is built
// once here, scoped to the active project, and handed down through
// `provider` -- `WorkbenchPageController` and `WorkbenchPreferences` (last
// page + geometry), the active `Project` itself, plus the project-scoped
// activity sources (`RunningPipelinesController`, `IncidentsController`,
// `PipelineOverviewController`, composed into `WorkbenchActivityController`)
// every Group 2 region reads via `context.watch`. This mirrors the existing
// per-project composition pattern -- one subscription per concern, shared rather than
// rebuilt per region (Single Source of Truth per Concern). Each of the six
// slots below is filled by a private placeholder widget that a Group 2 task
// replaces with its own region by swapping that one constructor call -- see
// each placeholder's doc comment.
///
/// Switching project (the sidebar's switcher, AC-002) re-points every one
/// of those controllers at the new project id in place via
/// [switchProject], provided down as [WorkbenchProjectSwitcher] -- it does
/// not remount this widget or the app above it.
class WorkbenchShell extends StatefulWidget {
  const WorkbenchShell({
    super.key,
    required this.project,
    this.onProjectSwitched,
    this.onNoProjectAvailable,
  });

  final Project project;

  /// REQ-UI-094 AC-3: called with the new project once an in-place
  /// [switchProject] (the rail's project switcher) has committed, so the
  /// caller can record it as the user's last active project. Not called for
  /// the initial mount, a no-op switch (same project id), or a switch a
  /// later one superseded before this one's `await` resolved -- see
  /// [switchProject]'s own doc comment for exactly where it fires.
  final ValueChanged<Project>? onProjectSwitched;

  /// REQ-UI-120: called when the active project was removed and no project
  /// remains to switch to, so the caller can show its no-project state.
  final VoidCallback? onNoProjectAvailable;

  static const railSlotKey = Key('workbench-shell-rail-slot');
  static const sidebarSlotKey = Key('workbench-shell-sidebar-slot');
  static const breadcrumbsSlotKey = Key('workbench-shell-breadcrumbs-slot');
  static const pageHostSlotKey = Key('workbench-shell-page-host-slot');
  static const bottomPanelSlotKey = Key('workbench-shell-bottom-panel-slot');
  static const statusBarSlotKey = Key('workbench-shell-status-bar-slot');
  static const loadingKey = Key('workbench-shell-loading');

  // REQ-UI-082 AC-006: task-08's geometry chrome, owned here rather than
  // by `WorkbenchSidebar`/`WorkbenchBottomPanel` since it wraps both the
  // sidebar and main-area slots.
  static const sidebarSplitterKey = Key('workbench-shell-sidebar-splitter');
  // REQ-UI-124 AC-004: the collapse control lives in the sidebar header.
  static const sidebarCollapseToggleKey = WorkbenchSidebar.collapseToggleKey;
  static const sidebarExpandToggleKey = Key('workbench-shell-sidebar-expand');

  /// REQ-UI-100: the tap-to-close scrim behind the medium-width overlay.
  static const sidebarScrimKey = Key('workbench-shell-sidebar-scrim');

  @override
  State<WorkbenchShell> createState() => _WorkbenchShellState();
}

/// Provided by [WorkbenchShell] so the sidebar's project switcher can
/// re-point the shell at a different project without rebuilding it or the
/// app above it (see [_WorkbenchShellState.switchProject]).
typedef WorkbenchProjectSwitcher = Future<void> Function(Project project);

class _WorkbenchShellState extends State<WorkbenchShell> {
  // REQ-UI-082 AC-006: authored defaults/bounds for the sidebar and bottom
  // panel's resizable geometry -- not specified by the requirement itself,
  // chosen to keep both regions usable at typical desktop widths.
  static const _sidebarMinWidth = 200.0;
  static const _sidebarMaxWidth = 480.0;
  static const _bottomPanelMinHeight = 120.0;
  static const _bottomPanelMaxHeight = 480.0;
  // The window height the bottom panel never claims: the shell chrome
  // (breadcrumbs, status bar) plus enough page for a run
  // monitor's header, Waiting-for-you banner and reply composer
  // (REQ-UI-096). At 900 px and above the 480 px cap binds first.
  static const _bottomPanelReservedHeight = 420.0;

  late final WorkbenchPreferences _preferences;
  late final WorkbenchBottomPanelController _bottomPanelController;
  // REQ-UI-097 AC-006: the F6 region cycle skips a collapsed bottom panel
  // (the sidebar, when collapsed, is not mounted at all).
  late final WorkbenchRegionFocus _regionFocus = WorkbenchRegionFocus(
    isCollapsed: (region) =>
        region == WorkbenchRegion.bottomPanel && _effectiveBottomPanelCollapsed,
  );
  late Project _currentProject;
  WorkbenchPageController? _pageController;
  late RunningPipelinesController _runningPipelinesController;
  late IncidentsController _incidentsController;
  late PipelineOverviewController _pipelineOverviewController;
  late RunningPipelinesThreadUnreadSource _threadUnreadSource;
  late WorkbenchActivityController _activityController;
  late final ProjectListController _projectList;

  // REQ-UI-122: per-project attention counts for every listed project. Lives
  // for the whole shell, above the per-project controllers rebuilt on each
  // switch, and owns a running-pipelines controller of its own so the active
  // project's surfaces never see another project's runs.
  late final ProjectAttentionController _attentionController;
  late final WorkbenchProjectActions _projectActions;

  // REQ-UI-082 AC-003 (DEV-003): set once `_pipelineOverviewController`'s
  // initial `listPipelines` fetch for the current project has resolved
  // (successfully) -- checking the restored page must not happen
  // before then, or it would look stale against a still-empty pipeline set and
  // be wrongly dropped.
  bool _pipelineOverviewReady = false;

  double _sidebarWidth = 280;
  bool _sidebarCollapsed = false;
  double _bottomPanelHeight = 220;
  bool _bottomPanelCollapsed = true;

  // REQ-UI-087 AC-001: whether the current project has ever had geometry
  // explicitly persisted (a collapse toggle, at any width) -- see
  // [WorkbenchPreferences.hasSavedState]'s doc comment. Read by
  // [_effectiveSidebarCollapsed]/[_effectiveBottomPanelCollapsed] to decide
  // whether medium width's "starts collapsed" default still applies.
  bool _hasPersistedGeometry = false;

  // REQ-UI-100 AC-001: below `expandedMin` the sidebar is a transient
  // overlay, not persisted geometry. It opens closed on every entry into
  // medium width (see [didChangeDependencies]).
  bool _mediumSidebarOverlayOpen = false;
  AppWidthClass? _lastWidthClass;

  // REQ-UI-083 AC-003: baseline for the bottom panel's auto-expand-once rule --
  // the page shown and whether it had registered content, as of the last time
  // either the page controller or the bottom-panel controller notified. See
  // [_syncBottomPanelAutoExpand].
  String? _bottomPanelSyncedPageId;
  bool _bottomPanelSyncedHadContent = false;

  // The pages that have had their one auto-expand. A page registers its content
  // anew each time it is opened, so without this, returning to it would push
  // the panel open again after the user collapsed it. Seeded with the restored
  // page (REQ-UI-099 bug-007): the panel keeps its saved state for that one.
  final Set<String> _bottomPanelSeenPageIds = <String>{};

  // REQ-UI-089 AC-002: run event toasts, sourced from
  // `RunningPipelinesController.runEvents` (the controller already owns the
  // run/node broadcasts -- no second subscription). Presentation lives here
  // because the shell is the only place that knows which page is shown
  // (the on-screen-run suppression rule).
  StreamSubscription<RunEventNotification>? _runEventsSub;
  final List<RunEventNotification> _runEventNotifications = [];

  @override
  void initState() {
    super.initState();
    _currentProject = widget.project;
    _projectList = context.read<ProjectListController>()
      ..addListener(_refreshCurrentProjectFromList);
    _projectActions = WorkbenchProjectActions(
      projectList: _projectList,
      currentProjectId: () => _currentProject.id,
      switchProject: switchProject,
      onNoProjectAvailable: () => widget.onNoProjectAvailable?.call(),
    );
    _preferences = WorkbenchPreferences();
    _bottomPanelController = WorkbenchBottomPanelController()
      ..addListener(_onBottomPanelContentChanged);
    _attentionController = ProjectAttentionController(
      runningPipelines: RunningPipelinesController(
        api: context.read<RunningPipelinesApiServiceFactory>()(),
      ),
    )..setActiveProject(_currentProject.id);
    _initActivitySources();
    unawaited(_loadPageController(_currentProject.id));
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _syncAttentionProjects(),
    );
    // REQ-UI-136: closing the window is a way out of an editor too.
    _exitListener = AppLifecycleListener(
      onExitRequested: () async =>
          await (_pageController?.confirmLeave() ?? Future.value(true))
          ? AppExitResponse.exit
          : AppExitResponse.cancel,
    );
  }

  late final AppLifecycleListener _exitListener;

  /// Replies typed but not sent, kept while their run is not on screen.
  final UnsentInputStore _unsentInput = UnsentInputStore();

  /// REQ-UI-122: subscribes the attention controller to every listed project.
  void _syncAttentionProjects() {
    if (!mounted) return;
    unawaited(_attentionController.setProjects(_projectList.projects));
  }

  /// Builds the project-scoped activity sources for [_currentProject]:
  /// `RunningPipelinesController`, `IncidentsController` and
  /// `PipelineOverviewController`, composed
  /// into one `WorkbenchActivityController`. Their own async
  /// initialization is deferred to a post-frame callback, matching that
  /// same prior art.
  void _initActivitySources() {
    _pipelineOverviewReady = false;
    _runningPipelinesController = RunningPipelinesController(
      api: context.read<RunningPipelinesApiServiceFactory>()(),
      launchedRuns: context.read<LaunchedRunsRegistry>(),
    );
    _incidentsController = IncidentsController(
      api: context.read<IncidentsApiServiceFactory>()(),
      pipelineApi: context.read<PipelineApiService>(),
      projectId: _currentProject.id,
    );
    _pipelineOverviewController = PipelineOverviewController(
      projectId: _currentProject.id,
      api: context.read<PipelineOverviewApiServiceFactory>()(),
    );
    _threadUnreadSource = RunningPipelinesThreadUnreadSource(
      monitorServiceFactory: context.read<MonitorServiceFactory>(),
    );
    _activityController = WorkbenchActivityController(
      runningPipelines: _runningPipelinesController,
      incidents: _incidentsController,
      threadUnread: _threadUnreadSource,
    );
    unawaited(_runEventsSub?.cancel());
    _runEventsSub = _runningPipelinesController.runEvents.listen(_onRunEvent);
    final project = _currentProject;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || project.id != _currentProject.id) return;
      unawaited(_runningPipelinesController.setProjects([project]));
      _incidentsController.initialize();
      unawaited(
        _pipelineOverviewController.initialize().then((_) {
          if (!mounted || project.id != _currentProject.id) return;
          if (_pipelineOverviewController.error != null) return;
          _pipelineOverviewReady = true;
          _dropRestoredPageIfGone();
        }),
      );
    });
  }

  /// Picks up a rename of the active project: the list holds a fresh instance
  /// under the same id, which the `Provider<Project>` value must follow. Never
  /// switches project -- only refreshes the one already shown.
  void _refreshCurrentProjectFromList() {
    if (!mounted) return;
    _syncAttentionProjects();
    for (final listed in _projectList.projects) {
      if (listed.id != _currentProject.id) continue;
      final changed =
          listed.name != _currentProject.name ||
          listed.updatedAt != _currentProject.updatedAt ||
          listed.status != _currentProject.status;
      if (changed) setState(() => _currentProject = listed);
      break;
    }
  }

  /// REQ-UI-082 AC-003 (DEV-003): lands on the Overview when the page restored
  /// at launch names a pipeline that no longer exists, rather than leaving the
  /// "no longer available" body on screen. That body stays the safety net for an
  /// entity that vanishes while its page is open. No-op until both the page
  /// controller and the pipeline overview's initial fetch are ready.
  void _dropRestoredPageIfGone() {
    if (!_pipelineOverviewReady) return;
    _pageController?.dropRestoredIfGone(_pageEntityExists);
  }

  /// A `pipelineEditor`/`runMonitor` page's entity exists iff its
  /// `pipelineId` still resolves through `PipelineOverviewController` --
  /// the only mechanism observed in this codebase that removes a run from
  /// the server is deleting the pipeline that owns it, so pipeline
  /// membership is also the correctness signal for "run still resolvable".
  bool _pageEntityExists(WorkbenchPage page) {
    final pipelineId = page.pipelineId;
    return pipelineId != null &&
        _pipelineOverviewController.pipelineById(pipelineId) != null;
  }

  /// Enqueues [notification] unless its run is the one on screen (REQ-UI-089
  /// AC-002's "no toast for the run on screen").
  void _onRunEvent(RunEventNotification notification) {
    if (!mounted) return;
    final activePage = _pageController?.activePage;
    final isOnScreen =
        activePage != null &&
        activePage.kind == WorkbenchPageKind.runMonitor &&
        activePage.runId == notification.runId;
    if (isOnScreen) return;
    setState(() => _runEventNotifications.add(notification));
  }

  void _dismissRunEvent(String id) {
    if (!mounted) return;
    setState(() {
      _runEventNotifications.removeWhere((n) => n.id == id);
    });
  }

  /// Opens the tapped toast's run monitor -- mirroring
  /// `WorkbenchSidebar._openRun`'s pipelineId/title resolution against the
  /// live running rows -- then drops every queued toast for that run.
  void _openRunFromToast(String runId) {
    final pageController = _pageController;
    if (pageController == null) return;
    String? pipelineId;
    String title = runId;
    for (final row in _runningPipelinesController.runningRuns) {
      if (row.runId == runId) {
        pipelineId = row.pipelineId;
        title = row.pipelineName;
        break;
      }
    }
    pageController.open(
      WorkbenchPage(
        id: WorkbenchPage.idFor(kind: WorkbenchPageKind.runMonitor, runId: runId),
        kind: WorkbenchPageKind.runMonitor,
        title: title,
        pipelineId: pipelineId,
        runId: runId,
      ),
    );
    setState(() {
      _runEventNotifications.removeWhere((n) => n.runId == runId);
    });
  }

  Future<void> _loadPageController(String projectId) async {
    final state = await _preferences.load(projectId);
    final hasSavedGeometry = await _preferences.hasSavedState(projectId);
    if (!mounted || projectId != _currentProject.id) return;
    setState(() {
      final restoredPageId = state.location?.page?.id;
      _bottomPanelSeenPageIds
        ..clear()
        ..addAll([?restoredPageId]);
      // REQ-UI-136: relaunching restores the page last shown; with nothing
      // recorded the controller lands on the Overview destination.
      final pages = WorkbenchPageController(
        projectId: projectId,
        preferences: _preferences,
        restored: state.location,
      )..addListener(_onPageControllerChanged);
      pages.leaveGuard = (page) async =>
          !mounted || await askAboutUnsavedChanges(context, pages, page);
      _pageController = pages;
      // AC-006: sidebar/bottom-panel geometry restored from the same
      // per-project blob the page controller just loaded -- clamped to the
      // current viewport at render time in [build], not here, since
      // [MediaQuery] is unavailable this early.
      _sidebarWidth = state.sidebarWidth;
      _sidebarCollapsed = state.sidebarCollapsed;
      _bottomPanelHeight = state.bottomPanelHeight;
      _bottomPanelCollapsed = state.bottomPanelCollapsed;
      _hasPersistedGeometry = hasSavedGeometry;
    });
    // REQ-UI-083 AC-003: establish the auto-expand baseline for the page the
    // controller just restored, BEFORE any descendant page has had a chance to mount and register content -- otherwise
    // that very first registration would not read as a null-to-content
    // transition (there would be no baseline recorded for it yet).
    _syncBottomPanelAutoExpand(actOnTransition: false);
    // The pipeline overview fetch may have already resolved before the page
    // controller finished loading (or vice versa) -- check from whichever of
    // the two completes second.
    _dropRestoredPageIfGone();
  }

  void _onPageControllerChanged() {
    _syncBottomPanelAutoExpand(actOnTransition: false);
    // Opening a run/item from the overlaid sidebar dismisses the overlay.
    if (_mediumSidebarOverlayOpen && mounted) {
      setState(() => _mediumSidebarOverlayOpen = false);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final widthClass = context.widthClass;
    if (widthClass != _lastWidthClass) {
      _lastWidthClass = widthClass;
      _mediumSidebarOverlayOpen = false;
    }
  }

  void _setMediumSidebarOverlayOpen(bool open) {
    setState(() => _mediumSidebarOverlayOpen = open);
  }

  void _onBottomPanelContentChanged() {
    _syncBottomPanelAutoExpand(actOnTransition: true);
    if (_bottomPanelController.consumeOpenRequest()) {
      _expandBottomPanelOnRequest();
    }
  }

  // REQ-UI-129 AC-002: a hosted screen asked for a pane to be shown (the run
  // monitor's chat icon). Deferred like the auto-expand above because the
  // request can arrive during a build; a panel the user already has open is
  // left alone, so the request never collapses it.
  void _expandBottomPanelOnRequest() {
    scheduleMicrotask(() {
      if (!mounted || !_effectiveBottomPanelCollapsed) return;
      unawaited(_toggleBottomPanelCollapsed());
    });
  }

  // REQ-UI-083 AC-003: auto-expands the bottom panel the first time the page
  // shown goes from no registered content to having content -- never on a later
  // content update, and never again when that page is opened another time.
  // [actOnTransition] is false when this call only resyncs the baseline (page
  // changed, controller just loaded) rather than reacting to a content change.
  void _syncBottomPanelAutoExpand({required bool actOnTransition}) {
    final activePageId = _pageController?.activePage?.id;
    final content = _bottomPanelController.contentFor(activePageId);
    final hasContent = content != null;
    final isSamePageAsLastSync = activePageId == _bottomPanelSyncedPageId;
    final isNewTransition =
        actOnTransition &&
        isSamePageAsLastSync &&
        !_bottomPanelSyncedHadContent &&
        hasContent &&
        content.expandOnFirstRegistration;

    _bottomPanelSyncedPageId = activePageId;
    _bottomPanelSyncedHadContent = hasContent;
    final isFirstContent =
        hasContent && _bottomPanelSeenPageIds.add(activePageId!);

    if (isNewTransition && isFirstContent && _bottomPanelCollapsed) {
      // Deferred to a microtask: this sync can run from a page's own
      // `initState` (registering content as it mounts), which is itself
      // still on the call stack of THIS widget's build -- calling
      // `setState` synchronously there would trip Flutter's "setState()
      // called during build" assertion. A microtask runs after the current
      // build/initState call stack unwinds, before the next frame.
      scheduleMicrotask(() {
        if (!mounted) return;
        unawaited(_toggleBottomPanelCollapsed());
      });
    }
  }

  /// Read-modify-write against the on-disk [WorkbenchState], replacing only
  /// the geometry fields -- mirrors `WorkbenchPageController.persist()` so a
  /// geometry save can never clobber a location change made since this controller last read the blob, and vice versa.
  Future<void> _persistGeometry(
    WorkbenchState Function(WorkbenchState onDisk) update,
  ) => _preferences.update(_currentProject.id, update);

  void _onSidebarWidthChanged(double width) {
    setState(() => _sidebarWidth = width);
  }

  Future<void> _onSidebarWidthCommitted(double width) async {
    setState(() => _sidebarWidth = width);
    await _persistGeometry((onDisk) => onDisk.copyWith(sidebarWidth: width));
  }

  Future<void> _toggleSidebarCollapsed() async {
    if (context.widthClass == AppWidthClass.medium) {
      _setMediumSidebarOverlayOpen(!_mediumSidebarOverlayOpen);
      return;
    }
    final next = !_effectiveSidebarCollapsed;
    setState(() {
      _sidebarCollapsed = next;
      _hasPersistedGeometry = true;
    });
    await _persistGeometry((onDisk) => onDisk.copyWith(sidebarCollapsed: next));
  }

  void _onBottomPanelHeightChanged(double height) {
    setState(() => _bottomPanelHeight = height);
  }

  Future<void> _onBottomPanelHeightCommitted(double height) async {
    setState(() => _bottomPanelHeight = height);
    await _persistGeometry(
      (onDisk) => onDisk.copyWith(bottomPanelHeight: height),
    );
  }

  Future<void> _toggleBottomPanelCollapsed() async {
    final next = !_effectiveBottomPanelCollapsed;
    setState(() {
      _bottomPanelCollapsed = next;
      _hasPersistedGeometry = true;
    });
    await _persistGeometry(
      (onDisk) => onDisk.copyWith(bottomPanelCollapsed: next),
    );
  }

  // REQ-UI-087 AC-001: true only while, at medium width, this project's
  // sidebar/bottom-panel geometry has never been explicitly persisted --
  // see [WorkbenchPreferences.hasSavedState]. Once a toggle fires (at any
  // width), [_hasPersistedGeometry] flips true for the rest of this
  // project's session and the raw persisted field wins from then on,
  // exactly as it always has at expanded width.
  bool get _isMediumUncustomized =>
      context.widthClass == AppWidthClass.medium && !_hasPersistedGeometry;

  // REQ-UI-100 AC-001: at medium width the inline sidebar never renders
  // (it is the overlay instead), so the inline slot is always collapsed.
  bool get _effectiveSidebarCollapsed =>
      context.widthClass == AppWidthClass.medium ? true : _sidebarCollapsed;

  bool get _effectiveBottomPanelCollapsed =>
      _isMediumUncustomized ? true : _bottomPanelCollapsed;

  /// Clamps a persisted extent to the current viewport (AC-006): a width
  /// captured on a wide monitor must not push the main area to zero when
  /// restored on a narrower one. [reserved] is the minimum space the rest
  /// of the shell along that axis needs.
  double _clamp(
    double extent,
    double min,
    double max,
    double viewport,
    double reserved,
  ) {
    final viewportCeiling = (viewport - reserved).clamp(min, max);
    return extent.clamp(min, viewportCeiling);
  }

  /// Re-points the shell at [project] in place (AC-002's sidebar switcher): the
  /// page controller lands on the Overview (REQ-UI-128, REQ-UI-111 D-3), the
  /// activity sources are rebuilt and that project's own geometry is restored,
  /// without remounting this widget. Asks first when the editor shown has
  /// unsaved changes, and does nothing when the user stays.
  Future<void> switchProject(Project project) async {
    if (project.id == _currentProject.id) return;
    final pages = _pageController;
    if (pages != null && pages.hasUnsavedChanges) {
      if (!await pages.confirmLeave() || !mounted) return;
      if (project.id == _currentProject.id) return;
    }
    unawaited(_runEventsSub?.cancel());
    _activityController.dispose();
    _threadUnreadSource.dispose();
    _pipelineOverviewController.dispose();
    _incidentsController.dispose();
    _runningPipelinesController.dispose();
    setState(() => _currentProject = project);
    _attentionController.setActiveProject(project.id);
    _initActivitySources();
    if (pages == null) {
      unawaited(_loadPageController(project.id));
    } else {
      _bottomPanelSeenPageIds.clear();
      pages.resetForProject(project.id);
    }
    final state = await _preferences.load(project.id);
    final hasSavedGeometry = await _preferences.hasSavedState(project.id);
    if (!mounted || project.id != _currentProject.id) return;
    // The Overview is what this project now shows, so a relaunch restores it.
    unawaited(_pageController?.persist());
    setState(() {
      // AC-006: geometry is persisted per project (the same on-disk blob
      // the page controller saves to) -- without this, the
      // switched-to project would inherit whatever geometry the PREVIOUS
      // project happened to be showing instead of its own.
      _sidebarWidth = state.sidebarWidth;
      _sidebarCollapsed = state.sidebarCollapsed;
      _bottomPanelHeight = state.bottomPanelHeight;
      _bottomPanelCollapsed = state.bottomPanelCollapsed;
      _hasPersistedGeometry = hasSavedGeometry;
    });
    // REQ-UI-094 AC-3: fired only after every guard above has passed and
    // the switch has committed, so a no-op switch, an unmounted shell, or a
    // rapid second switch that superseded this one never records a project
    // the shell is not actually showing.
    widget.onProjectSwitched?.call(project);
  }

  @override
  void dispose() {
    _exitListener.dispose();
    _projectList.removeListener(_refreshCurrentProjectFromList);
    unawaited(_runEventsSub?.cancel());
    _activityController.dispose();
    _threadUnreadSource.dispose();
    _pipelineOverviewController.dispose();
    _incidentsController.dispose();
    _runningPipelinesController.dispose();
    _attentionController.dispose();
    _bottomPanelController.dispose();
    _regionFocus.dispose();
    _pageController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pageController = _pageController;
    if (pageController == null) {
      return const Scaffold(
        key: WorkbenchShell.loadingKey,
        body: Center(child: CircularProgressIndicator()),
      );
    }
    final viewport = MediaQuery.sizeOf(context);
    final sidebarWidth = _clamp(
      _sidebarWidth,
      _sidebarMinWidth,
      _sidebarMaxWidth,
      viewport.width,
      480,
    );
    final sidebarMaxExtent = _clamp(
      _sidebarMaxWidth,
      _sidebarMinWidth,
      _sidebarMaxWidth,
      viewport.width,
      480,
    );
    final bottomPanelHeight = _clamp(
      _bottomPanelHeight,
      _bottomPanelMinHeight,
      _bottomPanelMaxHeight,
      viewport.height,
      _bottomPanelReservedHeight,
    );
    final bottomPanelMaxExtent = _clamp(
      _bottomPanelMaxHeight,
      _bottomPanelMinHeight,
      _bottomPanelMaxHeight,
      viewport.height,
      _bottomPanelReservedHeight,
    );

    return MultiProvider(
      providers: [
        Provider<Project>.value(value: _currentProject),
        Provider<WorkbenchProjectSwitcher>.value(value: switchProject),
        Provider<WorkbenchProjectActions>.value(value: _projectActions),
        ChangeNotifierProvider<WorkbenchPageController>.value(
          value: pageController,
        ),
        Provider<WorkbenchPreferences>.value(value: _preferences),
        Provider<UnsentInputStore>.value(value: _unsentInput),
        Provider<WorkbenchRegionFocus>.value(value: _regionFocus),
        ChangeNotifierProvider<RunningPipelinesController>.value(
          value: _runningPipelinesController,
        ),
        ChangeNotifierProvider<IncidentsController>.value(
          value: _incidentsController,
        ),
        ChangeNotifierProvider<PipelineOverviewController>.value(
          value: _pipelineOverviewController,
        ),
        ChangeNotifierProvider<WorkbenchActivityController>.value(
          value: _activityController,
        ),
        ChangeNotifierProvider<WorkbenchBottomPanelController>.value(
          value: _bottomPanelController,
        ),
      ],
      // REQ-UI-087 AC-001/AC-002: the only width-class branch in the
      // shell. Both arms sit under the same `MultiProvider` above, so
      // crossing a breakpoint never remounts a controller or loses the page
      // shown -- only the surrounding layout changes.
      child: ProjectAttentionScope(
        controller: _attentionController,
        // REQ-UI-085: hosts the shell-level Ctrl+K palette / Shift+?
        // shortcuts sheet / shared toolbar-action registry -- must sit
        // inside the MultiProvider above so opening the palette can read
        // every project-scoped controller it declares (see
        // `WorkbenchShortcutsHost`'s own doc comment for why). REQ-UI-097
        // AC-007: it wraps both width classes, so the compact shell
        // dispatches shortcuts with a hardware keyboard attached.
        child: WorkbenchShortcutsHost(
          onToggleSidebar: context.widthClass == AppWidthClass.compact
              ? null
              : () => unawaited(_toggleSidebarCollapsed()),
          onToggleBottomPanel: context.widthClass == AppWidthClass.compact
              ? null
              : () => unawaited(_toggleBottomPanelCollapsed()),
          child: context.widthClass == AppWidthClass.compact
              ? _CompactWithEditor(pages: pageController)
              : Scaffold(
                  body: Stack(
                    children: [
                      Column(
                        children: [
                          Expanded(
                            child: Row(
                              // AC-006: without an explicit stretch, a Row gives
                              // each non-Expanded child only a LOOSE cross-axis
                              // (height) constraint, and the sidebar splitter's
                              // inner ColoredBox -- childless, so it sizes to
                              // `constraints.smallest` -- resolves to zero
                              // height under a loose constraint, leaving
                              // nothing for a pointer to hit-test against. A
                              // tight (stretched) constraint pins that
                              // smallest-equals-biggest to the Row's real
                              // height instead.
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const WorkbenchRegionScope(
                                  region: WorkbenchRegion.rail,
                                  child: WorkbenchRail(
                                    key: WorkbenchShell.railSlotKey,
                                  ),
                                ),
                                if (_effectiveSidebarCollapsed)
                                  CollapsedEdgeBar(
                                    key: WorkbenchShell.sidebarExpandToggleKey,
                                    label: 'Sidebar',
                                    onTap: () =>
                                        unawaited(_toggleSidebarCollapsed()),
                                  )
                                else ...[
                                  SizedBox(
                                    key: WorkbenchShell.sidebarSlotKey,
                                    width: sidebarWidth,
                                    child: WorkbenchRegionScope(
                                      region: WorkbenchRegion.sidebar,
                                      child: WorkbenchSidebar(
                                        onCollapse: () => unawaited(
                                          _toggleSidebarCollapsed(),
                                        ),
                                      ),
                                    ),
                                  ),
                                  ResizableSplitter(
                                    key: WorkbenchShell.sidebarSplitterKey,
                                    axis: Axis.horizontal,
                                    extent: sidebarWidth,
                                    minExtent: _sidebarMinWidth,
                                    maxExtent: sidebarMaxExtent,
                                    onChanged: _onSidebarWidthChanged,
                                    onDragEnd: (value) => unawaited(
                                      _onSidebarWidthCommitted(value),
                                    ),
                                  ),
                                ],
                                Expanded(
                                  child: Stack(
                                    children: [
                                      Column(
                                        children: [
                                          const WorkbenchBreadcrumbs(
                                            key: WorkbenchShell
                                                .breadcrumbsSlotKey,
                                          ),
                                          const Expanded(
                                            child: WorkbenchPageHost(
                                              key:
                                                  WorkbenchShell.pageHostSlotKey,
                                            ),
                                          ),
                                          WorkbenchRegionScope(
                                            region: WorkbenchRegion.bottomPanel,
                                            child: WorkbenchBottomPanel(
                                              key: WorkbenchShell
                                                  .bottomPanelSlotKey,
                                              height: bottomPanelHeight,
                                              collapsed:
                                                  _effectiveBottomPanelCollapsed,
                                              minHeight: _bottomPanelMinHeight,
                                              maxHeight: bottomPanelMaxExtent,
                                              onHeightChanged:
                                                  _onBottomPanelHeightChanged,
                                              onHeightCommitted: (value) =>
                                                  unawaited(
                                                    _onBottomPanelHeightCommitted(
                                                      value,
                                                    ),
                                                  ),
                                              onCollapsedToggle: () => unawaited(
                                                _toggleBottomPanelCollapsed(),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (_mediumSidebarOverlayOpen)
                                        _MediumSidebarOverlay(
                                          width: sidebarWidth,
                                          onClose: () =>
                                              _setMediumSidebarOverlayOpen(
                                                false,
                                              ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const WorkbenchStatusBar(
                            key: WorkbenchShell.statusBarSlotKey,
                          ),
                        ],
                      ),
                      RunEventToastHost(
                        notifications: _runEventNotifications,
                        onOpenRun: _openRunFromToast,
                        onDismissed: _dismissRunEvent,
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

/// The phone shell, with an editor that has unsaved changes kept mounted out of
/// sight behind it: narrowing the window must not lose them, and the question
/// asked on leaving can still save them (REQ-UI-136). [WorkbenchEditorKey]
/// moves the same element here and back.
class _CompactWithEditor extends StatelessWidget {
  const _CompactWithEditor({required this.pages});

  final WorkbenchPageController pages;

  // The editor is laid out at a size it is made for; nothing of it is painted.
  static const _editorSize = Size(1280, 800);

  @override
  Widget build(BuildContext context) {
    final page = context.watch<WorkbenchPageController>().activePage;
    return Stack(
      children: [
        const Positioned.fill(child: CompactShell()),
        if (page != null && pages.hasUnsavedChanges)
          Offstage(
            child: ExcludeFocus(
              child: OverflowBox(
                minWidth: _editorSize.width,
                maxWidth: _editorSize.width,
                minHeight: _editorSize.height,
                maxHeight: _editorSize.height,
                child: Material(
                  child: KeyedSubtree(
                    key: WorkbenchEditorKey(pages, page.id),
                    child: const WorkbenchPageBodyBuilder().buildEditor(
                      context,
                      page,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// REQ-UI-100 AC-001: the sidebar as a transient overlay anchored to the
/// leading edge of the main area, with a scrim that closes it on tap and
/// `Escape`. The main area keeps its full width underneath.
class _MediumSidebarOverlay extends StatefulWidget {
  const _MediumSidebarOverlay({required this.width, required this.onClose});

  final double width;
  final VoidCallback onClose;

  @override
  State<_MediumSidebarOverlay> createState() => _MediumSidebarOverlayState();
}

class _MediumSidebarOverlayState extends State<_MediumSidebarOverlay> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'sidebar-overlay');

  @override
  void initState() {
    super.initState();
    // Take focus on open so Escape reaches the shortcut binding even when a
    // tapped control elsewhere held primary focus.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = widget.width;
    final onClose = widget.onClose;
    return Positioned.fill(
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): onClose},
        child: Focus(
          focusNode: _focusNode,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  key: WorkbenchShell.sidebarScrimKey,
                  behavior: HitTestBehavior.opaque,
                  onTap: onClose,
                  child: ColoredBox(
                    color: context.tokens.colors.text.withValues(alpha: 0.32),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: width,
                child: Material(
                  elevation: 8,
                  child: SizedBox(
                    key: WorkbenchShell.sidebarSlotKey,
                    child: WorkbenchSidebar(onCollapse: onClose),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
