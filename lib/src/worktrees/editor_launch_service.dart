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

import 'worktree.dart';

/// Thrown when `git worktree list --porcelain` cannot be run or fails --
/// the workspace path is not a git repository, `git` is not on `PATH`, or
/// the process exits non-zero for some other reason. [message] is always the
/// specific, user-facing reason (mirroring git's own `stderr` where
/// available), never a generic fallback.
class WorktreeEnumerationException implements Exception {
  WorktreeEnumerationException(this.message);

  final String message;

  @override
  String toString() => 'WorktreeEnumerationException: $message';
}

/// Thrown when the configured editor command fails to launch -- the command
/// is not found, is not executable, or exits non-zero almost immediately
/// (a bad argument, no display, a wrapper script that bails out).
class EditorLaunchException implements Exception {
  EditorLaunchException(this.message);

  final String message;

  @override
  String toString() => 'EditorLaunchException: $message';
}

/// Factory for [EditorLaunchService], injected into `ArtalizedApp` the same
/// way `PacksApiServiceFactory` / `IncidentsApiServiceFactory` are.
typedef EditorLaunchServiceFactory = EditorLaunchService Function();

/// Client-side, host-local capability behind the "Open in editor" action on
/// the project page: enumerating a project's git worktrees, reading the
/// configured editor command, and launching it. The server is never
/// involved -- every method here operates entirely within the desktop
/// client process (or, for the demo/web targets, a stub or fake).
abstract class EditorLaunchService {
  /// Whether the "Open in editor" action should be offered for the project
  /// at [workspacePath]: false on web, false on a non-desktop platform, and
  /// false when [workspacePath] does not exist on the client's filesystem.
  Future<bool> isAvailable(String workspacePath);

  /// Lists every worktree `git worktree list --porcelain` reports for the
  /// repository at [workspacePath].
  ///
  /// Throws [WorktreeEnumerationException] with a user-readable reason when
  /// enumeration itself fails (not a git repository, `git` missing, ...).
  Future<List<Worktree>> listWorktrees(String workspacePath);

  /// Reads the `editor` key from `<workspacePath>/.artalized/config.json`.
  ///
  /// Returns `null` when the file is absent, unreadable, malformed, or the
  /// key is absent, blank, or not a string -- never throws for any of these,
  /// since the UI treats "unconfigured" and "misconfigured" the same way (an
  /// inline hint to set the key).
  Future<String?> readConfiguredEditor(String workspacePath);

  /// Launches [editorCommand] with [worktreePath] appended as its final
  /// argument.
  ///
  /// Throws [EditorLaunchException] when the command cannot be spawned (not
  /// found, not executable) or exits non-zero within a short grace window
  /// after spawning. A command still running when that window closes counts
  /// as launched: a GUI editor that stays in the foreground is never awaited.
  Future<void> launchEditor({
    required String editorCommand,
    required String worktreePath,
  });
}
