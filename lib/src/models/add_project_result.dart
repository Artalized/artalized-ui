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

/// One pack pipeline the server could not register while installing a pack.
///
/// Installing a pack registers the pipelines it ships; a pipeline that fails
/// validation is skipped while the rest of its pack still registers. The server
/// reports each skipped pipeline on the reply to the request that asked for the
/// install, so the operator who triggered it learns why a pipeline is missing
/// instead of having to read the server log.
class PackPipelineError {
  const PackPipelineError({
    required this.pack,
    required this.pipeline,
    required this.reason,
  });

  factory PackPipelineError.fromJson(Map<String, dynamic> json) {
    return PackPipelineError(
      pack: json['pack'] as String? ?? '',
      pipeline: json['pipeline'] as String? ?? '',
      reason: json['reason'] as String? ?? '',
    );
  }

  final String pack;
  final String pipeline;
  final String reason;

  /// Operator-facing one-liner naming pack, pipeline and reason.
  String get description => "pack '$pack' pipeline '$pipeline': $reason";
}

/// Outcome of adding a project, including what the install registered.
///
/// Adding a project installs the workspace's declared packs, so the call
/// registers pipelines as a side effect and can partially fail. The result
/// carries that report rather than dropping it: the project is created either
/// way, but a pipeline that did not register is something the operator has to
/// be told about.
class AddProjectResult {
  const AddProjectResult({
    this.projectId,
    this.packsInstalled = const [],
    this.pipelinesRegistered = 0,
    this.pipelineErrors = const [],
    this.ignoreMode = 'tracked',
    this.warnings = const [],
    this.configRoot,
  });

  factory AddProjectResult.fromJson(Map<String, dynamic> json) {
    final packs = json['packs_installed'];
    final errors = json['pipeline_errors'];
    final warnings = json['warnings'];
    return AddProjectResult(
      projectId: json['id'] as String?,
      packsInstalled: packs is List
          ? packs.map((entry) => entry as String).toList()
          : const [],
      pipelinesRegistered: json['pipelines_registered'] as int? ?? 0,
      pipelineErrors: errors is List
          ? errors
              .map((entry) =>
                  PackPipelineError.fromJson(entry as Map<String, dynamic>))
              .toList()
          : const [],
      ignoreMode: json['ignore_mode'] as String? ?? 'tracked',
      configRoot: json['config_root'] as String?,
      warnings: warnings is List
          ? warnings.map((entry) => entry as String).toList()
          : const [],
    );
  }

  /// Id of the project the server created, when it reports one (an older
  /// server may not). Lets the caller switch to the new project reliably.
  final String? projectId;

  final List<String> packsInstalled;
  final int pipelinesRegistered;
  final List<PackPipelineError> pipelineErrors;
  final String ignoreMode;

  /// The configuration root the server registered, when it reports one.
  final String? configRoot;

  /// Non-fatal notes from the server, e.g. `.artalized/` is already tracked.
  final List<String> warnings;
}
