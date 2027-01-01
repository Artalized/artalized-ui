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

// REQ-UI-137: the theme code is generated from house-style/tokens.json. The
// baseline was written by this same test from the hand-written theme files
// before they were generated, so a pass proves the generated values are the
// ones the app had. A deliberate token change rewrites it:
//
//   UPDATE_HOUSE_STYLE_BASELINE=1 flutter test test/house_style_baseline_test.dart

import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/theme/token_palette.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _baselinePath = 'test/fixtures/house_style_baseline.json';

String _hex(Color color) =>
    '#${color.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase()}';

Map<String, Object?> _style(TextStyle style) => {
  'family': style.fontFamily,
  'fallback': style.fontFamilyFallback,
  'weight': style.fontWeight?.value,
  'size': style.fontSize,
  'letterSpacing': style.letterSpacing,
  'height': style.height,
  'color': style.color == null ? null : _hex(style.color!),
};

Map<String, Object?> _icon(IconData icon) => {
  'codePoint': icon.codePoint,
  'family': icon.fontFamily,
};

Map<String, Object?> _themed(AppTokens tokens, ThemeData theme) {
  final c = tokens.colors;
  final s = tokens.status;
  final scheme = theme.colorScheme;
  final text = theme.textTheme;
  return {
    'ramp': {
      'chrome': _hex(c.chrome),
      'canvas': _hex(c.canvas),
      'surface': _hex(c.surface),
      'card': _hex(c.card),
      'raised': _hex(c.raised),
      'line': _hex(c.line),
      'lineStrong': _hex(c.lineStrong),
      'text': _hex(c.text),
      'textMuted': _hex(c.textMuted),
      'textFaint': _hex(c.textFaint),
      'accent': _hex(c.accent),
      'accentText': _hex(c.accentText),
      'onAccent': _hex(c.onAccent),
      'skeleton': _hex(c.skeleton),
      'skeletonHighlight': _hex(c.skeletonHighlight),
      'hoverOverlay': _hex(c.hoverOverlay),
      'focusOverlay': _hex(c.focusOverlay),
      'focusRing': _hex(c.focusRing),
    },
    'status': {
      for (final state in DagNodeState.values)
        state.name: _hex(s.forState(state)),
      'pendingBorder': _hex(s.pendingBorder),
      'runningText': _hex(s.runningText),
      'succeededText': _hex(s.succeededText),
      'failedText': _hex(s.failedText),
      'waitingText': _hex(s.waitingText),
      'recoveringText': _hex(s.recoveringText),
    },
    'statusIcons': {
      for (final state in DagNodeState.values)
        state.name: _icon(s.iconForState(state)),
    },
    'code': {
      'key': _hex(tokens.code.key),
      'string': _hex(tokens.code.string),
      'number': _hex(tokens.code.number),
      'comment': _hex(tokens.code.comment),
      'punctuation': _hex(tokens.code.punctuation),
    },
    'kind': {
      for (final kind in DagNodeKind.values)
        kind.name: _hex(tokens.kind.forKind(kind)),
    },
    'colorScheme': {
      'primary': _hex(scheme.primary),
      'onPrimary': _hex(scheme.onPrimary),
      'primaryContainer': _hex(scheme.primaryContainer),
      'secondaryContainer': _hex(scheme.secondaryContainer),
      'tertiary': _hex(scheme.tertiary),
      'onTertiary': _hex(scheme.onTertiary),
      'tertiaryContainer': _hex(scheme.tertiaryContainer),
      'onTertiaryContainer': _hex(scheme.onTertiaryContainer),
      'error': _hex(scheme.error),
      'onError': _hex(scheme.onError),
      'errorContainer': _hex(scheme.errorContainer),
      'onErrorContainer': _hex(scheme.onErrorContainer),
      'surface': _hex(scheme.surface),
      'surfaceContainerLowest': _hex(scheme.surfaceContainerLowest),
      'surfaceContainerHigh': _hex(scheme.surfaceContainerHigh),
      'surfaceContainerHighest': _hex(scheme.surfaceContainerHighest),
      'outline': _hex(scheme.outline),
      'outlineVariant': _hex(scheme.outlineVariant),
    },
    'textTheme': {
      'titleLarge': _style(text.titleLarge!),
      'titleMedium': _style(text.titleMedium!),
      'titleSmall': _style(text.titleSmall!),
      'bodyLarge': _style(text.bodyLarge!),
      'bodySmall': _style(text.bodySmall!),
      'labelLarge': _style(text.labelLarge!),
      'labelSmall': _style(text.labelSmall!),
    },
  };
}

Map<String, Object?> _currentValues() => {
  'dark': _themed(AppTokens.dark, buildAppTheme()),
  'light': _themed(
    AppTokens.light,
    buildAppTheme(brightness: Brightness.light),
  ),
  'spacing': {
    'xxs': AppSpacing.xxs,
    'xs': AppSpacing.xs,
    'sm': AppSpacing.sm,
    'md': AppSpacing.md,
    'lg': AppSpacing.lg,
    'xl': AppSpacing.xl,
    'xxl': AppSpacing.xxl,
    'canvasPanMargin': AppSpacing.canvasPanMargin,
    'commandPaletteTopInset': AppSpacing.commandPaletteTopInset,
    'railWidth': AppSpacing.railWidth,
    'sidebarWidth': AppSpacing.sidebarWidth,
    'tabBarHeight': AppSpacing.tabBarHeight,
    'toolbarHeight': AppSpacing.toolbarHeight,
    'listRowHeightDesktop': AppSpacing.listRowHeightDesktop,
    'listRowHeightPhone': AppSpacing.listRowHeightPhone,
    'controlHeightDesktop': AppSpacing.controlHeightDesktop,
    'controlHeightPhone': AppSpacing.controlHeightPhone,
    'statusBarHeight': AppSpacing.statusBarHeight,
    'launchPanelMaxWidth': AppSpacing.launchPanelMaxWidth,
    'compactBreakpoint': AppSpacing.compactBreakpoint,
  },
  'breakpoints': {
    'compactMax': AppBreakpoints.compactMax,
    'expandedMin': AppBreakpoints.expandedMin,
  },
  'radius': {
    'badge': AppRadius.badge,
    'control': AppRadius.control,
    'card': AppRadius.card,
    'phoneCard': AppRadius.phoneCard,
    'badgeRadius': AppRadius.badgeRadius.topLeft.x,
    'controlRadius': AppRadius.controlRadius.topLeft.x,
    'cardRadius': AppRadius.cardRadius.topLeft.x,
    'phoneCardRadius': AppRadius.phoneCardRadius.topLeft.x,
  },
  'elevation': {
    'flat': AppElevation.flat,
    'raised': AppElevation.raised,
    'overlay': AppElevation.overlay,
    'dialog': AppElevation.dialog,
  },
  'type': {
    'narration': _style(AppTypeScale.narration),
    'body': _style(AppTypeScale.body),
    'label': _style(AppTypeScale.label),
    'sectionLabel': _style(AppTypeScale.sectionLabel),
    'identifier': _style(AppTypeScale.identifier),
    'caption': _style(AppTypeScale.caption),
    'code': _style(AppTypeScale.code),
  },
  'brand': {
    'wordmarkDefault': AppBrandScale.wordmarkDefault,
    'signInWordmark': AppBrandScale.signInWordmark,
    'signInTagline': AppBrandScale.signInTagline,
    'signInTaglineLetterSpacing': AppBrandScale.signInTaglineLetterSpacing,
    'signInTaglineHeight': AppBrandScale.signInTaglineHeight,
    'signInTaglineStyle': _style(AppBrandScale.signInTaglineStyle),
  },
  'icons': {
    'pipeline': _icon(AppIcons.pipeline),
    'failed': _icon(AppIcons.failed),
    'thread': _icon(AppIcons.thread),
    'succeeded': _icon(AppIcons.succeeded),
    'pending': _icon(AppIcons.pending),
    'script': _icon(AppIcons.script),
    'reply': _icon(AppIcons.reply),
    'save': _icon(AppIcons.save),
    'settings': _icon(AppIcons.settings),
    'hidden': _icon(AppIcons.hidden),
    'warning': _icon(AppIcons.warning),
  },
  'fixed': {
    'transparent': _hex(AppColors.transparent),
    'rampTransparent': _hex(AppColorRamp.transparent),
    'onSwatch': _hex(AppSwatchColors.onSwatch),
    'qrQuietZone': _hex(AppQrColors.quietZone),
    'qrModule': _hex(AppQrColors.module),
  },
  'modelPalette': [
    for (var model = 0; model < 7; model++)
      {
        for (final kind in TokenKind.values)
          kind.name: _hex(TokenPalette.forModelIndex(model).shade(kind)),
      },
  ],
};

void main() {
  test('the generated theme holds the recorded house-style values', () {
    // Encoded and decoded so both sides have JSON's own number and map types.
    final encoded = const JsonEncoder.withIndent(
      '  ',
    ).convert(_currentValues());
    final baseline = File(_baselinePath);
    if (Platform.environment['UPDATE_HOUSE_STYLE_BASELINE'] == '1') {
      baseline.writeAsStringSync('$encoded\n');
    }
    expect(jsonDecode(encoded), jsonDecode(baseline.readAsStringSync()));
  });
}
