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

import 'editor_launch_service.dart';
import 'worktree.dart';

/// Web-target [EditorLaunchService]: no worktree enumeration, config read, or
/// process launch is possible in a browser, so [isAvailable] always returns
/// `false` and the "Open in editor" menu is gated off entirely. The other
/// three methods are unreachable through the gated UI, but throw
/// [UnsupportedError] rather than silently no-opping if ever called
/// directly (e.g. from a test that bypasses the gate).
class UnsupportedEditorLaunchService implements EditorLaunchService {
  @override
  Future<bool> isAvailable(String workspacePath) async => false;

  @override
  Future<List<Worktree>> listWorktrees(String workspacePath) {
    throw UnsupportedError(
      'Worktree enumeration is not available on the web target.',
    );
  }

  @override
  Future<String?> readConfiguredEditor(String workspacePath) {
    throw UnsupportedError(
      'Reading the configured editor is not available on the web target.',
    );
  }

  @override
  Future<void> launchEditor({
    required String editorCommand,
    required String worktreePath,
  }) {
    throw UnsupportedError(
      'Launching an editor is not available on the web target.',
    );
  }
}

EditorLaunchService createPlatformEditorLaunchService() =>
    UnsupportedEditorLaunchService();
