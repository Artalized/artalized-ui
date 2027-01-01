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

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

import 'package:artalized_ui/src/editor/pipeline_yaml_parser.dart';
import 'package:artalized_ui/src/models/editor_pipeline.dart';

const String _pipelineYaml = '''
pipeline:
  name: typed-outputs
  nodes:
    verify:
      type: script
      script: scripts/verify.sh
      interactive: false
      outputs:
        mode: return_code
        map:
          0: passed
          3: needs_work
        count:
          type: number
        summary:
          type: string
''';

Map _roundTrippedVerifyNode() {
  final parsed = parsePipelineYaml(_pipelineYaml);
  final document = loadYaml(serializePipelineYaml(parsed.state!)) as Map;
  return ((document['pipeline'] as Map)['nodes'] as Map)['verify'] as Map;
}

void main() {
  group('editor round-trip of REQ-PIPELINE-126 node keys', () {
    test('typed output fields beside a routing block survive', () {
      final outputs = _roundTrippedVerifyNode()['outputs'] as Map;

      expect(outputs['mode'], 'return_code');
      expect(outputs['count'], {'type': 'number'});
      expect(outputs['summary'], {'type': 'string'});
    });

    test('an explicit interactive: false is kept', () {
      expect(_roundTrippedVerifyNode()['interactive'], isFalse);
    });

    test('a node without interactive gains none', () {
      final parsed = parsePipelineYaml(
        _pipelineYaml.replaceAll('      interactive: false\n', ''),
      );
      final document = loadYaml(serializePipelineYaml(parsed.state!)) as Map;
      final node =
          ((document['pipeline'] as Map)['nodes'] as Map)['verify'] as Map;

      expect(node.containsKey('interactive'), isFalse);
    });

    test('ScriptOutputs equality distinguishes typed fields', () {
      final plain = ScriptOutputs.fromYaml({'mode': 'return_code', 'map': {}});
      final typed = ScriptOutputs.fromYaml({
        'mode': 'return_code',
        'map': {},
        'count': {'type': 'number'},
      });

      expect(plain == typed, isFalse);
    });
  });
}
