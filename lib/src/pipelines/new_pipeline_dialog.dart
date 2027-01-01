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
import 'package:provider/provider.dart';

import '../editor/pipeline_editor_api_service.dart';
import '../models/project.dart';

// REQ-UI-102 AC-6: minimal new-pipeline YAML, same shape as
// `PipelineEditorController`'s own `_newPipelineTemplate` -- kept as a
// standalone function here (not by editing the controller, which task-07
// owns in the same parallel group) so both call sites produce an identical
// starting document.
String newPipelineYaml(String id) => '''
pipeline:
  id: $id

  nodes:
    start:
      type: start
      run_lane: main
''';

final RegExp _validPipelineName = RegExp(r'^[a-z0-9][a-z0-9-]*$');

/// REQ-UI-102 AC-6: prompts for a file name, writes a minimal pipeline to
/// `.artalized/pipelines/<name>.yaml` through the existing `pipeline.write`
/// path (which auto-registers it -- bug-006), and returns the written
/// pipeline's relative config path on success, or null if the user
/// cancelled. Surfaces validation and write errors inline in the dialog
/// rather than closing it on failure.
Future<String?> showNewPipelineDialog(
  BuildContext context, {
  required Project project,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _NewPipelineDialog(project: project),
  );
}

class _NewPipelineDialog extends StatefulWidget {
  const _NewPipelineDialog({required this.project});

  final Project project;

  @override
  State<_NewPipelineDialog> createState() => _NewPipelineDialogState();
}

class _NewPipelineDialogState extends State<_NewPipelineDialog> {
  final _controller = TextEditingController();
  String? _error;
  bool _submitting = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _controller.text.trim();
    if (!_validPipelineName.hasMatch(name)) {
      setState(() {
        _error = 'Use lowercase letters, digits and hyphens, starting with '
            'a letter or digit.';
      });
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    final service = context.read<PipelineEditorApiService>();
    final relativePath = '.artalized/pipelines/$name.yaml';
    try {
      final existing = await service.browseWorkspace(
        widget.project.id,
        '.artalized/pipelines',
      );
      if (existing.entries.any(
        (e) => e.kind == 'file' && e.name == '$name.yaml',
      )) {
        if (!mounted) return;
        setState(() {
          _submitting = false;
          _error = 'A pipeline named "$name" already exists.';
        });
        return;
      }
    } catch (_) {
      // No `.artalized/pipelines` yet (a fresh workspace) -- treated as "the
      // target does not exist", the same fallback
      // `existingWorkspaceCopyTargets` uses.
    }
    if (!mounted) return;

    try {
      await service.writePipeline(
        widget.project.workspacePath,
        relativePath,
        newPipelineYaml(name),
      );
      if (!mounted) return;
      Navigator.of(context).pop(relativePath);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = 'Failed to create pipeline: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('new-pipeline-dialog'),
      title: const Text('New pipeline'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const Key('new-pipeline-name-field'),
            controller: _controller,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'File name',
              hintText: 'my-pipeline',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) => _submitting ? null : _submit(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              key: const Key('new-pipeline-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('new-pipeline-create-button'),
          onPressed: _submitting ? null : _submit,
          child: const Text('Create'),
        ),
      ],
    );
  }
}
