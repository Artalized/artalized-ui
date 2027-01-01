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

// REQ-UI-089 AC-004: "one shared formatter" is a negative property over a
// directory -- no widget test can express it -- so this scans source text
// with `dart:io`, the same shape `design_token_scan_test.dart` already
// establishes for the equivalent AC-001 colour-literal property. Guards
// against a *new* private relative-time helper reappearing as screens are
// added, not just the three duplicates this requirement's planning pass
// found up front.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The one file allowed to define the `'...s/m/h/d ago'` bucketing and a
/// `_formatStartedAt`-shaped private helper -- widening this list is a
/// visible diff a reviewer must approve, not a silent one-line matcher edit.
const String _exemptFile = 'lib/src/widgets/relative_time.dart';

// Matches the bucket-suffix literals the three original duplicates (and the
// fourth this task found) all shared: `'${n}s ago'`, `'${n}m ago'`, etc.
// A plain substring check rather than a quote-anchored regex, because the
// suffix sits mid-string after an interpolated expression, not immediately
// after the opening quote.
final RegExp _agoLiteral = RegExp(r'[smhd] ago');
final RegExp _privateFormatter = RegExp(r'\b_formatStartedAt\b');

bool _isExempt(String relativePath) => relativePath == _exemptFile;

/// Strips a trailing `//` line comment before matching -- the same
/// first-`//`-wins simplification `design_token_scan_test.dart` uses, safe
/// here for the same reason: nothing in this codebase pairs a `//` inside a
/// string with an "ago" match on the same line.
String _stripLineComment(String line) {
  final index = line.indexOf('//');
  return index == -1 ? line : line.substring(0, index);
}

void main() {
  group("AC-004: no private 'ago' formatter outside relative_time.dart", () {
    late Directory srcDir;

    setUpAll(() {
      srcDir = Directory('lib/src');
      expect(
        srcDir.existsSync(),
        isTrue,
        reason:
            'lib/src must be reachable from the test working directory; '
            'flutter test is expected to run with ui/ as cwd',
      );
    });

    test('scans at least one file (the scan itself is not vacuous)', () {
      final files = srcDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList();
      expect(files, isNotEmpty);
    });

    test(
        'no relative-time bucketing literal and no _formatStartedAt helper '
        'remains outside widgets/relative_time.dart', () {
      final offenders = <String>[];

      for (final entity in srcDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) {
          continue;
        }
        final relativePath = entity.path
            .replaceFirst(RegExp(r'^\.[/\\]'), '')
            .replaceAll('\\', '/');
        if (_isExempt(relativePath)) {
          continue;
        }

        final lines = entity.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final code = _stripLineComment(lines[i]);
          if (_agoLiteral.hasMatch(code) || _privateFormatter.hasMatch(code)) {
            offenders.add('$relativePath:${i + 1}: ${lines[i].trim()}');
          }
        }
      }

      expect(
        offenders,
        isEmpty,
        reason: 'AC-004: every relative timestamp must come from '
            'formatRelativeTime / formatRelativeTimeIso / RelativeTimestamp '
            'in ui/lib/src/widgets/relative_time.dart -- found '
            '${offenders.length} offending line(s):\n${offenders.join('\n')}',
      );
    });
  });
}
