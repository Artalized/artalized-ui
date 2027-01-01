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

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

// bug-013: upstream NotoEmoji-Regular.ttf maps the ASCII keycap base
// characters (space, '#', '*', digits 0-9). With the theme-wide
// fontFamilyFallback and no explicit primary fontFamily, Flutter resolved
// those glyphs from the emoji font before the platform default — every digit
// in the UI rendered with emoji metrics (mangled numbers and spacing). The
// bundled font is therefore subset to codepoints U+0080 and above; these
// tests pin that invariant at both the font-file level (cmap contents) and
// the rendering level (digit metrics unaffected by the fallback).

const String _fontAssetPath = 'assets/fonts/NotoEmoji-Regular.ttf';

/// Reads every codepoint mapped by the font's `cmap` table (formats 4 and
/// 12 — the formats Noto Emoji uses for its Unicode mappings).
Set<int> _readCmapCodepoints(Uint8List fontBytes) {
  final data = ByteData.sublistView(fontBytes);
  final codepoints = <int>{};

  // Offset table: sfntVersion (4 bytes), numTables (uint16), then 16-byte
  // table records of tag / checksum / offset / length.
  final numTables = data.getUint16(4);
  int? cmapOffset;
  for (var i = 0; i < numTables; i++) {
    final recordOffset = 12 + i * 16;
    final tag = String.fromCharCodes(fontBytes, recordOffset, recordOffset + 4);
    if (tag == 'cmap') {
      cmapOffset = data.getUint32(recordOffset + 8);
      break;
    }
  }
  if (cmapOffset == null) {
    throw StateError('font has no cmap table');
  }

  // cmap header: version (uint16), numTables (uint16), then encoding
  // records of platformID / encodingID / subtableOffset (from cmap start).
  final numSubtables = data.getUint16(cmapOffset + 2);
  for (var i = 0; i < numSubtables; i++) {
    final subtableOffset =
        cmapOffset + data.getUint32(cmapOffset + 4 + i * 8 + 4);
    final format = data.getUint16(subtableOffset);
    if (format == 4) {
      _readFormat4(data, subtableOffset, codepoints);
    } else if (format == 12) {
      _readFormat12(data, subtableOffset, codepoints);
    }
    // Other formats (e.g. 14, variation selectors) map selector sequences,
    // not base characters, and are irrelevant to the ASCII-hijack invariant.
  }
  return codepoints;
}

void _readFormat4(ByteData data, int offset, Set<int> codepoints) {
  final segCount = data.getUint16(offset + 6) ~/ 2;
  final endCodesOffset = offset + 14;
  final startCodesOffset = endCodesOffset + segCount * 2 + 2; // +reservedPad
  final idDeltaOffset = startCodesOffset + segCount * 2;
  final idRangeOffsetOffset = idDeltaOffset + segCount * 2;
  for (var seg = 0; seg < segCount; seg++) {
    final endCode = data.getUint16(endCodesOffset + seg * 2);
    final startCode = data.getUint16(startCodesOffset + seg * 2);
    final idDelta = data.getUint16(idDeltaOffset + seg * 2);
    final idRangeOffset = data.getUint16(idRangeOffsetOffset + seg * 2);
    for (var code = startCode; code <= endCode && code != 0xFFFF; code++) {
      int glyphId;
      if (idRangeOffset == 0) {
        glyphId = (code + idDelta) & 0xFFFF;
      } else {
        final glyphIndexAddress =
            idRangeOffsetOffset +
            seg * 2 +
            idRangeOffset +
            (code - startCode) * 2;
        glyphId = data.getUint16(glyphIndexAddress);
        if (glyphId != 0) {
          glyphId = (glyphId + idDelta) & 0xFFFF;
        }
      }
      if (glyphId != 0) {
        codepoints.add(code);
      }
    }
  }
}

void _readFormat12(ByteData data, int offset, Set<int> codepoints) {
  final nGroups = data.getUint32(offset + 12);
  for (var group = 0; group < nGroups; group++) {
    final groupOffset = offset + 16 + group * 12;
    final startCharCode = data.getUint32(groupOffset);
    final endCharCode = data.getUint32(groupOffset + 4);
    for (var code = startCharCode; code <= endCharCode; code++) {
      codepoints.add(code);
    }
  }
}

Size _layoutSize(String text, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
  )..layout();
  final size = painter.size;
  painter.dispose();
  return size;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The test harness does not load the bundled asset font on its own, so
  // register it explicitly under the same family name the theme uses. In
  // Noto Emoji every glyph advance is 2600/2048em (~1.27em) and the line is
  // ~1.17em, while the test font is exactly 1em/1em — so any glyph the
  // emoji font supplies changes the laid-out size measurably.
  setUpAll(() async {
    final bytes = File(_fontAssetPath).readAsBytesSync();
    final loader = FontLoader('Noto Emoji')
      ..addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
  });

  group('bundled emoji font cmap (subset invariant)', () {
    late final Set<int> codepoints;

    setUpAll(() {
      // flutter test runs with the package root (ui/) as the working
      // directory, so the asset is readable directly from disk.
      codepoints = _readCmapCodepoints(File(_fontAssetPath).readAsBytesSync());
    });

    test('maps no Basic Latin codepoints (U+0000-U+007F)', () {
      final basicLatin = codepoints.where((cp) => cp < 0x80).toList()..sort();
      expect(
        basicLatin,
        isEmpty,
        reason:
            'ASCII codepoints in the emoji font hijack ordinary text '
            '(digits, space, #, *) because the font is a theme-wide '
            'fallback with no explicit primary family: '
            '${basicLatin.map((cp) => 'U+${cp.toRadixString(16)}')}',
      );
    });

    test('still maps the emoji blocks', () {
      const probes = <int>[
        0x1F600, // grinning face
        0x2705, // check mark button
        0x1F680, // rocket
        0x1F44D, // thumbs up
        0x1F389, // party popper
        0x1F921, // clown face
        0x200D, // zero-width joiner (ZWJ sequences)
        0xFE0F, // variation selector-16
        0x20E3, // combining enclosing keycap
      ];
      for (final probe in probes) {
        expect(
          codepoints,
          contains(probe),
          reason: 'U+${probe.toRadixString(16)} missing from subset font',
        );
      }
    });
  });

  group('digit rendering with the emoji fallback', () {
    const digitText = r'REQ-UI-027-workflow 8de6be59 #42 *';
    const baseStyle = TextStyle(fontSize: 14);
    const fallbackStyle = TextStyle(
      fontSize: 14,
      fontFamilyFallback: ['Noto Emoji'],
    );

    testWidgets(
      'the emoji font supplies no glyphs for digits, space, # and *',
      (tester) async {
        // Deliberately make the emoji font the PRIMARY family: any character
        // it maps renders with its glyphs. Noto Emoji is fixed-advance (every
        // glyph is 2600/2048em wide), so first calibrate that advance from a
        // glyph guaranteed to be in the font, then assert that no ASCII
        // keycap base character renders at the emoji advance — i.e. none of
        // them were supplied by the emoji font. In the app the font is only a
        // fallback, but the default test font covers ASCII, so a
        // fallback-styled paragraph could never expose the hijack here.
        const emojiPrimaryStyle = TextStyle(
          fontSize: 14,
          fontFamily: 'Noto Emoji',
        );
        final emojiAdvance = _layoutSize('\u{1F600}', emojiPrimaryStyle).width;
        expect(
          emojiAdvance,
          isNot(equals(_layoutSize('\u{1F600}', baseStyle).width)),
          reason:
              'calibration failed: the bundled emoji font did not load '
              '(the emoji rendered with default-font notdef metrics)',
        );

        const asciiVictims = [
          '0',
          '1',
          '2',
          '3',
          '4',
          '5',
          '6',
          '7',
          '8',
          '9',
          '#',
          '*',
        ];
        for (final ch in asciiVictims) {
          expect(
            _layoutSize(ch, emojiPrimaryStyle).width,
            isNot(equals(emojiAdvance)),
            reason:
                "'$ch' rendered at the emoji advance - the emoji font "
                'supplied its glyph (bug-013 regression)',
          );
        }

        // Trailing whitespace is excluded from paragraph width, so measure
        // the space advance as the width delta between '0 0' and '00'.
        final spaceAdvance =
            _layoutSize('0 0', emojiPrimaryStyle).width -
            _layoutSize('00', emojiPrimaryStyle).width;
        expect(
          spaceAdvance,
          isNot(equals(emojiAdvance)),
          reason:
              'space rendered at the emoji advance - the emoji font '
              'supplied its glyph (bug-013 regression)',
        );

        // And the digit-bearing string as a whole must lay out identically
        // whether or not the theme fallback lists the emoji font.
        expect(
          _layoutSize(digitText, fallbackStyle),
          _layoutSize(digitText, baseStyle),
          reason:
              'the emoji fallback changed ASCII layout (bug-013 '
              'regression)',
        );
      },
    );

    testWidgets('emoji still resolve from the bundled subset font', (
      tester,
    ) async {
      // Without the fallback the test font has no emoji glyph, so the
      // notdef box renders; with the fallback the Noto Emoji glyph renders
      // with its own advance. Identical sizes would mean the fallback font
      // was not consulted at all (subset stripped too much, or the font
      // failed to load).
      const emojiText = '\u{1F600}\u{1F680}\u{2705}';
      final withFallback = _layoutSize(emojiText, fallbackStyle);
      final withoutFallback = _layoutSize(emojiText, baseStyle);
      expect(
        withFallback,
        isNot(equals(withoutFallback)),
        reason: 'emoji did not resolve from the bundled Noto Emoji subset',
      );
    });
  });
}
