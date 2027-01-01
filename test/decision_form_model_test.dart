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

// REQ-PIPELINE-129: parsing of a review block's `decision_form` and of the
// typed rows it names.

import 'dart:convert';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const _rawForm = <String, dynamic>{
  'rows': 'rows',
  'label': 'item',
  'context': 'note',
  'choice': {
    'key': 'decision',
    'choices': ['keep', 'swap', 'drop'],
  },
  'text_fields': ['comment'],
};

const _rows = [
  {'item': 'flour', 'note': '500 g', 'decision': 'keep', 'comment': ''},
  {'item': 'butter', 'note': '250 g', 'decision': 'swap', 'comment': 'vegan'},
];

List<dynamic> _blocks({
  Object? form = _rawForm,
  Object? rowsValue = _rows,
  String? inBand,
}) => [
  {
    'type': 'review',
    'producer_node_id': 'producer',
    'in_band_output': inBand ?? jsonEncode({'rows': rowsValue}),
    'out_of_band_paths': <String>[],
    'output_schema': {
      'rows': {'type': 'list'},
    },
    'decision_form': ?form,
  },
];

void main() {
  group('DecisionForm.fromJson', () {
    test('parses a well-formed form', () {
      final form = DecisionForm.fromJson(_rawForm)!;

      expect(form.rowsKey, 'rows');
      expect(form.labelKey, 'item');
      expect(form.contextKey, 'note');
      expect(form.choiceKey, 'decision');
      expect(form.choices, ['keep', 'swap', 'drop']);
      expect(form.textFields, ['comment']);
    });

    test('text_fields is optional', () {
      final raw = {..._rawForm}..remove('text_fields');

      expect(DecisionForm.fromJson(raw)!.textFields, isEmpty);
    });

    test('pictures is optional and reads each entry, never dropping one', () {
      expect(DecisionForm.fromJson(_rawForm)!.picturesKey, isNull);
      expect(
        DecisionForm.fromJson(_rawForm)!.picturesOf({
          'photos': [<String, dynamic>{}],
        }),
        isEmpty,
      );

      final form = DecisionForm.fromJson({..._rawForm, 'pictures': 'photos'})!;
      expect(form, isNot(DecisionForm.fromJson(_rawForm)));
      expect(form.picturesOf(<String, dynamic>{}), isEmpty);
      expect(form.picturesOf({'photos': <dynamic>[]}), isEmpty);
      final pictures = form.picturesOf({
        'photos': [
          <String, dynamic>{
            'url': 'https://a.test/1.jpg',
            'caption': 'Step 1',
            'description': 'Dough',
          },
          <String, dynamic>{'url': 'javascript:alert(1)', 'caption': 'Step 2'},
          <String, dynamic>{'url': '/seed/a.jpg'},
          7,
        ],
      });
      expect(
        [for (final picture in pictures) picture.url],
        ['https://a.test/1.jpg', null, null, null],
      );
      expect(pictures.first.caption, 'Step 1');
      expect(pictures.first.description, 'Dough');
      expect(pictures[1].caption, 'Step 2');
      expect(form.picturesOf({'photos': 'broken'}).single.url, isNull);
    });

    test('returns null on every malformed shape', () {
      expect(DecisionForm.fromJson(null), isNull);
      expect(DecisionForm.fromJson('form'), isNull);
      expect(DecisionForm.fromJson({..._rawForm, 'rows': 3}), isNull);
      expect(DecisionForm.fromJson({..._rawForm}..remove('label')), isNull);
      expect(DecisionForm.fromJson({..._rawForm, 'choice': 'keep'}), isNull);
      expect(
        DecisionForm.fromJson({
          ..._rawForm,
          'choice': {'key': 'decision', 'choices': <String>[]},
        }),
        isNull,
      );
      expect(
        DecisionForm.fromJson({
          ..._rawForm,
          'choice': {
            'key': 'decision',
            'choices': ['keep', 1],
          },
        }),
        isNull,
      );
      expect(DecisionForm.fromJson({..._rawForm, 'text_fields': 'x'}), isNull);
    });
  });

  group('ReviewPromptContent.fromContentBlocks', () {
    test('a block with a form carries the form, schema and rows', () {
      final content = ReviewPromptContent.fromContentBlocks(_blocks())!;

      expect(content.decisionForm, DecisionForm.fromJson(_rawForm));
      expect(content.outputSchema, isNotNull);
      expect(content.typedOutput, {'rows': _rows});
      expect(content.formRows, _rows);
      expect(content.hasReadableDecisionForm, isTrue);
    });

    test('a block without a form has none and renders as today', () {
      final content = ReviewPromptContent.fromContentBlocks(
        _blocks(form: null),
      )!;

      expect(content.decisionForm, isNull);
      expect(content.hasReadableDecisionForm, isFalse);
      expect(content.inBandOutput, isNotNull);
    });

    test('a malformed form falls back to the plain view', () {
      final content = ReviewPromptContent.fromContentBlocks(
        _blocks(form: 'broken'),
      )!;

      expect(content.decisionForm, isNull);
      expect(content.hasReadableDecisionForm, isFalse);
    });

    test('rows emitted as a JSON string are decoded a second time', () {
      final content = ReviewPromptContent.fromContentBlocks(
        _blocks(rowsValue: jsonEncode(_rows)),
      )!;

      expect(content.formRows, _rows);
    });

    test('unreadable rows fall back to the plain view', () {
      for (final bad in <Object?>[
        'not json',
        7,
        [1, 2],
        null,
      ]) {
        final content = ReviewPromptContent.fromContentBlocks(
          _blocks(rowsValue: bad),
        )!;

        expect(content.formRows, isEmpty, reason: 'rows: $bad');
        expect(content.hasReadableDecisionForm, isFalse);
      }
    });

    test('a plain-text in-band output has no typed output', () {
      final content = ReviewPromptContent.fromContentBlocks(
        _blocks(inBand: 'draft-v1'),
      )!;

      expect(content.typedOutput, isNull);
      expect(content.formRows, isEmpty);
    });
  });
}
