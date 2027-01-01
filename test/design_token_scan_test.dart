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

// REQ-UI-081 AC-001: a single token module defines colour, spacing, radius,
// type scale and elevation, and no Material colour constant or literal hex
// colour remains anywhere else under `ui/lib/src`. The AC is a negative
// property over a directory, so this test reads source text with `dart:io`
// (the same on-disk-source-reading shape `emoji_font_subset_test.dart`
// already establishes for this package) rather than pumping widgets.
//
// REQ-UI-101 extends this scan (task-07) to enforce the house-style rules
// AC-004 (no hard-coded font family / monospace literal), AC-005 (no literal
// font size / padding / radius, and one icon variant per concept) and AC-003
// (accent colour used only with a stated reason) with the same directory-scan
// shape.

import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The one directory allowed to define `Colors.*` / literal hex colours --
/// widening this list is a visible diff a reviewer must approve, not a
/// silent one-line edit inside a matcher.
const List<String> _exemptDirectories = ['lib/src/theme'];

final RegExp _materialColorConstant = RegExp(r'\bColors\.');
final RegExp _literalHexColor = RegExp(r'\bColor\(\s*0x');
final RegExp _fromArgbColor = RegExp(r'\bColor\.fromARGB\(');

final RegExp _fontFamilyLiteral = RegExp(r'\bfontFamily\s*:');
final RegExp _monospaceLiteral = RegExp("'monospace'|\"monospace\"");
final RegExp _fontSizeLiteral = RegExp(r'\bfontSize\s*:\s*\d');
final RegExp _paddingLiteral = RegExp(
  r'\bEdgeInsets\.(all|symmetric|only|fromLTRB)\([^)]*\b[1-9]\d*(\.\d+)?\b',
  dotAll: true,
);
final RegExp _radiusLiteral = RegExp(
  r'\b(BorderRadius\.circular|Radius\.circular)\(\s*\d',
);
final RegExp _accentUsage = RegExp(
  r'colorScheme\.primary\b|scheme\.primary\b|colors\.accent\b|colors\.accentText\b',
);
final RegExp _iconReference = RegExp(r'\bIcons\.([a-z0-9_]+)');
final RegExp _iconVariantSuffix = RegExp(r'_(outlined|outline|rounded|sharp)$');
final RegExp _accentReasonComment = RegExp(r'//\s*accent:');

bool _isExempt(String relativePath) =>
    _exemptDirectories.any((dir) => relativePath.startsWith('$dir/'));

/// Strips a trailing `//` line comment (and everything after it) before
/// matching, so a comment that merely *mentions* a token in prose -- e.g.
/// documenting what a call site used to hard-code before this migration --
/// is not flagged as a live offender. This is a plain first-`//`-wins strip
/// (no string-literal awareness); nothing in this codebase pairs a `//`
/// inside a string with a token-literal match on the same line, so the
/// simplification is safe in practice.
String _stripLineComment(String line) {
  final index = line.indexOf('//');
  return index == -1 ? line : line.substring(0, index);
}

/// One `lib/src`-relative, forward-slash-normalized dart file with its raw
/// (unstripped) lines -- shared by every scan below so each one reads the
/// directory tree exactly once per test run.
class _SourceFile {
  _SourceFile(this.relativePath, this.lines);

  final String relativePath;
  final List<String> lines;
}

List<_SourceFile> _readSourceFiles(Directory srcDir) {
  final files = <_SourceFile>[];
  for (final entity in srcDir.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) {
      continue;
    }
    final relativePath =
        entity.path.replaceFirst(RegExp(r'^\.[/\\]'), '').replaceAll('\\', '/');
    files.add(_SourceFile(relativePath, entity.readAsLinesSync()));
  }
  return files;
}

/// Scans every non-exempt file's comment-stripped lines for [pattern],
/// returning `path:line: text` for each match. This is the reusable shape
/// the AC-001 colour scan already used inline; every scan group below
/// (including AC-001's own) now goes through this one helper instead of
/// duplicating the loop.
List<String> _scan(
  List<_SourceFile> files,
  RegExp pattern, {
  bool includeExempt = false,
}) {
  final offenders = <String>[];
  for (final file in files) {
    if (!includeExempt && _isExempt(file.relativePath)) {
      continue;
    }
    for (var i = 0; i < file.lines.length; i++) {
      final code = _stripLineComment(file.lines[i]);
      if (pattern.hasMatch(code)) {
        offenders.add('${file.relativePath}:${i + 1}: ${file.lines[i].trim()}');
      }
    }
  }
  return offenders;
}

/// AC-003: an accent-colour usage line must carry `// accent: <reason>` on
/// the same raw line or the raw line directly above it. The reason comment
/// itself is looked up in the *raw* lines (not comment-stripped, since the
/// reason IS the comment).
List<String> _scanAccentWithoutReason(List<_SourceFile> files) {
  final offenders = <String>[];
  for (final file in files) {
    if (_isExempt(file.relativePath)) {
      continue;
    }
    for (var i = 0; i < file.lines.length; i++) {
      final code = _stripLineComment(file.lines[i]);
      if (!_accentUsage.hasMatch(code)) {
        continue;
      }
      final sameLine = _accentReasonComment.hasMatch(file.lines[i]);
      final lineAbove = i > 0 && _accentReasonComment.hasMatch(file.lines[i - 1]);
      if (!sameLine && !lineAbove) {
        offenders.add('${file.relativePath}:${i + 1}: ${file.lines[i].trim()}');
      }
    }
  }
  return offenders;
}

/// AC-005: literal `EdgeInsets.*(...)` padding, joined-call-aware. An
/// `EdgeInsets.symmetric(` call whose numeric arguments wrap onto a
/// following line escapes a purely line-by-line [_scan] (bug-001), so this
/// scan matches against each file's full comment-stripped text (spanning
/// newlines via `dotAll`) rather than one line at a time, then maps each
/// match's offset back to a 1-based line number for reporting.
List<String> _scanPaddingLiteral(List<_SourceFile> files) {
  final offenders = <String>[];
  for (final file in files) {
    if (_isExempt(file.relativePath)) {
      continue;
    }
    final strippedLines = file.lines.map(_stripLineComment).toList();
    final joined = strippedLines.join('\n');
    for (final match in _paddingLiteral.allMatches(joined)) {
      final lineIndex = joined.substring(0, match.start).split('\n').length - 1;
      offenders.add(
        '${file.relativePath}:${lineIndex + 1}: ${file.lines[lineIndex].trim()}',
      );
    }
  }
  return offenders;
}

/// AC-005: exactly one icon variant per base concept across all of
/// `lib/src` (theme included -- `AppIcons` itself must not define two
/// variants of the same base either).
Map<String, Set<String>> _iconVariantsByBase(List<_SourceFile> files) {
  final groups = <String, Set<String>>{};
  for (final file in files) {
    for (final line in file.lines) {
      final code = _stripLineComment(line);
      for (final match in _iconReference.allMatches(code)) {
        final name = match.group(1)!;
        final base = name.replaceFirst(_iconVariantSuffix, '');
        groups.putIfAbsent(base, () => {}).add(name);
      }
    }
  }
  return groups;
}

void main() {
  late Directory srcDir;
  late List<_SourceFile> files;

  setUpAll(() {
    // flutter test runs with the package root (ui/) as the working
    // directory, so this resolves directly -- guarded explicitly so a cwd
    // change fails loudly instead of vacuously passing on an empty scan.
    srcDir = Directory('lib/src');
    expect(
      srcDir.existsSync(),
      isTrue,
      reason:
          'lib/src must be reachable from the test working directory; '
          'flutter test is expected to run with ui/ as cwd',
    );
    files = _readSourceFiles(srcDir);
  });

  group('AC-001: no colour literal outside ui/lib/src/theme/', () {
    test('scans at least one file (the scan itself is not vacuous)', () {
      expect(files, isNotEmpty);
    });

    test('no Colors.<name>, Color(0x...) or Color.fromARGB(...) outside '
        'the theme module', () {
      final offenders = [
        ..._scan(files, _materialColorConstant),
        ..._scan(files, _literalHexColor),
        ..._scan(files, _fromArgbColor),
      ];

      expect(
        offenders,
        isEmpty,
        reason: 'AC-001: every colour must come from AppTokens / '
            'AppColorRamp / StatusPalette / NodeKindPalette in '
            'ui/lib/src/theme/ -- found ${offenders.length} offending '
            'line(s):\n${offenders.join('\n')}',
      );
    });
  });

  group('AC-004: no hard-coded font family outside ui/lib/src/theme/', () {
    test('no fontFamily: literal outside the theme module', () {
      final offenders = _scan(files, _fontFamilyLiteral);
      expect(
        offenders,
        isEmpty,
        reason: 'AC-004: every font family must come from AppTypeScale / '
            'AppBrandScale in ui/lib/src/theme/ -- found '
            '${offenders.length} offending line(s):\n${offenders.join('\n')}',
      );
    });

    test("no 'monospace' string literal anywhere, including inside the "
        'theme module (belt and braces: the theme module itself must name '
        'the real font family)', () {
      final offenders = _scan(files, _monospaceLiteral, includeExempt: true);
      expect(
        offenders,
        isEmpty,
        reason: "AC-004: 'monospace' is never a real font family name -- "
            'use AppTypeScale.identifier / AppTypeScale.code, which name '
            "'JetBrains Mono' -- found ${offenders.length} offending "
            'line(s):\n${offenders.join('\n')}',
      );
    });
  });

  group('AC-005: no literal size/shape value outside ui/lib/src/theme/', () {
    test('no literal fontSize: outside the theme module', () {
      final offenders = _scan(files, _fontSizeLiteral);
      expect(
        offenders,
        isEmpty,
        reason: 'AC-005: every font size must come from AppTypeScale -- '
            'found ${offenders.length} offending line(s):\n'
            '${offenders.join('\n')}',
      );
    });

    test('no literal EdgeInsets padding outside the theme module', () {
      final offenders = _scanPaddingLiteral(files);
      expect(
        offenders,
        isEmpty,
        reason: 'AC-005: every padding value must come from AppSpacing -- '
            'found ${offenders.length} offending line(s):\n'
            '${offenders.join('\n')}',
      );
    });

    test('no literal BorderRadius.circular / Radius.circular outside the '
        'theme module', () {
      final offenders = _scan(files, _radiusLiteral);
      expect(
        offenders,
        isEmpty,
        reason: 'AC-005: every radius value must come from AppRadius -- '
            'found ${offenders.length} offending line(s):\n'
            '${offenders.join('\n')}',
      );
    });

    test('exactly one icon variant per concept across ui/lib/src', () {
      final groups = _iconVariantsByBase(files);
      final conflicts = groups.entries.where((e) => e.value.length > 1).toList();
      expect(
        conflicts,
        isEmpty,
        reason: 'AC-005: the same concept must render with the same '
            'Material Symbols variant everywhere -- found '
            '${conflicts.length} conflicting base icon(s):\n'
            '${conflicts.map((e) => '${e.key}: ${e.value}').join('\n')}',
      );
    });
  });

  group('AC-003: accent colour is used only with a stated reason', () {
    test('every accent / primary colour usage outside the theme module '
        'carries a `// accent:` reason on the same line or the line '
        'directly above', () {
      final offenders = _scanAccentWithoutReason(files);
      expect(
        offenders,
        isEmpty,
        reason: 'AC-003: an accent colour must be a deliberate, reasoned '
            'choice, not a leak -- found ${offenders.length} unreasoned '
            'usage(s):\n${offenders.join('\n')}',
      );
    });
  });

  group('Regex fixtures: each new scan matches its bad sample and not its '
      'good form (the scans above are not vacuous)', () {
    test('fontFamily literal', () {
      expect(
        _fontFamilyLiteral.hasMatch("style: TextStyle(fontFamily: 'monospace')"),
        isTrue,
      );
      expect(
        _fontFamilyLiteral.hasMatch('style: AppTypeScale.identifier'),
        isFalse,
      );
    });

    test('monospace literal', () {
      expect(_monospaceLiteral.hasMatch("fontFamily: 'monospace'"), isTrue);
      expect(_monospaceLiteral.hasMatch("fontFamily: 'JetBrains Mono'"), isFalse);
    });

    test('fontSize literal', () {
      expect(_fontSizeLiteral.hasMatch('fontSize: 12'), isTrue);
      expect(_fontSizeLiteral.hasMatch('fontSize: AppTypeScale.body.fontSize'), isFalse);
    });

    test('padding literal', () {
      expect(_paddingLiteral.hasMatch('padding: const EdgeInsets.all(6)'), isTrue);
      expect(
        _paddingLiteral.hasMatch('padding: const EdgeInsets.all(AppSpacing.xs)'),
        isFalse,
      );
      expect(
        _paddingLiteral.hasMatch('padding: const EdgeInsets.all(AppSpacing.xxl)'),
        isFalse,
      );
    });

    test('padding literal wrapped across lines (bug-001 regression)', () {
      expect(
        _paddingLiteral.hasMatch(
          'contentPadding: const EdgeInsets.symmetric(\n'
          '  horizontal: 12, vertical: 10),',
        ),
        isTrue,
      );
      expect(
        _paddingLiteral.hasMatch(
          'contentPadding: const EdgeInsets.symmetric(\n'
          '  horizontal: AppSpacing.md,\n'
          '  vertical: AppSpacing.sm,\n'
          '),',
        ),
        isFalse,
      );
    });

    test('radius literal', () {
      expect(_radiusLiteral.hasMatch('BorderRadius.circular(8)'), isTrue);
      expect(
        _radiusLiteral.hasMatch('BorderRadius.circular(AppRadius.card)'),
        isFalse,
      );
    });

    test('accent usage', () {
      expect(_accentUsage.hasMatch('color: tokens.colors.accent'), isTrue);
      expect(_accentUsage.hasMatch('color: tokens.colors.chrome'), isFalse);
    });
  });

  group('AC-001/AC-004/AC-005: the token module actually defines colour, '
      'spacing, radius, type scale and elevation (the positive half)', () {
    test('AppTokens.dark and AppTokens.light expose non-null colors/status/'
        'kind/code', () {
      for (final tokens in [AppTokens.dark, AppTokens.light]) {
        expect(tokens.colors, isNotNull);
        expect(tokens.status, isNotNull);
        expect(tokens.kind, isNotNull);
        expect(tokens.code, isNotNull);
      }
    });

    test('AppSpacing exposes its documented members', () {
      expect(AppSpacing.xxs, isA<double>());
      expect(AppSpacing.xs, isA<double>());
      expect(AppSpacing.sm, isA<double>());
      expect(AppSpacing.md, isA<double>());
      expect(AppSpacing.lg, isA<double>());
      expect(AppSpacing.xl, isA<double>());
      expect(AppSpacing.xxl, isA<double>());
      expect(AppSpacing.commandPaletteTopInset, isA<double>());
      expect(AppSpacing.railWidth, isA<double>());
      expect(AppSpacing.sidebarWidth, isA<double>());
      expect(AppSpacing.tabBarHeight, isA<double>());
      expect(AppSpacing.toolbarHeight, isA<double>());
      expect(AppSpacing.listRowHeightDesktop, isA<double>());
      expect(AppSpacing.listRowHeightPhone, isA<double>());
      expect(AppSpacing.controlHeightDesktop, isA<double>());
      expect(AppSpacing.controlHeightPhone, isA<double>());
      expect(AppSpacing.statusBarHeight, isA<double>());
    });

    test('AppRadius exposes its documented members', () {
      expect(AppRadius.badge, isA<double>());
      expect(AppRadius.badgeRadius, isA<BorderRadius>());
      expect(AppRadius.control, isA<double>());
      expect(AppRadius.card, isA<double>());
      expect(AppRadius.phoneCard, isA<double>());
      expect(AppRadius.controlRadius, isA<BorderRadius>());
      expect(AppRadius.cardRadius, isA<BorderRadius>());
      expect(AppRadius.phoneCardRadius, isA<BorderRadius>());
    });

    test('AppTypeScale exposes its documented members, each carrying the '
        'Noto Emoji fallback', () {
      for (final style in [
        AppTypeScale.narration,
        AppTypeScale.body,
        AppTypeScale.label,
        AppTypeScale.sectionLabel,
        AppTypeScale.identifier,
        AppTypeScale.caption,
        AppTypeScale.code,
      ]) {
        expect(style, isA<TextStyle>());
        expect(style.fontFamilyFallback, contains('Noto Emoji'));
      }
      expect(AppTypeScale.identifier.fontFamily, 'JetBrains Mono');
      expect(AppTypeScale.code.fontFamily, 'JetBrains Mono');
    });

    test('AppBrandScale exposes its documented members', () {
      expect(AppBrandScale.wordmarkDefault, isA<double>());
      expect(AppBrandScale.signInWordmark, isA<double>());
      expect(AppBrandScale.signInTagline, isA<double>());
      expect(AppBrandScale.signInTaglineLetterSpacing, isA<double>());
      expect(AppBrandScale.signInTaglineHeight, isA<double>());
      expect(AppBrandScale.signInTaglineStyle, isA<TextStyle>());
    });

    test('AppElevation exposes its documented members', () {
      expect(AppElevation.flat, isA<double>());
      expect(AppElevation.raised, isA<double>());
      expect(AppElevation.overlay, isA<double>());
      expect(AppElevation.dialog, isA<double>());
    });

    test('AppIcons members are the canonical variants', () {
      expect(AppIcons.pipeline, Icons.account_tree_outlined);
      expect(AppIcons.failed, Icons.cancel);
      expect(AppIcons.thread, Icons.chat_bubble_outline);
      expect(AppIcons.succeeded, Icons.check_circle);
      expect(AppIcons.pending, Icons.circle_outlined);
      expect(AppIcons.script, Icons.code);
      expect(AppIcons.reply, Icons.reply_outlined);
      expect(AppIcons.save, Icons.save_outlined);
      expect(AppIcons.settings, Icons.settings_outlined);
      expect(AppIcons.hidden, Icons.visibility_off_outlined);
      expect(AppIcons.warning, Icons.warning_amber_outlined);
    });
  });
}
