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

import '../models/editor_pipeline.dart';
import '../theme/app_tokens.dart';
import '../tooltips/app_tooltips.dart';

// REQ-UI-023 AC-001/AC-002/AC-004: "Outputs" section inside the property
// panel that authors the REQ-PIPELINE-020 `outputs` block on a script node.
//
// Surface elements (all visible at once — no collapse/expand affordance):
//
//   - Mode dropdown (`return_code` | `stdout`); `output_file` is preserved
//     through round-trip for YAML loaded from disk but is not offered in
//     the picker per AC-001.
//   - Editable pattern→name rows with per-row delete.
//   - Optional default output name.
//   - Inline error region surfacing schema violations: reserved-word usage
//     in the wrong mode (AC-002), duplicate output names (AC-002), and
//     attempts to remove a name that is still referenced downstream (AC-004).
//
// The section emits a [ScriptOutputs] value on every edit. Edits that fail
// schema validation are still emitted so the in-memory model reflects the
// visible state; the controller blocks save when validation errors persist.
class OutputsSection extends StatefulWidget {
  const OutputsSection({
    super.key,
    required this.nodeId,
    required this.outputs,
    required this.referencedOutputs,
    required this.onChanged,
  });

  // REQ-UI-023 feedback Bug #4: identifies which node this section is editing
  // so [didUpdateWidget] can distinguish "the parent selected a different
  // node" (must re-hydrate fresh controllers) from "the user typed into a
  // field, which round-trips through the parent" (must NOT re-hydrate — that
  // disposes the live TextEditingControllers and resets every cursor to
  // position 0, causing the next keystroke to insert at the start of the
  // field instead of at the caret).
  final String nodeId;
  final ScriptOutputs? outputs;
  // Output names this node's downstream consumers reference (the channel
  // portion of `<node>.<channel>` input refs). Removing one of these from
  // the declared output set is blocked at edit time per AC-004.
  final Set<String> referencedOutputs;
  // Fired with the updated [ScriptOutputs] (or null when the section has
  // been cleared back to no outputs declaration).
  final ValueChanged<ScriptOutputs?> onChanged;

  static const sectionKey = Key('outputs-section');
  static const modeDropdownKey = Key('outputs-mode');
  static const defaultFieldKey = Key('outputs-default');
  static const addRowButtonKey = Key('outputs-add-row');
  static const enableButtonKey = Key('outputs-enable');
  static const disableButtonKey = Key('outputs-disable');
  static const errorKey = Key('outputs-error');
  static Key rowKey(int index) => Key('outputs-row-$index');
  static Key patternFieldKey(int index) => Key('outputs-pattern-$index');
  static Key nameFieldKey(int index) => Key('outputs-name-$index');
  static Key deleteRowKey(int index) => Key('outputs-delete-$index');

  @override
  State<OutputsSection> createState() => _OutputsSectionState();
}

class _OutputsSectionState extends State<OutputsSection> {
  late String _mode;
  late List<_OutputRow> _rows;
  late TextEditingController _defaultCtrl;

  @override
  void initState() {
    super.initState();
    _hydrate(widget.outputs);
  }

  @override
  void didUpdateWidget(covariant OutputsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    // REQ-UI-023 feedback Bug #4: only re-hydrate when the parent selects a
    // different node. Comparing on `outputs` instead made every keystroke
    // dispose the live TextEditingControllers and rebuild fresh ones with
    // cursor at position 0 — the next character would then prepend to the
    // field instead of appending at the caret.
    if (oldWidget.nodeId != widget.nodeId) {
      _disposeRows();
      _defaultCtrl.dispose();
      _hydrate(widget.outputs);
    }
  }

  void _hydrate(ScriptOutputs? outputs) {
    _mode = outputs?.mode ?? 'return_code';
    _rows = (outputs?.map.entries ?? <MapEntry<String, String>>[])
        .map((e) => _OutputRow(pattern: e.key, name: e.value))
        .toList();
    _defaultCtrl =
        TextEditingController(text: outputs?.defaultName ?? '');
  }

  void _disposeRows() {
    for (final row in _rows) {
      row.dispose();
    }
  }

  @override
  void dispose() {
    _disposeRows();
    _defaultCtrl.dispose();
    super.dispose();
  }

  // Section-level error message describing the first cross-row / cross-node
  // violation on the currently-composed outputs (reserved-word, duplicate
  // name, dangling reference). The per-row return_code grammar check is
  // surfaced separately via [InputDecoration.errorText] on each pattern field
  // — see [ScriptOutputsValidator.patternError].
  //
  // Computed on each [build] (not cached in state) so the error reacts to
  // [widget.referencedOutputs] changes the controller's rename cascade can
  // produce in response to this section's own [onChanged] emit. Caching the
  // result in state ran the validation pre-cascade and never refreshed it,
  // so a stale dangling-reference message would persist after the cascade
  // had already rewritten the offending downstream `input` ref.
  //
  // No routing block means nothing to validate: the node exposes the implicit
  // `output` channel (or a typed output schema, which the editor round-trips
  // verbatim), so a downstream `${nodes.<node>.output}` is never dangling.
  String? _validate() {
    if (widget.outputs == null) return null;
    return ScriptOutputsValidator.validateCrossRowInvariants(
      outputs: _composeOutputs(),
      referencedOutputs: widget.referencedOutputs,
    );
  }

  void _emit() {
    widget.onChanged(_composeOutputs());
  }

  // Handles an edit to any pattern / name / default field. Emits the recomposed
  // outputs AND rebuilds so the live validation surfaces — the section-level
  // error (reserved word, duplicate name, dangling reference) and the per-row
  // pattern [InputDecoration.errorText] — recompute from the just-typed text.
  // Without the rebuild, validation would only refresh when the parent happens
  // to re-render in response to [onChanged], leaving the section's own feedback
  // stale. This does NOT re-hydrate controllers (that is gated on a nodeId
  // change in [didUpdateWidget]), so the caret position is preserved.
  void _onFieldEdited() {
    _emit();
    setState(() {});
  }

  // Composes a [ScriptOutputs] from the current editor state. Once the user
  // enables outputs (via Configure outputs or by loading a node that already
  // declares them) this always returns a non-null value; the block is only
  // removed via the explicit Remove button (which calls [_clearOutputs]).
  ScriptOutputs _composeOutputs() {
    final map = <String, String>{};
    for (final row in _rows) {
      final pattern = row.patternCtrl.text.trim();
      final name = row.nameCtrl.text.trim();
      if (pattern.isEmpty || name.isEmpty) continue;
      map[pattern] = name;
    }
    final defaultName = _defaultCtrl.text.trim();
    return ScriptOutputs(
      mode: _mode,
      map: map,
      defaultName: defaultName.isEmpty ? null : defaultName,
      expression: widget.outputs?.expression,
      typedFields: widget.outputs?.typedFields ?? const <String, dynamic>{},
    );
  }

  void _addRow() {
    setState(() {
      _rows.add(_OutputRow(pattern: '', name: ''));
    });
    _emit();
  }

  void _removeRow(int index) {
    _rows[index].dispose();
    setState(() {
      _rows.removeAt(index);
    });
    _emit();
  }

  void _setMode(String? next) {
    if (next == null || next == _mode) return;
    setState(() => _mode = next);
    _emit();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasOutputs = widget.outputs != null;
    final errorMessage = _validate();
    return Container(
      key: OutputsSection.sectionKey,
      padding: const EdgeInsets.only(top: AppSpacing.xs, bottom: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Outputs',
                style: theme.textTheme.titleSmall,
              ),
              const Spacer(),
              if (hasOutputs)
                Tooltip(
                  message: AppTooltips.editor.removeOutputs,
                  child: TextButton.icon(
                    key: OutputsSection.disableButtonKey,
                    onPressed: _clearOutputs,
                    icon: const Icon(Icons.close, size: 16),
                    label: const Text('Remove'),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                      minimumSize: const Size(0, 32),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (!hasOutputs)
            Tooltip(
              message: AppTooltips.editor.configureOutputs,
              child: OutlinedButton.icon(
                key: OutputsSection.enableButtonKey,
                onPressed: _enableOutputs,
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Configure outputs'),
              ),
            )
          else ...[
            _modeDropdown(),
            const SizedBox(height: 12),
            ..._buildRowWidgets(),
            const SizedBox(height: 4),
            Tooltip(
              message: AppTooltips.editor.addOutputRow,
              child: OutlinedButton.icon(
                key: OutputsSection.addRowButtonKey,
                onPressed: _addRow,
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add output'),
                style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.sm),
                  minimumSize: const Size(0, 32),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ),
            const SizedBox(height: 12),
            _defaultField(),
          ],
          if (errorMessage != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Text(
                errorMessage,
                key: OutputsSection.errorKey,
                style: TextStyle(
                  color: theme.colorScheme.error,
                  fontSize: AppTypeScale.label.fontSize,
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _enableOutputs() {
    setState(() {
      _mode = 'return_code';
      _rows = [];
      _defaultCtrl.text = '';
    });
    widget.onChanged(
      const ScriptOutputs(mode: 'return_code', map: {}),
    );
  }

  void _clearOutputs() {
    _disposeRows();
    setState(() {
      _mode = 'return_code';
      _rows = [];
      _defaultCtrl.text = '';
    });
    widget.onChanged(null);
  }

  Widget _modeDropdown() {
    // `output_file` is rendered as a third option only when the loaded YAML
    // is already in that mode so the user can switch away (AC-001 picker
    // offers only the two documented modes for new authoring).
    final preserveOutputFile = _mode == 'output_file';
    return DropdownButtonFormField<String>(
      key: OutputsSection.modeDropdownKey,
      initialValue: _mode,
      decoration: const InputDecoration(
        labelText: 'Mode',
        border: OutlineInputBorder(),
        isDense: true,
      ),
      items: [
        const DropdownMenuItem(value: 'return_code', child: Text('return_code')),
        const DropdownMenuItem(value: 'stdout', child: Text('stdout')),
        if (preserveOutputFile)
          const DropdownMenuItem(value: 'output_file', child: Text('output_file')),
      ],
      onChanged: _setMode,
    );
  }

  List<Widget> _buildRowWidgets() {
    return [
      for (var index = 0; index < _rows.length; index++)
        Padding(
          key: OutputsSection.rowKey(index),
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: Row(
            children: [
              Expanded(
                flex: 4,
                child: TextField(
                  key: OutputsSection.patternFieldKey(index),
                  controller: _rows[index].patternCtrl,
                  decoration: InputDecoration(
                    labelText: 'Pattern',
                    border: const OutlineInputBorder(),
                    isDense: true,
                    errorText: ScriptOutputsValidator.patternError(
                      _rows[index].patternCtrl.text.trim(),
                      _mode,
                    ),
                  ),
                  onChanged: (_) => _onFieldEdited(),
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: AppSpacing.xs),
                child: Text('→'),
              ),
              Expanded(
                flex: 5,
                child: TextField(
                  key: OutputsSection.nameFieldKey(index),
                  controller: _rows[index].nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Output name',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (_) => _onFieldEdited(),
                ),
              ),
              IconButton(
                key: OutputsSection.deleteRowKey(index),
                icon: const Icon(Icons.delete_outline, size: 18),
                onPressed: () => _removeRow(index),
                tooltip: AppTooltips.editor.removeOutputRow,
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ),
    ];
  }

  Widget _defaultField() {
    return TextField(
      key: OutputsSection.defaultFieldKey,
      controller: _defaultCtrl,
      decoration: const InputDecoration(
        labelText: 'Default (optional)',
        border: OutlineInputBorder(),
        isDense: true,
        helperText: 'Fallback output when no pattern matches',
      ),
      onChanged: (_) => _onFieldEdited(),
    );
  }
}

// Mutable per-row state holding the two text controllers. Lives only inside
// [_OutputsSectionState] — never escapes the widget tree.
class _OutputRow {
  _OutputRow({required String pattern, required String name})
      : patternCtrl = TextEditingController(text: pattern),
        nameCtrl = TextEditingController(text: name);

  final TextEditingController patternCtrl;
  final TextEditingController nameCtrl;

  void dispose() {
    patternCtrl.dispose();
    nameCtrl.dispose();
  }
}
