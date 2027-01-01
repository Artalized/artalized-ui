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

import '../theme/app_tokens.dart';

// REQ-UI-118: a dependency-free shell and Python tokenizer for the read-only
// script viewer. `ui/` forbids adding a highlighting package (see
// yaml_syntax_highlighter.dart); this is presentation only, not a parser.

/// How a script file is highlighted, chosen by its file extension.
enum ScriptLanguage { shell, python, plain }

/// The lexical class a run of script source belongs to, for colouring only.
enum ScriptTokenKind { plain, comment, string, keyword, number, variable }

@immutable
class ScriptToken {
  const ScriptToken(this.kind, this.text);

  final ScriptTokenKind kind;
  final String text;
}

/// Shell (`.sh`, `.bash`) and Python (`.py`) are highlighted; any other
/// extension, including an agent node's prompt file, is plain text.
ScriptLanguage scriptLanguageForPath(String path) {
  final lower = path.toLowerCase();
  if (lower.endsWith('.sh') || lower.endsWith('.bash')) {
    return ScriptLanguage.shell;
  }
  if (lower.endsWith('.py')) return ScriptLanguage.python;
  return ScriptLanguage.plain;
}

const _shellKeywords = {
  'if',
  'then',
  'else',
  'elif',
  'fi',
  'for',
  'while',
  'until',
  'do',
  'done',
  'case',
  'esac',
  'in',
  'function',
  'select',
  'return',
  'exit',
  'local',
  'export',
  'readonly',
  'set',
  'unset',
  'shift',
  'break',
  'continue',
};

const _pythonKeywords = {
  'False',
  'None',
  'True',
  'and',
  'as',
  'assert',
  'async',
  'await',
  'break',
  'class',
  'continue',
  'def',
  'del',
  'elif',
  'else',
  'except',
  'finally',
  'for',
  'from',
  'global',
  'if',
  'import',
  'in',
  'is',
  'lambda',
  'nonlocal',
  'not',
  'or',
  'pass',
  'raise',
  'return',
  'try',
  'while',
  'with',
  'yield',
};

final RegExp _identifier = RegExp(r'[A-Za-z_][A-Za-z0-9_]*');
final RegExp _number = RegExp(r'\d[\d_]*(\.\d+)?');

/// Classifies a script line by line. The only state carried between lines is
/// an open Python triple-quoted string.
class ScriptTokenizer {
  ScriptTokenizer(this.language);

  final ScriptLanguage language;
  String? _openTripleQuote;

  List<ScriptToken> tokenizeLine(String line) {
    if (line.isEmpty) return const [];
    if (language == ScriptLanguage.plain) {
      return [ScriptToken(ScriptTokenKind.plain, line)];
    }
    final tokens = <ScriptToken>[];
    final plain = StringBuffer();
    void emit(ScriptTokenKind kind, String text) {
      if (plain.isNotEmpty) {
        tokens.add(ScriptToken(ScriptTokenKind.plain, plain.toString()));
        plain.clear();
      }
      tokens.add(ScriptToken(kind, text));
    }

    var index = 0;
    final open = _openTripleQuote;
    if (open != null) {
      final close = line.indexOf(open);
      if (close < 0) return [ScriptToken(ScriptTokenKind.string, line)];
      emit(ScriptTokenKind.string, line.substring(0, close + 3));
      _openTripleQuote = null;
      index = close + 3;
    }
    while (index < line.length) {
      final char = line[index];
      if (char == '#' && _startsComment(line, index)) {
        emit(ScriptTokenKind.comment, line.substring(index));
        index = line.length;
      } else if (char == "'" || char == '"') {
        index = _consumeString(line, index, emit);
      } else if (language == ScriptLanguage.shell && char == r'$') {
        final end = _shellVariableEnd(line, index);
        if (end > index + 1) {
          emit(ScriptTokenKind.variable, line.substring(index, end));
          index = end;
        } else {
          plain.write(char);
          index++;
        }
      } else if (_isIdentifierStart(char)) {
        final word = _identifier.matchAsPrefix(line, index)!.group(0)!;
        final keywords = language == ScriptLanguage.shell
            ? _shellKeywords
            : _pythonKeywords;
        if (keywords.contains(word)) {
          emit(ScriptTokenKind.keyword, word);
        } else {
          plain.write(word);
        }
        index += word.length;
      } else if (_isDigit(char) && !_continuesWord(line, index)) {
        final digits = _number.matchAsPrefix(line, index)!.group(0)!;
        emit(ScriptTokenKind.number, digits);
        index += digits.length;
      } else {
        plain.write(char);
        index++;
      }
    }
    if (plain.isNotEmpty) {
      tokens.add(ScriptToken(ScriptTokenKind.plain, plain.toString()));
    }
    return tokens;
  }

  bool _startsComment(String line, int index) {
    if (language == ScriptLanguage.python) return true;
    return index == 0 || ' \t;&|('.contains(line[index - 1]);
  }

  // Consumes a quoted string starting at [start] and returns the index after
  // it. A Python triple quote may stay open to the next line.
  int _consumeString(
    String line,
    int start,
    void Function(ScriptTokenKind, String) emit,
  ) {
    final quote = line[start];
    if (language == ScriptLanguage.python &&
        line.startsWith(quote * 3, start)) {
      final close = line.indexOf(quote * 3, start + 3);
      if (close < 0) {
        _openTripleQuote = quote * 3;
        emit(ScriptTokenKind.string, line.substring(start));
        return line.length;
      }
      emit(ScriptTokenKind.string, line.substring(start, close + 3));
      return close + 3;
    }
    final escapes = language == ScriptLanguage.python || quote == '"';
    var index = start + 1;
    while (index < line.length) {
      if (escapes && line[index] == '\\') {
        index += 2;
        continue;
      }
      if (line[index] == quote) {
        index++;
        break;
      }
      index++;
    }
    final end = index > line.length ? line.length : index;
    emit(ScriptTokenKind.string, line.substring(start, end));
    return end;
  }

  int _shellVariableEnd(String line, int start) {
    final next = start + 1;
    if (next >= line.length) return start;
    final char = line[next];
    if (char == '{') {
      final close = line.indexOf('}', next);
      return close < 0 ? line.length : close + 1;
    }
    if (_isIdentifierStart(char)) {
      return next + _identifier.matchAsPrefix(line, next)!.group(0)!.length;
    }
    if (_isDigit(char) || r'?@*#!$-'.contains(char)) return next + 1;
    return start;
  }

  bool _continuesWord(String line, int index) =>
      index > 0 &&
      (_isIdentifierStart(line[index - 1]) || _isDigit(line[index - 1]));
}

bool _isDigit(String char) =>
    char.codeUnitAt(0) >= 48 && char.codeUnitAt(0) <= 57;

bool _isIdentifierStart(String char) {
  final code = char.codeUnitAt(0);
  return (code >= 65 && code <= 90) ||
      (code >= 97 && code <= 122) ||
      code == 95;
}

/// Builds the coloured [TextSpan] for a whole script. Colours come from
/// [AppTokens] exclusively.
TextSpan buildScriptTextSpan(
  BuildContext context,
  String content,
  ScriptLanguage language, {
  TextStyle? style,
}) {
  final tokens = context.tokens;
  final tokenizer = ScriptTokenizer(language);
  final lines = content.split('\n');
  final children = <TextSpan>[];
  for (var i = 0; i < lines.length; i++) {
    for (final token in tokenizer.tokenizeLine(lines[i])) {
      children.add(
        TextSpan(text: token.text, style: _styleFor(token.kind, tokens)),
      );
    }
    if (i < lines.length - 1) children.add(const TextSpan(text: '\n'));
  }
  return TextSpan(style: style, children: children);
}

TextStyle? _styleFor(ScriptTokenKind kind, AppTokens tokens) {
  switch (kind) {
    case ScriptTokenKind.comment:
      return TextStyle(color: tokens.code.comment);
    case ScriptTokenKind.string:
      return TextStyle(color: tokens.code.string);
    case ScriptTokenKind.keyword:
      return TextStyle(color: tokens.code.key, fontWeight: FontWeight.w600);
    case ScriptTokenKind.number:
      return TextStyle(color: tokens.code.number);
    case ScriptTokenKind.variable:
      return TextStyle(color: tokens.code.punctuation);
    case ScriptTokenKind.plain:
      return null;
  }
}
