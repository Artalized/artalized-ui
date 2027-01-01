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

// REQ-UI-085 AC-003: unit coverage for the shared keyboard-shortcut
// registry -- id uniqueness, every entry has a binding, `displayLabel`
// renders the expected string, and `all` stays in sync with every group
// getter.

import 'package:artalized_ui/src/shortcuts/app_shortcuts.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

// `SingleActivator` has no value equality (a const instance is only equal to
// itself), and a platform-resolved activator is built at call time, so tests
// compare the fields that define it.
Matcher _activator(
  LogicalKeyboardKey key, {
  bool control = false,
  bool meta = false,
  bool alt = false,
  bool shift = false,
}) {
  return isA<SingleActivator>()
      .having((a) => a.trigger, 'trigger', key)
      .having((a) => a.control, 'control', control)
      .having((a) => a.meta, 'meta', meta)
      .having((a) => a.alt, 'alt', alt)
      .having((a) => a.shift, 'shift', shift);
}

AppShortcutIntent? _intentFor(
  Map<ShortcutActivator, Intent> map,
  LogicalKeyboardKey key, {
  bool control = false,
  bool shift = false,
}) {
  for (final entry in map.entries) {
    final activator = entry.key;
    if (activator is SingleActivator &&
        activator.trigger == key &&
        activator.control == control &&
        activator.shift == shift &&
        !activator.meta &&
        !activator.alt) {
      return entry.value as AppShortcutIntent;
    }
  }
  return null;
}

void main() {
  group('AppShortcuts', () {
    test('every id is unique', () {
      final ids = AppShortcuts.all.map((shortcut) => shortcut.id).toList();

      expect(ids.toSet(), hasLength(ids.length));
    });

    test('every entry has at least one activator', () {
      for (final shortcut in AppShortcuts.all) {
        expect(
          shortcut.activators,
          isNotEmpty,
          reason: '${shortcut.id} has no activators',
        );
      }
    });

    test('all contains every entry reachable through the group getters', () {
      final reachable = <AppShortcut>[
        ...AppShortcuts.global.all,
        ...AppShortcuts.editor.all,
        ...AppShortcuts.monitor.all,
        ...AppShortcuts.launcher.all,
        ...AppShortcuts.palette.all,
        ...AppShortcuts.canvas.all,
      ];

      expect(
        AppShortcuts.all.map((shortcut) => shortcut.id).toSet(),
        reachable.map((shortcut) => shortcut.id).toSet(),
      );
    });

    test('displayLabel renders a Ctrl combination', () {
      expect(AppShortcuts.editor.undo.displayLabel, 'Ctrl+Z');
    });

    test('displayLabel renders a Ctrl+Shift combination', () {
      expect(AppShortcuts.editor.redo.displayLabel, 'Ctrl+Shift+Z');
    });

    test('displayLabel renders Escape', () {
      expect(AppShortcuts.launcher.cancel.displayLabel, 'Esc');
    });

    test('displayLabel renders Shift+?', () {
      expect(AppShortcuts.global.showShortcuts.displayLabel, 'Shift+?');
    });

    // Regression for bug-001: GTK's Linux embedder reports a real Shift+/
    // press as LogicalKeyboardKey.question, not LogicalKeyboardKey.slash
    // with a shift modifier, so both logical keys must resolve to the same
    // action or the shortcut never fires on a real Linux desktop.
    //
    // Regression for bug-003: a real Shift+/ press still has physical Shift
    // held down when the shifted `question` logical key event fires, so the
    // question activator must itself require `shift: true` -- omitting it
    // (SingleActivator's implicit `shift: false` means "shift must NOT be
    // held") makes the activator unmatchable against a real key press. This
    // asserts the exact activator instance (question, shift: true) is
    // present and resolves; it would fail against the old
    // `SingleActivator(LogicalKeyboardKey.question)` (no shift) because that
    // is a different activator that would no longer be registered.
    test('showShortcuts registers both the slash+shift and the '
        'question+shift logical-key activator, both resolving to the same '
        'action', () {
      final activators = AppShortcuts.global.showShortcuts.activators;

      expect(
        activators,
        contains(_activator(LogicalKeyboardKey.slash, shift: true)),
      );
      expect(
        activators,
        contains(_activator(LogicalKeyboardKey.question, shift: true)),
      );
      expect(
        activators,
        isNot(contains(_activator(LogicalKeyboardKey.question))),
        reason:
            'the question activator without shift:true can never match a '
            'real Shift+/ press, since physical shift is still held',
      );

      final shellMap = AppShortcuts.shellActivatorMap;
      expect(
        _intentFor(shellMap, LogicalKeyboardKey.slash, shift: true)?.actionId,
        'global.showShortcuts',
      );
      expect(
        _intentFor(
          shellMap,
          LogicalKeyboardKey.question,
          shift: true,
        )?.actionId,
        'global.showShortcuts',
      );
    });

    test('byId resolves a catalogued shortcut', () {
      expect(
        AppShortcuts.byId('global.openPalette'),
        same(AppShortcuts.global.openPalette),
      );
    });

    test('bySurface groups every entry under its declared surface', () {
      final grouped = AppShortcuts.bySurface;

      expect(grouped['Pipeline editor'], contains(AppShortcuts.editor.undo));
      expect(grouped['Global'], contains(AppShortcuts.global.openPalette));
    });

    test('shellActivatorMap excludes the launcher and canvas surfaces', () {
      final activatorIntents = AppShortcuts.shellActivatorMap.values
          .cast<AppShortcutIntent>()
          .map((intent) => intent.actionId)
          .toSet();

      expect(activatorIntents, contains('editor.undo'));
      expect(activatorIntents, contains('monitor.editPipeline'));
      expect(activatorIntents, isNot(contains('launcher.submit')));
      expect(activatorIntents, isNot(contains('canvas.zoomIn')));
    });

    test('launcherActivatorMap covers exactly the launcher surface', () {
      final intent = _intentFor(
        AppShortcuts.launcherActivatorMap,
        LogicalKeyboardKey.escape,
      );

      expect(intent?.actionId, 'launcher.cancel');
    });

    // REQ-UI-097 AC-007: one shortcut resolves to Cmd on macOS and Ctrl
    // elsewhere, and on the web target no catalogued shortcut binds a
    // browser-reserved chord.
    group('platform resolution', () {
      const linux = ShortcutPlatform(isMac: false, isWeb: false);
      const mac = ShortcutPlatform(isMac: true, isWeb: false);
      const web = ShortcutPlatform(isMac: false, isWeb: true);
      const macWeb = ShortcutPlatform(isMac: true, isWeb: true);

      test('a primary chord is Ctrl on Linux and Cmd on macOS', () {
        final save = AppShortcuts.editor.save;

        expect(save.activatorsFor(linux), [
          _activator(LogicalKeyboardKey.keyS, control: true),
        ]);
        expect(save.activatorsFor(mac), [
          _activator(LogicalKeyboardKey.keyS, meta: true),
        ]);
      });

      test('hints show the platform modifier', () {
        expect(AppShortcuts.editor.save.displayLabelFor(linux), 'Ctrl+S');
        expect(AppShortcuts.editor.save.displayLabelFor(mac), 'Cmd+S');
        expect(
          AppShortcuts.global.toggleBottomPanel.displayLabelFor(web),
          'Alt+J',
        );
      });

      test('no shortcut binds a browser-reserved chord on the web', () {
        final reserved = <LogicalKeyboardKey>{
          LogicalKeyboardKey.keyW,
          LogicalKeyboardKey.keyT,
          LogicalKeyboardKey.keyN,
          LogicalKeyboardKey.keyJ,
          LogicalKeyboardKey.tab,
        };
        for (final platform in [web, macWeb]) {
          for (final shortcut in AppShortcuts.all) {
            for (final activator in shortcut.activatorsFor(platform)) {
              final bindsReserved =
                  (activator.control || activator.meta) &&
                  reserved.contains(activator.trigger);
              expect(
                bindsReserved,
                isFalse,
                reason: '${shortcut.id} binds a browser-reserved chord',
              );
            }
          }
        }
      });

      test('a reserved chord takes the Alt variant on the web', () {
        expect(AppShortcuts.global.toggleBottomPanel.activatorsFor(web), [
          _activator(LogicalKeyboardKey.keyJ, alt: true),
        ]);
        expect(AppShortcuts.global.toggleBottomPanel.activatorsFor(macWeb), [
          _activator(LogicalKeyboardKey.keyJ, alt: true),
        ]);
      });

      test('a chord that is not reserved keeps Ctrl on the web', () {
        expect(AppShortcuts.global.toggleSidebar.activatorsFor(web), [
          _activator(LogicalKeyboardKey.keyB, control: true),
        ]);
      });

      test('the catalog carries history, sidebar, bottom panel and F6 actions', () {
        final ids = AppShortcuts.all.map((shortcut) => shortcut.id).toSet();

        expect(
          ids,
          containsAll(<String>[
            'global.goBack',
            'global.goForward',
            'global.toggleSidebar',
            'global.toggleBottomPanel',
            'global.focusNextRegion',
            'global.focusPreviousRegion',
          ]),
        );
        // REQ-UI-136: no tabs, so no tab shortcuts.
        expect(ids.where((id) => id.toLowerCase().contains('tab')), isEmpty);
        for (final platform in [linux, mac, web]) {
          expect(AppShortcuts.global.goBack.activatorsFor(platform), [
            _activator(LogicalKeyboardKey.arrowLeft, alt: true),
          ]);
          expect(AppShortcuts.global.goForward.activatorsFor(platform), [
            _activator(LogicalKeyboardKey.arrowRight, alt: true),
          ]);
        }
        expect(AppShortcuts.global.focusPreviousRegion.activatorsFor(linux), [
          _activator(LogicalKeyboardKey.f6, shift: true),
        ]);
      });
    });

    // REQ-UI-097 AC-004: only a modified chord fires inside a text field,
    // and undo/redo stay with the field's own editing.
    group('text-field policy', () {
      test('Alt with an arrow moves the caret in a macOS text field, and goes '
          'through the history elsewhere', () {
        final goBack = AppShortcuts.global.goBack;
        const activator = SingleActivator(
          LogicalKeyboardKey.arrowLeft,
          alt: true,
        );
        bool fires({required bool isMac}) => goBack.firesInTextFieldFor(
          activator,
          platform: ShortcutPlatform(isMac: isMac, isWeb: false),
        );
        expect(fires(isMac: true), isFalse);
        expect(fires(isMac: false), isTrue);
      });

      test('a modified chord fires in a text field, an unmodified key does '
          'not', () {
        final intents = AppShortcuts.shellActivatorMap;

        expect(
          _intentFor(
            intents,
            LogicalKeyboardKey.keyS,
            control: true,
          )?.firesInTextField,
          isTrue,
        );
        expect(
          _intentFor(
            intents,
            LogicalKeyboardKey.slash,
            shift: true,
          )?.firesInTextField,
          isFalse,
        );
      });

      test('undo and redo keep the text field editing', () {
        final intents = AppShortcuts.shellActivatorMap;

        expect(
          _intentFor(
            intents,
            LogicalKeyboardKey.keyZ,
            control: true,
          )?.firesInTextField,
          isFalse,
        );
      });
    });
  });
}
