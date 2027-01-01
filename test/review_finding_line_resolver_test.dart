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

import 'package:artalized_ui/src/editor/review_finding_line_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('resolveFindingLine', () {
    const yaml = '''
pipeline:
  name: demo
nodes:
  fetch:
    type: script
    outputs:
      data: string
  build:
    type: agent
    input: \${nodes.fetch.output}
    # build:
    outputs:
      artifact: string
''';

    test('resolves a node id to its own mapping-key line', () {
      final line = resolveFindingLine(yamlText: yaml, nodeId: 'build');
      expect(line, 8);
      expect(yaml.split('\n')[line! - 1].trim(), 'build:');
    });

    test(
      'does not match a node id appearing inside a downstream input reference',
      () {
        final line = resolveFindingLine(yamlText: yaml, nodeId: 'fetch');
        expect(line, 4);
        expect(yaml.split('\n')[line! - 1].trim(), 'fetch:');
      },
    );

    test('a node-less finding falls back to the pipeline: key', () {
      final line = resolveFindingLine(yamlText: yaml, nodeId: null);
      expect(line, 1);
    });

    test('an unknown node id resolves to null', () {
      final line = resolveFindingLine(yamlText: yaml, nodeId: 'does-not-exist');
      expect(line, isNull);
    });

    test('an empty document resolves to null', () {
      expect(resolveFindingLine(yamlText: '', nodeId: 'build'), isNull);
      expect(resolveFindingLine(yamlText: '', nodeId: null), isNull);
    });

    test('an unparseable/garbage document resolves to null', () {
      expect(
        resolveFindingLine(yamlText: 'not: yaml: at: all: ][{', nodeId: 'build'),
        isNull,
      );
    });

    test(
      'ignores a commented-out occurrence of the node key ("# build:")',
      () {
        const commentOnly = '''
pipeline:
  name: demo
nodes:
  # build:
  fetch:
    type: script
''';
        expect(resolveFindingLine(yamlText: commentOnly, nodeId: 'build'), isNull);
      },
    );

    test('ignores an occurrence inside a quoted scalar', () {
      const quoted = '''
pipeline:
  name: demo
nodes:
  fetch:
    type: script
    outputs:
      note: "see build: for details"
''';
      expect(resolveFindingLine(yamlText: quoted, nodeId: 'build'), isNull);
    });

    test('resolves a node under nodes: nested in the top-level pipeline: key', () {
      const nested = '''
pipeline:
  id: demo
  nodes:
    fetch:
      type: script
    build:
      type: agent
      input: fetch.output
other:
  build:
    note: not a node
''';
      expect(resolveFindingLine(yamlText: nested, nodeId: 'build'), 6);
      expect(resolveFindingLine(yamlText: nested, nodeId: 'fetch'), 4);
    });

    test('a nodes: key nested under another top-level key is not the node list', () {
      const elsewhere = '''
pipeline:
  id: demo
metadata:
  nodes:
    build:
      note: not a node
''';
      expect(resolveFindingLine(yamlText: elsewhere, nodeId: 'build'), isNull);
    });
  });
}
