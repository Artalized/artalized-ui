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

// REQ-UI-062: drives the real dart:io EditorLaunchService against temp
// directories, real processes and a real git repository -- every other
// REQ-UI-062 test injects a fake, so this is the only place the production
// implementation runs.

@TestOn('linux || mac-os')
library;

import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/worktrees/editor_launch_service_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempRoot;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('req_ui_062_io_');
  });

  tearDown(() async {
    await tempRoot.delete(recursive: true);
  });

  /// Writes an executable `/bin/sh` script into [tempRoot] and returns its
  /// path, for use as the configured editor command.
  Future<String> writeScript(String name, String body) async {
    final script = File('${tempRoot.path}/$name');
    await script.writeAsString('#!/bin/sh\n$body\n');
    await Process.run('chmod', ['+x', script.path]);
    return script.path;
  }

  group('AC-003/AC-004: launchEditor', () {
    final service = IoEditorLaunchService(
      launchGraceWindow: const Duration(seconds: 2),
    );

    test('passes the worktree path as the final argument', () async {
      final output = '${tempRoot.path}/argument.txt';
      final editor = await writeScript(
        'record-editor',
        'printf "%s" "\$1" > "$output"',
      );
      const worktreePath = '/repo/.worktrees/wt with space';

      await service.launchEditor(
        editorCommand: editor,
        worktreePath: worktreePath,
      );

      expect(await File(output).readAsString(), worktreePath);
    });

    test('an unknown command throws EditorLaunchException naming it', () {
      expect(
        service.launchEditor(
          editorCommand: 'req-ui-062-no-such-editor',
          worktreePath: tempRoot.path,
        ),
        throwsA(
          isA<EditorLaunchException>().having(
            (e) => e.message,
            'message',
            contains('req-ui-062-no-such-editor'),
          ),
        ),
      );
    });

    test('a non-zero exit inside the grace window throws with the exit code '
        'and stderr', () async {
      final editor = await writeScript(
        'failing-editor',
        'echo "cannot open display" >&2\nexit 3',
      );

      await expectLater(
        service.launchEditor(
          editorCommand: editor,
          worktreePath: tempRoot.path,
        ),
        throwsA(
          isA<EditorLaunchException>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('exited with code 3'),
              contains('cannot open display'),
            ),
          ),
        ),
      );
    });

    test('a command still running when the grace window closes counts as '
        'launched', () async {
      final quickService = IoEditorLaunchService(
        launchGraceWindow: const Duration(milliseconds: 200),
      );
      final editor = await writeScript('foreground-editor', 'sleep 2');

      await quickService.launchEditor(
        editorCommand: editor,
        worktreePath: tempRoot.path,
      );
    });
  });

  group('AC-004: readConfiguredEditor', () {
    final service = IoEditorLaunchService();

    Future<void> writeConfig(String content) async {
      final configDir = Directory('${tempRoot.path}/.artalized');
      await configDir.create();
      await File('${configDir.path}/config.json').writeAsString(content);
    }

    test(
      'returns the editor key from <workspace>/.artalized/config.json',
      () async {
        await writeConfig('{"editor": "code", "other": 1}');
        expect(await service.readConfiguredEditor(tempRoot.path), 'code');
      },
    );

    test('returns null when the config file is absent', () async {
      expect(await service.readConfiguredEditor(tempRoot.path), isNull);
    });

    for (final (label, content) in [
      ('a blank editor value', '{"editor": "   "}'),
      ('an empty editor value', '{"editor": ""}'),
      ('a non-string editor value', '{"editor": ["code"]}'),
      ('no editor key', '{"theme": "dark"}'),
      ('malformed JSON', '{"editor": "code"'),
      ('a top-level array', '["code"]'),
    ]) {
      test('returns null for $label', () async {
        await writeConfig(content);
        expect(await service.readConfiguredEditor(tempRoot.path), isNull);
      });
    }

    test('ignores an editor key in <workspace>/config.json -- only the '
        '.artalized/ config file is read', () async {
      await File(
        '${tempRoot.path}/config.json',
      ).writeAsString('{"editor": "code"}');
      expect(await service.readConfiguredEditor(tempRoot.path), isNull);
    });
  });

  group('AC-002/AC-004: listWorktrees', () {
    final service = IoEditorLaunchService();
    final gitMissing = Process.runSync('which', ['git']).exitCode != 0;

    Future<void> git(List<String> arguments, String workingDirectory) async {
      final result = await Process.run(
        'git',
        arguments,
        workingDirectory: workingDirectory,
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
    }

    test('enumerates from a linked worktree: the main worktree first and '
        'flagged isMain, the linked one second', () async {
      final mainPath = (await Directory(
        '${tempRoot.path}/main',
      ).create()).resolveSymbolicLinksSync();
      await git(['init', '-q', '-b', 'master'], mainPath);
      await git([
        '-c',
        'user.email=test@example.com',
        '-c',
        'user.name=Test',
        'commit',
        '-q',
        '--allow-empty',
        '-m',
        'init',
      ], mainPath);
      final linkedPath = '${tempRoot.resolveSymbolicLinksSync()}/linked';
      await git([
        'worktree',
        'add',
        '-q',
        '-b',
        'feature',
        linkedPath,
      ], mainPath);

      final worktrees = await service.listWorktrees(linkedPath);

      expect(worktrees, hasLength(2));
      expect(worktrees[0].path, mainPath);
      expect(worktrees[0].isMain, isTrue);
      expect(worktrees[0].branch, 'master');
      expect(worktrees[1].path, linkedPath);
      expect(worktrees[1].isMain, isFalse);
      expect(worktrees[1].branch, 'feature');
      expect(worktrees[1].matchesPath(linkedPath), isTrue);
    }, skip: gitMissing ? 'git is not installed' : false);

    test('a directory outside any git repository throws '
        'WorktreeEnumerationException with git\'s own reason', () async {
      await expectLater(
        service.listWorktrees(tempRoot.path),
        throwsA(
          isA<WorktreeEnumerationException>().having(
            (e) => e.message,
            'message',
            contains('not a git repository'),
          ),
        ),
      );
    }, skip: gitMissing ? 'git is not installed' : false);

    test('a nonexistent workspace path throws WorktreeEnumerationException '
        'rather than returning an empty list', () async {
      final missing = '${tempRoot.path}/does-not-exist';
      await expectLater(
        service.listWorktrees(missing),
        throwsA(
          isA<WorktreeEnumerationException>().having(
            (e) => e.message,
            'message',
            contains(missing),
          ),
        ),
      );
    });
  });

  group('AC-001: isAvailable', () {
    final service = IoEditorLaunchService();

    test('is true for an existing workspace directory on desktop', () async {
      expect(await service.isAvailable(tempRoot.path), isTrue);
    });

    test('is false for a workspace path absent from this host', () async {
      expect(
        await service.isAvailable('${tempRoot.path}/does-not-exist'),
        isFalse,
      );
    });
  });
}
