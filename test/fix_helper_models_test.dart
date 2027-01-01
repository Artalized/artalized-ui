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

import 'package:flutter_test/flutter_test.dart';

import 'package:artalized_ui/src/models/fix_helper.dart';

void main() {
  group('FixHelperErrorClass', () {
    test('wire values match the pipeline contract', () {
      expect(
        FixHelperErrorClass.values.map((c) => c.wireValue).toList(),
        [
          'schema_validation',
          'malformed_mapping_json',
          'invalid_edge_target',
          'read_only_pack',
        ],
      );
    });

    test('fromWire resolves known values and rejects unknown ones', () {
      expect(FixHelperErrorClass.fromWire('read_only_pack'),
          FixHelperErrorClass.readOnlyPack);
      expect(FixHelperErrorClass.fromWire('nope'), isNull);
      expect(FixHelperErrorClass.fromWire(null), isNull);
    });
  });

  group('FixHelperRequest.toInputs', () {
    test('emits all five external inputs as strings', () {
      const request = FixHelperRequest(
        errorClass: FixHelperErrorClass.schemaValidation,
        errorMessage: 'Schema validation failed: None is not of type array',
        targetPath: '.artalized/pipelines/demo.yaml',
        document: 'pipeline: {}',
        fieldHint: 'build',
      );
      expect(request.toInputs(), {
        'error_class': 'schema_validation',
        'error_message': 'Schema validation failed: None is not of type array',
        'target_path': '.artalized/pipelines/demo.yaml',
        'document': 'pipeline: {}',
        'field_hint': 'build',
      });
    });

    test('defaults document and field hint to empty strings', () {
      const request = FixHelperRequest(
        errorClass: FixHelperErrorClass.invalidEdgeTarget,
        errorMessage: 'references unknown node',
        targetPath: 'p.yaml',
      );
      expect(request.toInputs()['document'], '');
      expect(request.toInputs()['field_hint'], '');
    });
  });

  group('FixProposal.parse', () {
    final full = {
      'error_class': 'invalid_edge_target',
      'error_message': 'edge references unknown node',
      'file': '.artalized/pipelines/demo.yaml',
      'field': 'pipeline.nodes.a.next',
      'summary': 'Point the edge at an existing node',
      'rationale': 'Node b does not exist',
      'diff': '--- a\n+++ b\n',
      'write_diff': '--- c\n+++ d\n',
      'proposed_content': 'fixed: true\n',
      'base_sha256': 'abc123',
      'edited': true,
    };

    test('maps every render field', () {
      final proposal = FixProposal.parse(jsonEncode(full));
      expect(proposal.errorClass, 'invalid_edge_target');
      expect(proposal.error, 'edge references unknown node');
      expect(proposal.file, '.artalized/pipelines/demo.yaml');
      expect(proposal.field, 'pipeline.nodes.a.next');
      expect(proposal.summary, 'Point the edge at an existing node');
      expect(proposal.rationale, 'Node b does not exist');
      expect(proposal.diff, '--- a\n+++ b\n');
      expect(proposal.writeDiff, '--- c\n+++ d\n');
      expect(proposal.proposedContent, 'fixed: true\n');
      expect(proposal.baseSha256, 'abc123');
      expect(proposal.edited, isTrue);
    });

    test('tolerates missing optional fields', () {
      final proposal = FixProposal.parse('{"file": "x.yaml"}');
      expect(proposal.file, 'x.yaml');
      expect(proposal.field, '');
      expect(proposal.edited, isFalse);
    });

    test('unwraps the render node output the review gate carries', () {
      final inner = jsonEncode({'file': 'x.yaml', 'summary': 'Fix it'});
      final proposal = FixProposal.parse(jsonEncode({'proposal': inner}));
      expect(proposal.file, 'x.yaml');
      expect(proposal.summary, 'Fix it');
    });

    test('rejects text that is not JSON', () {
      expect(() => FixProposal.parse('not json'),
          throwsA(isA<FixHelperProposalFormatException>()));
    });

    test('rejects JSON that is not an object', () {
      expect(() => FixProposal.parse('[1, 2]'),
          throwsA(isA<FixHelperProposalFormatException>()));
    });
  });
}
