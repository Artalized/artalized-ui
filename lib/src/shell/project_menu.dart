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

import '../models/project.dart';
import '../running/project_attention_controller.dart';
import '../theme/app_tokens.dart';

/// What the operator chose from a project menu.
sealed class ProjectMenuAction {
  const ProjectMenuAction();
}

class ProjectMenuSwitch extends ProjectMenuAction {
  const ProjectMenuSwitch(this.project);
  final Project project;
}

/// Opens the Projects page, where projects are added, renamed and removed.
class ProjectMenuManage extends ProjectMenuAction {
  const ProjectMenuManage();
}

/// Keys of the controls the shared project menu adds on top of each surface's
/// own item keys. Only one menu is ever open, so they are unique in the tree.
class ProjectMenu {
  const ProjectMenu._();

  static const manageProjectsKey = Key('project-menu-manage');

  /// The marker on a project whose workspace folder no longer exists.
  static Key orphanedKey(String projectId) =>
      Key('project-menu-orphaned-$projectId');

  /// REQ-UI-122: the per-project count chips. Each is absent for a zero count.
  static Key runningCountKey(String projectId) =>
      Key('project-menu-running-$projectId');
  static Key waitingCountKey(String projectId) =>
      Key('project-menu-waiting-$projectId');
  static Key failedCountKey(String projectId) =>
      Key('project-menu-failed-$projectId');
}

/// Builds the entries shared by the sidebar switcher and the compact app-bar
/// switcher: one row per project (check mark on the current one), then "Manage
/// projects". REQ-UI-135: the menu only switches; adding, renaming and removing
/// live on the Projects page. REQ-UI-122: when [attention] is given, each row
/// also shows that project's running, waiting-for-input and unseen-failed
/// counts, omitting a zero count.
List<PopupMenuEntry<ProjectMenuAction>> buildProjectMenuEntries({
  required List<Project> projects,
  required String? currentProjectId,
  required Key Function(String projectId) itemKey,
  Key? currentMarkKey,
  ProjectAttentionController? attention,
}) {
  return [
    for (final project in projects)
      PopupMenuItem<ProjectMenuAction>(
        key: itemKey(project.id),
        value: ProjectMenuSwitch(project),
        child: _ProjectMenuRow(
          project: project,
          isCurrent: project.id == currentProjectId,
          currentMarkKey: currentMarkKey,
          attention:
              attention?.attentionFor(project.id) ?? ProjectAttention.none,
        ),
      ),
    const PopupMenuDivider(),
    const PopupMenuItem<ProjectMenuAction>(
      key: ProjectMenu.manageProjectsKey,
      value: ProjectMenuManage(),
      child: Row(
        children: [
          Icon(Icons.folder_outlined, size: 18),
          SizedBox(width: AppSpacing.sm),
          Text('Manage projects'),
        ],
      ),
    ),
  ];
}

class _ProjectMenuRow extends StatelessWidget {
  const _ProjectMenuRow({
    required this.project,
    required this.isCurrent,
    required this.currentMarkKey,
    required this.attention,
  });

  final Project project;
  final bool isCurrent;
  final Key? currentMarkKey;
  final ProjectAttention attention;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 24,
          child: isCurrent
              ? Icon(Icons.check, key: currentMarkKey, size: 18)
              : null,
        ),
        Expanded(child: Text(project.name, overflow: TextOverflow.ellipsis)),
        if (project.isOrphaned)
          Padding(
            padding: const EdgeInsets.only(left: AppSpacing.sm),
            child: Tooltip(
              message: 'Workspace folder is missing',
              child: Semantics(
                label: 'Workspace folder is missing',
                excludeSemantics: true,
                child: Icon(
                  Icons.folder_off_outlined,
                  key: ProjectMenu.orphanedKey(project.id),
                  size: 16,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
          ),
        if (attention.running > 0)
          _CountChip(
            key: ProjectMenu.runningCountKey(project.id),
            icon: Icons.play_circle_outline,
            count: attention.running,
            label: '${attention.running} running',
          ),
        if (attention.waiting > 0)
          _CountChip(
            key: ProjectMenu.waitingCountKey(project.id),
            icon: Icons.pan_tool_outlined,
            count: attention.waiting,
            label: '${attention.waiting} waiting for you',
            color: Theme.of(context).colorScheme.tertiary,
          ),
        if (attention.failed > 0)
          _CountChip(
            key: ProjectMenu.failedCountKey(project.id),
            icon: Icons.error_outline,
            count: attention.failed,
            label: '${attention.failed} failed',
            color: Theme.of(context).colorScheme.error,
          ),
      ],
    );
  }
}

/// One icon-and-number count in a project row, with a tooltip and a semantics
/// label that spell the count out.
class _CountChip extends StatelessWidget {
  const _CountChip({
    super.key,
    required this.icon,
    required this.count,
    required this.label,
    this.color,
  });

  final IconData icon;
  final int count;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(
      context,
    ).textTheme.labelMedium?.copyWith(color: color);
    return Padding(
      padding: const EdgeInsets.only(left: AppSpacing.sm),
      child: Tooltip(
        message: label,
        child: Semantics(
          label: label,
          excludeSemantics: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 2),
              Text('$count', style: style),
            ],
          ),
        ),
      ),
    );
  }
}
