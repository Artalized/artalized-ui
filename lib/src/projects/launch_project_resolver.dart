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

import '../models/project.dart';

/// Picks the project the workbench opens at launch.
///
/// The recorded project when it is still listed and not orphaned. Otherwise
/// the first usable project with a live run (its status is already in the
/// list, so this costs no extra request), else the project flagged `home`,
/// else the first usable project (the default for an older server that sends
/// no `home` flag). When every listed project is orphaned the usual
/// [fallbackProjectAfterRemoval] choice still opens, so the workbench is
/// reachable and the operator can switch or remove projects. `null` only when
/// the list is empty.
Project? resolveLaunchProject(
  List<Project> projects, {
  String? recordedProjectId,
}) {
  final usable = projects.where((project) => !project.isOrphaned).toList();
  Project? resolved;
  if (recordedProjectId != null) {
    resolved = _firstWhereOrNull(
      usable,
      (project) => project.id == recordedProjectId,
    );
  }
  return resolved ??
      _firstWhereOrNull(usable, (project) => project.hasLiveRuns) ??
      fallbackProjectAfterRemoval(usable.isEmpty ? projects : usable);
}

/// The project to fall back to when the active one disappears: home, else the
/// first remaining project, else `null`.
Project? fallbackProjectAfterRemoval(List<Project> remaining) {
  return _firstWhereOrNull(remaining, (project) => project.home) ??
      (remaining.isEmpty ? null : remaining.first);
}

Project? _firstWhereOrNull(
  List<Project> projects,
  bool Function(Project project) test,
) {
  for (final project in projects) {
    if (test(project)) return project;
  }
  return null;
}
