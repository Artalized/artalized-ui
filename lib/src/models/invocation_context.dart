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

import 'dart:convert';

import 'package:flutter/foundation.dart';

/// The versioned invocation-context contract attached to terminal-triggered
/// runs, mirrored from the server/pipeline Python model
/// (`server/src/invocation_context.py`).
///
/// A terminal-triggered run carries where the developer launched it from — the
/// caller's current working directory, git branch, git worktree, and
/// repository root — plus the server-resolved execution directory
/// ([execCwd]). This Dart model is the UI-side consumer of that contract and
/// is the shared source of truth for the field names/semantics required by
/// REQ-UI-063.
///
/// Evolution is additive-only: [schemaVersion] bumps only on a breaking change,
/// unknown fields are ignored (forward-compatible), and missing optionals are
/// tolerated (backward-compatible). An absent value on a pre-feature run means
/// "no context" — [tryParse] returns `null`.
@immutable
class InvocationContext {
  const InvocationContext({
    required this.cwd,
    this.branch,
    this.worktree,
    this.repoRoot,
    this.execCwd,
    this.schemaVersion = currentSchemaVersion,
  });

  /// Current contract version. Bumps only on a breaking change (field removal
  /// or a field's semantic redefinition); additive changes leave it untouched.
  static const int currentSchemaVersion = 1;

  /// The caller's absolute current working directory.
  final String cwd;

  /// The caller's current git branch, or `null` outside a repository.
  final String? branch;

  /// The caller's git worktree root, or `null` outside a repository.
  final String? worktree;

  /// The owning repository's main checkout root, or `null` outside a
  /// repository. For a linked worktree this maps back to the main checkout.
  final String? repoRoot;

  /// The server-resolved directory the run executes in. `null` until the
  /// server resolves it.
  final String? execCwd;

  /// The contract version this instance was authored under.
  final int schemaVersion;

  /// Build from a decoded contract map, tolerating missing optionals and
  /// ignoring unknown keys (forward/backward compatible). `cwd` falls back to
  /// an empty string rather than throwing on a malformed blob.
  factory InvocationContext.fromJson(Map<String, dynamic> json) {
    return InvocationContext(
      cwd: (json['cwd'] as String?) ?? '',
      branch: json['branch'] as String?,
      worktree: json['worktree'] as String?,
      repoRoot: json['repo_root'] as String?,
      execCwd: json['exec_cwd'] as String?,
      schemaVersion: (json['schema_version'] as int?) ?? currentSchemaVersion,
    );
  }

  /// Parse the persisted contract from a run row's `invocation_context` field.
  ///
  /// Accepts either the raw JSON string the run row stores, or an
  /// already-decoded map. Returns `null` when the value is absent, blank, not
  /// an object, or unparseable — i.e. an un-instrumented (pre-feature) run.
  static InvocationContext? tryParse(Object? raw) {
    if (raw == null) {
      return null;
    }
    Object? decoded = raw;
    if (raw is String) {
      if (raw.trim().isEmpty) {
        return null;
      }
      try {
        decoded = jsonDecode(raw);
      } on FormatException {
        return null;
      }
    }
    if (decoded is Map<String, dynamic>) {
      return InvocationContext.fromJson(decoded);
    }
    return null;
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'schema_version': schemaVersion,
      'cwd': cwd,
      'branch': branch,
      'worktree': worktree,
      'repo_root': repoRoot,
      'exec_cwd': execCwd,
    };
  }

  @override
  bool operator ==(Object other) {
    return other is InvocationContext &&
        other.cwd == cwd &&
        other.branch == branch &&
        other.worktree == worktree &&
        other.repoRoot == repoRoot &&
        other.execCwd == execCwd &&
        other.schemaVersion == schemaVersion;
  }

  @override
  int get hashCode =>
      Object.hash(cwd, branch, worktree, repoRoot, execCwd, schemaVersion);
}
