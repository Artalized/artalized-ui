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

// REQ-UI-062 AC-005: the offline demo's EditorLaunchService fixture and its
// recorded (never spawned) launches.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DemoEditorLaunchService', () {
    test('is available for any workspace path', () async {
      expect(await DemoEditorLaunchService().isAvailable('/anywhere'), isTrue);
    });

    test('reports a configured editor', () async {
      expect(
        await DemoEditorLaunchService().readConfiguredEditor('/p'),
        isNotNull,
      );
    });

    test('records a launch instead of spawning a process', () async {
      final service = DemoEditorLaunchService();
      await service.launchEditor(editorCommand: 'code', worktreePath: '/p');
      expect(service.launchedPaths, ['/p']);
    });

    test('a linked workspace yields main, current and detached rows, with '
        'main and current on different entries', () async {
      const workspacePath = '/home/demo/artalized/.worktrees/feature';
      final worktrees = await DemoEditorLaunchService().listWorktrees(
        workspacePath,
      );

      expect(worktrees.where((worktree) => worktree.isMain), hasLength(1));
      expect(worktrees.first.isMain, isTrue);
      expect(worktrees.first.path, DemoEditorLaunchService.mainWorktreePath);
      final current = worktrees.where(
        (worktree) => worktree.matchesPath(workspacePath),
      );
      expect(current, hasLength(1));
      expect(current.single.isMain, isFalse);
      expect(current.single.branch, 'feature');
      expect(worktrees.where((worktree) => worktree.isDetached), hasLength(1));
    });

    test('every workspace path gets its own current row', () async {
      const workspacePath = '/tmp/demo-project-sandbox';
      final worktrees = await DemoEditorLaunchService().listWorktrees(
        workspacePath,
      );

      expect(
        worktrees.where((worktree) => worktree.matchesPath(workspacePath)),
        hasLength(1),
      );
      expect(worktrees.where((worktree) => worktree.isMain), hasLength(1));
    });

    test(
      'a workspace that is the main worktree is listed once, as main',
      () async {
        final worktrees = await DemoEditorLaunchService().listWorktrees(
          DemoEditorLaunchService.mainWorktreePath,
        );

        expect(worktrees, hasLength(2));
        expect(worktrees.first.isMain, isTrue);
        expect(
          worktrees.first.matchesPath(DemoEditorLaunchService.mainWorktreePath),
          isTrue,
        );
      },
    );
  });
}
