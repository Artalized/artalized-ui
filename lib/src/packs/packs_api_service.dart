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

import '../models/pack.dart';

/// Thrown for every pack-management failure -- missing fields, an
/// unreachable/mismatched third-party origin, a pack that is not installed,
/// and so on. [message] is always the server's specific reason (AC-004),
/// never a generic fallback.
class PackApiException implements Exception {
  PackApiException(this.message, {this.field});

  final String message;
  final String? field;

  @override
  String toString() => 'PackApiException: $message';
}

typedef PacksApiServiceFactory = PacksApiService Function();

abstract class PacksApiService {
  /// Lists every pack the project at [workspacePath] can use, each with the
  /// server's registration `state` (`installed` or `unregistered`).
  Future<List<PackSummary>> listInstalledPacks(String workspacePath);

  /// Lists every pack discoverable under the configured Artalized root,
  /// i.e. the bundled packs a project may install by name (AC-002).
  Future<List<PackSummary>> listAvailablePacks();

  /// Installs a bundled pack, named by [packName], into [projectId] (AC-002).
  Future<PackInstallResult> installBundledPack(
    String projectId,
    String packName,
  );

  /// Declares and installs a third-party pack via an HTTPS artifact origin
  /// pinned by a sha256 digest (AC-003). [publisherId] and [signature]
  /// (REQ-SECURITY-005 AC-004) are sent only when both are non-empty --
  /// both-or-neither, matching the server's validation.
  Future<PackInstallResult> installArtifactPack(
    String projectId, {
    required String name,
    required String origin,
    required String sha256,
    String? publisherId,
    String? signature,
  });

  /// Declares and installs a third-party pack via a git repository pinned to
  /// a full commit ref (AC-003). [publisherId] and [signature]
  /// (REQ-SECURITY-005 AC-004) are sent only when both are non-empty --
  /// both-or-neither, matching the server's validation.
  Future<PackInstallResult> installGitPack(
    String projectId, {
    required String name,
    required String git,
    required String ref,
    String? publisherId,
    String? signature,
  });

  /// Reports, per pipeline of the packs in [projectId], whether the pipeline
  /// would pass startup validation and why not (REQ-PLATFORM-075 AC 3).
  Future<List<PipelineReadiness>> getReadiness(String projectId);

  /// Removes [packName] from [projectId] (REQ-UI-123 AC-005/AC-006).
  ///
  /// The server retires the pack's registered pipelines, never deleting them,
  /// so installing the pack again restores the same pipelines. A pack the
  /// project installed from a third-party origin is deleted from the project;
  /// a first-party pack resolves from the platform and only has its pipelines
  /// retired. There is no in-use refusal.
  Future<void> removePack(String projectId, String packName);

  /// Gives [packName] one of its [PackSummary.permissions].
  Future<void> allowPermission(String packName, String capability);

  /// Takes back what [allowPermission] gave.
  Future<void> withdrawPermission(String packName, String capability);

  /// Lists which packs may use the Claude login of the server's computer.
  Future<ClaudeLoginGrants> getClaudeLoginGrants();

  /// Lets the AI steps of [packName] use the Claude login of the server's
  /// computer. Null covers every pack, and pipelines that belong to none.
  Future<void> allowClaudeLogin(String? packName);

  /// Takes back what [allowClaudeLogin] gave [packName].
  Future<void> withdrawClaudeLogin(String? packName);
}
