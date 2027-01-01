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

// REQ-UI-097 AC-003/AC-010: the command palette lists waiting items first
// from the first frame, names runs by `#N` and status, launches through the
// docked panel, and keeps its arrow-key highlight and Tab focus on one row.

import 'package:artalized_ui/artalized_ui.dart'
    show AuthController, ServerConfig;
import 'package:artalized_ui/src/connection/connection_controller.dart';
import 'package:artalized_ui/src/shell/workbench_destination.dart';
import 'package:artalized_ui/src/shortcuts/command_palette.dart';
import 'package:artalized_ui/src/shortcuts/command_palette_entries.dart';
import 'package:artalized_ui/src/theme/theme_mode_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/req_ui_096_fakes.dart' show FakeAuthClient;
import 'support/req_ui_096_shell_fakes.dart';

List<PaletteEntry> _entriesFor(SeededShell shell) => buildPaletteEntries(
  projects: const [shellProject],
  pageController: shell.tabs,
  overview: shell.overview,
  runningPipelines: shell.running,
  incidents: shell.incidents,
  themeMode: ThemeModeController(),
  connectionController: ConnectionController(
    serverConfig: ServerConfig(initialUrl: 'http://localhost:8765'),
    authController: AuthController(FakeAuthClient()),
  ),
);

PaletteEntry _plainEntry(String id, String category) => PaletteEntry(
  id: id,
  title: 'Entry $id',
  category: category,
  icon: Icons.circle,
  execute: () {},
);

Future<void> _openPalette(
  WidgetTester tester,
  List<PaletteEntry> entries,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: CommandPalette(entries: entries)),
    ),
  );
  await tester.pumpAndSettle();
}

// Row ids in render order.
List<String> _renderedRowIds(WidgetTester tester) => [
  for (final tile in tester.widgetList<ListTile>(find.byType(ListTile)))
    (tile.key! as ValueKey<String>).value.replaceFirst(
      'command-palette-row-',
      '',
    ),
];

// The row whose Material carries the primaryContainer highlight.
String? _highlightedRowId(WidgetTester tester) {
  for (final id in _renderedRowIds(tester)) {
    final material = tester.widget<Material>(
      find
          .ancestor(
            of: find.byKey(CommandPalette.rowKey(id)),
            matching: find.byType(Material),
          )
          .first,
    );
    final context = tester.element(find.byKey(CommandPalette.rowKey(id)));
    if (material.color == Theme.of(context).colorScheme.primaryContainer) {
      return id;
    }
  }
  return null;
}

// The row that holds primary focus.
String? _focusedRowId(WidgetTester tester) {
  final focusContext = FocusManager.instance.primaryFocus?.context;
  if (focusContext == null) return null;
  String? found;
  focusContext.visitAncestorElements((ancestor) {
    final key = ancestor.widget.key;
    if (ancestor.widget is ListTile && key is ValueKey<String>) {
      found = key.value.replaceFirst('command-palette-row-', '');
      return false;
    }
    return true;
  });
  return found;
}

Future<void> _press(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool shift = false,
}) async {
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('an empty query lists waiting items first', (tester) async {
    final shell = await seedShell(tester);
    final entries = _entriesFor(shell);
    // Unsorted on purpose: the palette must order them itself.
    final shuffled = [
      ...entries.where((entry) => entry.category != 'Needs you'),
      ...entries.where((entry) => entry.category == 'Needs you'),
    ];

    await _openPalette(tester, shuffled);

    final firstRow = _renderedRowIds(tester).first;
    expect(firstRow, startsWith('needs-you:'));
  });

  testWidgets('run entries carry the run number and the status', (
    tester,
  ) async {
    final shell = await seedShell(tester);

    final runs = _entriesFor(
      shell,
    ).where((entry) => entry.category == 'Runs').toList();

    expect(runs, isNotEmpty);
    for (final run in runs) {
      expect(run.title, contains('#'));
      expect(run.subtitle, isNotEmpty);
    }
    final waiting = runs.firstWhere(
      (entry) => entry.id == 'run:$seededWaitingRunId',
    );
    expect(waiting.subtitle, 'Waiting for you');
  });

  testWidgets('Launch opens the docked panel through the Overview '
      'destination', (tester) async {
    final shell = await seedShell(tester);
    shell.tabs.selectDestination(WorkbenchDestination.incidents);
    final launch = _entriesFor(
      shell,
    ).firstWhere((entry) => entry.id.startsWith('launch:'));

    launch.execute();

    expect(shell.tabs.activePage, isNull);
    expect(shell.tabs.activeDestination, WorkbenchDestination.overview);
    final pipelineId = launch.id.substring('launch:'.length);
    expect(shell.tabs.consumeLaunch(), pipelineId);
  });

  testWidgets('arrow highlight and Tab focus track the same row', (
    tester,
  ) async {
    await _openPalette(tester, [
      _plainEntry('a', 'Actions'),
      _plainEntry('b', 'Actions'),
      _plainEntry('c', 'Actions'),
      _plainEntry('d', 'Actions'),
    ]);
    expect(_highlightedRowId(tester), 'a');

    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_highlightedRowId(tester), 'c');

    await _press(tester, LogicalKeyboardKey.tab);
    expect(_focusedRowId(tester), 'c');
    expect(_highlightedRowId(tester), 'c');

    await _press(tester, LogicalKeyboardKey.tab);
    expect(_focusedRowId(tester), 'd');
    expect(_highlightedRowId(tester), 'd');

    await _press(tester, LogicalKeyboardKey.tab, shift: true);
    expect(_focusedRowId(tester), 'c');
    expect(_highlightedRowId(tester), 'c');

    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(_focusedRowId(tester), 'b');
    expect(_highlightedRowId(tester), 'b');
  });

  testWidgets('an entry runs only after the palette has finished closing', (
    tester,
  ) async {
    var executed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => CommandPalette(
                  entries: [
                    PaletteEntry(
                      id: 'only',
                      title: 'Only entry',
                      category: 'Actions',
                      icon: Icons.circle,
                      execute: () => executed++,
                    ),
                  ],
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 20));
    expect(executed, 0, reason: 'the dialog is still leaving');

    await tester.pumpAndSettle();
    expect(executed, 1);
    expect(find.byType(CommandPalette), findsNothing);
  });
}
