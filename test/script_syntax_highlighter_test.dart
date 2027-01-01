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

// REQ-UI-118 AC-001: the viewer highlights shell and Python by file extension
// and shows any other file as plain text; only a single bare word can name a
// script file.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

List<ScriptToken> _tokens(ScriptLanguage language, String line) =>
    ScriptTokenizer(language).tokenizeLine(line);

List<String> _texts(List<ScriptToken> tokens, ScriptTokenKind kind) => tokens
    .where((token) => token.kind == kind)
    .map((token) => token.text)
    .toList();

void main() {
  group('scriptLanguageForPath', () {
    test('picks shell and Python by extension, anything else is plain', () {
      expect(scriptLanguageForPath('scripts/run.sh'), ScriptLanguage.shell);
      expect(scriptLanguageForPath('scripts/RUN.BASH'), ScriptLanguage.shell);
      expect(scriptLanguageForPath('demo/check.py'), ScriptLanguage.python);
      expect(
        scriptLanguageForPath('pipelines/prompt.txt'),
        ScriptLanguage.plain,
      );
      expect(scriptLanguageForPath('scripts/Makefile'), ScriptLanguage.plain);
    });
  });

  group('shell', () {
    test('classifies comment, keyword and string', () {
      final tokens = _tokens(
        ScriptLanguage.shell,
        r'''if [ -z "$HOME" ]; then echo 'x' # done''',
      );
      expect(_texts(tokens, ScriptTokenKind.keyword), ['if', 'then']);
      expect(_texts(tokens, ScriptTokenKind.string), [r'"$HOME"', "'x'"]);
      expect(_texts(tokens, ScriptTokenKind.comment), ['# done']);
    });

    test('a hash inside a word is not a comment', () {
      final tokens = _tokens(ScriptLanguage.shell, 'echo a#b');
      expect(_texts(tokens, ScriptTokenKind.comment), isEmpty);
    });

    test('a shebang line is a comment', () {
      final tokens = _tokens(ScriptLanguage.shell, '#!/usr/bin/env bash');
      expect(tokens.single.kind, ScriptTokenKind.comment);
    });

    test('variables cover plain, braced and special forms', () {
      final tokens = _tokens(ScriptLanguage.shell, r'echo $a ${b:-c} $? $1');
      expect(_texts(tokens, ScriptTokenKind.variable), [
        r'$a',
        r'${b:-c}',
        r'$?',
        r'$1',
      ]);
    });

    test('a single-quoted string has no escapes', () {
      final tokens = _tokens(ScriptLanguage.shell, r"echo 'a\' b");
      expect(_texts(tokens, ScriptTokenKind.string), [r"'a\'"]);
    });
  });

  group('python', () {
    test('classifies keyword, number and comment', () {
      final tokens = _tokens(
        ScriptLanguage.python,
        'return count + 42  # total "x"',
      );
      expect(_texts(tokens, ScriptTokenKind.keyword), ['return']);
      expect(_texts(tokens, ScriptTokenKind.number), ['42']);
      expect(_texts(tokens, ScriptTokenKind.comment), ['# total "x"']);
      expect(_texts(tokens, ScriptTokenKind.string), isEmpty);
    });

    test('a digit inside an identifier is not a number', () {
      final tokens = _tokens(ScriptLanguage.python, 'phase_2 = 3');
      expect(_texts(tokens, ScriptTokenKind.number), ['3']);
    });

    test('a triple-quoted string carries across lines', () {
      final tokenizer = ScriptTokenizer(ScriptLanguage.python);
      final first = tokenizer.tokenizeLine('doc = """start');
      final middle = tokenizer.tokenizeLine('def not_code');
      final last = tokenizer.tokenizeLine('end""" + x');
      expect(_texts(first, ScriptTokenKind.string), ['"""start']);
      expect(middle.single.kind, ScriptTokenKind.string);
      expect(_texts(last, ScriptTokenKind.string), ['end"""']);
      expect(_texts(middle, ScriptTokenKind.keyword), isEmpty);
    });

    test('an escaped quote does not end the string', () {
      final tokens = _tokens(ScriptLanguage.python, r'x = "a\"b" + y');
      expect(_texts(tokens, ScriptTokenKind.string), [r'"a\"b"']);
    });
  });

  group('plain', () {
    test('keeps the whole line as plain text', () {
      final tokens = _tokens(ScriptLanguage.plain, 'if x then "y" # z');
      expect(tokens.single.kind, ScriptTokenKind.plain);
      expect(tokens.single.text, 'if x then "y" # z');
    });
  });

  group('isScriptFileReference', () {
    test('accepts a pack address and workspace paths', () {
      expect(
        isScriptFileReference('reference:scripts/flaky-deploy.sh'),
        isTrue,
      );
      expect(
        isScriptFileReference('demo/scripts/flat_orchestration_verify.py'),
        isTrue,
      );
      expect(isScriptFileReference('  validate.py '), isTrue);
    });

    test('rejects an inline body, an empty value and null', () {
      expect(isScriptFileReference('echo hello'), isFalse);
      expect(isScriptFileReference(r'printf "a\nb\n"'), isFalse);
      expect(isScriptFileReference(r'echo$X'), isFalse);
      expect(isScriptFileReference('a | b'), isFalse);
      expect(isScriptFileReference('line1\nline2'), isFalse);
      expect(isScriptFileReference(''), isFalse);
      expect(isScriptFileReference('   '), isFalse);
      expect(isScriptFileReference(null), isFalse);
    });
  });
}
