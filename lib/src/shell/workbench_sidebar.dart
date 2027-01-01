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
import 'package:provider/provider.dart';

import '../copy/status_labels.dart';
import '../models/project.dart';
import '../pipelines/pipeline_overview_controller.dart';
import '../projects/project_list_controller.dart';
import '../running/project_attention_controller.dart';
import '../running/running_pipelines_api_service.dart' show RunningPipelineRow;
import '../running/running_pipelines_controller.dart';
import '../theme/app_tokens.dart';
import '../widgets/section_header.dart';
import 'project_menu.dart';
import 'workbench_activity_controller.dart';
import 'workbench_project_actions.dart';
import 'workbench_run_row.dart';
import 'open_run_monitor.dart';
import 'workbench_page.dart';
import 'workbench_page_controller.dart';

// REQ-UI-082 AC-002, narrowed by REQ-UI-099: the project sidebar carries live
// state only -- a header with the current project, a switcher and the collapse
// control (REQ-UI-124 AC-004), a search / jump field, then the Needs you and
// Active runs sections. A live run is listed in exactly one of the two
// (REQ-UI-124 AC-001) and there is no run-history link: the rail's Runs
// destination is the single way to the full list (REQ-UI-124 AC-003,
// superseding REQ-UI-099 AC-001's link). There is no Pipelines section (the
// rail's Pipelines destination is the single entry point; this supersedes
// REQ-UI-082 AC-002's Pipelines section) and no per-pipeline Test cases rows (supersedes
// REQ-UI-092 AC-003; test cases are reached through the editor's own Test
// cases tab). Every row opens through `WorkbenchPageController.open`,
// never `Navigator.push` -- one run is one page by the id contract
// `WorkbenchPage.idFor` already owns.
class WorkbenchSidebar extends StatefulWidget {
  const WorkbenchSidebar({super.key, this.onCollapse});

  /// Invoked by the header's collapse control (REQ-UI-124 AC-004); the
  /// shell owns what collapsing means at each width. The control is absent
  /// when no callback is given.
  final VoidCallback? onCollapse;

  static const collapseToggleKey = Key('workbench-sidebar-collapse');
  static const headerKey = Key('workbench-sidebar-header');
  static const switcherKey = Key('workbench-sidebar-switcher');
  static const searchFieldKey = Key('workbench-sidebar-search');
  static const noMatchesKey = Key('workbench-sidebar-no-matches');
  static const currentProjectMarkKey = Key('workbench-sidebar-current-project');
  static const needsYouHeaderKey = Key('workbench-sidebar-needs-you-header');
  static const runsHeaderKey = Key('workbench-sidebar-runs-header');
  static Key sectionCountKey(String sectionId) =>
      Key('workbench-sidebar-count-$sectionId');
  static Key switcherItemKey(String projectId) =>
      Key('workbench-sidebar-switcher-item-$projectId');
  static Key needsYouRowKey(String runId, String nodeName) =>
      Key('workbench-sidebar-needs-you-row-$runId-$nodeName');
  static Key runRowKey(String runId) => Key('workbench-sidebar-run-row-$runId');

  /// Section ids passed to [sectionCountKey].
  static const needsYouSectionId = 'needs-you';
  static const activeRunsSectionId = 'active-runs';

  @override
  State<WorkbenchSidebar> createState() => _WorkbenchSidebarState();
}

class _WorkbenchSidebarState extends State<WorkbenchSidebar> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String get _query => _searchController.text.trim().toLowerCase();

  // Case-insensitive substring over every identifying field of a run.
  bool _matches({
    required String pipelineName,
    required String runId,
    required String shortRunId,
    int runNumber = 0,
    String? nodeName,
  }) {
    final query = _query;
    if (query.isEmpty) return true;
    final haystacks = [
      pipelineName,
      runId,
      shortRunId,
      if (runNumber > 0) '#$runNumber',
      ?nodeName,
    ];
    return haystacks.any((text) => text.toLowerCase().contains(query));
  }

  @override
  Widget build(BuildContext context) {
    final project = context.watch<Project>();
    final pageController = context.watch<WorkbenchPageController>();
    final activity = context.watch<WorkbenchActivityController>();
    final runningPipelines = context.watch<RunningPipelinesController>();
    final overview = context.watch<PipelineOverviewController>();

    final needsYouItems = [
      for (final item in activity.waitingForYouItems)
        if (_matches(
          pipelineName: item.pipelineName,
          runId: item.runId,
          shortRunId: _shortId(item.runId),
          runNumber: _liveRow(runningPipelines, item.runId)?.run.runNumber ?? 0,
          nodeName: item.nodeName,
        ))
          item,
    ];
    final activeRows = [
      for (final row in oldestFirstRunningRows(runningPipelines.runningRuns))
        // REQ-UI-124 AC-001: a waiting run is listed under Needs you only.
        if (row.hitlNeededNodes.isEmpty &&
            _matches(
              pipelineName: row.pipelineName,
              runId: row.runId,
              shortRunId: row.shortRunId,
              runNumber: row.run.runNumber,
            ))
          row,
    ];
    final hasAnyRows =
        activity.waitingForYouItems.isNotEmpty ||
        runningPipelines.runningRuns.isNotEmpty;
    final nothingMatches =
        _query.isNotEmpty &&
        hasAnyRows &&
        needsYouItems.isEmpty &&
        activeRows.isEmpty;

    void openRun(String runId, {String? nodeId}) => _openRun(
      pageController,
      runningPipelines,
      overview,
      runId: runId,
      nodeId: nodeId,
    );

    // REQ-UI-082 AC-006: width is owned by WorkbenchShell's resizable
    // wrapping, not fixed here -- this widget fills whatever width its
    // parent gives it.
    return Material(
      color: context.tokens.colors.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(
            key: WorkbenchSidebar.headerKey,
            project: project,
            onCollapse: widget.onCollapse,
          ),
          _SearchField(
            controller: _searchController,
            onSubmitted: (_) {
              // The "jump" half: Enter opens the first visible run.
              if (needsYouItems.isNotEmpty) {
                openRun(
                  needsYouItems.first.runId,
                  nodeId: needsYouItems.first.nodeId,
                );
              } else if (activeRows.isNotEmpty) {
                openRun(activeRows.first.runId);
              }
            },
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView(
              children: [
                _SectionHeader(
                  key: WorkbenchSidebar.needsYouHeaderKey,
                  sectionId: WorkbenchSidebar.needsYouSectionId,
                  title: 'Needs you',
                  count: needsYouItems.length,
                ),
                for (final item in needsYouItems)
                  _needsYouRow(runningPipelines, item, openRun),
                const Divider(height: 1),
                _SectionHeader(
                  key: WorkbenchSidebar.runsHeaderKey,
                  sectionId: WorkbenchSidebar.activeRunsSectionId,
                  title: 'Active runs',
                  count: activeRows.length,
                ),
                for (final row in activeRows)
                  WorkbenchRunRow(
                    key: WorkbenchSidebar.runRowKey(row.runId),
                    dense: true,
                    status: row.displayStatus,
                    pipelineName: row.pipelineName,
                    runNumber: row.run.runNumber,
                    runId: row.runId,
                    startedAt: row.run.startedAt,
                    onTap: () => openRun(row.runId),
                  ),
                if (nothingMatches)
                  Padding(
                    key: WorkbenchSidebar.noMatchesKey,
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Text(
                      'No matching runs',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: context.tokens.colors.textMuted,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _needsYouRow(
    RunningPipelinesController runningPipelines,
    WorkbenchWaitingItem item,
    void Function(String runId, {String? nodeId}) openRun,
  ) {
    final live = _liveRow(runningPipelines, item.runId);
    return WorkbenchRunRow(
      key: WorkbenchSidebar.needsYouRowKey(item.runId, item.nodeName),
      dense: true,
      status: hitlNeededRunStatus,
      detail: item.nodeName,
      pipelineName: item.pipelineName,
      runNumber: live?.run.runNumber ?? 0,
      runId: item.runId,
      startedAt: live?.run.startedAt ?? '',
      // The DAG short id, never the display name -- the monitor keys its
      // selection by id (bug-001).
      onTap: () => openRun(item.runId, nodeId: item.nodeId),
    );
  }

  static RunningPipelineRow? _liveRow(
    RunningPipelinesController runningPipelines,
    String runId,
  ) {
    for (final row in runningPipelines.runningRuns) {
      if (row.runId == runId) return row;
    }
    return null;
  }

  static String _shortId(String runId) =>
      runId.length > 8 ? runId.substring(runId.length - 8) : runId;

  /// Opens (or focuses) a `runMonitor` page for [runId]. Resolves the
  /// `pipelineId` this page needs from the currently tracked running rows
  /// when available, falling back to the finished-run terminal views
  /// (`PipelineOverviewController.recentTerminalRuns`) so a finished run's
  /// page still carries its real `pipelineId`/name, and finally to `runId`
  /// alone when neither source has it (e.g. a "Needs you" item surfaced
  /// just as the run went terminal) -- `WorkbenchPageBodyBuilder` (task-05)
  /// synthesizes a minimal `Pipeline` from `pipelineId`/`runId` alone the
  /// same way `RunningPipelinesController.pipelineForRow` does.
  void _openRun(
    WorkbenchPageController pageController,
    RunningPipelinesController runningPipelines,
    PipelineOverviewController overview, {
    required String runId,
    String? nodeId,
  }) {
    String? pipelineId;
    String title = runId;
    var resolved = false;
    for (final row in runningPipelines.runningRuns) {
      if (row.runId == runId) {
        pipelineId = row.pipelineId;
        title = row.pipelineName;
        resolved = true;
        break;
      }
    }
    if (!resolved) {
      for (final terminal in overview.recentTerminalRuns) {
        if (terminal.run.id == runId) {
          pipelineId = terminal.pipelineId;
          title = terminal.pipelineName;
          break;
        }
      }
    }
    // REQ-UI-096 AC3: a Needs-you row (the only caller passing [nodeId])
    // lands answer-focused on the waiting node.
    if (nodeId != null) {
      openRunToAnswer(
        pageController,
        runId: runId,
        pipelineId: pipelineId,
        title: title,
        nodeId: nodeId,
      );
      return;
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
  }
}

// REQ-BUG-013 SHELL-12: `RunningPipelinesController.runningRuns` is
// documented newest-first, and other surfaces (the projects screen, the
// compact run cards) rely on that contract, so it is never changed here.
// Rendered newest-first, though, every newly started run is inserted ABOVE
// existing rows and shifts every row below it under the pointer. The sidebar
// instead renders its own oldest-first COPY -- ascending `startedAt`,
// tie-broken by `runId` for a stable order between runs sharing a second --
// so existing rows update in place and a new run always appends below.
List<RunningPipelineRow> oldestFirstRunningRows(List<RunningPipelineRow> rows) {
  final sorted = List<RunningPipelineRow>.of(rows);
  sorted.sort((a, b) {
    final byStart = a.run.startedAt.compareTo(b.run.startedAt);
    return byStart != 0 ? byStart : a.runId.compareTo(b.runId);
  });
  return sorted;
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.onSubmitted});

  final TextEditingController controller;
  final ValueChanged<String> onSubmitted;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      child: TextField(
        key: WorkbenchSidebar.searchFieldKey,
        controller: controller,
        onSubmitted: onSubmitted,
        textInputAction: TextInputAction.go,
        decoration: InputDecoration(
          isDense: true,
          hintText: 'Jump to run',
          prefixIcon: const Icon(Icons.search, size: 18),
          suffixIcon: controller.text.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.clear, size: 18),
                  tooltip: 'Clear search',
                  onPressed: controller.clear,
                ),
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({super.key, required this.project, this.onCollapse});

  final Project project;
  final VoidCallback? onCollapse;

  @override
  Widget build(BuildContext context) {
    final projects = context.watch<ProjectListController>().projects;
    final actions = context.read<WorkbenchProjectActions>();
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              project.name,
              style: Theme.of(context).textTheme.titleMedium,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          PopupMenuButton<ProjectMenuAction>(
            key: WorkbenchSidebar.switcherKey,
            tooltip: 'Switch project',
            icon: const Icon(Icons.unfold_more),
            onSelected: (action) => actions.handleMenuAction(context, action),
            // REQ-UI-099 AC-008: the current project is marked. REQ-UI-135:
            // the menu ends with Manage projects and changes no project.
            itemBuilder: (context) => buildProjectMenuEntries(
              projects: projects,
              currentProjectId: project.id,
              itemKey: WorkbenchSidebar.switcherItemKey,
              currentMarkKey: WorkbenchSidebar.currentProjectMarkKey,
              attention: ProjectAttentionScope.maybeRead(context),
            ),
          ),
          if (onCollapse != null)
            IconButton(
              key: WorkbenchSidebar.collapseToggleKey,
              tooltip: 'Collapse sidebar',
              icon: const Icon(Icons.keyboard_double_arrow_left),
              onPressed: onCollapse,
            ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    super.key,
    required this.sectionId,
    required this.title,
    required this.count,
  });

  final String sectionId;
  final String title;

  // The length of the list the section renders, never a separate getter, so
  // the badge cannot disagree with the rows (REQ-UI-099 AC-003).
  final int count;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.xs,
      ),
      child: Row(
        children: [
          // REQ-UI-098 AC-003: `SectionHeader` is the only allowed
          // `.toUpperCase()` site.
          SectionHeader(title: title),
          const SizedBox(width: AppSpacing.sm),
          Container(
            key: WorkbenchSidebar.sectionCountKey(sectionId),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.xxs,
            ),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: AppRadius.cardRadius,
            ),
            child: Text(
              '$count',
              style: Theme.of(
                context,
              ).textTheme.labelMedium?.copyWith(color: tokens.colors.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}
