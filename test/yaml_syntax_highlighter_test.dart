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

import 'package:artalized_ui/src/editor/yaml_syntax_highlighter.dart';

void main() {
  group('tokenizeYamlLine', () {
    test('classifies a bare mapping key', () {
      final tokens = tokenizeYamlLine('pipeline:');
      expect(tokens.first.kind, YamlTokenKind.key);
      expect(tokens.first.text, 'pipeline:');
    });

    test('classifies a quoted mapping key', () {
      final tokens = tokenizeYamlLine("'build': agent");
      expect(tokens.first.kind, YamlTokenKind.key);
      expect(tokens.first.text, "'build':");
    });

    test('classifies a trailing comment', () {
      final tokens = tokenizeYamlLine('type: agent # comment here');
      final comment = tokens.firstWhere((t) => t.kind == YamlTokenKind.comment);
      expect(comment.text, '# comment here');
    });

    test('does not mistake a # inside a quoted scalar for a comment', () {
      final tokens = tokenizeYamlLine('message: "a # b"');
      expect(tokens.any((t) => t.kind == YamlTokenKind.comment), isFalse);
      expect(
        tokens.any((t) =>
            t.kind == YamlTokenKind.quotedString && t.text == '"a # b"'),
        isTrue,
      );
    });

    test('does not mistake a colon inside a URL scalar for a second key', () {
      final tokens = tokenizeYamlLine('url: https://example.com/a:b');
      final keys = tokens.where((t) => t.kind == YamlTokenKind.key).toList();
      expect(keys, hasLength(1));
      expect(keys.first.text, 'url:');
    });

    test('classifies a sequence dash', () {
      final tokens = tokenizeYamlLine('- build');
      expect(tokens.first.kind, YamlTokenKind.sequenceDash);
    });

    test('classifies a block scalar marker in value position', () {
      final tokens = tokenizeYamlLine('script: |2');
      final marker =
          tokens.firstWhere((t) => t.kind == YamlTokenKind.blockScalarMarker);
      expect(marker.text, '|2');
    });

    test('classifies an anchor and an alias', () {
      final anchorTokens = tokenizeYamlLine('base: &defaults');
      expect(
        anchorTokens.any((t) => t.kind == YamlTokenKind.anchorOrAlias),
        isTrue,
      );
      final aliasTokens = tokenizeYamlLine('- *defaults');
      expect(
        aliasTokens.any((t) => t.kind == YamlTokenKind.anchorOrAlias),
        isTrue,
      );
    });

    test('returns nothing for an empty line', () {
      expect(tokenizeYamlLine(''), isEmpty);
    });
  });
}
