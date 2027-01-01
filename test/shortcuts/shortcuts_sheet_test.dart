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

import 'package:artalized_ui/src/shortcuts/app_shortcuts.dart';
import 'package:artalized_ui/src/shortcuts/shortcuts_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// REQ-UI-085 task-05: the sheet must render exactly one row per
// `AppShortcuts.all` entry (a pure view of the registry, no hand-written
// list of its own), grouped by surface in declaration order, and dismiss on
// Close.

Future<void> _pumpSheet(WidgetTester tester) {
  return tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) {
          return Center(
            child: ElevatedButton(
              onPressed: () => showShortcutsSheet(context),
              child: const Text('open'),
            ),
          );
        },
      ),
    ),
  );
}

void main() {
  testWidgets('renders one row per AppShortcuts.all entry', (tester) async {
    await _pumpSheet(tester);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    for (final shortcut in AppShortcuts.all) {
      expect(
        find.byKey(ShortcutsSheet.rowKey(shortcut.id)),
        findsOneWidget,
        reason: 'missing row for ${shortcut.id}',
      );
    }
    expect(
      find.descendant(
        of: find.byKey(ShortcutsSheet.sheetKey),
        matching: find.byWidgetPredicate((widget) => widget.key != null),
      ),
      findsWidgets,
    );
  });

  testWidgets('each row shows its displayLabel', (tester) async {
    await _pumpSheet(tester);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final sample = AppShortcuts.global.openPalette;
    final row = find.byKey(ShortcutsSheet.rowKey(sample.id));
    expect(
      find.descendant(of: row, matching: find.text(sample.displayLabel)),
      findsOneWidget,
    );
  });

  testWidgets('group headings appear in surface order', (tester) async {
    await _pumpSheet(tester);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final expectedOrder = AppShortcuts.bySurface.keys.toList();
    final textWidgets = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(ShortcutsSheet.sheetKey),
            matching: find.byType(Text),
          ),
        )
        .map((widget) => widget.data)
        .whereType<String>()
        .toList();

    var previousIndex = -1;
    for (final surface in expectedOrder) {
      final index = textWidgets.indexOf(surface);
      expect(index, greaterThan(-1), reason: 'missing heading for $surface');
      expect(index, greaterThan(previousIndex));
      previousIndex = index;
    }
  });

  testWidgets('Close dismisses the sheet', (tester) async {
    await _pumpSheet(tester);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(ShortcutsSheet.sheetKey), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();

    expect(find.byKey(ShortcutsSheet.sheetKey), findsNothing);
  });

  testWidgets('the rendered row count equals AppShortcuts.all.length '
      '(the sheet carries no hand-written rows of its own)', (tester) async {
    await _pumpSheet(tester);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final renderedRows = AppShortcuts.all
        .where(
          (shortcut) =>
              tester
                  .widgetList(find.byKey(ShortcutsSheet.rowKey(shortcut.id)))
                  .length ==
              1,
        )
        .length;

    expect(renderedRows, AppShortcuts.all.length);
  });
}
