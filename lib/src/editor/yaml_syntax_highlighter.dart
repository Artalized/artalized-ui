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

// REQ-UI-084 task-02: a dependency-free YAML tokenizer plus a
// [TextEditingController] override that renders its spans. The spec's
// recorded default forbids adding a highlighting package (`flutter_highlight`,
// `re_editor`, `flutter_code_editor`) -- `buildTextSpan` is both additive and
// free.

/// The lexical class a run of YAML source belongs to, for colouring
/// purposes only -- this is presentation, not a parser.
enum YamlTokenKind {
  plain,
  comment,
  key,
  quotedString,
  blockScalarMarker,
  sequenceDash,
  anchorOrAlias,
}

/// One classified run of text within a single line.
@immutable
class YamlToken {
  const YamlToken(this.kind, this.text);

  final YamlTokenKind kind;
  final String text;
}

/// Tokenizes a single YAML line for syntax-highlighting purposes.
///
/// This is a presentation-only, line-local classifier (it does not track
/// multi-line block scalars or flow-collection nesting): it exists to colour
/// text, not to validate or parse the document -- [PipelineYamlEditorWidget]
/// still uses `package:yaml` for real validation. It classifies, in order
/// per line: a `#`-to-end-of-line comment (unless inside a quoted scalar), a
/// leading mapping key (bare or quoted, `key:` at the start of the trimmed
/// line), quoted strings (single or double), block-scalar markers (`|`/`>`
/// with `+`/`-`/digit modifiers) and sequence dashes at the start of the
/// trimmed line, anchors (`&name`) and aliases (`*name`), and plain scalars
/// for everything else.
List<YamlToken> tokenizeYamlLine(String line) {
  if (line.isEmpty) return const [];

  final tokens = <YamlToken>[];
  var i = 0;
  final n = line.length;

  // Leading whitespace stays plain.
  final indentEnd = _indentEnd(line);
  if (indentEnd > 0) {
    tokens.add(YamlToken(YamlTokenKind.plain, line.substring(0, indentEnd)));
    i = indentEnd;
  }

  // Sequence dash: "- " (or a bare trailing "-") at the start of content.
  if (i < n && line[i] == '-' && (i + 1 >= n || line[i + 1] == ' ')) {
    final end = i + 1 < n ? i + 2 : i + 1;
    tokens.add(YamlToken(YamlTokenKind.sequenceDash, line.substring(i, end)));
    i = end;
    final nextIndent = _indentEnd(line, from: i);
    if (nextIndent > i) {
      tokens.add(YamlToken(YamlTokenKind.plain, line.substring(i, nextIndent)));
      i = nextIndent;
    }
  }

  // Mapping key at the (possibly post-dash) start of content: bare or
  // quoted, followed by ':' then end-of-line or a space.
  final keyMatch = _leadingKeyPattern.matchAsPrefix(line, i);
  if (keyMatch != null) {
    tokens.add(YamlToken(YamlTokenKind.key, keyMatch.group(0)!));
    i = keyMatch.end;
  }

  while (i < n) {
    final char = line[i];

    if (char == '#') {
      tokens.add(YamlToken(YamlTokenKind.comment, line.substring(i)));
      break;
    }

    if (char == "'" || char == '"') {
      final end = _quotedStringEnd(line, i, char);
      tokens.add(YamlToken(YamlTokenKind.quotedString, line.substring(i, end)));
      i = end;
      continue;
    }

    if ((char == '|' || char == '>') &&
        _isBlockScalarStart(line, i)) {
      final end = _blockScalarMarkerEnd(line, i);
      tokens.add(
          YamlToken(YamlTokenKind.blockScalarMarker, line.substring(i, end)));
      i = end;
      continue;
    }

    if ((char == '&' || char == '*') && _isAnchorOrAliasStart(line, i)) {
      final end = _wordEnd(line, i + 1);
      tokens.add(
          YamlToken(YamlTokenKind.anchorOrAlias, line.substring(i, end)));
      i = end;
      continue;
    }

    // Accumulate a run of plain scalar text up to the next special marker.
    final start = i;
    while (i < n) {
      final c = line[i];
      if (c == '#' || c == "'" || c == '"') break;
      if ((c == '|' || c == '>') && _isBlockScalarStart(line, i)) break;
      if ((c == '&' || c == '*') && _isAnchorOrAliasStart(line, i)) break;
      i++;
    }
    if (i > start) {
      tokens.add(YamlToken(YamlTokenKind.plain, line.substring(start, i)));
    } else {
      // Guard against a zero-width loop (should be unreachable given the
      // branches above already consume at least one character).
      tokens.add(YamlToken(YamlTokenKind.plain, line.substring(i, i + 1)));
      i++;
    }
  }

  return tokens;
}

int _indentEnd(String line, {int from = 0}) {
  var i = from;
  while (i < line.length && line[i] == ' ') {
    i++;
  }
  return i;
}

// REQ-UI-101 task-07: no leading `^` -- this pattern is only ever matched
// via `matchAsPrefix(line, i)` at a non-zero `i` (past the indent, or past
// a sequence dash), and Dart's `^` anchors to the start of the whole
// *string* rather than to the `matchAsPrefix` start offset. With the
// anchor present, every indented mapping key (i.e. every key except a
// top-level, zero-indent one) silently fell through to `YamlTokenKind.plain`
// instead of `key` -- undetected until this task's live integration test
// asserted a mapping key's rendered colour against `tokens.code.key`.
final RegExp _leadingKeyPattern = RegExp(
  r'''(?:[A-Za-z0-9_.-]+|'[^']*'|"[^"]*")\s*:(?=\s|$)''',
);

int _quotedStringEnd(String line, int start, String quote) {
  var i = start + 1;
  while (i < line.length) {
    if (line[i] == quote) {
      // A doubled quote character is an escaped quote inside the scalar
      // (YAML's own escaping rule for both quote styles).
      if (i + 1 < line.length && line[i + 1] == quote) {
        i += 2;
        continue;
      }
      return i + 1;
    }
    i++;
  }
  return line.length;
}

bool _isBlockScalarStart(String line, int i) {
  // Only a block-scalar marker in "value position": start of content, or
  // immediately after a mapping-key colon / sequence dash and whitespace.
  final before = line.substring(0, i).trimRight();
  return before.isEmpty || before.endsWith(':') || before.endsWith('-');
}

int _blockScalarMarkerEnd(String line, int i) {
  var j = i + 1;
  while (j < line.length && (line[j] == '+' || line[j] == '-' ||
      (line[j].codeUnitAt(0) >= 48 && line[j].codeUnitAt(0) <= 57))) {
    j++;
  }
  return j;
}

bool _isAnchorOrAliasStart(String line, int i) {
  final before = line.substring(0, i).trimRight();
  return before.isEmpty || before.endsWith(':') || before.endsWith('-') ||
      before.endsWith(' ');
}

int _wordEnd(String line, int start) {
  var i = start;
  while (i < line.length && line[i] != ' ' && line[i] != '#') {
    i++;
  }
  return i;
}

/// A [TextEditingController] rendering [tokenizeYamlLine] spans instead of a
/// single flat style, so the YAML editor gets syntax highlighting with no
/// external package. Colours come from [AppTokens] exclusively -- never a
/// raw literal -- with a plain fallback for any token type without one.
class YamlHighlightingController extends TextEditingController {
  YamlHighlightingController({super.text});

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final tokens = context.tokens;
    final lines = text.split('\n');
    final children = <TextSpan>[];
    for (var i = 0; i < lines.length; i++) {
      for (final token in tokenizeYamlLine(lines[i])) {
        children.add(TextSpan(
          text: token.text,
          style: style?.merge(_styleFor(token.kind, tokens)) ??
              _styleFor(token.kind, tokens),
        ));
      }
      if (i < lines.length - 1) {
        children.add(TextSpan(text: '\n', style: style));
      }
    }
    return TextSpan(style: style, children: children);
  }

  TextStyle? _styleFor(YamlTokenKind kind, AppTokens tokens) {
    switch (kind) {
      case YamlTokenKind.comment:
        return TextStyle(color: tokens.code.comment);
      case YamlTokenKind.key:
        return TextStyle(color: tokens.code.key, fontWeight: FontWeight.w600);
      case YamlTokenKind.quotedString:
        return TextStyle(color: tokens.code.string);
      case YamlTokenKind.blockScalarMarker:
        return TextStyle(color: tokens.code.punctuation);
      case YamlTokenKind.sequenceDash:
        return TextStyle(color: tokens.code.punctuation);
      case YamlTokenKind.anchorOrAlias:
        return TextStyle(color: tokens.code.number);
      case YamlTokenKind.plain:
        return null;
    }
  }
}
