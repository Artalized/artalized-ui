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
import '../copy/copy_format.dart';
import '../copy/status_labels.dart';
import '../models/project.dart';
import '../projects/project_list_controller.dart';
import '../projects/project_management_dialogs.dart';
import '../running/project_attention_controller.dart';
import '../theme/app_breakpoints.dart';
import '../theme/app_tokens.dart';
import '../tooltips/app_tooltips.dart';
import '../widgets/error_notice.dart';
import '../widgets/skeleton.dart';
import 'runs_status_filter.dart';
import 'workbench_destination.dart';
import 'workbench_destinations.dart';
import 'workbench_project_actions.dart';
import 'workbench_page_controller.dart';

/// REQ-UI-135: the Projects page -- the one place projects are managed. Lists
/// every registered project with its paths, owner, status and run counts, and
/// offers Open, Add, Rename and Remove. The sidebar and compact switchers only
/// switch and link here.
///
/// The list is the shared [ProjectListController]'s; it is reloaded each time
/// the page is shown, because the server derives a project's status when asked.
class ProjectsPage extends StatefulWidget {
  const ProjectsPage({super.key});

  static const rootKey = Key('projects-page');
  static const addProjectKey = Key('projects-page-add');
  static const errorKey = Key('projects-page-error');
  static const loadingKey = Key('projects-page-loading');

  static Key cardKey(String projectId) => Key('projects-page-card-$projectId');
  static Key currentKey(String projectId) =>
      Key('projects-page-current-$projectId');
  static Key homeKey(String projectId) => Key('projects-page-home-$projectId');
  static Key workspaceKey(String projectId) =>
      Key('projects-page-workspace-$projectId');
  static Key ownerKey(String projectId) =>
      Key('projects-page-owner-$projectId');
  static Key configRootKey(String projectId) =>
      Key('projects-page-config-root-$projectId');
  static Key statusKey(String projectId) =>
      Key('projects-page-status-$projectId');
  static Key runningCountKey(String projectId) =>
      Key('projects-page-running-$projectId');
  static Key waitingCountKey(String projectId) =>
      Key('projects-page-waiting-$projectId');
  static Key failedCountKey(String projectId) =>
      Key('projects-page-failed-$projectId');
  static Key openKey(String projectId) => Key('projects-page-open-$projectId');
  static Key renameKey(String projectId) =>
      Key('projects-page-rename-$projectId');
  static Key removeKey(String projectId) =>
      Key('projects-page-remove-$projectId');

  @override
  State<ProjectsPage> createState() => _ProjectsPageState();
}

class _ProjectsPageState extends State<ProjectsPage> {
  WorkbenchPageController? _pages;
  int _lastActivation = -1;

  // The Open button of each card, so the command palette can land on one.
  final Map<String, FocusNode> _openFocusNodes = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = context.read<WorkbenchPageController>();
    if (identical(next, _pages)) return;
    _pages?.removeListener(_onShellChanged);
    _pages = next..addListener(_onShellChanged);
    // Post-frame: a reload notifies at once, which must not land in a build.
    WidgetsBinding.instance.addPostFrameCallback((_) => _onShellChanged());
  }

  @override
  void dispose() {
    _pages?.removeListener(_onShellChanged);
    for (final node in _openFocusNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _onShellChanged() {
    final pages = _pages;
    if (!mounted || pages == null) return;
    if (pages.activeDestination != WorkbenchDestination.projects) return;
    if (pages.activationCount == _lastActivation) return;
    _lastActivation = pages.activationCount;
    unawaited(context.read<ProjectListController>().loadProjects());
    final projectId = pages.consumeProjectFocus();
    if (projectId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _focus(projectId));
    }
  }

  void _focus(String projectId) {
    final node = _openFocusNodes[projectId];
    final target = node?.context;
    if (!mounted || node == null || target == null) return;
    node.requestFocus();
    unawaited(Scrollable.ensureVisible(target, alignment: 0.5));
  }

  /// Opens [project] in the workbench; the open project shows its Overview.
  Future<void> _open(Project project) async {
    if (project.id == context.read<Project>().id) {
      WorkbenchDestinations.select(
        context.read<WorkbenchPageController>(),
        WorkbenchDestination.overview,
      );
      return;
    }
    await context.read<WorkbenchProjectActions>().switchProject(project);
  }

  /// Shows [project]'s Runs page, narrowed to the runs a count counted.
  Future<void> _openRuns(Project project, RunsStatusFilter filter) async {
    final pages = context.read<WorkbenchPageController>();
    final actions = context.read<WorkbenchProjectActions>();
    // The phone's Runs page is sectioned by status and has no filter to set.
    final hasFilter = context.widthClass != AppWidthClass.compact;
    await actions.switchProject(project);
    if (actions.currentProjectId() != project.id) return;
    if (hasFilter) pages.requestRunsFilter(filter);
    WorkbenchDestinations.select(pages, WorkbenchDestination.runs);
  }

  @override
  Widget build(BuildContext context) {
    final list = context.watch<ProjectListController>();
    final currentProjectId = context.watch<Project>().id;
    final currentUserId = context.watch<AuthController>().userId;
    final attention = ProjectAttentionScope.maybeOf(context);
    final actions = context.read<WorkbenchProjectActions>();
    final projects = list.projects;

    final listedIds = projects.map((project) => project.id).toSet();
    _openFocusNodes.removeWhere((id, node) {
      if (listedIds.contains(id)) return false;
      WidgetsBinding.instance.addPostFrameCallback((_) => node.dispose());
      return true;
    });

    return Material(
      key: ProjectsPage.rootKey,
      color: context.tokens.colors.canvas,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    countLabel(projects.length, 'project'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Tooltip(
                  message: AppTooltips.projects.addProject,
                  child: FilledButton.icon(
                    key: ProjectsPage.addProjectKey,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Add project'),
                    onPressed: () => unawaited(actions.addProject(context)),
                  ),
                ),
              ],
            ),
          ),
          if (list.error != null)
            Padding(
              key: ProjectsPage.errorKey,
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              child: ErrorNotice(
                message: 'The last project change or reload failed.',
                onRetry: () => unawaited(list.loadProjects()),
                details: list.error,
              ),
            ),
          Expanded(
            child: projects.isEmpty && list.isLoading
                ? const SkeletonList(key: ProjectsPage.loadingKey)
                : SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      0,
                      AppSpacing.lg,
                      AppSpacing.lg,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final project in projects)
                          _ProjectCard(
                            key: ProjectsPage.cardKey(project.id),
                            project: project,
                            isCurrent: project.id == currentProjectId,
                            currentUserId: currentUserId,
                            attention:
                                attention?.attentionFor(project.id) ??
                                ProjectAttention.none,
                            openFocusNode: _openFocusNodes.putIfAbsent(
                              project.id,
                              () => FocusNode(
                                debugLabel: 'open-project-${project.id}',
                              ),
                            ),
                            onOpen: () => unawaited(_open(project)),
                            onOpenRuns: (filter) =>
                                unawaited(_openRuns(project, filter)),
                            onRename: () => unawaited(
                              actions.renameProject(context, project),
                            ),
                            onRemove: () => unawaited(
                              actions.removeProject(context, project),
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _ProjectCard extends StatelessWidget {
  const _ProjectCard({
    super.key,
    required this.project,
    required this.isCurrent,
    required this.currentUserId,
    required this.attention,
    required this.openFocusNode,
    required this.onOpen,
    required this.onOpenRuns,
    required this.onRename,
    required this.onRemove,
  });

  final Project project;
  final bool isCurrent;
  final String? currentUserId;
  final ProjectAttention attention;
  final FocusNode openFocusNode;
  final VoidCallback onOpen;
  final ValueChanged<RunsStatusFilter> onOpenRuns;
  final VoidCallback onRename;
  final VoidCallback onRemove;

  // The account of a program that got in without Google, such as the CLI.
  static const _localOwnerId = 'local-owner';

  String get _owner {
    final ownerId = project.ownerId;
    if (ownerId == null) return 'Not recorded';
    if (ownerId == currentUserId) return 'You';
    return ownerId == _localOwnerId ? 'This computer' : ownerId;
  }

  // The list carries the status as of its last load; a live run seen since
  // then wins, so the status never contradicts the counts beside it.
  String get _status => projectStatusLabel(
    !project.isOrphaned && attention.running + attention.waiting > 0
        ? Project.statusPipelineRunning
        : project.status,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canModify = canModifyProject(project, currentUserId);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Card(
        margin: const EdgeInsets.only(bottom: AppSpacing.md),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      project.name,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  if (isCurrent)
                    _Badge(
                      key: ProjectsPage.currentKey(project.id),
                      icon: Icons.check,
                      label: 'Current project',
                    ),
                  if (project.home)
                    _Badge(
                      key: ProjectsPage.homeKey(project.id),
                      icon: Icons.home_outlined,
                      label: 'Home project',
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              _Field(
                label: 'Workspace',
                value: project.workspacePath,
                valueKey: ProjectsPage.workspaceKey(project.id),
              ),
              _Field(
                label: 'Configuration',
                value: project.configRoot,
                valueKey: ProjectsPage.configRootKey(project.id),
              ),
              _Field(
                label: 'Owner',
                value: _owner,
                valueKey: ProjectsPage.ownerKey(project.id),
              ),
              _Field(
                label: 'Status',
                value: _status,
                valueKey: ProjectsPage.statusKey(project.id),
                valueColor: project.isOrphaned ? theme.colorScheme.error : null,
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.xs,
                runSpacing: AppSpacing.xs,
                children: [
                  _CountLink(
                    key: ProjectsPage.runningCountKey(project.id),
                    icon: Icons.play_circle_outline,
                    label: '${attention.running} running',
                    projectName: project.name,
                    tooltip: 'Show the active runs of this project.',
                    onPressed: () => onOpenRuns(RunsStatusFilter.active),
                  ),
                  _CountLink(
                    key: ProjectsPage.waitingCountKey(project.id),
                    icon: Icons.pan_tool_outlined,
                    label: '${attention.waiting} waiting for you',
                    projectName: project.name,
                    tooltip: 'Show the runs that wait for you.',
                    onPressed: () => onOpenRuns(RunsStatusFilter.needsYou),
                  ),
                  _CountLink(
                    key: ProjectsPage.failedCountKey(project.id),
                    icon: Icons.error_outline,
                    // The switcher's count: failures not yet seen, so the
                    // open project reads zero whatever its history holds.
                    label: '${attention.failed} newly failed',
                    projectName: project.name,
                    tooltip:
                        'Show the failed runs of this project. Counts the runs '
                        'that failed since you last had it open.',
                    onPressed: () => onOpenRuns(RunsStatusFilter.failed),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                children: [
                  // Outlined: Add project is the page's one primary action.
                  OutlinedButton(
                    key: ProjectsPage.openKey(project.id),
                    focusNode: openFocusNode,
                    onPressed: onOpen,
                    child: Text('Open', semanticsLabel: 'Open ${project.name}'),
                  ),
                  if (canModify) ...[
                    Tooltip(
                      message: AppTooltips.projects.renameProject,
                      child: TextButton(
                        key: ProjectsPage.renameKey(project.id),
                        onPressed: onRename,
                        child: Text(
                          'Rename',
                          semanticsLabel: 'Rename ${project.name}',
                        ),
                      ),
                    ),
                    Tooltip(
                      message: AppTooltips.projects.removeProject,
                      child: TextButton(
                        key: ProjectsPage.removeKey(project.id),
                        onPressed: onRemove,
                        child: Text(
                          'Remove',
                          semanticsLabel: 'Remove ${project.name}',
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({super.key, required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final color = context.tokens.colors.textMuted;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: AppSpacing.xxs),
        Text(
          label,
          style: Theme.of(
            context,
          ).textTheme.labelMedium?.copyWith(color: color),
        ),
      ],
    );
  }
}

/// A label and its value, on one line where there is room. The value wraps
/// rather than truncating: this page is where a full path is read.
class _Field extends StatelessWidget {
  const _Field({
    required this.label,
    required this.value,
    required this.valueKey,
    this.valueColor,
  });

  static const _labelWidth = 112.0;

  final String label;
  final String value;
  final Key valueKey;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final labelText = Text(
      label,
      style: textTheme.bodySmall?.copyWith(
        color: context.tokens.colors.textMuted,
      ),
    );
    final valueText = Text(
      value,
      key: valueKey,
      style: textTheme.bodyMedium?.copyWith(color: valueColor),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
      child: MergeSemantics(
        child: context.widthClass == AppWidthClass.compact
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [labelText, valueText],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  SizedBox(width: _labelWidth, child: labelText),
                  Expanded(child: valueText),
                ],
              ),
      ),
    );
  }
}

class _CountLink extends StatelessWidget {
  const _CountLink({
    super.key,
    required this.icon,
    required this.label,
    required this.projectName,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final String projectName;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: TextButton.icon(
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
        ),
        icon: Icon(icon, size: 16),
        label: Text(label, semanticsLabel: '$label in $projectName'),
        onPressed: onPressed,
      ),
    );
  }
}
