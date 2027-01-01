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

import 'package:flutter/foundation.dart';

import '../models/add_project_result.dart';
import '../models/project.dart';
import 'project_api_service.dart';

class ProjectListController extends ChangeNotifier {
  ProjectListController(this._service);

  final ProjectApiService _service;

  List<Project> _projects = [];
  bool _isLoading = false;
  String? _error;
  int _loadSequence = 0;

  List<Project> get projects => List.unmodifiable(_projects);
  bool get isLoading => _isLoading;
  String? get error => _error;

  /// Drops the loaded list so a different server's projects never show.
  void reset() {
    _projects = [];
    _error = null;
    notifyListeners();
  }

  /// Loads the project list. Overlapping calls are resolved last-call-wins: a
  /// superseded call commits nothing, so a slow pre-reconnect request that
  /// times out cannot overwrite the result of a newer reload (REQ-BUG-011).
  Future<void> loadProjects() async {
    final sequence = ++_loadSequence;
    _isLoading = true;
    _error = null;
    notifyListeners();

    List<Project>? loaded;
    String? failure;
    try {
      loaded = await _service.loadProjects();
    } on ProjectApiException catch (e) {
      failure = e.message;
    } catch (e) {
      failure = e.toString();
    }

    if (sequence != _loadSequence) return;
    if (loaded != null) _projects = loaded;
    _error = failure;
    _isLoading = false;
    notifyListeners();
  }

  /// Adds a project, returning the install report, or null when the call failed.
  ///
  /// The report is handed back to the caller so the add-project flow can warn
  /// about pipelines a declared pack failed to register — a partial success the
  /// error channel cannot express, since the project itself was created.
  ///
  /// A repairable `invalid_config` failure (REQ-FEATURE-003 AC-001) is
  /// deliberately left to propagate, like [renameProject] and [removeProject]:
  /// the add-project dialog needs the exception's `kind`/`details`/
  /// `workspacePath` to render the repair prompt, which a controller-level
  /// error string cannot carry. Every other failure keeps the existing
  /// swallowed-into-[error] behavior.
  Future<AddProjectResult?> addProject(
    String name,
    String workspacePath, {
    String ignoreMode = 'tracked',
    String? configRoot,
  }) async {
    _error = null;
    notifyListeners();

    try {
      final result = await _service.addProject(
        name,
        workspacePath,
        ignoreMode: ignoreMode,
        configRoot: configRoot,
      );
      await loadProjects();
      return result;
    } on ProjectApiException catch (e) {
      if (e.isRepairableConfig) rethrow;
      _error = e.message;
    } catch (e) {
      _error = e.toString();
    }
    _isLoading = false;
    notifyListeners();
    return null;
  }

  /// Renames a project and updates it in place — no reload, so the Projects
  /// overview reflects the new name immediately (AC-001).
  ///
  /// Unlike [addProject], a [ProjectApiException] is deliberately left to
  /// propagate rather than swallowed into [error]: the rename dialog needs
  /// the exception's `field` to render a name collision inline (AC-003),
  /// which a controller-level error string cannot carry.
  Future<void> renameProject(String projectId, String newName) async {
    final renamed = await _service.renameProject(projectId, newName);
    final index = _projects.indexWhere((p) => p.id == projectId);
    if (index == -1) {
      _projects = [..._projects, renamed];
    } else {
      _projects = List.of(_projects)..[index] = renamed;
    }
    notifyListeners();
  }

  /// Removes a project and drops it from the list in place — no reload, so the
  /// Projects overview loses the entry immediately (AC-001).
  ///
  /// Like [renameProject], a [ProjectApiException] is deliberately left to
  /// propagate: the confirmation dialog renders the refusal (a run still in
  /// flight, AC-004) in the dialog itself rather than as a list-level error
  /// string, and the list must stay untouched when the removal is refused.
  Future<RemoveProjectResult> removeProject(String projectId) async {
    final result = await _service.removeProject(projectId);
    _projects = _projects.where((p) => p.id != projectId).toList();
    notifyListeners();
    return result;
  }

  /// Repairs a corrupt or outdated workspace configuration (REQ-FEATURE-003).
  ///
  /// Deliberately left to propagate a [ProjectApiException] rather than
  /// swallowed into [error]: the repair prompt needs to distinguish a repair
  /// failure (AC-005, shown in the dialog) from the original `addProject`
  /// failure it is retrying past.
  Future<void> repairProjectConfig(String workspacePath) {
    return _service.repairProjectConfig(workspacePath);
  }
}
