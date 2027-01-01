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
import 'package:artalized_ui/src/shortcuts/shortcut_action_registry.dart';
import 'package:artalized_ui/src/shortcuts/shortcut_scope.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

// REQ-UI-085 task-04: widget coverage for `WorkbenchShortcutScope`'s
// dispatch and its AC-004 text-field suppression rule.
//
// `WidgetTester.sendKeyDownEvent` returns whether the simulated key event
// was reported as "handled" by the framework -- that boolean is exactly
// `_DispatchShortcutAction.consumesKey`'s contract (AC-004: a suppressed
// shortcut must NOT consume the key event, so the keystroke can still reach
// a focused text field), so it doubles here as the observable proxy for
// non-consumption. Asserting the literal character lands in the field's
// `TextEditingController` is covered end-to-end against the real shell in
// the integration suite (task-09), which drives the platform text-input
// channel a unit/widget test does not exercise.

final _fieldKey = UniqueKey();

Widget _harness({required ValueChanged<ShortcutActionRegistry> onRegistrar}) {
  return MaterialApp(
    home: WorkbenchShortcutScope(
      child: Builder(
        builder: (context) {
          onRegistrar(context.read<ShortcutActionRegistry>());
          return Scaffold(body: TextField(key: _fieldKey));
        },
      ),
    ),
  );
}

Future<bool> _pressControlZ(WidgetTester tester) {
  return tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft).then((_) {
    return tester.sendKeyEvent(LogicalKeyboardKey.keyZ).then((handled) {
      return tester
          .sendKeyUpEvent(LogicalKeyboardKey.controlLeft)
          .then((_) => handled);
    });
  });
}

Future<bool> _pressControlK(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  final handled = await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  return handled;
}

void main() {
  testWidgets('a registered handler fires on its activator', (tester) async {
    late ShortcutActionRegistry registrar;
    var invoked = 0;
    await tester.pumpWidget(_harness(onRegistrar: (r) => registrar = r));
    registrar.register(AppShortcuts.editor.undo.id, () => invoked++);

    final handled = await _pressControlZ(tester);

    expect(handled, isTrue);
    expect(invoked, 1);
  });

  testWidgets(
    'a suppressed shortcut does not fire while a text field has focus, '
    'and does not consume the key event',
    (tester) async {
      late ShortcutActionRegistry registrar;
      var invoked = 0;
      await tester.pumpWidget(_harness(onRegistrar: (r) => registrar = r));
      registrar.register(AppShortcuts.editor.undo.id, () => invoked++);
      await tester.tap(find.byKey(_fieldKey));
      await tester.pump();

      final handled = await _pressControlZ(tester);

      expect(invoked, 0);
      expect(handled, isFalse);
    },
  );

  testWidgets(
    'the palette opener fires even from inside a focused text field',
    (tester) async {
      late ShortcutActionRegistry registrar;
      var invoked = 0;
      await tester.pumpWidget(_harness(onRegistrar: (r) => registrar = r));
      registrar.register(AppShortcuts.global.openPalette.id, () => invoked++);
      await tester.tap(find.byKey(_fieldKey));
      await tester.pump();

      final handled = await _pressControlK(tester);

      expect(invoked, 1);
      expect(handled, isTrue);
    },
  );

  testWidgets('invoke on an unregistered id is a silent no-op', (tester) async {
    late ShortcutActionRegistry registrar;
    await tester.pumpWidget(_harness(onRegistrar: (r) => registrar = r));

    expect(registrar.isRegistered(AppShortcuts.editor.undo.id), isFalse);
    expect(
      () => registrar.invoke(AppShortcuts.editor.undo.id),
      returnsNormally,
    );
  });

  // REQ-UI-097 AC-004: a modified chord (Ctrl/Cmd+S, Ctrl/Cmd+W, Stop) fires
  // while a text field has focus; an unmodified key never does.
  testWidgets('a modified shortcut fires while a text field has focus', (
    tester,
  ) async {
    late ShortcutActionRegistry registrar;
    var saved = 0;
    await tester.pumpWidget(_harness(onRegistrar: (r) => registrar = r));
    registrar.register(AppShortcuts.editor.save.id, () => saved++);
    await tester.tap(find.byKey(_fieldKey));
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    final handled = await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

    expect(saved, 1);
    expect(handled, isTrue);
  });

  testWidgets('an unmodified shortcut never fires inside a text field', (
    tester,
  ) async {
    late ShortcutActionRegistry registrar;
    var shown = 0;
    await tester.pumpWidget(_harness(onRegistrar: (r) => registrar = r));
    registrar.register(AppShortcuts.global.showShortcuts.id, () => shown++);
    await tester.tap(find.byKey(_fieldKey));
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    final handled = await tester.sendKeyEvent(LogicalKeyboardKey.slash);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);

    expect(shown, 0);
    expect(handled, isFalse);
  });

  testWidgets('the F6 region cycle fires from inside a text field', (
    tester,
  ) async {
    late ShortcutActionRegistry registrar;
    var cycled = 0;
    await tester.pumpWidget(_harness(onRegistrar: (r) => registrar = r));
    registrar.register(AppShortcuts.global.focusNextRegion.id, () => cycled++);
    await tester.tap(find.byKey(_fieldKey));
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.f6);

    expect(cycled, 1);
  });
}
