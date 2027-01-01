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

import '../theme/app_tokens.dart';
import '../tooltips/app_tooltips.dart';
import 'pipeline_editor_api_service.dart';

// REQ-UI-022 AC-001/AC-004: Modal dialog that lets the user browse the
// server-side workspace filesystem and select a script file. Returns the
// workspace-relative path of the chosen file, or null if dismissed.
//
// Navigation rules (AC-004):
//   - Tapping a directory navigates into it (no breadcrumb beyond workspace root).
//   - The "Up" affordance is hidden at the workspace root.
//   - Tapping a file closes the dialog and emits the workspace-relative path.
class WorkspaceFileBrowserDialog extends StatefulWidget {
  const WorkspaceFileBrowserDialog({
    super.key,
    required this.projectId,
    required this.browse,
    this.initialPath = '',
  });

  final String projectId;

  // Browse function injected from the caller — decouples dialog from service.
  final Future<WorkspaceBrowseResult> Function(String projectId, String path)
      browse;

  // Starting directory path relative to workspace root ("" for root).
  final String initialPath;

  static const dialogKey = Key('workspace-file-browser-dialog');
  static const upButtonKey = Key('workspace-browser-up');
  static const loadingKey = Key('workspace-browser-loading');
  static const errorKey = Key('workspace-browser-error');

  static Key entryKey(String name) => Key('workspace-browser-entry-$name');

  @override
  State<WorkspaceFileBrowserDialog> createState() =>
      _WorkspaceFileBrowserDialogState();
}

class _WorkspaceFileBrowserDialogState
    extends State<WorkspaceFileBrowserDialog> {
  late String _currentPath;
  List<WorkspaceEntry>? _entries;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _currentPath = widget.initialPath;
    _load(_currentPath);
  }

  Future<void> _load(String path) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.browse(widget.projectId, path);
      if (!mounted) return;
      setState(() {
        _currentPath = result.path;
        _entries = result.entries;
        _loading = false;
      });
    } on PipelineEditorApiException catch (exc) {
      if (!mounted) return;
      setState(() {
        _error = exc.message;
        _loading = false;
      });
    }
  }

  void _navigateInto(String name) {
    final next = _currentPath.isEmpty ? name : '$_currentPath/$name';
    _load(next);
  }

  void _navigateUp() {
    final parts = _currentPath.split('/');
    parts.removeLast();
    _load(parts.join('/'));
  }

  String _relativePathFor(String name) =>
      _currentPath.isEmpty ? name : '$_currentPath/$name';

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: WorkspaceFileBrowserDialog.dialogKey,
      title: _buildTitle(context),
      content: SizedBox(
        width: 340,
        height: 400,
        child: _buildContent(),
      ),
      actions: [
        Tooltip(
          message: AppTooltips.editor.cancelDialog,
          child: TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
        ),
      ],
    );
  }

  Widget _buildTitle(BuildContext context) {
    return Row(
      children: [
        if (_currentPath.isNotEmpty)
          IconButton(
            key: WorkspaceFileBrowserDialog.upButtonKey,
            icon: const Icon(Icons.arrow_upward, size: 20),
            tooltip: AppTooltips.editor.browseUp,
            onPressed: _navigateUp,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
          ),
        if (_currentPath.isNotEmpty) const SizedBox(width: 8),
        Expanded(
          child: Text(
            _currentPath.isEmpty ? '/' : _currentPath,
            style: Theme.of(context).textTheme.titleMedium,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _buildContent() {
    if (_loading) {
      return const Center(
        key: WorkspaceFileBrowserDialog.loadingKey,
        child: CircularProgressIndicator(),
      );
    }
    if (_error != null) {
      return Center(
        key: WorkspaceFileBrowserDialog.errorKey,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Text(
            _error!,
            style: TextStyle(
              color: Theme.of(context).colorScheme.error,
            ),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    final entries = _entries ?? const [];
    if (entries.isEmpty) {
      return const Center(child: Text('Empty directory'));
    }
    return ListView.builder(
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];
        final isDir = entry.kind == 'dir';
        return ListTile(
          key: WorkspaceFileBrowserDialog.entryKey(entry.name),
          dense: true,
          leading: Icon(
            isDir ? Icons.folder_outlined : Icons.insert_drive_file_outlined,
            size: 20,
          ),
          title: Text(entry.name),
          onTap: isDir
              ? () => _navigateInto(entry.name)
              : () => Navigator.of(context).pop(_relativePathFor(entry.name)),
        );
      },
    );
  }
}
