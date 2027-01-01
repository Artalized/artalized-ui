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

import 'package:artalized_ui/artalized_ui.dart';

class FakeProjectApiService implements ProjectApiService {
  FakeProjectApiService({
    List<Project>? initialProjects,
    this.shouldFail = false,
    this.pipelineErrors = const [],
    this.loadDelay,
  }) : _projects = initialProjects != null ? List.of(initialProjects) : [];

  final List<Project> _projects;
  /// Mutable so a test can fail the first load and then let a retry succeed
  /// (REQ-UI-120 TC-004).
  bool shouldFail;

  /// REQ-UI-094 TC-002 case D: an artificial delay before [loadProjects]
  /// resolves, so a test can assert on the in-flight window -- a
  /// not-yet-loaded list must never be misread as "the recorded project no
  /// longer exists".
  final Duration? loadDelay;

  /// Per-pipeline install failures the server reports on `project_added`.
  final List<PackPipelineError> pipelineErrors;

  /// Non-fatal notes the server reports on `project_added`.
  List<String> registrationWarnings = const [];

  /// The owner an added project gets; the real server records the caller.
  String? addedProjectOwnerId;

  /// Set to simulate a rename that hits a name collision — see [renameProject].
  ProjectApiException? renameError;

  /// Set to simulate a removal the server refuses — a project whose runs are
  /// still in flight (AC-004).
  ProjectApiException? removeError;

  /// Set to simulate `addProject` rejecting the workspace with
  /// `invalid_config` (REQ-FEATURE-003 AC-001) — cleared automatically once
  /// [repairProjectConfig] succeeds, so a retried `addProject` proceeds.
  ProjectApiException? addProjectConfigError;

  /// Set to simulate `repair_project_config` itself failing (AC-005).
  ProjectApiException? repairError;

  final List<Map<String, String>> addProjectCalls = [];
  final List<Map<String, String>> renameProjectCalls = [];
  final List<String> removeProjectCalls = [];
  final List<String> repairProjectConfigCalls = [];

  @override
  Future<List<Project>> loadProjects() async {
    final delay = loadDelay;
    if (delay != null) {
      await Future<void>.delayed(delay);
    }
    if (shouldFail) {
      throw ProjectApiException('injected failure');
    }
    return List.of(_projects);
  }

  @override
  Future<AddProjectResult> addProject(
    String name,
    String workspacePath, {
    String ignoreMode = 'tracked',
    String? configRoot,
  }) async {
    if (shouldFail) {
      throw ProjectApiException('injected failure');
    }
    addProjectCalls.add({
      'name': name,
      'workspacePath': workspacePath,
      'ignoreMode': ignoreMode,
      'configRoot': ?configRoot,
    });
    if (configRoot != null && !configRoot.startsWith('/')) {
      throw ProjectApiException(
        'config_root must be an absolute path',
        code: 'config_root_not_absolute',
        field: 'config_root',
      );
    }
    final configError = addProjectConfigError;
    if (configError != null) {
      throw configError;
    }
    final newProjectId = 'fake-${_projects.length + 1}';
    _projects.add(Project(
      id: newProjectId,
      name: name,
      workspacePath: workspacePath,
      createdAt: '2026-01-01T00:00:00Z',
      updatedAt: '2026-01-01T00:00:00Z',
      status: 'idle',
      ownerId: addedProjectOwnerId,
      ignoreMode: ignoreMode,
      configRoot: configRoot,
    ));
    return AddProjectResult(
      projectId: newProjectId,
      pipelinesRegistered: 1,
      pipelineErrors: pipelineErrors,
      ignoreMode: ignoreMode,
      warnings: registrationWarnings,
      configRoot: configRoot,
    );
  }

  @override
  Future<Project> renameProject(String projectId, String newName) async {
    if (shouldFail) {
      throw ProjectApiException('injected failure');
    }
    renameProjectCalls.add({'projectId': projectId, 'newName': newName});
    final error = renameError;
    if (error != null) {
      throw error;
    }
    final index = _projects.indexWhere((p) => p.id == projectId);
    if (index == -1) {
      throw ProjectApiException('No project with id $projectId');
    }
    final current = _projects[index];
    final renamed = Project(
      id: current.id,
      name: newName,
      workspacePath: current.workspacePath,
      createdAt: current.createdAt,
      updatedAt: current.updatedAt,
      status: current.status,
      ownerId: current.ownerId,
    );
    _projects[index] = renamed;
    return renamed;
  }

  @override
  Future<RemoveProjectResult> removeProject(String projectId) async {
    if (shouldFail) {
      throw ProjectApiException('injected failure');
    }
    removeProjectCalls.add(projectId);
    final error = removeError;
    if (error != null) {
      throw error;
    }
    final index = _projects.indexWhere((p) => p.id == projectId);
    if (index == -1) {
      throw ProjectApiException('No project with id $projectId');
    }
    final removed = _projects.removeAt(index);
    return RemoveProjectResult(
      projectId: removed.id,
      name: removed.name,
      pipelinesRemoved: 2,
      allowlistEntriesRemoved: 1,
    );
  }

  @override
  Future<void> repairProjectConfig(String workspacePath) async {
    repairProjectConfigCalls.add(workspacePath);
    final error = repairError;
    if (error != null) {
      throw error;
    }
    // A successful repair clears the invalid_config error so the retried
    // `addProject` this call is followed by proceeds (AC-002).
    addProjectConfigError = null;
  }
}
