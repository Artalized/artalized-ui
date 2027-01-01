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
class Pipeline {
  const Pipeline({
    required this.id,
    required this.pipelineConfig,
    required this.status,
    this.userInvocable = true,
    this.pack,
    this.declaredBindingProfile = 'default',
    this.provenance,
  });

  /// A stand-in for a pipeline whose metadata is not loaded (yet), so a
  /// surface that only has the pipeline's id can still open its monitor.
  ///
  /// [pipelineConfig] is fabricated from [id] and is not a real path. The
  /// stand-in is never user-invocable: whether a pipeline may be launched by
  /// hand is the server's `user_invocable` flag, and a stand-in that claimed
  /// it would offer Run/Restart for a helper pipeline that must only start
  /// from its owning feature. The real metadata replaces it once it loads.
  factory Pipeline.standIn({required String id, required String status}) =>
      Pipeline(
        id: id,
        pipelineConfig: '$id.yaml',
        status: status,
        userInvocable: false,
      );

  final String id;
  final String pipelineConfig;
  final String status;
  final bool userInvocable;

  /// Full namespaced pack provenance string (e.g. `artalized/demo`), or null
  /// for user-created pipelines that carry no `pack:` declaration.
  final String? pack;

  /// The pipeline YAML's declared `binding_profile` (REQ-UI-064 AC-001),
  /// e.g. `mock` or `default`. Defaults to `'default'` -- the same default
  /// the engine applies when the pipeline omits the field.
  final String declaredBindingProfile;

  /// The layer the pipeline's pack resolves in for its project: `authored`,
  /// `referenced`, `fetched`, `personal` (the operator's personal pack
  /// source) or `first_party`. Null for a pipeline that belongs to no pack,
  /// and against a server that predates the field.
  final String? provenance;

  /// Whether the pipeline comes from the operator's personal pack source.
  bool get isPersonal => provenance == personalProvenance;

  /// The wire value of [provenance] for a personal-source pack.
  static const personalProvenance = 'personal';

  String get name {
    final filename = pipelineConfig.split('/').last;
    final dotIndex = filename.lastIndexOf('.');
    return dotIndex > 0 ? filename.substring(0, dotIndex) : filename;
  }

  /// Pack-name portion of [pack] (segment after `/`), e.g. `demo` from
  /// `artalized/demo`. Returns null when [pack] is null.
  String? get packLabel {
    if (pack == null) return null;
    final slash = pack!.indexOf('/');
    return slash >= 0 ? pack!.substring(slash + 1) : pack;
  }

  /// REQ-SERVER-039: the `node_runs.node_identity` the engine writes for
  /// [nodeId] of [pipelineName], `<pack>:<pipeline>/<node_id>`. The engine
  /// stamps the bare pack directory name (`demo`, not `artalized/demo`) and
  /// `workspace` for a pack-less pipeline, so this uses [packLabel].
  String nodeHistoryIdentity(String pipelineName, String nodeId) =>
      '${packLabel ?? 'workspace'}:$pipelineName/$nodeId';

  factory Pipeline.fromJson(Map<String, dynamic> json) {
    final rawFlag = json['user_invocable'];
    final rawPack = json['pack'];
    final rawDeclaredBindingProfile = json['declared_binding_profile'];
    final rawProvenance = json['provenance'];
    return Pipeline(
      id: json['id'] as String,
      pipelineConfig: json['pipeline_config'] as String,
      status: json['status'] as String,
      userInvocable: rawFlag is bool ? rawFlag : true,
      pack: rawPack is String ? rawPack : null,
      declaredBindingProfile: rawDeclaredBindingProfile is String &&
              rawDeclaredBindingProfile.isNotEmpty
          ? rawDeclaredBindingProfile
          : 'default',
      provenance: rawProvenance is String ? rawProvenance : null,
    );
  }
}
