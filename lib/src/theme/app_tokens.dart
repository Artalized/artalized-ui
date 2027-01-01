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

import 'house_style.g.dart';

export 'house_style.g.dart'
    show
        AppBrandScale,
        AppColorRamp,
        AppElevation,
        AppIconSize,
        AppMotion,
        AppOpacity,
        AppQrColors,
        AppRadius,
        AppSpacing,
        AppStroke,
        AppSwatchColors,
        AppTypeFaces,
        AppTypeScale;
export 'node_kind_palette.dart' show NodeKindLookup;
export 'status_palette.dart' show StatusLookup;

// REQ-UI-081 AC-001, REQ-UI-137: every visual value under lib/src comes from
// `house-style/tokens.json`, generated into `house_style.g.dart`; this file
// holds no value of its own, only how the client carries the generated ones.
// Spacing, radius, elevation and the type scale are brightness-invariant, so
// they are plain constants rather than members of the [AppTokens] extension,
// which carries only what varies with brightness.

// How a literal maps to a token: doc/house-style.md, "Literal-to-token
// snapping".

// REQ-UI-083 DEV-004: a brightness-invariant colour constant used where a
// widget needs to be transparent but still hit-testable (an unselected tab
// chip's background, a resizable splitter's drag handle) -- the absence of
// colour is the same in both themes, so this belongs beside
// [AppSpacing]/[AppRadius]/[AppElevation] rather than varying per brightness
// in [AppColorRamp]. Existing outside `ui/lib/src/theme/` this constant
// would trip `design_token_scan_test.dart`'s AC-001 scan for a bare
// `Colors.transparent` literal; defined here it is the one place that scan
// allows it.
class AppColors {
  const AppColors._();

  static const Color transparent = Colors.transparent;
}

/// The brightness-dependent half of the token module, carried as a
/// [ThemeExtension] so `context.tokens` resolves whichever of [dark] /
/// [light] the active `ThemeData` installed (Task 02). Spacing, radius,
/// elevation and the type scale are brightness-invariant and stay as the
/// plain static classes above rather than living here.
class AppTokens extends ThemeExtension<AppTokens> {
  const AppTokens({
    required this.colors,
    required this.status,
    required this.kind,
    required this.code,
  });

  final AppColorRamp colors;
  final StatusPalette status;
  final NodeKindPalette kind;
  final CodePalette code;

  static const AppTokens dark = AppTokens(
    colors: AppColorRamp.dark,
    status: StatusPalette.dark,
    kind: NodeKindPalette.dark,
    code: CodePalette.dark,
  );

  static const AppTokens light = AppTokens(
    colors: AppColorRamp.light,
    status: StatusPalette.light,
    kind: NodeKindPalette.light,
    code: CodePalette.light,
  );

  @override
  AppTokens copyWith({
    AppColorRamp? colors,
    StatusPalette? status,
    NodeKindPalette? kind,
    CodePalette? code,
  }) => AppTokens(
    colors: colors ?? this.colors,
    status: status ?? this.status,
    kind: kind ?? this.kind,
    code: code ?? this.code,
  );

  @override
  AppTokens lerp(ThemeExtension<AppTokens>? other, double t) {
    if (other is! AppTokens) {
      return this;
    }
    // Theme-mode switching is an instant swap (AC-002), not an animated
    // cross-fade, so a midpoint step function is sufficient — but every
    // field is still interpolated (rather than short-circuited to `this`)
    // so an implicit-animation Theme lerp (e.g. AnimatedTheme, which
    // ThemeData itself uses internally) renders a coherent, if abrupt,
    // transition instead of a visual glitch.
    return AppTokens(
      colors: AppColorRamp.lerp(colors, other.colors, t),
      status: StatusPalette.lerp(status, other.status, t),
      kind: NodeKindPalette.lerp(kind, other.kind, t),
      code: CodePalette.lerp(code, other.code, t),
    );
  }
}

/// `context.tokens` — the call-site shape every G3/G4 migration reads
/// tokens through. The `?? AppTokens.dark` fallback keeps any widget test
/// that pumps a bare `MaterialApp()` (no [AppTokens] extension installed)
/// compiling and rendering; do not remove it.
extension AppTokensContext on BuildContext {
  AppTokens get tokens =>
      Theme.of(this).extension<AppTokens>() ?? AppTokens.dark;
}

/// REQ-UI-097 AC-009: chrome (tab strip, status bar, toolbars) is sized in
/// logical pixels, so a larger ambient text scale would clip its labels.
/// [chromeHeight] scales a [base] chrome height by the ambient text scaler
/// and never returns less than [base], so a default text scale changes
/// nothing.
extension ChromeHeightContext on BuildContext {
  double chromeHeight(double base) {
    final scaled = MediaQuery.textScalerOf(this).scale(base);
    return scaled > base ? scaled : base;
  }

  /// REQ-UI-130: the same rule for a chrome width that has to fit text set in
  /// [fontSize]. The factor is read at that size, not at [base], because a
  /// non-linear system scaler enlarges small text more than large values.
  double chromeWidth(double base, {required double fontSize}) {
    final factor = MediaQuery.textScalerOf(this).scale(fontSize) / fontSize;
    return factor > 1 ? base * factor : base;
  }
}
