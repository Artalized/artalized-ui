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

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../models/project.dart';
import '../projects/launch_project_resolver.dart';
import '../projects/project_list_controller.dart';
import '../projects/project_management_dialogs.dart';
import 'project_menu.dart';
import 'workbench_destination.dart';
import 'workbench_destinations.dart';
import 'workbench_page_controller.dart';

/// Switch, add, rename and remove project, as the workbench shell offers them:
/// the Projects page manages, the sidebar and compact switchers only switch.
///
/// The shell builds one of these and provides it down the tree, so every
/// surface is a thin dispatcher and the follow-up behaviour (switch to the added project, fall back to home after removing the
/// active one) lives in one place.
class WorkbenchProjectActions {
  WorkbenchProjectActions({
    required this.projectList,
    required this.currentProjectId,
    required this.switchProject,
    this.onNoProjectAvailable,
  });

  final ProjectListController projectList;

  /// The id of the project the workbench currently shows.
  final String Function() currentProjectId;

  /// The shell's in-place project switch.
  final Future<void> Function(Project project) switchProject;

  /// Called when the active project was removed and none remains to fall back
  /// to; the caller leaves the workbench for its no-project state.
  final VoidCallback? onNoProjectAvailable;

  /// Opens the add-project dialog and switches to the new project on success.
  Future<void> addProject(BuildContext context) async {
    final idsBefore = projectList.projects.map((project) => project.id).toSet();
    final result = await showAddProjectDialog(context);
    if (result == null) return;
    final added = _findAddedProject(result.projectId, idsBefore);
    if (added != null) await switchProject(added);
  }

  Future<void> renameProject(BuildContext context, Project project) {
    return showRenameProjectDialog(context, project);
  }

  /// Opens the remove confirmation; removing the active project switches to
  /// the home project (else the first remaining one).
  Future<void> removeProject(BuildContext context, Project project) async {
    final result = await showRemoveProjectDialog(context, project);
    if (result == null || project.id != currentProjectId()) return;
    final fallback = fallbackProjectAfterRemoval(projectList.projects);
    if (fallback != null) {
      await switchProject(fallback);
    } else {
      onNoProjectAvailable?.call();
    }
  }

  /// Dispatches what the operator chose from a project menu.
  Future<void> handleMenuAction(
    BuildContext context,
    ProjectMenuAction action,
  ) {
    return switch (action) {
      ProjectMenuSwitch(:final project) => switchProject(project),
      ProjectMenuManage() => _openProjectsPage(context),
    };
  }

  Future<void> _openProjectsPage(BuildContext context) async {
    WorkbenchDestinations.select(
      context.read<WorkbenchPageController>(),
      WorkbenchDestination.projects,
    );
  }

  /// The new project by the id the server returned; when it returned none, the
  /// one project that was not in the list before the add.
  Project? _findAddedProject(String? projectId, Set<String> idsBefore) {
    final projects = projectList.projects;
    Project? found;
    if (projectId != null) {
      for (final project in projects) {
        if (project.id == projectId) found = project;
      }
    } else {
      final fresh = projects.where((p) => !idsBefore.contains(p.id)).toList();
      if (fresh.length == 1) found = fresh.single;
    }
    return found;
  }
}

/// The [WorkbenchProjectActions] provided by the enclosing workbench shell.
extension WorkbenchProjectActionsContext on BuildContext {
  WorkbenchProjectActions get projectActions => read<WorkbenchProjectActions>();
}
