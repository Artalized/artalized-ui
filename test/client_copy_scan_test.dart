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

// REQ-UI-098 AC-001 says "enforced by a test": this scan is that
// enforcement, over `ui/lib/src` source text with `dart:io` -- the same
// shape `ui/test/design_token_scan_test.dart` already establishes for a
// different negative property over this directory.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Directories exempt from the raw-engine-status-token and node-kind-token
/// checks: model classes that legitimately carry the wire value, the copy
/// module itself, the status/kind palette (keyed by the same raw strings for
/// colour lookup), API service wire boundaries, the running-pipelines
/// controller's own status comparisons, the YAML editor/parser (which reads
/// and writes the engine's literal `type:` values, not rendered prose), and
/// the demo module's wire fixtures.
const List<String> _exemptDirectories = [
  'lib/src/models',
  'lib/src/copy',
  'lib/src/demo',
];

const List<String> _exemptFiles = [
  'lib/src/theme/status_palette.dart',
  'lib/src/running/running_pipelines_controller.dart',
  'lib/src/editor/pipeline_yaml_parser.dart',
  // Reads/writes the engine's literal node-type enum for YAML validation
  // and serialization, not rendered prose.
  'lib/src/editor/pipeline_yaml_editor_widget.dart',
];

/// `.toUpperCase()` is allowed only where it renders a section header
/// (`SectionHeader` itself), performs case-insensitive matching
/// (`fuzzy_match.dart`), lives in the copy module, or capitalizes a single
/// character / a string's first letter for grammar rather than shouting a
/// whole word -- `app_shortcuts.dart` upper-cases a single keyboard-shortcut
/// glyph, `editor_pipeline.dart` capitalizes just the first character of a
/// validation message.
const List<String> _toUpperCaseExemptFiles = [
  'lib/src/widgets/section_header.dart',
  'lib/src/shortcuts/fuzzy_match.dart',
  'lib/src/shortcuts/app_shortcuts.dart',
  'lib/src/models/editor_pipeline.dart',
];

final RegExp _engineStatusToken =
    RegExp(r"'(?:[^']*\b(?:hitl_needed|fan_out|script_with_context)\b[^']*)'");
final RegExp _rawStatusInterpolation = RegExp(r'\$\{[^}]*\.status\}');
final RegExp _rawStateNameText = RegExp(r'\.state\.name');
final RegExp _nameToUpperCase = RegExp(r'\.name\.toUpperCase\(\)');
final RegExp _dagInString = RegExp(r"'[^']*\bDAG\b[^']*'|" r'"[^"]*\bDAG\b[^"]*"');
final RegExp _toUpperCaseCall = RegExp(r'\.toUpperCase\(\)');
// Requires a letter directly before `(s)` (e.g. `time(s)`, `node(s)`) so a
// one-letter lambda parameter like `.where((s) => ...)` -- preceded by `(`,
// not a letter -- is never mistaken for the plural hack.
final RegExp _pluralHack = RegExp(r'[A-Za-z]\(s\)');
final RegExp _interactiveTrueString = RegExp(r"'interactive:\s*true'");
final RegExp _boolTernaryString = RegExp(r"""\?\s*'true'\s*:\s*'false'""");
final RegExp _threadsAndRunNotes = RegExp(r'Threads & Run Notes');

bool _underAny(String relativePath, List<String> dirs) =>
    dirs.any((dir) => relativePath.startsWith('$dir/'));

String _stripLineComment(String line) {
  final index = line.indexOf('//');
  return index == -1 ? line : line.substring(0, index);
}

void main() {
  late Directory srcDir;
  late List<File> dartFiles;

  setUpAll(() {
    srcDir = Directory('lib/src');
    expect(
      srcDir.existsSync(),
      isTrue,
      reason: 'lib/src must be reachable from the test working directory; '
          'flutter test is expected to run with ui/ as cwd',
    );
    dartFiles = srcDir
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();
  });

  test('scans at least one file (the scan itself is not vacuous)', () {
    expect(dartFiles, isNotEmpty);
  });

  /// Runs [check] over every non-comment line of every non-exempt file and
  /// asserts no offenders, formatted with file:line for a useful failure.
  void expectNoOffenders({
    required String description,
    required bool Function(String code) check,
    List<String> exemptDirs = _exemptDirectories,
    List<String> exemptFiles = const [],
  }) {
    final offenders = <String>[];
    for (final entity in dartFiles) {
      final relativePath = entity.path
          .replaceFirst(RegExp(r'^\.[/\\]'), '')
          .replaceAll('\\', '/');
      if (_underAny(relativePath, exemptDirs) || exemptFiles.contains(relativePath)) {
        continue;
      }
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final code = _stripLineComment(lines[i]);
        if (check(code)) {
          offenders.add('$relativePath:${i + 1}: ${lines[i].trim()}');
        }
      }
    }
    expect(
      offenders,
      isEmpty,
      reason: 'AC "$description" -- found ${offenders.length} offending '
          'line(s):\n${offenders.join('\n')}',
    );
  }

  group('AC-001/AC-002: no raw engine status/kind token outside the shared '
      'copy module', () {
    test('no hitl_needed / fan_out / script_with_context string literal', () {
      expectNoOffenders(
        description: 'no raw engine status token in a string literal',
        check: (code) => _engineStatusToken.hasMatch(code),
        exemptFiles: _exemptFiles,
      );
    });

    test(r'no ${x.status} / .state.name / .name.toUpperCase() rendering', () {
      expectNoOffenders(
        description: 'no raw status/state/kind enum text rendered directly',
        check: (code) =>
            _rawStatusInterpolation.hasMatch(code) ||
            _rawStateNameText.hasMatch(code) ||
            _nameToUpperCase.hasMatch(code),
        exemptFiles: _exemptFiles,
      );
    });
  });

  group("AC-002: 'pipeline' not 'DAG'", () {
    test("no 'DAG' inside a string literal", () {
      expectNoOffenders(
        description: "no 'DAG' inside a string literal",
        check: (code) => _dagInString.hasMatch(code),
      );
    });
  });

  group('AC-003: sentence case, uppercase only via SectionHeader', () {
    test('.toUpperCase() appears only in the allowed files', () {
      expectNoOffenders(
        description: '.toUpperCase() restricted to SectionHeader / '
            'fuzzy_match / copy / single-character capitalization',
        check: (code) => _toUpperCaseCall.hasMatch(code),
        exemptDirs: const ['lib/src/copy'],
        exemptFiles: _toUpperCaseExemptFiles,
      );
    });
  });

  group('AC-004: correct singular/plural, one punctuation rule', () {
    test("no '(s)' plural hack", () {
      expectNoOffenders(
        description: "no '(s)' plural hack",
        check: (code) => _pluralHack.hasMatch(code),
      );
    });

    test("no hand-rolled 'interactive: true' / bool-ternary rendered text", () {
      expectNoOffenders(
        description: 'booleans render through yesNo(), never a hand-rolled '
            "'interactive: true' or true/false ternary string",
        check: (code) =>
            _interactiveTrueString.hasMatch(code) ||
            _boolTernaryString.hasMatch(code),
        exemptFiles: const [
          // AC-004 targets rendered booleans; this file's ternary produces
          // the literal string value a form field POSTs to the server, not
          // screen text.
          'lib/src/screens/pipeline_launcher_screen.dart',
        ],
      );
    });
  });

  group('AC-003: one threads-surface name', () {
    test("no 'Threads & Run Notes'", () {
      expectNoOffenders(
        description: "no 'Threads & Run Notes'",
        check: (code) => _threadsAndRunNotes.hasMatch(code),
      );
    });
  });
}
