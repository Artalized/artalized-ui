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

import '../models/add_project_result.dart';
import '../models/project.dart';

abstract class ProjectApiService {
  Future<List<Project>> loadProjects();

  /// Adds a project and reports what installing its declared packs registered.
  ///
  /// The result is returned rather than discarded because the call registers
  /// pipelines as a side effect: a declared pack shipping a malformed pipeline
  /// would otherwise fail silently, leaving the pipeline absent with no reason
  /// surfaced anywhere but the raw server frame.
  Future<AddProjectResult> addProject(
    String name,
    String workspacePath, {
    String ignoreMode = 'tracked',
    String? configRoot,
  });

  /// Renames a project, returning the updated record.
  ///
  /// Only the display name changes: `id`, `workspacePath`, `createdAt`, and
  /// `ownerId` come back unchanged. A name already held by another project
  /// throws a [ProjectApiException] with `field == 'name'` so the caller can
  /// render the conflict inline rather than as a generic failure.
  Future<Project> renameProject(String projectId, String newName);

  /// Deregisters a project, reporting what the removal cleared.
  ///
  /// Deregistration only: the workspace directory and its contents on disk are
  /// left untouched (AC-003). A project with a run still in flight is refused
  /// server-side and surfaces as a [ProjectApiException] whose message names
  /// the blocking run(s) (AC-004).
  Future<RemoveProjectResult> removeProject(String projectId);

  /// Re-deploys a workspace's `.artalized/` framework files, repairing a
  /// corrupt or outdated configuration (REQ-FEATURE-003).
  ///
  /// Path-scoped, not project-row-scoped: this runs before a project is
  /// registered, on the workspace path alone. A failure to repair surfaces as
  /// a [ProjectApiException] (AC-005) — the caller must not retry `addProject`
  /// against a workspace that is still invalid.
  Future<void> repairProjectConfig(String workspacePath);
}

/// What a `remove_project` call cleared, so the caller can state the outcome
/// rather than merely confirm success (AC-002).
class RemoveProjectResult {
  const RemoveProjectResult({
    required this.projectId,
    required this.name,
    required this.pipelinesRemoved,
    required this.allowlistEntriesRemoved,
  });

  factory RemoveProjectResult.fromJson(Map<String, dynamic> json) {
    return RemoveProjectResult(
      projectId: json['id'] as String,
      name: json['name'] as String,
      pipelinesRemoved: json['pipelines_removed'] as int? ?? 0,
      allowlistEntriesRemoved: json['allowlist_entries_removed'] as int? ?? 0,
    );
  }

  final String projectId;
  final String name;
  final int pipelinesRemoved;
  final int allowlistEntriesRemoved;

  /// Operator-facing summary of what the removal revoked.
  String get summary {
    final pipelines =
        '$pipelinesRemoved ${pipelinesRemoved == 1 ? 'pipeline' : 'pipelines'}';
    final entries = '$allowlistEntriesRemoved '
        '${allowlistEntriesRemoved == 1 ? 'allowlist entry' : 'allowlist entries'}';
    return 'Removed "$name" — $pipelines and $entries cleared. '
        'Files on disk were not deleted.';
  }
}

class ProjectApiException implements Exception {
  ProjectApiException(
    this.message, {
    this.field,
    this.code,
    this.kind,
    this.details,
    this.workspacePath,
  });

  final String message;
  final String? field;

  /// The server's `error.code`, e.g. `invalid_config` (REQ-FEATURE-003).
  final String? code;

  /// For `code == 'invalid_config'`: `corrupt` or `outdated`, matching
  /// `ConfigState` server-side.
  final String? kind;

  /// The server's human-readable reason a workspace's configuration is
  /// invalid, shown alongside the repair action instead of a dead-end error.
  final String? details;

  /// The workspace path the `invalid_config` error was reported for, so the
  /// repair prompt can send `repair_project_config` for the same path.
  final String? workspacePath;

  /// Whether this exception represents a repairable `invalid_config` error
  /// (AC-001), as opposed to any other `addProject` failure.
  bool get isRepairableConfig => code == 'invalid_config';

  /// Whether the server refused to rename or remove the home project
  /// (REQ-SERVER-040).
  bool get isHomeProjectImmutable => code == 'home_project_immutable';

  @override
  String toString() => 'ProjectApiException: $message';
}
