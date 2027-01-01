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

import 'package:flutter/material.dart';

import 'app_tokens.dart';
import 'contrast.dart';

// REQ-UI-081 AC-002: dark-default and light `ThemeData`, built from
// `AppTokens` rather than a `colorSchemeSeed`, so no Material default colour
// leaks in. Before this file, `ui/lib/src/app.dart` defined a single
// `buildAppTheme()` returning `ThemeData(colorSchemeSeed: Colors.indigo)`
// with no dark/light split; that function now lives here as a thin wrapper
// over [buildDarkAppTheme] / [buildLightAppTheme].

/// The app's `Tooltip` hover delay and appearance, applied theme-wide (both
/// brightnesses). Flutter's `Tooltip` defaults `waitDuration` to
/// `Duration.zero` (shows instantly), which reads as a flash rather than a
/// deliberate hover disclosure — `ui/test/app_tooltips_widget_test.dart`
/// depends on the `waitDuration` value staying 500ms; task-02 (AC-007) adds
/// the `decoration`/`textStyle` half, token-derived from [ramp].
TooltipThemeData _tooltipTheme(AppColorRamp ramp) => TooltipThemeData(
  waitDuration: AppMotion.tooltipWait,
  // REQ-UI-100 AC-007: on touch a tooltip appears on long-press and goes
  // away shortly after release instead of sticking on screen. Hover on a
  // pointer device is unaffected (it still waits `waitDuration`).
  triggerMode: TooltipTriggerMode.longPress,
  showDuration: AppMotion.tooltipShow,
  exitDuration: AppMotion.tooltipExit,
  decoration: BoxDecoration(
    color: ramp.text,
    borderRadius: AppRadius.cardRadius,
  ),
  textStyle: AppTypeScale.label.copyWith(color: ramp.surface),
);

// REQ-UI-090 AC-004: hover is a momentary pointer hint, not a selection, so
// it now resolves to the neutral `raised` surface instead of an accent
// tint -- painting a hover in the selection colour made the accent
// ambiguous between "hovered" and "selected/focused/primary action". Pressed
// keeps a 24% accent tint: a press is the beginning of an action, and the
// tint is transient enough not to compete with a real selection. `pressed`
// is checked before `hovered` because a pressed control is also hovered.
//
// REQ-UI-089 AC-005: one shared hover/focus overlay resolver for every
// button theme below, so a `ListTile`/`InkWell`'s hover and keyboard-focus
// fill (via `ThemeData.hoverColor`/`focusColor`, which `InkWell` falls back
// to whenever its own `hoverColor`/`focusColor` is unset) and a button's own
// `overlayColor` read from the same tokens rather than drifting apart.
WidgetStateProperty<Color?> _interactiveOverlay(AppColorRamp ramp) =>
    WidgetStateProperty.resolveWith<Color?>((states) {
      if (states.contains(WidgetState.pressed)) {
        return ramp.accent.withValues(alpha: AppOpacity.interactiveTint);
      }
      // bug-015: `raised` is fully opaque, and Material paints overlayColor
      // on top of backgroundColor -- on an accent-filled button (e.g.
      // FilledButton) an opaque hover overlay fully occludes the accent
      // fill while the foreground stays tuned for contrast against accent
      // (onAccent), producing unreadable near-black-on-near-black text. A
      // 24% tint (matching the pressed branch below) keeps the neutral,
      // non-accent hover surface AC-004 calls for while staying legible
      // over any button background.
      if (states.contains(WidgetState.hovered)) {
        return ramp.raised.withValues(alpha: AppOpacity.interactiveTint);
      }
      if (states.contains(WidgetState.focused)) {
        return ramp.focusOverlay;
      }
      return null;
    });

/// The global keyboard-focus ring (AC-005): a visible outline on
/// `WidgetState.focused` so `Tab` traversal is legible without per-widget
/// code, applied identically across every button theme below.
WidgetStateProperty<BorderSide?> _focusRingSide(AppColorRamp ramp) =>
    WidgetStateProperty.resolveWith<BorderSide?>((states) {
      if (states.contains(WidgetState.focused)) {
        return BorderSide(color: ramp.focusRing, width: AppStroke.focusRing);
      }
      return null;
    });

/// Builds the application theme for [brightness], sourced entirely from
/// [AppTokens] — no `colorSchemeSeed`, no Material defaults.
///
/// Bundles the monochrome Noto Emoji font as a glyph fallback on every text
/// style (bug-012). Hosts without a system emoji font (`fc-list | grep -i
/// emoji` empty — the default on WSL and minimal Linux installs, installable
/// there via the `fonts-noto-color-emoji` system package) otherwise render
/// any emoji an agent emits as tofu squares. The monochrome variant is
/// bundled because color emoji formats (CBDT/COLR) render inconsistently on
/// the Flutter Linux desktop engine. Styles derived via `copyWith` (e.g. the
/// monospace transcript blocks) inherit the fallback list, so
/// thread/transcript text is covered too.
///
/// The bundled font is subset to U+0080 and above (bug-013): upstream Noto
/// Emoji also maps the ASCII keycap base characters (space, '#', '*', digits
/// 0-9), and because no explicit primary fontFamily is set, Flutter consults
/// the fallback list before the platform default — so every digit in the UI
/// would render with emoji metrics. Stripping Basic Latin from the font
/// guarantees ASCII always falls through to the platform text font.
///
/// [brightness] defaults to [Brightness.dark] — dark is the app's shipped
/// default (AC-002) — so the zero-argument call form `buildAppTheme()` keeps
/// compiling and returns the dark theme, exactly as
/// `ui/test/emoji_font_fallback_test.dart` and
/// `ui/test/app_tooltips_widget_test.dart` expect.
ThemeData buildAppTheme({Brightness brightness = Brightness.dark}) =>
    brightness == Brightness.dark ? buildDarkAppTheme() : buildLightAppTheme();

/// Convenience wrapper over [buildAppTheme] for the dark theme.
ThemeData buildDarkAppTheme() =>
    buildThemeFromTokens(AppTokens.dark, Brightness.dark);

/// Convenience wrapper over [buildAppTheme] for the light theme.
ThemeData buildLightAppTheme() =>
    buildThemeFromTokens(AppTokens.light, Brightness.light);

/// The alpha at which [AppColorRamp.accent] is composited over [AppColorRamp.card]
/// to derive `primaryContainer` -- matches the alpha already in use by
/// `navigationRailTheme.indicatorColor`, so the "selected" tint reads the
/// same wherever it appears.
const _primaryContainerTintAlpha = AppOpacity.interactiveTint;

/// The alpha at which a status colour is composited over [AppColorRamp.card]
/// to derive `tertiaryContainer`/`errorContainer` -- a lighter tint than
/// [_primaryContainerTintAlpha] because these containers are informational
/// accents, not a primary selection state.
const _statusContainerTintAlpha = AppOpacity.statusTint;

/// Returns the first candidate in [candidates] that clears WCAG AA (4.5:1)
/// against [background], or the last candidate if none do. Used to derive
/// every `on*Container`/`onError`/`onTertiary` role below: each container
/// tint is evaluated per-brightness, so a candidate that reads fine on the
/// dark ramp's tint but not the light ramp's (or vice-versa) falls through
/// to the next candidate independently in each theme, per task-01's
/// Rationale.
Color _bestForeground(List<Color> candidates, Color background) {
  for (final candidate in candidates) {
    if (meetsWcagAa(candidate, background)) {
      return candidate;
    }
  }
  return candidates.last;
}

/// Builds a `ThemeData` from an explicit [AppTokens]/[Brightness] pair,
/// bypassing the [AppTokens.dark]/[AppTokens.light] singletons that
/// [buildDarkAppTheme]/[buildLightAppTheme] use. `@visibleForTesting`
/// because its only caller outside this file is task-06's degraded-ramp
/// contrast self-test, which builds a theme from a ramp with one token
/// mutated to a value that should fail the gate -- production code always
/// goes through [buildAppTheme].
@visibleForTesting
ThemeData buildThemeFromTokens(AppTokens tokens, Brightness brightness) =>
    _buildTheme(tokens, brightness);

ThemeData _buildTheme(AppTokens tokens, Brightness brightness) {
  final ramp = tokens.colors;
  final status = tokens.status;

  final primaryContainer = Color.alphaBlend(
    ramp.accent.withValues(alpha: _primaryContainerTintAlpha),
    ramp.card,
  );
  final tertiaryContainer = Color.alphaBlend(
    status.running.withValues(alpha: _statusContainerTintAlpha),
    ramp.card,
  );
  final errorContainer = Color.alphaBlend(
    status.failed.withValues(alpha: _statusContainerTintAlpha),
    ramp.card,
  );

  // REQ-UI-101 AC-002: every `ColorScheme.surfaceContainer*` slot set
  // explicitly from the ramp -- before this, `_buildTheme` left them unset,
  // so any `colorScheme.surfaceContainer*` read or bare `Material()` resolved
  // to a Material default or `canvasColor` instead of a ramp step.
  final colorScheme = ColorScheme(
    brightness: brightness,
    primary: ramp.accent,
    onPrimary: ramp.onAccent,
    primaryContainer: primaryContainer,
    onPrimaryContainer: ramp.text,
    secondary: ramp.accent,
    onSecondary: ramp.onAccent,
    secondaryContainer: ramp.raised,
    onSecondaryContainer: ramp.text,
    tertiary: status.running,
    onTertiary: _bestForeground([
      ramp.onAccent,
      ramp.text,
      ramp.surface,
    ], status.running),
    tertiaryContainer: tertiaryContainer,
    onTertiaryContainer: _bestForeground([
      status.runningText,
      ramp.text,
    ], tertiaryContainer),
    error: status.failed,
    onError: _bestForeground([
      ramp.onAccent,
      ramp.text,
      ramp.surface,
    ], status.failed),
    errorContainer: errorContainer,
    onErrorContainer: _bestForeground([
      status.failedText,
      ramp.text,
    ], errorContainer),
    surface: ramp.surface,
    onSurface: ramp.text,
    onSurfaceVariant: ramp.textMuted,
    outline: ramp.line,
    outlineVariant: ramp.lineStrong,
    surfaceContainerLowest: ramp.canvas,
    surfaceContainerLow: ramp.surface,
    surfaceContainer: ramp.surface,
    surfaceContainerHigh: ramp.card,
    surfaceContainerHighest: ramp.raised,
    surfaceDim: ramp.chrome,
    surfaceBright: ramp.raised,
    inverseSurface: ramp.text,
    onInverseSurface: ramp.surface,
    inversePrimary: ramp.accentText,
    surfaceTint: Colors.transparent,
    shadow: Colors.black,
    scrim: Colors.black,
  );

  final baseTextTheme = _buildTextTheme(ramp);

  // Shared with `dropdownMenuTheme` below (task-02 AC-007) so `DropdownMenu`'s
  // own text field matches every other text input in the app.
  final inputDecorationTheme = InputDecorationTheme(
    filled: true,
    fillColor: ramp.raised,
    border: OutlineInputBorder(
      borderRadius: AppRadius.controlRadius,
      borderSide: BorderSide(color: ramp.line),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: AppRadius.controlRadius,
      borderSide: BorderSide(color: ramp.line),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: AppRadius.controlRadius,
      borderSide: BorderSide(color: ramp.focusRing, width: AppStroke.focusRing),
    ),
    errorBorder: OutlineInputBorder(
      borderRadius: AppRadius.controlRadius,
      borderSide: BorderSide(color: tokens.status.failed),
    ),
    focusedErrorBorder: OutlineInputBorder(
      borderRadius: AppRadius.controlRadius,
      borderSide: BorderSide(
        color: tokens.status.failed,
        width: AppStroke.focusRing,
      ),
    ),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: ramp.canvas,
    canvasColor: ramp.canvas,
    dividerColor: ramp.line,
    // REQ-UI-089 AC-005: theme-wide hover/focus fallback -- `ListTile` and
    // any hand-rolled `InkWell` that does not set its own `hoverColor`/
    // `focusColor` resolve here (Flutter's `InkWell` defaults to
    // `ThemeData.hoverColor`/`focusColor` whenever its own is null), which
    // is what makes every `ListTile` row visibly hoverable/focusable
    // without a per-row theme.
    hoverColor: ramp.raised,
    focusColor: ramp.focusOverlay,
    extensions: <ThemeExtension<dynamic>>[tokens],
    textTheme: baseTextTheme,
    primaryTextTheme: baseTextTheme,
    tooltipTheme: _tooltipTheme(ramp),
    cardTheme: CardThemeData(
      color: ramp.card,
      elevation: AppElevation.flat,
      shape: const RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
    ),
    dividerTheme: DividerThemeData(
      color: ramp.line,
      thickness: AppStroke.divider,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: ramp.chrome,
      foregroundColor: ramp.text,
      elevation: AppElevation.flat,
    ),
    listTileTheme: ListTileThemeData(
      textColor: ramp.text,
      iconColor: ramp.textMuted,
      tileColor: Colors.transparent,
    ),
    inputDecorationTheme: inputDecorationTheme,
    filledButtonTheme: FilledButtonThemeData(
      style:
          FilledButton.styleFrom(
            backgroundColor: ramp.accent,
            foregroundColor: ramp.onAccent,
            shape: const RoundedRectangleBorder(
              borderRadius: AppRadius.controlRadius,
            ),
          ).copyWith(
            overlayColor: _interactiveOverlay(ramp),
            side: _focusRingSide(ramp),
          ),
    ),
    textButtonTheme: TextButtonThemeData(
      style:
          TextButton.styleFrom(
            foregroundColor: ramp.accentText,
            shape: const RoundedRectangleBorder(
              borderRadius: AppRadius.controlRadius,
            ),
          ).copyWith(
            overlayColor: _interactiveOverlay(ramp),
            side: _focusRingSide(ramp),
          ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style:
          IconButton.styleFrom(
            foregroundColor: ramp.textMuted,
            shape: const RoundedRectangleBorder(
              borderRadius: AppRadius.controlRadius,
            ),
          ).copyWith(
            overlayColor: _interactiveOverlay(ramp),
            side: _focusRingSide(ramp),
          ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: ramp.raised,
      labelStyle: AppTypeScale.label.copyWith(color: ramp.text),
      shape: const StadiumBorder(),
      side: BorderSide(color: ramp.line),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: ramp.raised,
      contentTextStyle: AppTypeScale.body.copyWith(color: ramp.text),
      shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: ramp.card,
      shape: const RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
      elevation: AppElevation.dialog,
    ),
    // REQ-UI-090 AC-004: the active rail item is a selection, so it must
    // read as accent. Left unset, `NavigationRail` falls back to Material's
    // own `secondaryContainer`/`onSecondaryContainer` defaults -- neither of
    // which this `ColorScheme` tokenizes -- so the selected item would show
    // an untokenized Material default instead of the accent.
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: ramp.chrome,
      indicatorColor: ramp.accent.withValues(alpha: AppOpacity.interactiveTint),
      selectedIconTheme: IconThemeData(color: ramp.accentText),
      unselectedIconTheme: IconThemeData(color: ramp.textMuted),
      selectedLabelTextStyle: AppTypeScale.label.copyWith(
        color: ramp.accentText,
      ),
      unselectedLabelTextStyle: AppTypeScale.label.copyWith(
        color: ramp.textMuted,
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith<Color>(
        (states) => states.contains(WidgetState.selected)
            ? ramp.accent
            : ramp.textMuted,
      ),
      trackColor: WidgetStateProperty.resolveWith<Color>(
        (states) => states.contains(WidgetState.selected)
            ? ramp.accent.withValues(alpha: AppOpacity.switchTrack)
            : ramp.raised,
      ),
      trackOutlineColor: WidgetStateProperty.all(ramp.lineStrong),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith<Color>(
        (states) => states.contains(WidgetState.selected)
            ? ramp.accent
            : ramp.textMuted,
      ),
    ),
    // `DropdownButton`'s own popup menu reads `ThemeData.canvasColor` and
    // `popupMenuTheme` rather than `dropdownMenuTheme` (that one is
    // `DropdownMenu`-only) -- `canvasColor` above is already `ramp.canvas`,
    // and `popupMenuTheme` below covers the rest, so both dropdown widgets
    // land on ramp surfaces without a separate theme here.
    dropdownMenuTheme: DropdownMenuThemeData(
      menuStyle: MenuStyle(backgroundColor: WidgetStateProperty.all(ramp.card)),
      inputDecorationTheme: inputDecorationTheme,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: ramp.card,
      surfaceTintColor: Colors.transparent,
      textStyle: AppTypeScale.body.copyWith(color: ramp.text),
    ),
    tabBarTheme: TabBarThemeData(
      indicatorColor: ramp.focusRing,
      indicator: UnderlineTabIndicator(
        borderSide: BorderSide(
          color: ramp.focusRing,
          width: AppStroke.focusRing,
        ),
      ),
      labelColor: ramp.text,
      unselectedLabelColor: ramp.textMuted,
      dividerColor: ramp.line,
      overlayColor: _interactiveOverlay(ramp),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith<Color>(
          (states) => states.contains(WidgetState.selected)
              ? primaryContainer
              : ramp.card,
        ),
        foregroundColor: WidgetStateProperty.all(ramp.text),
        side: WidgetStateProperty.resolveWith<BorderSide>(
          (states) =>
              _focusRingSide(ramp).resolve(states) ??
              BorderSide(color: ramp.line),
        ),
      ),
    ),
    badgeTheme: BadgeThemeData(
      backgroundColor: status.failed,
      textColor: colorScheme.onError,
    ),
    // REQ-UI-101: `compact_shell.dart`'s bottom `NavigationBar` sets no
    // theme of its own, so without this it resolves Material's default
    // surface tint instead of the ramp's chrome tier.
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: ramp.chrome,
      indicatorColor: ramp.accent.withValues(alpha: AppOpacity.interactiveTint),
      iconTheme: WidgetStateProperty.resolveWith<IconThemeData>(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? ramp.accentText
              : ramp.textMuted,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith<TextStyle>(
        (states) => AppTypeScale.label.copyWith(
          color: states.contains(WidgetState.selected)
              ? ramp.accentText
              : ramp.textMuted,
        ),
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: ramp.accent,
      linearTrackColor: ramp.raised,
      circularTrackColor: ramp.raised,
    ),
  );
}

TextTheme _buildTextTheme(AppColorRamp ramp) {
  // DEV-002: a `TextTheme` that leaves a slot unset does not stay null in
  // the built `ThemeData` -- Flutter merges the missing slots in from its
  // default Material Typography (Roboto, no `fontFamilyFallback`), so any
  // widget that resolves one of those slots silently loses the bug-012
  // emoji fallback. `titleLarge` is a live exposure, not a theoretical one:
  // it is Material 3 AppBar's default `titleTextStyle`, and
  // `node_detail_screen.dart` renders an agent-controlled DAG node label as
  // an `AppBar` title -- an emoji in that label would render as a tofu
  // square. The mockup's type scale defines five styles, none named for
  // `display`/`headline`/`titleLarge`; this app has no present use for a
  // distinct display/headline identity (nothing above `narration` renders
  // today), so every otherwise-unset slot maps to `AppTypeScale.narration`
  // -- the closest existing style to a title/heading role -- purely so no
  // slot is left to Typography's un-fallback-ed default.
  const base = TextTheme(
    displayLarge: AppTypeScale.narration,
    displayMedium: AppTypeScale.narration,
    displaySmall: AppTypeScale.narration,
    headlineLarge: AppTypeScale.narration,
    headlineMedium: AppTypeScale.narration,
    headlineSmall: AppTypeScale.narration,
    titleLarge: AppTypeScale.narration,
    // Workbench Palette: rows, list titles and field values sit at the
    // regular-weight base size. Mapping these to semibold narration made
    // every ListTile title and input render bold.
    bodyLarge: AppTypeScale.body,
    bodyMedium: AppTypeScale.body,
    bodySmall: AppTypeScale.label,
    titleMedium: AppTypeScale.body,
    titleSmall: AppTypeScale.sectionLabel,
    labelLarge: AppTypeScale.label,
    labelMedium: AppTypeScale.label,
    labelSmall: AppTypeScale.sectionLabel,
  );
  final themed = base
      .apply(bodyColor: ramp.text, displayColor: ramp.text)
      .apply(fontFamilyFallback: AppTypeFaces.emojiFallback);
  // `apply(bodyColor:)` paints every slot in full-strength text. The palette
  // reserves that for primary content: secondary labels and section labels
  // are muted, which is what keeps the dark ramp calm on the eye.
  return themed.copyWith(
    bodySmall: themed.bodySmall?.copyWith(color: ramp.textMuted),
    labelMedium: themed.labelMedium?.copyWith(color: ramp.textMuted),
    labelSmall: themed.labelSmall?.copyWith(color: ramp.textMuted),
    titleSmall: themed.titleSmall?.copyWith(color: ramp.textMuted),
  );
}
