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

/// One record from `git worktree list --porcelain`, enumerated client-side
/// against a project's workspace path.
///
/// [isMain] reflects the porcelain record's *position* (the first record is
/// always the git main worktree), never a path comparison -- the main
/// worktree's path and a project's workspace path diverge whenever the
/// workspace path is itself a linked worktree. Whether this record is the
/// project's *current* workspace is a separate, path-equality question the
/// caller answers independently; the two labels are not mutually exclusive
/// and neither implies the other.
@immutable
class Worktree {
  const Worktree({
    required this.path,
    this.branch,
    this.isDetached = false,
    this.isBare = false,
    this.isMain = false,
  });

  /// Absolute filesystem path of the worktree.
  final String path;

  /// Short branch name (e.g. `master`), or `null` for a detached or bare
  /// record.
  final String? branch;

  /// True when the porcelain record carried `detached` instead of `branch`.
  final bool isDetached;

  /// True when the porcelain record carried `bare` instead of `branch`.
  final bool isBare;

  /// True when this was the first record in the porcelain output -- the git
  /// main worktree.
  final bool isMain;

  /// Whether this worktree lives at [otherPath], compared platform-aware:
  /// `git worktree list` reports forward-slash paths on Windows
  /// (`C:/repo`) while a project's workspace path may use backslashes
  /// (`C:\repo`) and differ in drive-letter case, so plain `==` would never
  /// match there. Backslashes are only rewritten on a drive-letter path, since
  /// a backslash is an ordinary filename character on POSIX. Trailing
  /// separators are ignored on every platform.
  bool matchesPath(String otherPath) =>
      _normalizePath(path) == _normalizePath(otherPath);

  /// Display label for the secondary line of a worktree row: the branch
  /// short name, or an explicit `(detached)` / `(bare)` marker when no
  /// branch applies.
  String get label {
    if (branch != null) {
      return branch!;
    }
    if (isBare) {
      return '(bare)';
    }
    if (isDetached) {
      return '(detached)';
    }
    return '(unknown)';
  }
}

final _windowsDrivePrefix = RegExp(r'^[A-Za-z]:[\\/]');

String _normalizePath(String rawPath) {
  final isWindowsPath = _windowsDrivePrefix.hasMatch(rawPath);
  var normalized = isWindowsPath ? rawPath.replaceAll('\\', '/') : rawPath;
  // Keep the root itself (`/`, `c:/`) intact.
  final minimumLength = isWindowsPath ? 3 : 1;
  while (normalized.length > minimumLength && normalized.endsWith('/')) {
    normalized = normalized.substring(0, normalized.length - 1);
  }
  return isWindowsPath ? normalized.toLowerCase() : normalized;
}
