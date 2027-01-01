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

import '../models/pipeline.dart';
import '../models/project.dart';
import '../pipelines/launch_panel.dart';
import '../pipelines/pipeline_overview_controller.dart';
import '../pipelines/pipeline_overview_keys.dart';
import '../pipelines/pipelines_table.dart';
import '../theme/app_tokens.dart';
import '../tooltips/app_tooltips.dart';
import '../widgets/error_notice.dart';
import '../widgets/open_in_editor_dialog.dart';
import '../widgets/skeleton.dart';
import '../widgets/truncated_name.dart';
import '../widgets/workspace_path_text.dart';
import '../window/window_title.dart';
import '../worktrees/editor_launch_service.dart';
import 'workbench_destination.dart';
import 'workbench_destinations.dart';
import 'workbench_page_controller.dart';

/// REQ-UI-111: the body of the project overview page -- the
/// workbench's entry surface. It carries everything the retired Pipelines
/// tab and start page offered: the pipelines table (filter, sort, pack
/// badge, New pipeline), the show/hide non-invocable toggle, the docked
/// launch panel, Open in IDE and View all runs.
///
/// Reads the shell's own `PipelineOverviewController` rather than building a
/// second one, so the table and the sidebar share one
/// subscription.
class ProjectOverviewTab extends StatefulWidget {
  const ProjectOverviewTab({super.key, required this.project});

  final Project project;

  static const rootKey = Key('project-overview-tab');
  static const sortToggleKey = PipelineOverviewKeys.sortToggle;
  static const showNonInvocableToggleKey = Key(
    'pipeline-overview-show-non-invocable',
  );
  static const availableListKey = PipelineOverviewKeys.availableList;
  static const availableTileKey = PipelineOverviewKeys.availableTile;
  static const runPipelineKey = PipelineOverviewKeys.runPipeline;
  static const errorKey = Key('pipeline-overview-error');
  static const loadingKey = Key('pipeline-overview-loading');
  static const emptyAvailableKey = PipelineOverviewKeys.emptyAvailable;
  static const filterFieldKey = PipelineOverviewKeys.filterField;
  static Key lastRunCellKey(String pipelineId) =>
      PipelineOverviewKeys.lastRunCell(pipelineId);
  static const openInEditorMenuKey = Key('pipeline-overview-overflow-menu');
  static const openInEditorItemKey = Key('pipeline-overview-open-in-editor');
  static const viewAllRunsKey = Key('project-overview-view-all-runs');

  @override
  State<ProjectOverviewTab> createState() => _ProjectOverviewTabState();
}

class _ProjectOverviewTabState extends State<ProjectOverviewTab> {
  // Which pipeline the docked launch panel shows, or null when closed. Tab
  // state, not controller state: the controller is shared with the sidebar,
  // which has no use for a transient panel selection.
  Pipeline? _launchingPipeline;

  // REQ-UI-097 AC3: the palette's Launch entry asks this page, through the
  // page controller, to open the docked panel for a pipeline.
  WorkbenchPageController? _tabs;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    WorkbenchPageController? next;
    try {
      next = context.read<WorkbenchPageController>();
    } on ProviderNotFoundException {
      next = null;
    }
    if (identical(next, _tabs)) return;
    _tabs?.removeListener(_applyPendingLaunch);
    _tabs = next?..addListener(_applyPendingLaunch);
    _applyPendingLaunch();
  }

  @override
  void dispose() {
    _tabs?.removeListener(_applyPendingLaunch);
    super.dispose();
  }

  void _applyPendingLaunch() {
    final pipelineId = _tabs?.consumeLaunch();
    if (pipelineId == null) return;
    final pipeline = context.read<PipelineOverviewController>().pipelineById(
      pipelineId,
    );
    if (pipeline != null && mounted) _openLaunchPanel(pipeline);
  }

  void _openLaunchPanel(Pipeline pipeline) {
    setState(() => _launchingPipeline = pipeline);
  }

  void _closeLaunchPanel() {
    setState(() => _launchingPipeline = null);
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<PipelineOverviewController>();
    // REQ-UI-088 AC-001: the OS window title tracks the open project. The
    // overview page is always mounted, so it is the one place that owns it.
    return ProjectTitleScope(
      controller: readWindowTitleController(context),
      projectName: widget.project.name,
      child: Scaffold(
        key: ProjectOverviewTab.rootKey,
        body: _buildBody(context, controller),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    PipelineOverviewController controller,
  ) {
    if (controller.isLoading) {
      return const SkeletonList(key: ProjectOverviewTab.loadingKey);
    }
    if (controller.error != null) {
      return Center(
        key: ProjectOverviewTab.errorKey,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: ErrorNotice(
            message: 'Could not load pipelines.',
            onRetry: () => unawaited(controller.initialize()),
            details: controller.error,
          ),
        ),
      );
    }

    // REQ-UI-086 AC-002: below the compact breakpoint the launch panel
    // replaces the table full width rather than docking beside it.
    final isCompact =
        MediaQuery.sizeOf(context).width < AppSpacing.compactBreakpoint;
    final launching = _launchingPipeline;
    final header = _OverviewHeader(project: widget.project);

    if (isCompact && launching != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          Expanded(
            child: LaunchPanel(
              project: widget.project,
              pipeline: launching,
              onClose: _closeLaunchPanel,
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: PipelinesTable(
                  project: widget.project,
                  onLaunch: _openLaunchPanel,
                ),
              ),
              if (launching != null)
                LaunchPanel(
                  project: widget.project,
                  pipeline: launching,
                  onClose: _closeLaunchPanel,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _OverviewHeader extends StatelessWidget {
  const _OverviewHeader({required this.project});

  final Project project;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isCompact =
        MediaQuery.sizeOf(context).width < AppSpacing.compactBreakpoint;
    void openRuns() => WorkbenchDestinations.select(
      context.read<WorkbenchPageController>(),
      WorkbenchDestination.runs,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        0,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                TruncatedName(
                  project.name,
                  style: theme.textTheme.titleMedium,
                ),
                WorkspacePathText(
                  path: project.workspacePath,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.textTheme.bodySmall?.color?.withValues(
                      alpha: 0.7,
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Labelled where there is room; icon-only (with the label as its
          // tooltip) below the compact breakpoint, so the header never
          // overflows a phone width.
          if (isCompact)
            IconButton(
              key: ProjectOverviewTab.viewAllRunsKey,
              tooltip: 'View all runs',
              icon: const Icon(Icons.history),
              onPressed: openRuns,
            )
          else
            TextButton.icon(
              key: ProjectOverviewTab.viewAllRunsKey,
              icon: const Icon(Icons.history),
              label: const Text('View all runs'),
              onPressed: openRuns,
            ),
          const _ShowNonInvocableToggle(),
          _OpenInEditorMenuButton(project: project),
        ],
      ),
    );
  }
}

class _ShowNonInvocableToggle extends StatelessWidget {
  const _ShowNonInvocableToggle();

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<PipelineOverviewController>();
    final showing = controller.showNonInvocable;
    return IconButton(
      key: ProjectOverviewTab.showNonInvocableToggleKey,
      tooltip: showing
          ? AppTooltips.overview.hideNonInvocable
          : AppTooltips.overview.showNonInvocable,
      icon: Icon(showing ? Icons.visibility : Icons.visibility_off_outlined),
      onPressed: controller.toggleShowNonInvocable,
    );
  }
}

// REQ-UI-062: the overflow menu that opens the worktree picker. Gated on
// EditorLaunchService.isAvailable(workspacePath), resolved once in initState
// rather than per build -- isAvailable hits the filesystem, and this tab
// rebuilds on every controller notification.
class _OpenInEditorMenuButton extends StatefulWidget {
  const _OpenInEditorMenuButton({required this.project});

  final Project project;

  @override
  State<_OpenInEditorMenuButton> createState() =>
      _OpenInEditorMenuButtonState();
}

class _OpenInEditorMenuButtonState extends State<_OpenInEditorMenuButton> {
  late final EditorLaunchService _service;
  late final Future<bool> _availableFuture;

  @override
  void initState() {
    super.initState();
    _service = context.read<EditorLaunchServiceFactory>()();
    _availableFuture = _service.isAvailable(widget.project.workspacePath);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _availableFuture,
      builder: (context, snapshot) {
        if (snapshot.data != true) {
          // Pending, errored, or explicitly unavailable (web, mobile, or a
          // workspace path absent on this client's filesystem): no menu.
          return const SizedBox.shrink();
        }
        return PopupMenuButton<void>(
          key: ProjectOverviewTab.openInEditorMenuKey,
          icon: const Icon(Icons.more_vert),
          tooltip: AppTooltips.overview.openInEditor,
          itemBuilder: (context) => [
            PopupMenuItem<void>(
              key: ProjectOverviewTab.openInEditorItemKey,
              onTap: () {
                // PopupMenuItem.onTap fires before the menu route finishes
                // popping itself; deferring to the next event-loop turn
                // ensures showDialog runs against a fully-closed menu.
                Future.delayed(Duration.zero, () {
                  if (!mounted) return;
                  _openDialog();
                });
              },
              child: const Text('Open in editor'),
            ),
          ],
        );
      },
    );
  }

  /// The picker closes before the launch starts, and the launch is awaited
  /// here rather than inside the dialog, so a failure that resolves only
  /// after the dialog has disposed still reaches the user. The messenger is
  /// captured up front, since this button can itself be gone by then.
  Future<void> _openDialog() async {
    final messenger = ScaffoldMessenger.of(context);
    final selection = await showDialog<OpenInEditorSelection>(
      context: context,
      builder: (_) =>
          OpenInEditorDialog(project: widget.project, service: _service),
    );
    if (selection == null) return;

    try {
      await _service.launchEditor(
        editorCommand: selection.editorCommand,
        worktreePath: selection.worktree.path,
      );
    } on EditorLaunchException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}
