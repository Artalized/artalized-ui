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

/// Parses the output of `git worktree list --porcelain` into [Worktree]
/// records.
///
/// Pure Dart with no `dart:io` dependency, so it is unit-testable in
/// isolation and reusable by the web build (which never runs `git` but may
/// still want to parse a fixture).
///
/// Each record is a blank-line-separated block whose first line is always
/// `worktree <path>`. An attached worktree carries a `branch refs/heads/<name>`
/// line, stripped here to the short name; a detached HEAD carries `detached`
/// instead, and a bare main repository carries `bare` instead -- neither
/// emits a `branch` line. The first record in the output is always the git
/// main worktree, which is how [Worktree.isMain] is set here rather than by
/// comparing paths.
List<Worktree> parseWorktreePorcelain(String output) {
  final worktrees = <Worktree>[];
  String? path;
  String? branch;
  bool isDetached = false;
  bool isBare = false;

  void flush() {
    if (path == null) {
      return;
    }
    worktrees.add(
      Worktree(
        path: path!,
        branch: branch,
        isDetached: isDetached,
        isBare: isBare,
        isMain: worktrees.isEmpty,
      ),
    );
    path = null;
    branch = null;
    isDetached = false;
    isBare = false;
  }

  for (final line in output.split('\n')) {
    final trimmed = line.trimRight();
    if (trimmed.isEmpty) {
      flush();
      continue;
    }
    if (trimmed.startsWith('worktree ')) {
      // A new `worktree` line always starts a fresh record; flush any record
      // already in progress first (defensive -- porcelain output always
      // blank-line-separates records, but this keeps parsing robust).
      flush();
      path = trimmed.substring('worktree '.length);
    } else if (trimmed.startsWith('branch ')) {
      final ref = trimmed.substring('branch '.length);
      const prefix = 'refs/heads/';
      branch = ref.startsWith(prefix) ? ref.substring(prefix.length) : ref;
    } else if (trimmed == 'detached') {
      isDetached = true;
    } else if (trimmed == 'bare') {
      isBare = true;
    }
    // Other lines (`HEAD <sha>`, `locked`, `prunable`, ...) are not modelled.
  }
  flush();

  return worktrees;
}
