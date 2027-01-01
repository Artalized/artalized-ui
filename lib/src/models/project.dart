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

@immutable
class Project {
  const Project({
    required this.id,
    required this.name,
    required this.workspacePath,
    required this.createdAt,
    required this.updatedAt,
    required this.status,
    this.ownerId,
    this.ignoreMode = 'tracked',
    String? configRoot,
    this.home = false,
    this.canModify,
  }) : configRoot = configRoot ?? '$workspacePath/.artalized';

  final String id;
  final String name;
  final String workspacePath;
  final String createdAt;
  final String updatedAt;
  final String status;

  // The user_id of the workspace owner. Drives client-side write-control
  // visibility per REQ-UI-013 AC-003. Server enforcement is authoritative;
  // null is treated as "no participant is the owner" (read-only for everyone).
  final String? ownerId;

  // How `.artalized/` is kept out of version control: 'tracked' (default) or
  // 'local-exclude'. A server that predates the field omits it.
  final String ignoreMode;

  // Where the project's configuration lives; defaults to `<workspace>/.artalized`.
  // A server that predates the field omits it.
  final String configRoot;

  // True only for the server's fixed home project, the registration for
  // pipelines that belong to no project (REQ-SERVER-040). It can be neither
  // renamed nor removed. A server that predates the field omits it.
  final bool home;

  // Whether the signed-in user may rename or remove the project. A server that
  // predates the field omits it.
  final bool? canModify;

  // The server derives `status` at query time (`idle`, `pipeline running` or
  // `orphaned`). A project is orphaned when its workspace directory no longer
  // exists, so the workbench cannot run or show anything useful in it.
  static const String statusOrphaned = 'orphaned';
  static const String statusPipelineRunning = 'pipeline running';

  bool get isOrphaned => status == statusOrphaned;

  // True when the server reports a pipeline running in this project.
  bool get hasLiveRuns => status == statusPipelineRunning;

  Project copyWith({String? name, String? updatedAt}) {
    return Project(
      id: id,
      name: name ?? this.name,
      workspacePath: workspacePath,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      status: status,
      ownerId: ownerId,
      ignoreMode: ignoreMode,
      configRoot: configRoot,
      home: home,
      canModify: canModify,
    );
  }

  factory Project.fromJson(Map<String, dynamic> json) {
    return Project(
      id: json['id'] as String,
      name: json['name'] as String,
      workspacePath: json['workspace_path'] as String,
      createdAt: json['created_at'] as String,
      updatedAt: json['updated_at'] as String,
      status: json['status'] as String,
      ownerId: json['owner_id'] as String?,
      ignoreMode: json['ignore_mode'] as String? ?? 'tracked',
      configRoot: json['config_root'] as String?,
      home: json['home'] as bool? ?? false,
      canModify: json['can_modify'] as bool?,
    );
  }
}
