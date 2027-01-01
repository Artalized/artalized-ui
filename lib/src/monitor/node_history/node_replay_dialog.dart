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

import '../../models/node_replay.dart';
import '../../theme/app_tokens.dart';
import '../pipeline_monitor_api_service.dart';

// REQ-PIPELINE-108 AC-008: the replay launch dialog. It offers the original
// definition or a patched one (the node's prompt, or a script asset, edited in
// place) and the sample count N, then launches through the server. The client
// never validates the range of N: the server owns the limit and its rejection
// is shown inline, as is a refusal reason, both verbatim.

/// The server's default and maximum N, shown as guidance only (the server
/// reads them from `~/.artalized/config.toml`; the client never clamps).
const int replayDefaultSamples = 3;
const int replayMaxSamples = 20;

/// Loads what the patch editors prefill from; see [NodeReplayDefinition].
typedef NodeReplayDefinitionLoader = Future<NodeReplayDefinition> Function();

/// Opens the launch dialog and returns the launch reply, or null on cancel.
Future<NodeReplayLaunch?> showNodeReplayDialog(
  BuildContext context, {
  required MonitorNodeReplaySource source,
  required String nodeRunId,
  String? nodeIdentity,
  NodeReplayDefinitionLoader? definitionLoader,
}) {
  return showDialog<NodeReplayLaunch>(
    context: context,
    builder: (_) => NodeReplayDialog(
      source: source,
      nodeRunId: nodeRunId,
      nodeIdentity: nodeIdentity,
      definitionLoader: definitionLoader,
    ),
  );
}

class NodeReplayDialog extends StatefulWidget {
  const NodeReplayDialog({
    super.key,
    required this.source,
    required this.nodeRunId,
    this.nodeIdentity,
    this.definitionLoader,
  });

  final MonitorNodeReplaySource source;
  final String nodeRunId;
  final String? nodeIdentity;
  final NodeReplayDefinitionLoader? definitionLoader;

  static const originalKey = Key('node-replay-original');
  static const patchedKey = Key('node-replay-patched');
  static const samplesFieldKey = Key('node-replay-samples');
  static const hintKey = Key('node-replay-hint');
  static const targetPickerKey = Key('node-replay-target');
  static const promptEditorKey = Key('node-replay-prompt-editor');
  static const assetPathFieldKey = Key('node-replay-asset-path');
  static const assetEditorKey = Key('node-replay-asset-editor');
  static const errorKey = Key('node-replay-error');
  static const launchKey = Key('node-replay-launch');
  static const cancelKey = Key('node-replay-cancel');

  @override
  State<NodeReplayDialog> createState() => _NodeReplayDialogState();
}

class _NodeReplayDialogState extends State<NodeReplayDialog> {
  static const _promptTarget = 'prompt';
  static const _assetTarget = 'asset';

  final _samples = TextEditingController(text: '$replayDefaultSamples');
  final _prompt = TextEditingController();
  final _assetPath = TextEditingController();
  final _assetText = TextEditingController();
  NodeReplayDefinition _definition = const NodeReplayDefinition();
  bool _patched = false;
  String _target = _promptTarget;
  bool _launching = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _samples.addListener(() => setState(() {}));
    _loadDefinition();
  }

  @override
  void dispose() {
    _samples.dispose();
    _prompt.dispose();
    _assetPath.dispose();
    _assetText.dispose();
    super.dispose();
  }

  // Prefills the editors; a failed read leaves them empty, never blocks launch.
  Future<void> _loadDefinition() async {
    final loader = widget.definitionLoader;
    if (loader == null) {
      return;
    }
    try {
      final definition = await loader();
      if (!mounted) return;
      setState(() {
        _definition = definition;
        _prompt.text = definition.prompt ?? '';
        if (definition.prompt == null && definition.assets.isNotEmpty) {
          _target = _assetTarget;
        }
        _selectAsset(definition.assets.keys.firstOrNull);
      });
    } catch (_) {
      // Editors stay empty.
    }
  }

  void _selectAsset(String? path) {
    if (path == null) {
      return;
    }
    _assetPath.text = path;
    _assetText.text = _definition.assets[path] ?? '';
  }

  String get _hint {
    final definition = _definition;
    if (definition.nodeType == null) {
      return 'An agent node replays N times per side; a script node replays '
          'once; output diff.';
    }
    if (definition.isDeterministic) {
      return 'This node replays once; output diff.';
    }
    final count = int.tryParse(_samples.text.trim()) ?? replayDefaultSamples;
    return 'This node replays $count times per side.';
  }

  Future<void> _launch() async {
    final samplesText = _samples.text.trim();
    final samples = int.tryParse(samplesText);
    if (samplesText.isNotEmpty && samples == null) {
      setState(() => _error = 'Samples must be a whole number.');
      return;
    }
    String? patchPrompt;
    Map<String, String>? patchAssets;
    if (_patched) {
      if (_target == _promptTarget) {
        patchPrompt = _prompt.text;
      } else {
        final path = _assetPath.text.trim();
        if (path.isEmpty) {
          setState(() => _error = 'Name the asset to replace.');
          return;
        }
        patchAssets = {path: _assetText.text};
      }
    }
    setState(() {
      _launching = true;
      _error = null;
    });
    try {
      final launch = await widget.source.launchNodeReplay(
        widget.nodeRunId,
        samples: samples,
        patchPrompt: patchPrompt,
        patchAssets: patchAssets,
      );
      if (!mounted) return;
      Navigator.of(context).pop(launch);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _launching = false;
        _error = error is PipelineMonitorApiException
            ? error.message
            : error.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Replay execution'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.nodeIdentity != null)
                Text(widget.nodeIdentity!, style: AppTypeScale.identifier),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: AppSpacing.sm,
                children: [
                  ChoiceChip(
                    key: NodeReplayDialog.originalKey,
                    label: const Text('Original'),
                    selected: !_patched,
                    onSelected: (_) => setState(() => _patched = false),
                  ),
                  ChoiceChip(
                    key: NodeReplayDialog.patchedKey,
                    label: const Text('Patched'),
                    selected: _patched,
                    onSelected: (_) => setState(() => _patched = true),
                  ),
                ],
              ),
              if (_patched) ..._buildPatchEditors(),
              const SizedBox(height: AppSpacing.md),
              TextField(
                key: NodeReplayDialog.samplesFieldKey,
                controller: _samples,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Samples per side (N)',
                  helperText: 'Server default $replayDefaultSamples, '
                      'maximum $replayMaxSamples',
                  isDense: true,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(_hint, key: NodeReplayDialog.hintKey, style: AppTypeScale.caption),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.md),
                Container(
                  key: NodeReplayDialog.errorKey,
                  padding: const EdgeInsets.all(AppSpacing.md),
                  color: Theme.of(context).colorScheme.errorContainer,
                  child: Text(_error!),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: NodeReplayDialog.cancelKey,
          onPressed: _launching ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: NodeReplayDialog.launchKey,
          onPressed: _launching ? null : _launch,
          child: const Text('Launch replay'),
        ),
      ],
    );
  }

  List<Widget> _buildPatchEditors() {
    final assetPaths = _definition.assets.keys.toList();
    final promptAvailable =
        _definition.nodeType == null || _definition.prompt != null ||
            !_definition.isDeterministic;
    return [
      const SizedBox(height: AppSpacing.md),
      DropdownButtonFormField<String>(
        key: NodeReplayDialog.targetPickerKey,
        // ignore: deprecated_member_use
        value: _target,
        decoration: const InputDecoration(labelText: 'Patch', isDense: true),
        items: [
          if (promptAvailable)
            const DropdownMenuItem(value: _promptTarget, child: Text('Prompt')),
          const DropdownMenuItem(
            value: _assetTarget,
            child: Text('Script or asset'),
          ),
        ],
        onChanged: (value) =>
            setState(() => _target = value ?? _promptTarget),
      ),
      const SizedBox(height: AppSpacing.md),
      if (_target == _promptTarget)
        TextField(
          key: NodeReplayDialog.promptEditorKey,
          controller: _prompt,
          minLines: 4,
          maxLines: 12,
          decoration: const InputDecoration(
            labelText: 'Prompt',
            border: OutlineInputBorder(),
          ),
        )
      else ...[
        if (assetPaths.isEmpty)
          TextField(
            key: NodeReplayDialog.assetPathFieldKey,
            controller: _assetPath,
            decoration: const InputDecoration(
              labelText: 'Pack-relative asset path',
              isDense: true,
            ),
          )
        else
          DropdownButtonFormField<String>(
            key: NodeReplayDialog.assetPathFieldKey,
            // ignore: deprecated_member_use
            value: assetPaths.contains(_assetPath.text)
                ? _assetPath.text
                : assetPaths.first,
            decoration: const InputDecoration(
              labelText: 'Asset',
              isDense: true,
            ),
            items: [
              for (final path in assetPaths)
                DropdownMenuItem(value: path, child: Text(path)),
            ],
            onChanged: (value) => setState(() => _selectAsset(value)),
          ),
        const SizedBox(height: AppSpacing.md),
        TextField(
          key: NodeReplayDialog.assetEditorKey,
          controller: _assetText,
          minLines: 4,
          maxLines: 12,
          style: AppTypeScale.code,
          decoration: const InputDecoration(
            labelText: 'Replacement text',
            border: OutlineInputBorder(),
          ),
        ),
      ],
    ];
  }
}
