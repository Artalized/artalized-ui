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

import '../models/hitl.dart';
import '../theme/app_tokens.dart';
import 'decision_pictures.dart';

// REQ-PIPELINE-129: the structured form a review gate shows for a producer
// that declared `produces.decision_form` -- one card per row with its label
// and context, a closed choice control and one text field per declared text
// field. It edits copies of [rows]; every change reports the full edited row
// list through [onChanged], and the caller decides whether anything differs
// from the original.
class DecisionFormView extends StatefulWidget {
  const DecisionFormView({
    super.key,
    required this.form,
    required this.rows,
    required this.enabled,
    required this.onChanged,
    this.initialEdits,
  });

  final DecisionForm form;
  final List<Map<String, dynamic>> rows;
  final bool enabled;
  final ValueChanged<List<Map<String, dynamic>>> onChanged;

  /// The rows as edited before this form was last closed; null starts from
  /// [rows].
  final List<Map<String, dynamic>>? initialEdits;

  static const formKey = Key('review-decision-form');
  static Key rowKey(int index) => ValueKey('review-decision-form-row-$index');
  static Key choiceKey(int index, String choice) =>
      ValueKey('review-decision-form-choice-$index-$choice');
  static Key textKey(int index, String field) =>
      ValueKey('review-decision-form-text-$index-$field');

  static Key pictureKey(int index, int picture) =>
      ValueKey('review-decision-form-picture-$index-$picture');

  @override
  State<DecisionFormView> createState() => _DecisionFormViewState();
}

class _DecisionFormViewState extends State<DecisionFormView> {
  late List<Map<String, dynamic>> _edited;
  final Map<(int, String), TextEditingController> _textControllers = {};

  @override
  void initState() {
    super.initState();
    _edited = [
      for (final row in widget.initialEdits ?? widget.rows)
        Map<String, dynamic>.of(row),
    ];
  }

  @override
  void dispose() {
    for (final controller in _textControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  TextEditingController _controllerFor(int index, String field) {
    return _textControllers.putIfAbsent(
      (index, field),
      () =>
          TextEditingController(text: _edited[index][field]?.toString() ?? ''),
    );
  }

  void _selectChoice(int index, String choice) {
    setState(() => _edited[index][widget.form.choiceKey] = choice);
    widget.onChanged(_snapshot());
  }

  // Writing back the original value (or removing the key it never had) when
  // the text returns to it keeps an untouched row identical to its original.
  void _editText(int index, String field, String text) {
    final original = widget.rows[index];
    if (text == (original[field]?.toString() ?? '')) {
      if (original.containsKey(field)) {
        _edited[index][field] = original[field];
      } else {
        _edited[index].remove(field);
      }
    } else {
      _edited[index][field] = text;
    }
    widget.onChanged(_snapshot());
  }

  List<Map<String, dynamic>> _snapshot() => [
    for (final row in _edited) Map<String, dynamic>.of(row),
  ];

  @override
  Widget build(BuildContext context) {
    final form = widget.form;
    return Column(
      key: DecisionFormView.formKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var index = 0; index < _edited.length; index++)
          _buildRow(context, index, form),
      ],
    );
  }

  Widget _buildRow(BuildContext context, int index, DecisionForm form) {
    final theme = Theme.of(context);
    final row = _edited[index];
    final selected = row[form.choiceKey]?.toString();
    final pictures = form.picturesOf(widget.rows[index]);
    return Container(
      key: DecisionFormView.rowKey(index),
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: context.tokens.colors.surface,
        border: Border.all(color: theme.dividerColor),
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            row[form.labelKey]?.toString() ?? '',
            style: theme.textTheme.titleSmall,
          ),
          Text(
            row[form.contextKey]?.toString() ?? '',
            style: theme.textTheme.bodySmall?.copyWith(
              color: context.tokens.colors.textMuted,
            ),
          ),
          if (pictures.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  for (final (number, picture) in pictures.indexed)
                    DecisionPictureTile(
                      key: DecisionFormView.pictureKey(index, number),
                      picture: picture,
                    ),
                ],
              ),
            ),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              for (final choice in form.choices)
                ChoiceChip(
                  key: DecisionFormView.choiceKey(index, choice),
                  label: Text(choice),
                  selected: selected == choice,
                  onSelected: widget.enabled
                      ? (_) => _selectChoice(index, choice)
                      : null,
                ),
            ],
          ),
          for (final field in form.textFields)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: TextField(
                key: DecisionFormView.textKey(index, field),
                controller: _controllerFor(index, field),
                enabled: widget.enabled,
                decoration: InputDecoration(
                  labelText: field,
                  isDense: true,
                  border: const OutlineInputBorder(),
                ),
                onChanged: (text) => _editText(index, field, text),
              ),
            ),
        ],
      ),
    );
  }
}
