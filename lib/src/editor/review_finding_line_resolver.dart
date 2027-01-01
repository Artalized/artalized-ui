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

// REQ-UI-084 task-03: resolves a review finding to the YAML line it points
// at. The reviewer wire (`pipeline/artalized_pipeline/review.py`) carries no
// source line -- only `node_id` and a tree `path` -- so the client resolves
// the line itself. Kept dependency-free (no Flutter import) so it is
// unit-testable without a widget binding, and it is the single consumer
// point for the gutter marker (task-06) and the findings row's jump-to-line
// (task-07/task-10), deciding the ordering ambiguity in `path` once.

/// Resolves the 1-based line in [yamlText] that a review finding for
/// [nodeId] points at.
///
/// A non-null [nodeId] resolves to the line of that node's own mapping key
/// (`<nodeId>:`) nested under `nodes:`. A `null` [nodeId] resolves to the
/// line of the top-level `pipeline:` mapping key. An unresolvable id (or an
/// empty/unparseable document) resolves to `null`, meaning the caller
/// should render no marker.
///
/// Only a mapping-key occurrence counts: a node id that also appears inside
/// a scalar value (for example `input: ${nodes.build.output}`) or inside a
/// comment must not match.
int? resolveFindingLine({required String yamlText, required String? nodeId}) {
  final lines = yamlText.split('\n');
  if (lines.isEmpty || (lines.length == 1 && lines.first.trim().isEmpty)) {
    return null;
  }

  if (nodeId == null) {
    return _resolveTopLevelKeyLine(lines, 'pipeline');
  }

  return _resolveNestedNodeKeyLine(lines, nodeId);
}

/// Finds the 1-based line of a top-level mapping key (indentation zero),
/// ignoring occurrences inside comments or quoted scalars.
int? _resolveTopLevelKeyLine(List<String> lines, String key) {
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final indent = _indentOf(line);
    if (indent != 0) continue;
    if (_isMappingKeyLine(line, key)) return i + 1;
  }
  return null;
}

/// Finds the 1-based line of `<nodeId>:` nested somewhere under the
/// pipeline's `nodes:` mapping. That mapping sits under the top-level
/// `pipeline:` key in the canonical format, or at the top level in older
/// documents; a `nodes:` key under any other top-level key is not it. The
/// exact nesting depth under `nodes:` is not assumed -- only that the node key
/// is a genuine mapping key, indented deeper than `nodes:` itself, occurring
/// after it and before the next key at or above its indentation.
int? _resolveNestedNodeKeyLine(List<String> lines, String nodeId) {
  int? nodesLine;
  int? nodesIndent;
  var insidePipeline = false;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final indent = _indentOf(line);
    if (nodesLine == null) {
      if (indent == 0 && _isAnyMappingKeyLine(line)) {
        insidePipeline = _isMappingKeyLine(line, 'pipeline');
      }
      final isNodesKey = _isMappingKeyLine(line, 'nodes');
      final underPipeline = indent > 0 && insidePipeline;
      if (isNodesKey && (indent == 0 || underPipeline)) {
        nodesLine = i;
        nodesIndent = indent;
      }
      continue;
    }
    // A subsequent key at or above `nodes:`'s indentation ends the block.
    if (indent <= nodesIndent! && _isAnyMappingKeyLine(line)) break;
    if (indent > nodesIndent && _isMappingKeyLine(line, nodeId)) return i + 1;
  }
  return null;
}

/// Leading-space count of [line]; tabs are not YAML-valid indentation and
/// are treated as a single column each (never encountered in practice, but
/// this keeps the function total rather than throwing).
int _indentOf(String line) {
  var count = 0;
  while (count < line.length && line[count] == ' ') {
    count++;
  }
  return count;
}

/// Whether the trimmed content of [line] is exactly the mapping key [key]
/// (bare or single/double-quoted), outside of any comment.
bool _isMappingKeyLine(String line, String key) {
  final content = _stripComment(line).trimRight();
  final trimmed = content.trimLeft();
  if (trimmed.isEmpty) return false;

  final bareMatch = trimmed == '$key:' || trimmed.startsWith('$key: ');
  if (bareMatch) return true;

  final quotedForms = ["'$key':", '"$key":'];
  for (final form in quotedForms) {
    if (trimmed == form || trimmed.startsWith('$form ')) return true;
  }
  // Also accept a sequence-item mapping key, e.g. "- build:" as produced by
  // some list-of-maps node layouts.
  if (trimmed.startsWith('- ')) {
    final afterDash = trimmed.substring(2).trimLeft();
    return afterDash == '$key:' || afterDash.startsWith('$key: ');
  }
  return false;
}

/// Whether [line] contains *some* mapping key at its own indentation level
/// (used only to detect the end of the `nodes:` block), outside of any
/// comment.
bool _isAnyMappingKeyLine(String line) {
  final content = _stripComment(line).trimRight();
  final trimmed = content.trimLeft();
  if (trimmed.isEmpty) return false;
  final body = trimmed.startsWith('- ') ? trimmed.substring(2).trimLeft() : trimmed;
  return _mappingKeyPattern.hasMatch(body);
}

final RegExp _mappingKeyPattern = RegExp(
  r'''^(?:[A-Za-z0-9_.-]+|'[^']*'|"[^"]*")\s*:(\s|$)''',
);

/// Strips a `#`-to-end-of-line comment, respecting single- and
/// double-quoted scalars so a `#` inside a quoted string is not mistaken
/// for a comment marker.
String _stripComment(String line) {
  var inSingle = false;
  var inDouble = false;
  for (var i = 0; i < line.length; i++) {
    final char = line[i];
    if (char == "'" && !inDouble) {
      inSingle = !inSingle;
    } else if (char == '"' && !inSingle) {
      inDouble = !inDouble;
    } else if (char == '#' && !inSingle && !inDouble) {
      return line.substring(0, i);
    }
  }
  return line;
}
