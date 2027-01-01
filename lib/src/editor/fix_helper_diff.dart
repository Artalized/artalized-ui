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

// REQ-UI-104: diff lines for the helper panel. [parseUnifiedDiff] renders the
// pipeline's own proposal diff; [lineDiff] backs the live preview while the
// user edits the proposed content.

enum DiffLineKind { added, removed, context, hunk }

class DiffLine {
  const DiffLine(this.kind, this.text);

  final DiffLineKind kind;
  final String text;

  @override
  bool operator ==(Object other) =>
      other is DiffLine && other.kind == kind && other.text == text;

  @override
  int get hashCode => Object.hash(kind, text);

  @override
  String toString() => '${kind.name}:$text';
}

/// Classifies each line of a unified diff; file headers (`---`, `+++`) are
/// dropped.
List<DiffLine> parseUnifiedDiff(String diff) {
  final lines = <DiffLine>[];
  var inHunk = false;
  for (final raw in diff.split('\n')) {
    if (raw.isEmpty) continue;
    // Only the lines before the first hunk are file headers: inside one,
    // `--- x` is the removal of a line that reads `-- x`.
    if (!inHunk && (raw.startsWith('+++') || raw.startsWith('---'))) continue;
    if (raw.startsWith('@@')) {
      inHunk = true;
      lines.add(DiffLine(DiffLineKind.hunk, raw));
    } else if (raw.startsWith('+')) {
      lines.add(DiffLine(DiffLineKind.added, raw.substring(1)));
    } else if (raw.startsWith('-')) {
      lines.add(DiffLine(DiffLineKind.removed, raw.substring(1)));
    } else {
      lines.add(DiffLine(
          DiffLineKind.context, raw.startsWith(' ') ? raw.substring(1) : raw));
    }
  }
  return lines;
}

/// Line-level diff of [before] to [after] by longest common subsequence,
/// context lines included. Quadratic in line count, which is fine for a
/// pipeline or mapping file.
List<DiffLine> lineDiff(String before, String after) {
  final a = before.isEmpty ? <String>[] : before.split('\n');
  final b = after.isEmpty ? <String>[] : after.split('\n');
  final table = List.generate(a.length + 1, (_) => List.filled(b.length + 1, 0));
  for (var i = a.length - 1; i >= 0; i--) {
    for (var j = b.length - 1; j >= 0; j--) {
      table[i][j] = a[i] == b[j]
          ? table[i + 1][j + 1] + 1
          : (table[i + 1][j] >= table[i][j + 1]
              ? table[i + 1][j]
              : table[i][j + 1]);
    }
  }
  final result = <DiffLine>[];
  var i = 0;
  var j = 0;
  while (i < a.length && j < b.length) {
    if (a[i] == b[j]) {
      result.add(DiffLine(DiffLineKind.context, a[i]));
      i++;
      j++;
    } else if (table[i + 1][j] >= table[i][j + 1]) {
      result.add(DiffLine(DiffLineKind.removed, a[i++]));
    } else {
      result.add(DiffLine(DiffLineKind.added, b[j++]));
    }
  }
  while (i < a.length) {
    result.add(DiffLine(DiffLineKind.removed, a[i++]));
  }
  while (j < b.length) {
    result.add(DiffLine(DiffLineKind.added, b[j++]));
  }
  return result;
}
