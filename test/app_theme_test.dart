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

// REQ-UI-081 AC-002 (unit half): dark is the shipped default, both themes
// carry the AppTokens extension, and the persisted Dark/Light/Follow-system
// setting defaults, round-trips and notifies. Live re-theming (no restart,
// every open screen reacts) is the integration half, covered by
// `integration_test/req_ui_081_test.dart` (Task 07) -- this file only
// asserts the building blocks that mechanism is built from.

import 'dart:io';
import 'dart:math' as math;

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 0-255 alpha from a [Color]'s float `a` channel. `Color.alpha` is
/// deprecated in this Flutter SDK; this is the replacement it recommends.
int _alpha255(Color color) => (color.a * 255.0).round().clamp(0, 255);

/// Alpha-composites [overlay] over the opaque [base], mirroring how
/// Material paints a `ButtonStyle.overlayColor` on top of the button's own
/// `backgroundColor` -- used to reproduce the actual on-screen hover colour
/// (bug-015) rather than asserting on the overlay token in isolation.
Color _compositeOver(Color overlay, Color base) =>
    Color.alphaBlend(overlay, base);

/// WCAG relative luminance of a single sRGB channel (0.0-1.0 float).
double _linearize(double channel) => channel <= 0.03928
    ? channel / 12.92
    : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();

/// WCAG relative luminance of [color], ignoring alpha (caller must
/// pre-composite over an opaque base first).
double _relativeLuminance(Color color) {
  final r = _linearize(color.r);
  final g = _linearize(color.g);
  final b = _linearize(color.b);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

/// WCAG contrast ratio between two opaque colours, always >= 1.0.
double _contrastRatio(Color a, Color b) {
  final la = _relativeLuminance(a) + 0.05;
  final lb = _relativeLuminance(b) + 0.05;
  return la > lb ? la / lb : lb / la;
}

void main() {
  group('buildAppTheme brightness', () {
    test('defaults to dark with no argument', () {
      expect(buildAppTheme().brightness, Brightness.dark);
    });

    test('brightness: Brightness.dark explicitly requested', () {
      expect(
        buildAppTheme(brightness: Brightness.dark).brightness,
        Brightness.dark,
      );
    });

    test('brightness: Brightness.light explicitly requested', () {
      expect(
        buildAppTheme(brightness: Brightness.light).brightness,
        Brightness.light,
      );
    });

    test('buildDarkAppTheme / buildLightAppTheme convenience wrappers agree '
        'with buildAppTheme', () {
      expect(buildDarkAppTheme().brightness, Brightness.dark);
      expect(buildLightAppTheme().brightness, Brightness.light);
    });
  });

  group('AppTokens extension registration', () {
    test('the dark theme carries the AppTokens.dark ramp', () {
      final tokens = buildAppTheme(
        brightness: Brightness.dark,
      ).extension<AppTokens>();
      expect(tokens, isNotNull);
      expect(tokens!.colors, same(AppColorRamp.dark));
    });

    test('the light theme carries the AppTokens.light ramp', () {
      final tokens = buildAppTheme(
        brightness: Brightness.light,
      ).extension<AppTokens>();
      expect(tokens, isNotNull);
      expect(tokens!.colors, same(AppColorRamp.light));
    });
  });

  group(
    'ThemeModePreferences (modeled on show_reasoning_preferences_test)',
    () {
      setUp(() {
        SharedPreferences.setMockInitialValues(<String, Object>{});
      });

      test(
        'defaults to ThemeMode.dark when nothing has been saved yet',
        () async {
          final prefs = ThemeModePreferences();
          expect(await prefs.load(), ThemeMode.dark);
        },
      );

      test('round-trips a saved ThemeMode.light value', () async {
        final prefs = ThemeModePreferences();
        await prefs.save(ThemeMode.light);
        expect(await prefs.load(), ThemeMode.light);
      });

      test('round-trips a saved ThemeMode.system value', () async {
        final prefs = ThemeModePreferences();
        await prefs.save(ThemeMode.system);
        expect(await prefs.load(), ThemeMode.system);
      });

      test(
        'round-trips back to ThemeMode.dark after having been light',
        () async {
          final prefs = ThemeModePreferences();
          await prefs.save(ThemeMode.light);
          await prefs.save(ThemeMode.dark);
          expect(await prefs.load(), ThemeMode.dark);
        },
      );

      test(
        'a fresh instance observes a value saved by another instance',
        () async {
          await ThemeModePreferences().save(ThemeMode.light);
          expect(await ThemeModePreferences().load(), ThemeMode.light);
        },
      );

      test('survives a second load() call (no one-shot consumption)', () async {
        final prefs = ThemeModePreferences();
        await prefs.save(ThemeMode.system);
        expect(await prefs.load(), ThemeMode.system);
        expect(await prefs.load(), ThemeMode.system);
      });

      test(
        'an unrecognised stored value falls back to ThemeMode.dark',
        () async {
          SharedPreferences.setMockInitialValues(<String, Object>{
            'appearance/theme_mode': 'sepia',
          });
          expect(await ThemeModePreferences().load(), ThemeMode.dark);
        },
      );
    },
  );

  group('ThemeModeController', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    test('starts at ThemeMode.dark before bootstrap() resolves anything', () {
      final controller = ThemeModeController();
      expect(controller.mode, ThemeMode.dark);
    });

    test(
      'bootstrap() resolves a persisted mode and notifies listeners',
      () async {
        await ThemeModePreferences().save(ThemeMode.light);
        final controller = ThemeModeController();
        var notified = 0;
        controller.addListener(() => notified++);

        await controller.bootstrap();

        expect(controller.mode, ThemeMode.light);
        expect(notified, 1);
      },
    );

    test('bootstrap() does not notify when the persisted mode matches the '
        'default (dark, nothing saved)', () async {
      final controller = ThemeModeController();
      var notified = 0;
      controller.addListener(() => notified++);

      await controller.bootstrap();

      expect(controller.mode, ThemeMode.dark);
      expect(notified, 0);
    });

    test('setMode persists and notifies listeners', () async {
      final controller = ThemeModeController();
      var notified = 0;
      controller.addListener(() => notified++);

      await controller.setMode(ThemeMode.light);

      expect(controller.mode, ThemeMode.light);
      expect(notified, 1);
      expect(await ThemeModePreferences().load(), ThemeMode.light);
    });

    test('setMode is a no-op (no persist, no notify) when the mode is '
        'already current', () async {
      final controller = ThemeModeController();
      await controller.setMode(ThemeMode.light);
      var notified = 0;
      controller.addListener(() => notified++);

      await controller.setMode(ThemeMode.light);

      expect(notified, 0);
    });

    test('setMode round-trips through every ThemeMode value', () async {
      final controller = ThemeModeController();
      for (final mode in ThemeMode.values) {
        await controller.setMode(mode);
        expect(controller.mode, mode);
        expect(await ThemeModePreferences().load(), mode);
      }
    });
  });

  group('REQ-UI-089 AC-005: visible hover and keyboard-focus states', () {
    for (final brightness in Brightness.values) {
      final ramp = brightness == Brightness.dark
          ? AppColorRamp.dark
          : AppColorRamp.light;
      final label = brightness == Brightness.dark ? 'dark' : 'light';

      test('$label ramp defines non-transparent hover/focus/focus-ring '
          'tokens', () {
        expect(_alpha255(ramp.hoverOverlay), greaterThan(0));
        expect(_alpha255(ramp.focusOverlay), greaterThan(0));
        expect(_alpha255(ramp.focusRing), greaterThan(0));
        // The focus overlay is a stronger tint than the hover overlay --
        // focus (unlike hover) has no pointer position to also signal it.
        expect(
          _alpha255(ramp.focusOverlay),
          greaterThan(_alpha255(ramp.hoverOverlay)),
        );
      });

      test('$label theme wires ThemeData.hoverColor from the neutral '
          '`raised` surface and focusColor from the ramp (the fallback '
          'every InkWell/ListTile with no colour of its own resolves to)', () {
        // REQ-UI-090 AC-004: hover moved off the accent tint onto the
        // neutral `raised` surface -- hover is a momentary pointer hint,
        // not a selection, so painting it in the accent made the accent
        // ambiguous with selected/focused/primary-action state. Focus stays
        // on the accent-derived `focusOverlay`. `ThemeData.hoverColor`
        // itself is painted by InkWell/ListTile over their own (usually
        // transparent) background, so it stays fully opaque here --
        // bug-015 only affects the button overlayColor below, which paints
        // on top of an opaque backgroundColor.
        final theme = buildAppTheme(brightness: brightness);
        expect(theme.hoverColor, ramp.raised);
        expect(theme.focusColor, ramp.focusOverlay);
      });

      test('$label filled/text/icon button themes resolve a 24% tint of the '
          'neutral raised surface for hovered, a 24% accent tint for '
          'pressed, a non-null overlay for focused, and a visible ring for '
          'focused', () {
        final theme = buildAppTheme(brightness: brightness);
        for (final style in [
          theme.filledButtonTheme.style,
          theme.textButtonTheme.style,
          theme.iconButtonTheme.style,
        ]) {
          final hoverOverlay = style!.overlayColor?.resolve({
            WidgetState.hovered,
          });
          final pressedOverlay = style.overlayColor?.resolve({
            WidgetState.pressed,
          });
          final focusOverlay = style.overlayColor?.resolve({
            WidgetState.focused,
          });
          final focusSide = style.side?.resolve({WidgetState.focused});
          // bug-015: an opaque hover overlay fully occludes an
          // accent-filled button's background while its foreground stays
          // tuned for contrast against the accent, producing unreadable
          // text. A 24% tint (matching the pressed branch) keeps hover
          // neutral and non-accent per AC-004 while staying legible.
          expect(hoverOverlay, ramp.raised.withValues(alpha: 0.24));
          expect(pressedOverlay, ramp.accent.withValues(alpha: 0.24));
          expect(focusOverlay, ramp.focusOverlay);
          expect(focusSide, isNotNull);
          expect(focusSide!.color, ramp.focusRing);
        }
      });

      test('$label button themes resolve no side when unfocused (the ring '
          'is focus-only, not a permanent outline)', () {
        final theme = buildAppTheme(brightness: brightness);
        final unfocusedSide = theme.filledButtonTheme.style!.side?.resolve(
          const {},
        );
        expect(unfocusedSide, isNull);
      });

      test('bug-014/bug-015: $label FilledButton label stays WCAG-AA-legible '
          'against its own painted background when hovered', () {
        // Reproduces the actual on-screen composite Material paints for a
        // hovered accent-filled button (e.g. the login screen's 'Sign in
        // with Google' FilledButton), not just the raw overlay token: the
        // bug was that an opaque hover overlay fully occluded the accent
        // fill while the foreground stayed tuned for contrast against
        // accent, producing near-black-on-near-black text.
        final theme = buildAppTheme(brightness: brightness);
        final style = theme.filledButtonTheme.style!;
        final hoverOverlay = style.overlayColor!.resolve({
          WidgetState.hovered,
        })!;
        final background = style.backgroundColor!.resolve({})!;
        final foreground = style.foregroundColor!.resolve({})!;
        final hoveredBackground = _compositeOver(hoverOverlay, background);
        expect(
          _contrastRatio(foreground, hoveredBackground),
          greaterThanOrEqualTo(4.5),
        );
      });
    }
  });

  group('REQ-UI-095 AC-001: every read ColorScheme role is ramp-derived', () {
    // Scan half: every `colorScheme.<role>`/`scheme.<role>` identifier read
    // anywhere under lib/src must be a role this test's expected map covers,
    // so a newly-read role fails here until someone derives it, rather than
    // silently falling back to Material's `ColorScheme.fromSeed` default.
    final roleRead = RegExp(r'\b(?:colorScheme|scheme)\.([a-zA-Z]+)\b');

    test('scan: every read ColorScheme role is a known, ramp-derived role', () {
      final srcDir = Directory('lib/src');
      expect(srcDir.existsSync(), isTrue);

      final rolesRead = <String>{};
      for (final entity in srcDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) {
          continue;
        }
        for (final rawLine in entity.readAsLinesSync()) {
          final commentIndex = rawLine.indexOf('//');
          final line = commentIndex == -1
              ? rawLine
              : rawLine.substring(0, commentIndex);
          for (final match in roleRead.allMatches(line)) {
            final role = match.group(1)!;
            // `scheme.toLowerCase` is a URL-scheme false positive (unrelated
            // to ColorScheme), and `brightness` is not a colour role.
            if (role == 'toLowerCase' || role == 'brightness') {
              continue;
            }
            rolesRead.add(role);
          }
        }
      }

      expect(rolesRead, isNotEmpty);
      final knownRoles = _expectedColorSchemeRoles(AppTokens.dark).keys;
      for (final role in rolesRead) {
        expect(
          knownRoles.contains(role),
          isTrue,
          reason:
              '"$role" is read from ColorScheme/scheme somewhere under '
              'lib/src but is not derived from AppTokens in this test\'s '
              'expected-role map -- add its formula to '
              '_expectedColorSchemeRoles (and to _buildTheme) before this '
              'passes.',
        );
      }
    });

    for (final brightness in Brightness.values) {
      final label = brightness == Brightness.dark ? 'dark' : 'light';
      final tokens = brightness == Brightness.dark
          ? AppTokens.dark
          : AppTokens.light;

      test('values: $label theme colorScheme roles equal the ramp-derived '
          'expectation (never a ColorScheme.fromSeed default)', () {
        final theme = buildAppTheme(brightness: brightness);
        final expected = _expectedColorSchemeRoles(tokens);
        for (final entry in expected.entries) {
          final actual = _roleValue(theme.colorScheme, entry.key);
          expect(
            actual,
            entry.value,
            reason:
                'colorScheme.${entry.key} ($label) expected '
                '${entry.value} but was $actual',
          );
        }
      });
    }
  });

  group('REQ-UI-095 AC-004: focused text field uses focusRing', () {
    for (final brightness in Brightness.values) {
      final ramp = brightness == Brightness.dark
          ? AppColorRamp.dark
          : AppColorRamp.light;
      final label = brightness == Brightness.dark ? 'dark' : 'light';

      test('$label focusedBorder colour is ramp.focusRing', () {
        final theme = buildAppTheme(brightness: brightness);
        final focusedBorder =
            theme.inputDecorationTheme.focusedBorder as OutlineInputBorder;
        expect(focusedBorder.borderSide.color, ramp.focusRing);
      });

      test('$label focusRing clears WCAG AA (3.0:1, non-text UI component) '
          'against surface/card/raised', () {
        expect(
          contrastRatio(ramp.focusRing, ramp.surface),
          greaterThanOrEqualTo(3.0),
        );
        expect(
          contrastRatio(ramp.focusRing, ramp.card),
          greaterThanOrEqualTo(3.0),
        );
        expect(
          contrastRatio(ramp.focusRing, ramp.raised),
          greaterThanOrEqualTo(3.0),
        );
      });

      test('$label selected TabBar indicator colour is ramp.focusRing and '
          'clears 3:1 against chrome/surface/card (monitor_inspector.dart '
          'and editor_right_panel.dart TabBars)', () {
        final theme = buildAppTheme(brightness: brightness);
        expect(theme.tabBarTheme.indicatorColor, ramp.focusRing);
        final indicator = theme.tabBarTheme.indicator as UnderlineTabIndicator;
        expect(indicator.borderSide.color, ramp.focusRing);
        expect(
          contrastRatio(ramp.focusRing, ramp.chrome),
          greaterThanOrEqualTo(3.0),
        );
        expect(
          contrastRatio(ramp.focusRing, ramp.surface),
          greaterThanOrEqualTo(3.0),
        );
        expect(
          contrastRatio(ramp.focusRing, ramp.card),
          greaterThanOrEqualTo(3.0),
        );
      });
    }
  });

  group('REQ-UI-095 AC-007: component themes derive from tokens', () {
    for (final brightness in Brightness.values) {
      final label = brightness == Brightness.dark ? 'dark' : 'light';
      final tokens = brightness == Brightness.dark
          ? AppTokens.dark
          : AppTokens.light;
      final ramp = tokens.colors;
      final status = tokens.status;

      test('$label switchTheme resolves thumb/track/outline from the ramp', () {
        final theme = buildAppTheme(brightness: brightness);
        final switchTheme = theme.switchTheme;
        expect(switchTheme, isNotNull);
        expect(
          switchTheme.thumbColor?.resolve({WidgetState.selected}),
          ramp.accent,
        );
        expect(switchTheme.thumbColor?.resolve({}), ramp.textMuted);
        expect(
          switchTheme.trackColor?.resolve({WidgetState.selected}),
          ramp.accent.withValues(alpha: 0.5),
        );
        expect(switchTheme.trackColor?.resolve({}), ramp.raised);
        expect(switchTheme.trackOutlineColor?.resolve({}), ramp.lineStrong);
      });

      test('$label radioTheme fillColor resolves from the ramp', () {
        final theme = buildAppTheme(brightness: brightness);
        final radioTheme = theme.radioTheme;
        expect(radioTheme, isNotNull);
        expect(
          radioTheme.fillColor?.resolve({WidgetState.selected}),
          ramp.accent,
        );
        expect(radioTheme.fillColor?.resolve({}), ramp.textMuted);
      });

      test('$label dropdownMenuTheme reuses the shared input decoration and '
          'a card-coloured menu', () {
        final theme = buildAppTheme(brightness: brightness);
        final dropdownMenuTheme = theme.dropdownMenuTheme;
        expect(
          dropdownMenuTheme.menuStyle?.backgroundColor?.resolve({}),
          ramp.card,
        );
        expect(
          dropdownMenuTheme.inputDecorationTheme?.fillColor,
          theme.inputDecorationTheme.fillColor,
        );
        // `DropdownButton`'s popup instead reads `canvasColor`/
        // `popupMenuTheme`, so confirm those stay ramp surfaces too.
        expect(theme.canvasColor, ramp.canvas);
      });

      test('$label popupMenuTheme is card-coloured with ramp text', () {
        final theme = buildAppTheme(brightness: brightness);
        final popupMenuTheme = theme.popupMenuTheme;
        expect(popupMenuTheme.color, ramp.card);
        expect(popupMenuTheme.surfaceTintColor, Colors.transparent);
        expect(popupMenuTheme.textStyle?.color, ramp.text);
      });

      test('$label tabBarTheme label colours and divider derive from the '
          'ramp', () {
        final theme = buildAppTheme(brightness: brightness);
        final tabBarTheme = theme.tabBarTheme;
        expect(tabBarTheme.labelColor, ramp.text);
        expect(tabBarTheme.unselectedLabelColor, ramp.textMuted);
        expect(tabBarTheme.dividerColor, ramp.line);
      });

      test('$label segmentedButtonTheme selected background/foreground/side '
          'derive from the ramp', () {
        final theme = buildAppTheme(brightness: brightness);
        final style = theme.segmentedButtonTheme.style;
        expect(style, isNotNull);
        final expectedSelectedBackground = Color.alphaBlend(
          ramp.accent.withValues(alpha: 0.24),
          ramp.card,
        );
        expect(
          style?.backgroundColor?.resolve({WidgetState.selected}),
          expectedSelectedBackground,
        );
        expect(style?.backgroundColor?.resolve({}), ramp.card);
        expect(style?.foregroundColor?.resolve({}), ramp.text);
        expect(style?.side?.resolve({})?.color, ramp.line);
        expect(
          style?.side?.resolve({WidgetState.focused})?.color,
          ramp.focusRing,
        );
      });

      test('$label badgeTheme uses the failed status colour and its onError '
          'foreground', () {
        final theme = buildAppTheme(brightness: brightness);
        final badgeTheme = theme.badgeTheme;
        expect(badgeTheme.backgroundColor, status.failed);
        expect(badgeTheme.textColor, theme.colorScheme.onError);
      });

      test('$label navigationBarTheme mirrors navigationRailTheme colours', () {
        final theme = buildAppTheme(brightness: brightness);
        final navigationBarTheme = theme.navigationBarTheme;
        expect(navigationBarTheme.backgroundColor, ramp.chrome);
        expect(
          navigationBarTheme.indicatorColor,
          ramp.accent.withValues(alpha: 0.24),
        );
        expect(
          navigationBarTheme.iconTheme?.resolve({WidgetState.selected})?.color,
          ramp.accentText,
        );
        expect(
          navigationBarTheme.iconTheme?.resolve({})?.color,
          ramp.textMuted,
        );
        expect(
          navigationBarTheme.labelTextStyle?.resolve({
            WidgetState.selected,
          })?.color,
          ramp.accentText,
        );
        expect(
          navigationBarTheme.labelTextStyle?.resolve({})?.color,
          ramp.textMuted,
        );
      });

      test('$label progressIndicatorTheme uses accent and a raised track', () {
        final theme = buildAppTheme(brightness: brightness);
        final progressIndicatorTheme = theme.progressIndicatorTheme;
        expect(progressIndicatorTheme.color, ramp.accent);
        expect(progressIndicatorTheme.linearTrackColor, ramp.raised);
        expect(progressIndicatorTheme.circularTrackColor, ramp.raised);
      });

      test('$label tooltipTheme keeps the 500ms wait and derives its '
          'decoration/text from the ramp', () {
        final theme = buildAppTheme(brightness: brightness);
        expect(
          theme.tooltipTheme.waitDuration,
          const Duration(milliseconds: 500),
        );
        final decoration = theme.tooltipTheme.decoration as BoxDecoration?;
        expect(decoration?.color, ramp.text);
        expect(theme.tooltipTheme.textStyle?.color, ramp.surface);
      });
    }
  });

  group('REQ-UI-101 AC-002: ColorScheme surface-container slots', () {
    for (final entry in [
      (brightness: Brightness.dark, ramp: AppColorRamp.dark),
      (brightness: Brightness.light, ramp: AppColorRamp.light),
    ]) {
      final theme = buildAppTheme(brightness: entry.brightness);
      final scheme = theme.colorScheme;
      final ramp = entry.ramp;

      test('${entry.brightness.name}: surfaceContainerLowest == canvas', () {
        expect(scheme.surfaceContainerLowest, ramp.canvas);
      });

      test('${entry.brightness.name}: surfaceContainerLow == surface', () {
        expect(scheme.surfaceContainerLow, ramp.surface);
      });

      test('${entry.brightness.name}: surfaceContainer == surface', () {
        expect(scheme.surfaceContainer, ramp.surface);
      });

      test('${entry.brightness.name}: surfaceContainerHigh == card', () {
        expect(scheme.surfaceContainerHigh, ramp.card);
      });

      test('${entry.brightness.name}: surfaceContainerHighest == raised', () {
        expect(scheme.surfaceContainerHighest, ramp.raised);
      });

      test('${entry.brightness.name}: surfaceDim == chrome', () {
        expect(scheme.surfaceDim, ramp.chrome);
      });

      test('${entry.brightness.name}: surfaceBright == raised', () {
        expect(scheme.surfaceBright, ramp.raised);
      });

      test('${entry.brightness.name}: onSurfaceVariant == textMuted', () {
        expect(scheme.onSurfaceVariant, ramp.textMuted);
      });

      test(
        '${entry.brightness.name}: navigationBarTheme background == chrome',
        () {
          expect(theme.navigationBarTheme.backgroundColor, ramp.chrome);
        },
      );
    }
  });
}

/// The colour every read `ColorScheme` role must resolve to, derived
/// explicitly from [tokens] here (independently of `app_theme.dart`'s own
/// `_buildTheme`) so this test can never pass by construction. Formulas
/// mirror task-01's Rationale table verbatim.
Map<String, Color> _expectedColorSchemeRoles(AppTokens tokens) {
  final ramp = tokens.colors;
  final status = tokens.status;

  Color bestForeground(List<Color> candidates, Color background) {
    for (final candidate in candidates) {
      if (meetsWcagAa(candidate, background)) {
        return candidate;
      }
    }
    return candidates.last;
  }

  final primaryContainer = Color.alphaBlend(
    ramp.accent.withValues(alpha: 0.24),
    ramp.card,
  );
  final tertiaryContainer = Color.alphaBlend(
    status.running.withValues(alpha: 0.16),
    ramp.card,
  );
  final errorContainer = Color.alphaBlend(
    status.failed.withValues(alpha: 0.16),
    ramp.card,
  );

  return {
    'primary': ramp.accent,
    'onPrimary': ramp.onAccent,
    'primaryContainer': primaryContainer,
    'onPrimaryContainer': ramp.text,
    'secondary': ramp.accent,
    'onSecondaryContainer': ramp.text,
    'secondaryContainer': ramp.raised,
    'tertiary': status.running,
    'onTertiary': bestForeground([
      ramp.onAccent,
      ramp.text,
      ramp.surface,
    ], status.running),
    'tertiaryContainer': tertiaryContainer,
    'onTertiaryContainer': bestForeground([
      status.runningText,
      ramp.text,
    ], tertiaryContainer),
    'error': status.failed,
    'onError': bestForeground([
      ramp.onAccent,
      ramp.text,
      ramp.surface,
    ], status.failed),
    'errorContainer': errorContainer,
    'onErrorContainer': bestForeground([
      status.failedText,
      ramp.text,
    ], errorContainer),
    'surface': ramp.surface,
    'onSurface': ramp.text,
    'onSurfaceVariant': ramp.textMuted,
    'outline': ramp.line,
    'outlineVariant': ramp.lineStrong,
    'surfaceContainerLowest': ramp.canvas,
    'surfaceContainerLow': ramp.surface,
    // REQ-UI-101 AC-002 (house-style.md slot table): the surface-container
    // slots are exact ramp steps, not tints.
    'surfaceContainerHigh': ramp.card,
    'surfaceContainerHighest': ramp.raised,
  };
}

/// Reads the `ColorScheme` field named [role] off [scheme] by name, so
/// `_expectedColorSchemeRoles`'s map can drive the assertion loop instead of
/// a hand-written `switch` that would have to be kept in sync by hand.
Color _roleValue(ColorScheme scheme, String role) => switch (role) {
  'primary' => scheme.primary,
  'onPrimary' => scheme.onPrimary,
  'primaryContainer' => scheme.primaryContainer,
  'onPrimaryContainer' => scheme.onPrimaryContainer,
  'secondary' => scheme.secondary,
  'onSecondaryContainer' => scheme.onSecondaryContainer,
  'secondaryContainer' => scheme.secondaryContainer,
  'tertiary' => scheme.tertiary,
  'onTertiary' => scheme.onTertiary,
  'tertiaryContainer' => scheme.tertiaryContainer,
  'onTertiaryContainer' => scheme.onTertiaryContainer,
  'error' => scheme.error,
  'onError' => scheme.onError,
  'errorContainer' => scheme.errorContainer,
  'onErrorContainer' => scheme.onErrorContainer,
  'surface' => scheme.surface,
  'onSurface' => scheme.onSurface,
  'onSurfaceVariant' => scheme.onSurfaceVariant,
  'outline' => scheme.outline,
  'outlineVariant' => scheme.outlineVariant,
  'surfaceContainerLowest' => scheme.surfaceContainerLowest,
  'surfaceContainerLow' => scheme.surfaceContainerLow,
  'surfaceContainerHigh' => scheme.surfaceContainerHigh,
  'surfaceContainerHighest' => scheme.surfaceContainerHighest,
  _ => throw ArgumentError('Unknown ColorScheme role: $role'),
};
