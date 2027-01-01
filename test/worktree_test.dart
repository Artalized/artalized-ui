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

// REQ-UI-062 AC-002: Worktree.matchesPath decides which picker row carries the
// `current` label, so it must match across the path spellings git and a
// project's workspace path can disagree on.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Worktree.matchesPath', () {
    test('matches an identical POSIX path', () {
      const worktree = Worktree(path: '/repo/.worktrees/feature');
      expect(worktree.matchesPath('/repo/.worktrees/feature'), isTrue);
    });

    test('ignores a trailing separator', () {
      const worktree = Worktree(path: '/repo/.worktrees/feature');
      expect(worktree.matchesPath('/repo/.worktrees/feature/'), isTrue);
    });

    test('does not match a different POSIX path', () {
      const worktree = Worktree(path: '/repo');
      expect(worktree.matchesPath('/repo/.worktrees/feature'), isFalse);
    });

    test('is case-sensitive on POSIX paths', () {
      const worktree = Worktree(path: '/Repo');
      expect(worktree.matchesPath('/repo'), isFalse);
    });

    test('keeps a POSIX backslash as an ordinary filename character', () {
      const worktree = Worktree(path: r'/repo/a\b');
      expect(worktree.matchesPath('/repo/a/b'), isFalse);
    });

    test('matches a forward-slash git path against a backslash Windows '
        'workspace path, ignoring drive-letter case', () {
      const worktree = Worktree(path: 'C:/repo/.worktrees/feature');
      expect(worktree.matchesPath(r'c:\repo\.worktrees\feature'), isTrue);
      expect(worktree.matchesPath(r'C:\repo\.worktrees\feature\'), isTrue);
    });

    test('keeps a Windows drive root intact', () {
      const worktree = Worktree(path: 'C:/');
      expect(worktree.matchesPath(r'C:\'), isTrue);
      expect(worktree.matchesPath(r'D:\'), isFalse);
    });
  });
}
