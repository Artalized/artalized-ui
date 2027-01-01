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

// REQ-UI-097 AC-009: every clickable row and chip shows the 2 px focus ring
// on keyboard focus; controls that paint their own focus affordance, and
// pointer focus, do not get a second one.

import 'package:artalized_ui/src/theme/app_tokens.dart';
import 'package:artalized_ui/src/widgets/focus_ring.dart';
import 'package:artalized_ui/src/widgets/keyboard_focus_ring_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _rowKey = Key('row');
const _tileKey = Key('tile');
const _chipKey = Key('chip');
const _fieldKey = Key('field');
const _buttonKey = Key('button');

Future<void> _pumpApp(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) =>
          KeyboardFocusRingOverlay(child: child ?? const SizedBox.shrink()),
      home: Scaffold(
        body: Column(
          children: [
            InkWell(
              key: _rowKey,
              onTap: () {},
              child: const SizedBox(height: 40, child: Text('A clickable row')),
            ),
            ListTile(
              key: _tileKey,
              title: const Text('A list tile'),
              onTap: () {},
            ),
            ChoiceChip(
              key: _chipKey,
              label: const Text('A chip'),
              selected: false,
              onSelected: (_) {},
            ),
            const TextField(key: _fieldKey),
            ElevatedButton(
              key: _buttonKey,
              onPressed: () {},
              child: const Text('A button'),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tab(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  await tester.pumpAndSettle();
}

CustomPaint? _ring(WidgetTester tester) {
  final finder = find.byKey(KeyboardFocusRingOverlay.ringKey);
  return finder.evaluate().isEmpty ? null : tester.widget<CustomPaint>(finder);
}

void _expectRingAround(WidgetTester tester, Key target) {
  final ring = _ring(tester);
  expect(ring, isNotNull, reason: 'a ring shows for $target');
  final painter = ring!.painter! as FocusRingPainter;
  // The ring hugs the focusable surface, which can be inset within the
  // widget's tap-target box (a chip's visible body).
  final targetRect = tester.getRect(find.byKey(target));
  expect(targetRect.inflate(0.01).contains(painter.rect.topLeft), isTrue);
  expect(targetRect.inflate(0.01).contains(painter.rect.bottomRight), isTrue);
  expect(
    painter.color,
    tester.element(find.byKey(target)).tokens.colors.focusRing,
  );
  expect(FocusRing.width, 2);
}

void main() {
  testWidgets('a focused InkWell row shows the ring', (tester) async {
    await _pumpApp(tester);

    await _tab(tester);

    _expectRingAround(tester, _rowKey);
  });

  testWidgets('a focused ListTile and ChoiceChip show the ring', (
    tester,
  ) async {
    await _pumpApp(tester);

    await _tab(tester);
    await _tab(tester);
    _expectRingAround(tester, _tileKey);

    await _tab(tester);
    _expectRingAround(tester, _chipKey);
  });

  testWidgets('a text field and a button keep their own focus affordance', (
    tester,
  ) async {
    await _pumpApp(tester);

    await _tab(tester);
    await _tab(tester);
    await _tab(tester);
    await _tab(tester);
    expect(_ring(tester), isNull, reason: 'text field');

    await _tab(tester);
    expect(_ring(tester), isNull, reason: 'button');
  });

  testWidgets('pointer interaction takes the ring away', (tester) async {
    await _pumpApp(tester);
    await _tab(tester);
    expect(_ring(tester), isNotNull);

    await tester.tap(find.byKey(_fieldKey));
    await tester.pumpAndSettle();

    expect(_ring(tester), isNull);
  });
}
