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

import '../../people/account_requests_controller.dart';
import '../../endpoints/endpoint_chip.dart';
import '../../endpoints/endpoint_switcher_sheet.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../auth/auth_controller.dart';
import '../../incidents/incidents_controller.dart';
import '../../models/pipeline.dart';
import '../../models/project.dart';
import '../../pipelines/pipeline_overview_controller.dart';
import '../../projects/project_list_controller.dart';
import '../../running/project_attention_controller.dart';
import '../../running/running_pipelines_controller.dart';
import '../../screens/incidents_screen.dart';
import '../../screens/pipeline_monitor_screen.dart';
import '../../screens/settings_screen.dart';
import '../../theme/app_tokens.dart';
import '../../threads/threads_document.dart';
import '../../tooltips/app_tooltips.dart';
import '../../theme/theme_mode_controller.dart';
import '../../widgets/truncated_name.dart';
import '../monitor_page_pipeline.dart';
import '../open_run_monitor.dart';
import '../project_menu.dart';
import '../project_overview_tab.dart';
import '../projects_page.dart';
import '../unsaved_changes.dart';
import '../workbench_activity_controller.dart';
import '../workbench_destination.dart';
import '../workbench_location.dart';
import '../workbench_project_actions.dart';
import '../workbench_page.dart';
import '../workbench_page_body_builder.dart';
import '../workbench_page_controller.dart';
import 'compact_content_host.dart';
import 'compact_runs_view.dart';

// REQ-UI-087 AC-002/AC-004: the single-column phone shell -- mounted by
// `WorkbenchShell` inside its own `MultiProvider`, so every controller built
// there is already in scope here; this widget builds no controller of its own.
//
// REQ-UI-136: phone and desktop share one navigation model. What is shown
// follows `WorkbenchPageController`: a bottom-navigation tap selects a
// destination there, and a run monitor or the Projects page it names is pushed
// as detail content above the destination body. Closing that detail goes back
// to the page visited before it.
class CompactShell extends StatefulWidget {
  const CompactShell({super.key});

  static const scaffoldKey = Key('compact-shell-scaffold');
  static const navBarKey = Key('compact-shell-nav-bar');
  static const appBarProjectSwitcherKey = Key(
    'compact-shell-appbar-project-switcher',
  );
  static const currentProjectMarkKey = Key('compact-shell-current-project');

  /// REQ-UI-122: the dot on the app-bar switcher trigger, visible only while a
  /// non-active project has a run waiting for input or an unseen failure.
  static const appBarProjectSwitcherAttentionKey = Key(
    'compact-shell-appbar-project-switcher-attention',
  );
  static const overflowMenuKey = Key('compact-shell-overflow-menu');
  static const overflowThemeKey = Key('compact-shell-overflow-theme');
  static const overflowServerKey = Key('compact-shell-overflow-server');
  /// How many people wait for the owner's decision under Settings, People.
  static const overflowBadgeKey = Key('compact-shell-overflow-badge');
  static const overflowSettingsKey = Key('compact-shell-overflow-settings');
  static const overflowSignOutKey = Key('compact-shell-overflow-sign-out');

  static Key switcherItemKey(String projectId) =>
      Key('compact-shell-switcher-item-$projectId');
  static Key destinationKey(String name) =>
      Key('compact-shell-destination-$name');

  @override
  State<CompactShell> createState() => _CompactShellState();
}

// REQ-UI-111: Overview comes first and is the landing destination -- the
// phone equivalent of the desktop shell's project overview page.
enum _CompactDestination { overview, runs, launch, incidents, threads }

enum _OverflowAction { theme, server, settings, signOut }

class _CompactShellState extends State<CompactShell> {
  late final WorkbenchPageController _pages;

  /// The bottom-nav destination under any detail: the last one the controller
  /// showed that this shell has an entry for. [_launching] covers it with the
  /// pipeline picker, which only the phone has.
  _CompactDestination _underlay = _CompactDestination.overview;
  bool _launching = false;

  _CompactDestination get _destination =>
      _launching ? _CompactDestination.launch : _underlay;

  /// The controller location whose detail is pushed, or null while none is.
  String? _openDetailId;

  /// The nested content host mounted as this shell's `Scaffold.body`, driven
  /// imperatively since it owns the pushed detail route's lifecycle itself.
  final GlobalKey<CompactContentHostState> _contentHostKey =
      GlobalKey<CompactContentHostState>();

  int _lastActivation = 0;

  @override
  void initState() {
    super.initState();
    final pages = context.read<WorkbenchPageController>();
    _pages = pages..addListener(_onLocationChanged);
    _lastActivation = pages.activationCount;
    _underlay = _compactDestinationFor(pages.activeDestination) ?? _underlay;
    // The page shown before the window narrowed, or restored at launch.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncDetail();
    });
  }

  @override
  void dispose() {
    _pages.removeListener(_onLocationChanged);
    super.dispose();
  }

  static _CompactDestination? _compactDestinationFor(
    WorkbenchDestination? destination,
  ) => switch (destination) {
    WorkbenchDestination.overview => _CompactDestination.overview,
    WorkbenchDestination.runs => _CompactDestination.runs,
    WorkbenchDestination.incidents => _CompactDestination.incidents,
    WorkbenchDestination.threads => _CompactDestination.threads,
    WorkbenchDestination.projects ||
    WorkbenchDestination.packs ||
    WorkbenchDestination.settings ||
    null => null,
  };

  /// The desktop-only placeholder's surface name for what the controller
  /// shows, or null when it has a compact body.
  static String? _desktopOnlySurfaceOf(WorkbenchPageController pages) {
    final page = pages.activePage;
    if (page != null) {
      return page.kind.isDesktopOnly ? 'The pipeline editor' : null;
    }
    final destination = pages.activeDestination;
    return destination != null && destination.isDesktopOnly
        ? destination.label
        : null;
  }

  void _onLocationChanged() {
    if (!mounted) return;
    final requested = _pages.activationCount != _lastActivation;
    _lastActivation = _pages.activationCount;
    setState(() {
      if (requested) _launching = false;
      _underlay = _compactDestinationFor(_pages.activeDestination) ?? _underlay;
    });
    if (requested) _syncDetail();
  }

  /// Brings the pushed detail in line with the controller: closes one it no
  /// longer names and opens the one it does.
  void _syncDetail() {
    final page = _pages.activePage;
    final showsRun = page?.kind == WorkbenchPageKind.runMonitor;
    final showsProjects =
        _pages.activeDestination == WorkbenchDestination.projects;
    final wanted = showsRun || showsProjects ? _pages.location.id : null;
    if (wanted == _openDetailId) return;
    // Cleared first, so the close below is not taken for the user's own.
    _openDetailId = null;
    _contentHostKey.currentState?.closeTopDetail();
    if (wanted == null) return;
    _openDetailId = wanted;
    _contentHostKey.currentState?.openDetail(
      id: wanted,
      title: showsRun
          ? _resolvePipeline(context, page!).name
          : WorkbenchDestination.projects.label,
      // A run restored at launch opens before its pipeline's name is loaded.
      liveTitle: showsRun
          ? (hostContext) => resolveMonitorPipeline(
              page!,
              overview: hostContext.watch<PipelineOverviewController>(),
              runningPipelines: hostContext.watch<RunningPipelinesController>(),
            ).name
          : null,
      builder: showsRun
          ? (detailContext) => _buildMonitor(detailContext, page!)
          : (_) => const ProjectsPage(),
      onClosed: (_) {
        if (_openDetailId != wanted) return;
        _openDetailId = null;
        if (mounted && _pages.location.id == wanted) _leaveCurrent();
      },
    );
  }

  /// Back to the page visited before this one; a page nothing leads back from
  /// (restored at launch) gives way to the Overview.
  void _leaveCurrent() {
    if (_pages.canGoBack) {
      unawaited(_pages.goBack());
    } else {
      _pages.selectDestination(WorkbenchDestination.overview);
    }
  }

  // bug-003: resolved in the detail's own build, watching both sources, so
  // metadata that lands after the push (with the server's `user_invocable`)
  // replaces a stand-in.
  Widget _buildMonitor(BuildContext context, WorkbenchPage page) =>
      PipelineMonitorScreen(
        project: context.watch<Project>(),
        pipeline: resolveMonitorPipeline(
          page,
          overview: context.watch<PipelineOverviewController>(),
          runningPipelines: context.watch<RunningPipelinesController>(),
        ),
        initialRunId: page.runId,
        initialNodeId: page.nodeId,
      );

  Pipeline _resolvePipeline(BuildContext context, WorkbenchPage page) =>
      resolveMonitorPipeline(
        page,
        overview: context.read<PipelineOverviewController>(),
        runningPipelines: context.read<RunningPipelinesController>(),
      );

  Future<void> _selectDestination(int index) async {
    final selected = _CompactDestination.values[index];
    // A launcher opened from the picker is a detail of its own.
    if (_openDetailId == null) _contentHostKey.currentState?.closeTopDetail();
    final isLaunch = selected == _CompactDestination.launch;
    // The picker lies over Runs, where a launched run is found.
    final target = switch (selected) {
      _CompactDestination.overview => WorkbenchDestination.overview,
      _CompactDestination.runs ||
      _CompactDestination.launch => WorkbenchDestination.runs,
      _CompactDestination.incidents => WorkbenchDestination.incidents,
      _CompactDestination.threads => WorkbenchDestination.threads,
    };
    final shown = await _pages.goTo(WorkbenchLocation.destination(target));
    if (isLaunch && shown && mounted) setState(() => _launching = true);
  }

  // REQ-UI-093 task-05: a successful trigger from the Launch destination's
  // hosted `PipelineLauncherScreen` closes that detail itself (its own
  // `Navigator.pop(true)`) -- this only uncovers Runs, so the user lands beside
  // the new run rather than back on the picker they triggered it from.
  void _showRunsDestination() => setState(() => _launching = false);

  Future<void> _handleOverflow(
    BuildContext context,
    _OverflowAction action,
  ) async {
    switch (action) {
      case _OverflowAction.theme:
        await _showThemeDialog(context);
      case _OverflowAction.server:
        await showEndpointSwitcher(context);
      case _OverflowAction.settings:
        // The bottom bar has no room for it, and Check for updates, the only
        // way to upgrade the Android client from within, lives there.
        await showDialog<void>(
          context: context,
          builder: (_) => const Dialog.fullscreen(child: SettingsScreen()),
        );
      case _OverflowAction.signOut:
        final auth = context.read<AuthController>();
        if (await confirmLeaveWorkbench(context)) await auth.logout();
    }
  }

  Future<void> _showThemeDialog(BuildContext context) async {
    final controller = context.read<ThemeModeController>();
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => RadioGroup<ThemeMode>(
        groupValue: controller.mode,
        onChanged: (selected) {
          if (selected != null) unawaited(controller.setMode(selected));
          Navigator.of(dialogContext).pop();
        },
        child: SimpleDialog(
          title: const Text('Theme'),
          children: [
            for (final mode in ThemeMode.values)
              RadioListTile<ThemeMode>(
                title: Text(switch (mode) {
                  ThemeMode.dark => 'Dark',
                  ThemeMode.light => 'Light',
                  ThemeMode.system => 'Follow system',
                }),
                value: mode,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final desktopOnlySurface = _launching
        ? null
        : _desktopOnlySurfaceOf(_pages);
    if (desktopOnlySurface != null) {
      return DesktopOnlyExit(
        onExit: _leaveCurrent,
        child: Builder(
          builder: (context) => const WorkbenchPageBodyBuilder()
              .desktopOnlyPlaceholder(desktopOnlySurface),
        ),
      );
    }
    return switch (_destination) {
      _CompactDestination.overview => ProjectOverviewTab(
        project: context.watch<Project>(),
      ),
      _CompactDestination.runs => const CompactRunsView(),
      _CompactDestination.launch => const _CompactLaunchView(),
      _CompactDestination.incidents => IncidentsScreen(
        project: context.watch<Project>(),
        controller: context.watch<IncidentsController>(),
      ),
      _CompactDestination.threads => ThreadsDocument(
        onOpenThread: (item) =>
            openRunThread(context.read<WorkbenchPageController>(), item),
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final project = context.watch<Project>();

    final projects = context.watch<ProjectListController>().projects;
    final activity = context.watch<WorkbenchActivityController>();
    final attention = ProjectAttentionScope.maybeOf(context);
    final requestCount =
        context.watch<AccountRequestsController?>()?.waiting.length ?? 0;

    return Scaffold(
      key: CompactShell.scaffoldKey,
      appBar: AppBar(
        toolbarHeight: context.chromeHeight(kToolbarHeight),
        // REQ-UI-100 AC-009: the project name with a visible "Switch" label;
        // the whole title is the tap target.
        title: PopupMenuButton<ProjectMenuAction>(
          key: CompactShell.appBarProjectSwitcherKey,
          onSelected: (action) => unawaited(
            context.read<WorkbenchProjectActions>().handleMenuAction(
              context,
              action,
            ),
          ),
          itemBuilder: (context) => buildProjectMenuEntries(
            projects: projects,
            currentProjectId: project.id,
            itemKey: CompactShell.switcherItemKey,
            currentMarkKey: CompactShell.currentProjectMarkKey,
            attention: attention,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: TruncatedName(project.name)),
              const SizedBox(width: AppSpacing.sm),
              Text('Switch', style: Theme.of(context).textTheme.labelMedium),
              Badge(
                key: CompactShell.appBarProjectSwitcherAttentionKey,
                smallSize: 8,
                isLabelVisible: attention?.otherProjectsNeedAttention ?? false,
                child: const Icon(Icons.unfold_more),
              ),
            ],
          ),
        ),
        actions: [
          const EndpointChip(iconOnly: true),
          PopupMenuButton<_OverflowAction>(
            key: CompactShell.overflowMenuKey,
            icon: Badge(
              key: CompactShell.overflowBadgeKey,
              isLabelVisible: requestCount > 0,
              label: Text('$requestCount'),
              child: const Icon(Icons.more_vert),
            ),
            tooltip: AppTooltips.shell.moreActions,
            onSelected: (action) => unawaited(_handleOverflow(context, action)),
            itemBuilder: (context) => [
              const PopupMenuItem<_OverflowAction>(
                key: CompactShell.overflowThemeKey,
                value: _OverflowAction.theme,
                child: Text('Theme'),
              ),
              const PopupMenuItem<_OverflowAction>(
                key: CompactShell.overflowServerKey,
                value: _OverflowAction.server,
                child: Text('Server address'),
              ),
              PopupMenuItem<_OverflowAction>(
                key: CompactShell.overflowSettingsKey,
                value: _OverflowAction.settings,
                child: Text(
                  requestCount > 0 ? 'Settings ($requestCount)' : 'Settings',
                ),
              ),
              const PopupMenuItem<_OverflowAction>(
                key: CompactShell.overflowSignOutKey,
                value: _OverflowAction.signOut,
                child: Text('Sign out'),
              ),
            ],
          ),
        ],
      ),
      body: CompactContentHost(key: _contentHostKey, bodyBuilder: _buildBody),
      bottomNavigationBar: NavigationBar(
        key: CompactShell.navBarKey,
        selectedIndex: _destination.index,
        onDestinationSelected: (index) => unawaited(_selectDestination(index)),
        destinations: [
          KeyedSubtree(
            key: CompactShell.destinationKey('overview'),
            child: const NavigationDestination(
              icon: Icon(Icons.dashboard_outlined),
              label: 'Overview',
            ),
          ),
          KeyedSubtree(
            key: CompactShell.destinationKey('runs'),
            child: const NavigationDestination(
              icon: Icon(Icons.play_circle_outline),
              label: 'Runs',
            ),
          ),
          KeyedSubtree(
            key: CompactShell.destinationKey('launch'),
            child: const NavigationDestination(
              icon: Icon(Icons.rocket_launch_outlined),
              label: 'Launch',
            ),
          ),
          KeyedSubtree(
            key: CompactShell.destinationKey('incidents'),
            child: NavigationDestination(
              icon: Badge(
                isLabelVisible: activity.openIncidentCount > 0,
                label: Text('${activity.openIncidentCount}'),
                child: const Icon(Icons.report_gmailerrorred_outlined),
              ),
              label: 'Incidents',
            ),
          ),
          KeyedSubtree(
            key: CompactShell.destinationKey('threads'),
            child: NavigationDestination(
              icon: Badge(
                isLabelVisible: activity.unreadThreadCount > 0,
                label: Text('${activity.unreadThreadCount}'),
                child: const Icon(Icons.forum_outlined),
              ),
              label: 'Threads',
            ),
          ),
        ],
      ),
    );
  }
}

/// The Launch destination's page body: `PipelineOverviewController`'s
/// available pipelines as a picker list. Selecting a pipeline opens
/// `PipelineLauncherScreen` through `openCompactPipelineLauncher`
/// (task-05, `compact_runs_view.dart`) -- the nested content host -- rather
/// than pushing a root-navigator route or swapping it in as the page body.
/// The screen still calls `Navigator.of(context).pop()` on both cancel and
/// successful trigger; those resolve against the content host's nested
/// `Navigator`, which is where `openDetail` pushed it.
class _CompactLaunchView extends StatefulWidget {
  const _CompactLaunchView();

  static const emptyKey = Key('compact-shell-launch-empty');
  static const listKey = Key('compact-shell-launch-list');
  static const searchKey = Key('compact-shell-launch-search');
  static const noMatchKey = Key('compact-shell-launch-no-match');
  static Key rowKey(String pipelineId) =>
      Key('compact-shell-launch-row-$pipelineId');
  static Key groupKey(String pack) => Key('compact-shell-launch-group-$pack');

  /// Header label for pipelines that declare no pack.
  static const otherGroup = 'Other';

  @override
  State<_CompactLaunchView> createState() => _CompactLaunchViewState();
}

class _CompactLaunchViewState extends State<_CompactLaunchView> {
  String _query = '';

  bool _matches(Pipeline pipeline) {
    final needle = _query.trim().toLowerCase();
    if (needle.isEmpty) return true;
    return pipeline.name.toLowerCase().contains(needle) ||
        (pipeline.pack?.toLowerCase().contains(needle) ?? false);
  }

  /// Pipelines grouped by pack in first-seen order, pack-less ones under
  /// "Other" last.
  Map<String, List<Pipeline>> _grouped(List<Pipeline> pipelines) {
    final groups = <String, List<Pipeline>>{};
    final unpacked = <Pipeline>[];
    for (final pipeline in pipelines) {
      final pack = pipeline.pack;
      if (pack == null) {
        unpacked.add(pipeline);
      } else {
        groups.putIfAbsent(pack, () => []).add(pipeline);
      }
    }
    if (unpacked.isNotEmpty) {
      groups[_CompactLaunchView.otherGroup] = unpacked;
    }
    return groups;
  }

  @override
  Widget build(BuildContext context) {
    final project = context.watch<Project>();
    final overview = context.watch<PipelineOverviewController>();
    final pipelines = overview.displayedAvailable;
    if (pipelines.isEmpty) {
      return const Center(
        key: _CompactLaunchView.emptyKey,
        child: Text('No pipelines available.'),
      );
    }
    final groups = _grouped(pipelines.where(_matches).toList());
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: TextField(
            key: _CompactLaunchView.searchKey,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search pipelines',
              border: OutlineInputBorder(),
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
        ),
        Expanded(
          child: groups.isEmpty
              ? const Center(
                  key: _CompactLaunchView.noMatchKey,
                  child: Text('No pipelines match your search.'),
                )
              : ListView(
                  key: _CompactLaunchView.listKey,
                  children: [
                    for (final entry in groups.entries) ...[
                      Padding(
                        key: _CompactLaunchView.groupKey(entry.key),
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.lg,
                          AppSpacing.md,
                          AppSpacing.lg,
                          AppSpacing.xs,
                        ),
                        child: Text(
                          entry.key,
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                      ),
                      for (final pipeline in entry.value)
                        ListTile(
                          key: _CompactLaunchView.rowKey(pipeline.id),
                          leading: const Icon(Icons.dashboard_outlined),
                          title: TruncatedName(pipeline.name),
                          trailing: const Icon(Icons.play_arrow),
                          onTap: () => openCompactPipelineLauncher(
                            context,
                            project: project,
                            pipeline: pipeline,
                            onLaunched: () => context
                                .findAncestorStateOfType<_CompactShellState>()
                                ?._showRunsDestination(),
                          ),
                        ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}
