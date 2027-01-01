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

/// One skill (a node's `context.md`) as the server returns it.
class SkillDocument {
  const SkillDocument({
    required this.skillRef,
    required this.content,
    required this.contentHash,
    required this.path,
    this.readOnly = false,
    this.readOnlyReason,
  });

  final String skillRef;
  final String content;

  /// Opaque `sha256:<hex>` token; echoed back on save for conflict detection.
  final String contentHash;
  final String path;
  final bool readOnly;
  final String? readOnlyReason;
}

sealed class SkillSaveResult {
  const SkillSaveResult();
}

class SkillSaveOk extends SkillSaveResult {
  const SkillSaveOk(this.contentHash);
  final String contentHash;
}

/// The file changed on disk since it was read.
class SkillSaveConflict extends SkillSaveResult {
  const SkillSaveConflict(this.currentHash);
  final String currentHash;
}

class SkillSaveRefused extends SkillSaveResult {
  const SkillSaveRefused(this.code, this.message);
  final String code;
  final String message;
}

class SkillReadException implements Exception {
  const SkillReadException(this.code, this.message);
  final String code;
  final String message;

  @override
  String toString() => message;
}

/// The context a node's contract resolves through (REQ-UI-117, REQ-BUG-031).
///
/// A binding names either a pipeline ([pipelineId], with the binding profile
/// when the client knows one) or a node run ([runId] and [nodeRunId]). The
/// server resolves the contract through that context exactly as the engine
/// does. A node run lets the server work out the pipeline, the binding profile
/// and the generated-pack key from what the run recorded, at any call depth, so
/// the client never names a pipeline for a node of a called pipeline. A null
/// [bindingProfile] lets the server use the pipeline's declared profile.
class SkillBinding {
  const SkillBinding({required String this.pipelineId, this.bindingProfile})
      : runId = null,
        nodeRunId = null;

  /// Names the node run whose node's contract is resolved.
  const SkillBinding.nodeRun({
    required String this.runId,
    required String this.nodeRunId,
  })  : pipelineId = null,
        bindingProfile = null;

  final String? pipelineId;
  final String? bindingProfile;
  final String? runId;
  final String? nodeRunId;

  @override
  bool operator ==(Object other) =>
      other is SkillBinding &&
      other.pipelineId == pipelineId &&
      other.bindingProfile == bindingProfile &&
      other.runId == runId &&
      other.nodeRunId == nodeRunId;

  @override
  int get hashCode => Object.hash(pipelineId, bindingProfile, runId, nodeRunId);
}

abstract class SkillApiService {
  /// A non-null [binding] resolves [skillRef] as a node contract through that
  /// pipeline's binding; without it [skillRef] is a bare or pack-qualified
  /// reference.
  Future<SkillDocument> readSkill(
    String workspace,
    String skillRef, {
    SkillBinding? binding,
  });

  /// A null [expectedHash] overwrites regardless of the current content.
  Future<SkillSaveResult> writeSkill(
    String workspace,
    String skillRef,
    String content, {
    String? expectedHash,
    SkillBinding? binding,
  });
}

/// The ambient [SkillApiService], or null when none is provided (so panels
/// pumped without one simply hide their 'Open skill' action).
SkillApiService? maybeSkillApiService(BuildContext context) {
  try {
    return Provider.of<SkillApiService>(context, listen: false);
  } on ProviderNotFoundException {
    return null;
  }
}
