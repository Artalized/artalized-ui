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
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'editor_launch_service.dart';
import 'worktree.dart';
import 'worktree_porcelain_parser.dart';

/// Desktop (`dart:io`) [EditorLaunchService]: enumerates worktrees via
/// `git worktree list --porcelain`, reads the `editor` key from the
/// workspace-root `.artalized/config.json`, and launches the configured
/// command with the selected worktree path as its final argument.
class IoEditorLaunchService implements EditorLaunchService {
  IoEditorLaunchService({this.launchGraceWindow = const Duration(seconds: 2)});

  /// How long [launchEditor] watches a freshly spawned editor for an early
  /// non-zero exit before treating it as launched. Editor CLIs that hand off
  /// to a running instance (e.g. `code`) exit 0 well inside this window; one
  /// that fails on a bad argument or a missing display exits non-zero inside
  /// it; a foreground GUI editor is still running when it closes.
  final Duration launchGraceWindow;

  @override
  Future<bool> isAvailable(String workspacePath) async {
    if (kIsWeb) {
      return false;
    }
    if (!(Platform.isLinux || Platform.isMacOS || Platform.isWindows)) {
      return false;
    }
    return Directory(workspacePath).exists();
  }

  @override
  Future<List<Worktree>> listWorktrees(String workspacePath) async {
    if (!await Directory(workspacePath).exists()) {
      throw WorktreeEnumerationException(
        'Workspace path does not exist: $workspacePath',
      );
    }

    final ProcessResult result;
    try {
      result = await Process.run('git', [
        'worktree',
        'list',
        '--porcelain',
      ], workingDirectory: workspacePath);
    } on ProcessException {
      throw WorktreeEnumerationException('git is not available on PATH.');
    }

    if (result.exitCode != 0) {
      throw WorktreeEnumerationException((result.stderr as String).trim());
    }

    return parseWorktreePorcelain(result.stdout as String);
  }

  @override
  Future<String?> readConfiguredEditor(String workspacePath) async {
    final configFile = File(
      '$workspacePath${Platform.pathSeparator}.artalized${Platform.pathSeparator}config.json',
    );
    try {
      final content = await configFile.readAsString();
      final json = jsonDecode(content);
      if (json is! Map<String, dynamic>) {
        return null;
      }
      final editor = json['editor'];
      if (editor is String && editor.trim().isNotEmpty) {
        return editor;
      }
      return null;
    } catch (_) {
      // Absent file, unreadable file, or malformed JSON: all fold to "not
      // configured" so the UI shows one actionable hint either way.
      return null;
    }
  }

  @override
  Future<void> launchEditor({
    required String editorCommand,
    required String worktreePath,
  }) async {
    final Process process;
    try {
      // On Windows an editor command is usually a `.cmd` shim (`code.cmd`),
      // which only resolves through the shell.
      process = await Process.start(editorCommand, [
        worktreePath,
      ], runInShell: Platform.isWindows);
    } on ProcessException catch (e) {
      throw EditorLaunchException(
        "Failed to launch '$editorCommand': ${e.message}",
      );
    }

    // Drain both pipes for the process's whole life, so a long-running
    // editor never blocks on a full stdout/stderr buffer; stderr is kept to
    // explain an early failure.
    final stderrText = StringBuffer();
    process.stdout.drain<void>().ignore();
    final stderrDone = process.stderr
        .transform(utf8.decoder)
        .forEach(stderrText.write)
        .catchError((Object _) {});

    final exitCode = await process.exitCode
        .then<int?>((code) => code)
        .timeout(launchGraceWindow, onTimeout: () => null);
    if (exitCode == null || exitCode == 0) {
      return;
    }

    await stderrDone.timeout(
      const Duration(milliseconds: 500),
      onTimeout: () {},
    );
    final reason = stderrText.toString().trim();
    throw EditorLaunchException(
      "'$editorCommand' exited with code $exitCode"
      '${reason.isEmpty ? '.' : ': $reason'}',
    );
  }
}

EditorLaunchService createPlatformEditorLaunchService() =>
    IoEditorLaunchService();
