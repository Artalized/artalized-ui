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

import 'package:artalized_ui/src/editor/pipeline_yaml_parser.dart';
import 'package:artalized_ui/src/models/dag_snapshot.dart';
import 'package:artalized_ui/src/models/editor_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';

// REQ-BUG-005: EditorNode.toYamlMap used to be a fully hand-enumerated
// allowlist that silently dropped any node key it did not itself model
// (capabilities:, result:, headline:, produces:, as:, ...), and
// EditorNode.copyWith did not carry a parse-side value over when the parser
// assigned a default node name. These tests guard the fix directly at the
// EditorNode / parser level (TC-002, TC-003, TC-005); the shipped-pipeline
// enumeration sweep lives in pipeline_node_round_trip_sweep_test.dart
// (TC-004).
void main() {
  group('EditorNode unmodelled-key passthrough (AC-002)', () {
    test(
        'TC-002: a node key EditorNode does not model round-trips verbatim '
        'through fromYamlEntry + toYamlMap', () {
      final yaml = <String, dynamic>{
        'uuid': 'node-1',
        'type': 'script',
        'name': 'Do work',
        'script': 'echo hi',
        // Fictional key — not modelled by EditorNode today or ever.
        'future_schema_key': 'some_value',
      };

      final node = EditorNode.fromYamlEntry('node_1', yaml);
      final serialized = node.toYamlMap();

      expect(serialized['future_schema_key'], 'some_value');
    });

    test('TC-002: an unmodelled nested map/list value round-trips verbatim',
        () {
      final yaml = <String, dynamic>{
        'uuid': 'node-1',
        'type': 'script',
        'script': 'echo hi',
        'produces': {
          'in_band': true,
          'out_of_band': ['src/example.py', 'src/other.py'],
        },
      };

      final node = EditorNode.fromYamlEntry('node_1', yaml);
      final serialized = node.toYamlMap();

      expect(serialized['produces'], {
        'in_band': true,
        'out_of_band': ['src/example.py', 'src/other.py'],
      });
    });

    test(
        'TC-002: an unmodelled key never collides with a key EditorNode '
        'does model', () {
      // 'label' IS modelled — confirm it is emitted once from the typed
      // field, not duplicated by extraFields (which must never contain it).
      final yaml = <String, dynamic>{
        'uuid': 'node-1',
        'type': 'script',
        'script': 'echo hi',
        'label': 'My label',
      };

      final node = EditorNode.fromYamlEntry('node_1', yaml);
      final serialized = node.toYamlMap();

      expect(serialized['label'], 'My label');
      expect(node.extraFields, isNull);
    });
  });

  group('EditorNode.copyWith field preservation (AC-003)', () {
    test(
        'TC-003: copyWith with only name changed leaves result and '
        'extraFields equal to the receiver', () {
      const node = EditorNode(
        id: 'node-1',
        type: DagNodeKind.script,
        name: 'Original',
        result: true,
        extraFields: {'capabilities': ['network']},
      );

      final renamed = node.copyWith(name: () => 'Renamed');

      expect(renamed.name, 'Renamed');
      expect(renamed.result, isTrue);
      expect(renamed.extraFields, {
        'capabilities': ['network'],
      });
    });

    test('TC-003: copyWith can override result explicitly', () {
      const node = EditorNode(
        id: 'node-1',
        type: DagNodeKind.script,
        result: true,
      );

      final cleared = node.copyWith(result: () => false);

      expect(cleared.result, isFalse);
    });
  });

  group('Dedicated capabilities/result editor round-trip (AC-005)', () {
    const fixtureYaml = '''
pipeline:
  id: capabilities-result-fixture

  nodes:
    begin:
      uuid: begin
      name: 'Start #1'
      type: start
      run_lane: main
    work:
      uuid: work
      name: 'Script #2'
      type: script
      script: echo working
      capabilities:
        - network
        - credentials
      result: true
      input: begin.output
''';

    test(
        'TC-005: a pipeline carrying capabilities: and result: round-trips '
        'through the editor parse/serialize path with both intact', () {
      final parsed = parsePipelineYaml(fixtureYaml);
      expect(parsed.isSuccess, isTrue, reason: parsed.error);

      final serializedYaml = serializePipelineYaml(parsed.state!);
      final reparsed = parsePipelineYaml(serializedYaml);
      expect(reparsed.isSuccess, isTrue, reason: reparsed.error);

      final workNode =
          reparsed.state!.nodes.firstWhere((n) => n.mapKey == 'work');
      expect(workNode.result, isTrue);
      expect(workNode.extraFields, {
        'capabilities': ['network', 'credentials'],
      });

      // Also assert directly against the emitted YAML text, so a future
      // change that keeps the in-memory model correct but breaks emission
      // (e.g. a typo in the map key) is still caught.
      expect(serializedYaml, contains('capabilities:'));
      expect(serializedYaml, contains('- network'));
      expect(serializedYaml, contains('- credentials'));
      expect(serializedYaml, contains('result: true'));
    });
  });
}
