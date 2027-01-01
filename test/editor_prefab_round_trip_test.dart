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
import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

/// REQ-BUG-022 AC-002 / AC-006: a prefab instance shows its resolved type in
/// the editor and is never saved with a `type:` it did not declare.
String _yaml({String? declaredType, bool withUuid = true}) => '''
pipeline:
  id: prefab-pipeline
  nodes:
    start:
      uuid: start
      type: start
      run_lane: main
    translate:
${withUuid ? '      uuid: translate\n' : ''}      prefab: extended/translate
${declaredType == null ? '' : '      type: $declaredType\n'}      input:
        upstream_output: "\${nodes.start.output}"
      script_args: ["--lang", "nl"]
''';

Map nodeOf(String yaml, String nodeId) =>
    (loadYaml(yaml) as Map)['pipeline']['nodes'][nodeId] as Map;

void main() {
  test('a resolved prefab parses to its resolved kind and saves without type',
      () {
    final result = parsePipelineYaml(
      _yaml(),
      prefabTypes: const {'translate': 'script'},
    );
    expect(result.isSuccess, isTrue);
    final node = result.state!.nodes.firstWhere((n) => n.mapKey == 'translate');

    expect(node.type, DagNodeKind.script);
    expect(node.prefabUnresolved, isFalse);

    final saved = nodeOf(serializePipelineYaml(result.state!), 'translate');
    expect(saved['prefab'], 'extended/translate');
    expect(saved.containsKey('type'), isFalse);
    expect(saved['script_args'], ['--lang', 'nl']);
  });

  test('an unresolved prefab still loads, is flagged, and saves without type',
      () {
    final result = parsePipelineYaml(_yaml());
    expect(result.isSuccess, isTrue);
    final node = result.state!.nodes.firstWhere((n) => n.mapKey == 'translate');

    expect(node.prefabUnresolved, isTrue);
    expect(node.prefabRef, 'extended/translate');

    final saved = nodeOf(serializePipelineYaml(result.state!), 'translate');
    expect(saved.containsKey('type'), isFalse);
  });

  test('an explicit type on a prefab instance is kept on save', () {
    final result = parsePipelineYaml(
      _yaml(declaredType: 'agent'),
      prefabTypes: const {'translate': 'script'},
    );
    final node = result.state!.nodes.firstWhere((n) => n.mapKey == 'translate');

    expect(node.type, DagNodeKind.agent);
    expect(node.prefabUnresolved, isFalse);
    final saved = nodeOf(serializePipelineYaml(result.state!), 'translate');
    expect(saved['type'], 'agent');
  });

  test('a prefab node without uuid still saves without type', () {
    final result = parsePipelineYaml(
      _yaml(withUuid: false),
      prefabTypes: const {'translate': 'script'},
    );
    expect(result.isSuccess, isTrue);

    final saved = nodeOf(serializePipelineYaml(result.state!), 'translate');
    expect(saved.containsKey('type'), isFalse);
    expect(saved['prefab'], 'extended/translate');
  });
}
