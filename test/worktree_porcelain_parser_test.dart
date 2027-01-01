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

// REQ-UI-062: unit test for parseWorktreePorcelain. Pure Dart with no
// Flutter dependency, so it is a legitimate unit test under the project's
// integration-first rule -- see task-06's Rationale section.

import 'package:artalized_ui/src/worktrees/worktree_porcelain_parser.dart';
import 'package:flutter_test/flutter_test.dart';

// Derived from real `git worktree list --porcelain` output captured in this
// repository's own main worktree (which has linked worktrees), with the
// paths sanitized to `/repo` placeholders; the record shape, HEAD lines and
// separators are git's own. The trailing blank
// line and trailing newline are load-bearing: they exercise the "no phantom
// entry" assertion below.
const _attachedFixture =
    'worktree /repo\n'
    'HEAD dc7623efe21ad2920631573551f1504136706b8b\n'
    'branch refs/heads/master\n'
    '\n'
    'worktree /repo/.worktrees/feature\n'
    'HEAD 1a01cedc5dc63f533c7ff7cc0575524af7ff01f3\n'
    'branch refs/heads/feature\n'
    '\n'
    'worktree /repo/.worktrees/spike\n'
    'HEAD 993e721c1161459f02ad2137d941c3dcf8bd957c\n'
    'detached\n'
    '\n';

const _bareFixture =
    'worktree /repo\n'
    'bare\n';

void main() {
  group('parseWorktreePorcelain', () {
    test('an attached main worktree plus two linked worktrees parse with '
        'stripped branch names and position-based isMain', () {
      final worktrees = parseWorktreePorcelain(_attachedFixture);

      expect(worktrees, hasLength(3));

      expect(worktrees[0].path, '/repo');
      expect(worktrees[0].branch, 'master');
      expect(worktrees[0].isMain, isTrue);
      expect(worktrees[0].isDetached, isFalse);
      expect(worktrees[0].isBare, isFalse);

      expect(worktrees[1].path, '/repo/.worktrees/feature');
      expect(worktrees[1].branch, 'feature');
      expect(worktrees[1].isMain, isFalse);
      expect(worktrees[1].isDetached, isFalse);

      expect(worktrees[2].path, '/repo/.worktrees/spike');
      expect(worktrees[2].branch, isNull);
      expect(worktrees[2].isDetached, isTrue);
      expect(worktrees[2].isMain, isFalse);
    });

    test('a detached record carries no branch and is not flagged main unless '
        'it is the first record', () {
      final worktrees = parseWorktreePorcelain(_attachedFixture);
      final spike = worktrees.last;

      expect(spike.isDetached, isTrue);
      expect(spike.branch, isNull);
      expect(spike.isMain, isFalse);
      expect(spike.label, '(detached)');
    });

    test('a bare main record parses with isBare true and branch null', () {
      final worktrees = parseWorktreePorcelain(_bareFixture);

      expect(worktrees, hasLength(1));
      expect(worktrees.single.path, '/repo');
      expect(worktrees.single.isBare, isTrue);
      expect(worktrees.single.isDetached, isFalse);
      expect(worktrees.single.branch, isNull);
      expect(worktrees.single.isMain, isTrue);
      expect(worktrees.single.label, '(bare)');
    });

    test(
      'the refs/heads/ prefix is stripped down to the short branch name',
      () {
        final worktrees = parseWorktreePorcelain(
          'worktree /repo\n'
          'HEAD abc\n'
          'branch refs/heads/feature/nested-name\n',
        );

        expect(worktrees.single.branch, 'feature/nested-name');
      },
    );

    test('a trailing blank line and trailing newline produce no phantom '
        'fourth entry', () {
      // _attachedFixture already ends with a blank-line-then-newline tail
      // (three real records followed by an empty final line); the assertion
      // is simply that exactly three records come out, not four.
      final worktrees = parseWorktreePorcelain(_attachedFixture);
      expect(worktrees, hasLength(3));
    });

    test('locked and prunable lines are ignored and a path with spaces is '
        'kept whole', () {
      final worktrees = parseWorktreePorcelain(
        'worktree /repo\n'
        'HEAD abc\n'
        'branch refs/heads/master\n'
        '\n'
        'worktree /repo/wt a\n'
        'HEAD def\n'
        'branch refs/heads/feature\n'
        'locked on a removable drive\n'
        'prunable gitdir file points to non-existent location\n'
        '\n',
      );

      expect(worktrees, hasLength(2));
      expect(worktrees[1].path, '/repo/wt a');
      expect(worktrees[1].branch, 'feature');
      expect(worktrees[1].isDetached, isFalse);
      expect(worktrees[1].isBare, isFalse);
    });

    test('CRLF line endings leave no carriage return in paths or branches', () {
      final worktrees = parseWorktreePorcelain(
        _attachedFixture.replaceAll('\n', '\r\n'),
      );

      expect(worktrees, hasLength(3));
      for (final worktree in worktrees) {
        expect(worktree.path, isNot(contains('\r')));
        expect(worktree.branch ?? '', isNot(contains('\r')));
      }
      expect(worktrees[0].branch, 'master');
      expect(worktrees[2].isDetached, isTrue);
    });

    test(
      'a record with only worktree and HEAD lines is labelled (unknown)',
      () {
        final worktrees = parseWorktreePorcelain('worktree /repo\nHEAD abc\n');

        expect(worktrees.single.branch, isNull);
        expect(worktrees.single.isDetached, isFalse);
        expect(worktrees.single.isBare, isFalse);
        expect(worktrees.single.label, '(unknown)');
      },
    );

    test('empty input returns an empty list', () {
      expect(parseWorktreePorcelain(''), isEmpty);
    });
  });
}
