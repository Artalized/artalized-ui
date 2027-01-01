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

import 'package:flutter/material.dart';

import '../models/project.dart';
import '../theme/app_tokens.dart';
import '../worktrees/editor_launch_service.dart';
import '../worktrees/worktree.dart';

/// The "Open in editor" worktree picker, opened from
/// `ProjectOverviewTab`'s overflow menu.
///
/// On open it concurrently enumerates the project's git worktrees and reads
/// the configured `editor` command, then renders one of: a loading spinner,
/// an enumeration-failure message in place of the list, or the worktree list
/// (with an inline hint appended when no `editor` is configured). Selecting a
/// row pops this dialog with an [OpenInEditorSelection]; the caller launches
/// the editor and reports a failure from its own, still-mounted context, so a
/// failure resolving after this dialog has disposed is never lost.
class OpenInEditorDialog extends StatefulWidget {
  const OpenInEditorDialog({
    super.key,
    required this.project,
    required this.service,
  });

  final Project project;
  final EditorLaunchService service;

  static const dialogKey = Key('open-in-editor-dialog');
  static const loadingKey = Key('open-in-editor-loading');
  static const errorKey = Key('open-in-editor-error');
  static const editorCommandKey = Key('open-in-editor-command');
  static const confirmProgramKey = Key('open-in-editor-confirm-program');
  static const noEditorHintKey = Key('open-in-editor-no-editor-hint');
  static const worktreeTileKey = Key('open-in-editor-worktree-tile');

  /// Per-entry addressable key.
  static Key worktreeTileKeyFor(String path) =>
      Key('open-in-editor-worktree-tile-$path');

  @override
  State<OpenInEditorDialog> createState() => _OpenInEditorDialogState();
}

/// The result an [OpenInEditorDialog] pops with: the chosen worktree and the
/// configured editor command to launch it with.
@immutable
class OpenInEditorSelection {
  const OpenInEditorSelection({
    required this.worktree,
    required this.editorCommand,
  });

  final Worktree worktree;
  final String editorCommand;
}

class _OpenInEditorDialogState extends State<OpenInEditorDialog> {
  bool _loading = true;
  List<Worktree> _worktrees = const [];
  String? _enumerationError;
  String? _editorCommand;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // Start both requests before awaiting either, so they resolve
    // concurrently instead of one after the other.
    final worktreesFuture = widget.service.listWorktrees(
      widget.project.workspacePath,
    );
    final editorFuture = widget.service.readConfiguredEditor(
      widget.project.workspacePath,
    );

    List<Worktree> worktrees = const [];
    String? enumerationError;
    try {
      worktrees = await worktreesFuture;
    } on WorktreeEnumerationException catch (e) {
      enumerationError = e.message;
    }
    final editorCommand = await editorFuture;

    if (!mounted) return;
    setState(() {
      _loading = false;
      _worktrees = worktrees;
      _enumerationError = enumerationError;
      _editorCommand = editorCommand;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: OpenInEditorDialog.dialogKey,
      title: const Text('Open in editor'),
      content: SizedBox(width: 420, child: _buildContent(context)),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }

  Widget _buildContent(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(AppSpacing.xl),
        child: Center(
          key: OpenInEditorDialog.loadingKey,
          child: CircularProgressIndicator(),
        ),
      );
    }
    if (_enumerationError != null) {
      return Text(_enumerationError!, key: OpenInEditorDialog.errorKey);
    }

    final noEditorConfigured = _editorCommand == null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 320),
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: _worktrees.length,
            itemBuilder: (context, index) {
              final worktree = _worktrees[index];
              return _WorktreeRow(
                worktree: worktree,
                isCurrent: worktree.matchesPath(widget.project.workspacePath),
                onTap: () => _handleSelect(worktree),
              );
            },
          ),
        ),
        if (!noEditorConfigured) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Opens with "$_editorCommand", from this project\'s '
            '.artalized/config.json.',
            key: OpenInEditorDialog.editorCommandKey,
            style: AppTypeScale.label,
          ),
        ],
        if (noEditorConfigured) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Set "editor" in .artalized/config.json to launch an editor.',
            key: OpenInEditorDialog.noEditorHintKey,
            style: AppTypeScale.label.copyWith(
              color: Theme.of(context).colorScheme.error,
            ),
          ),
        ],
      ],
    );
  }

  /// AC-003: closes the picker with the selection; the caller launches. With
  /// no `editor` configured, the inline hint above already covers the case --
  /// selecting a row here is a no-op rather than attempting a launch.
  ///
  /// The project's own file names the program, and anyone who can change the
  /// project can change that file. A plain name is a program installed on this
  /// computer; anything else could be a file of the project, so it is asked.
  Future<void> _handleSelect(Worktree worktree) async {
    final editorCommand = _editorCommand;
    if (editorCommand == null) return;
    if (!_plainProgramName.hasMatch(editorCommand) &&
        !await _confirmProgram(editorCommand)) {
      return;
    }
    if (!mounted) return;

    Navigator.of(context).pop(
      OpenInEditorSelection(worktree: worktree, editorCommand: editorCommand),
    );
  }

  Future<bool> _confirmProgram(String editorCommand) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Run this program?'),
        content: Text(
          '$editorCommand\n\nThis project names it as its editor. Run it only '
          'if you know it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: OpenInEditorDialog.confirmProgramKey,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Run'),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }
}

final _plainProgramName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._+-]*$');

class _WorktreeRow extends StatelessWidget {
  const _WorktreeRow({
    required this.worktree,
    required this.isCurrent,
    required this.onTap,
  });

  final Worktree worktree;
  final bool isCurrent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return KeyedSubtree(
      key: OpenInEditorDialog.worktreeTileKeyFor(worktree.path),
      child: ListTile(
        key: OpenInEditorDialog.worktreeTileKey,
        title: Text(worktree.path),
        subtitle: Row(
          children: [
            Text(worktree.label),
            if (worktree.isMain) ...[
              const SizedBox(width: 8),
              const _WorktreeChip(label: 'main'),
            ],
            if (isCurrent) ...[
              const SizedBox(width: 8),
              const _WorktreeChip(label: 'current'),
            ],
          ],
        ),
        onTap: onTap,
      ),
    );
  }
}

class _WorktreeChip extends StatelessWidget {
  const _WorktreeChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Chip(
      label: Text(label),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
    );
  }
}
