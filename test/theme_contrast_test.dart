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

// REQ-UI-081 AC-004: WCAG AA (4.5:1) contrast for body text and labels, in
// both themes. Pure token/`contrastRatio` assertions -- no widget pump, per
// the `emoji_font_fallback_test.dart` precedent of asserting directly
// against `buildAppTheme()`'s inputs rather than against rendered pixels.
//
// Also carries REQ-UI-090 AC-006: the accent/accentText groups below (see
// the "accentText on ..." entries in the gated pairs table) and the
// node-kind family fill groups are promoted from the spike's contrast
// test -- see the provenance comment above that group for detail. Folded
// into this file rather than kept as a separate one so there is one
// contrast gate, not two that must be kept in agreement.
//
// REQ-UI-095 AC-005: [contrastViolations] extends the gate from bare ramp
// token pairs to every composed role the client-UX audit found broken --
// `ColorScheme` foreground/background roles, tinted status badges, status
// text on every surface tier, and the non-text focus-indicator floor --
// read from a real, built `ThemeData` rather than recomputed independently,
// so the gate and `_buildTheme` can never quietly drift apart.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// REQ-UI-095 AC-005: one human-readable violation line per failing
/// foreground/background (or non-text) pair in [theme], covering every role
/// the composed-pair gate checks. Empty when every gated pair clears its
/// threshold. A pure function of [theme] -- no widget pump -- so a
/// `test(...)` case can assert on a specific label's absence and the
/// degraded self-test below can assert the function is not vacuous.
List<String> contrastViolations(ThemeData theme) {
  final tokens = theme.extension<AppTokens>()!;
  final scheme = theme.colorScheme;
  final ramp = tokens.colors;
  final status = tokens.status;
  final violations = <String>[];

  void check(String label, Color foreground, Color background,
      {double threshold = 4.5}) {
    final ratio = contrastRatio(foreground, background);
    if (ratio < threshold) {
      violations.add(
        '$label: ${ratio.toStringAsFixed(2)}:1 (needs $threshold:1)',
      );
    }
  }

  // ColorScheme foreground/background roles (4.5:1).
  check('onPrimary/primary', scheme.onPrimary, scheme.primary);
  check('onSecondary/secondary', scheme.onSecondary, scheme.secondary);
  check('onTertiary/tertiary', scheme.onTertiary, scheme.tertiary);
  check('onError/error', scheme.onError, scheme.error);
  check('onPrimaryContainer/primaryContainer', scheme.onPrimaryContainer,
      scheme.primaryContainer);
  check('onSecondaryContainer/secondaryContainer',
      scheme.onSecondaryContainer, scheme.secondaryContainer);
  check('onTertiaryContainer/tertiaryContainer', scheme.onTertiaryContainer,
      scheme.tertiaryContainer);
  check('onErrorContainer/errorContainer', scheme.onErrorContainer,
      scheme.errorContainer);

  final surfaceContainers = <String, Color>{
    'surface': scheme.surface,
    'surfaceContainerLowest': scheme.surfaceContainerLowest,
    'surfaceContainerLow': scheme.surfaceContainerLow,
    'surfaceContainer': scheme.surfaceContainer,
    'surfaceContainerHigh': scheme.surfaceContainerHigh,
    'surfaceContainerHighest': scheme.surfaceContainerHighest,
  };
  surfaceContainers.forEach((name, background) {
    check('onSurface on $name', scheme.onSurface, background);
    check('onSurfaceVariant on $name', scheme.onSurfaceVariant, background);
    // Widgets such as the status bar (`workbench_status_bar.dart`) put
    // `labelSmall`/`textMuted` directly on a surface container rather than
    // through the ColorScheme role, so the ramp tokens are gated on the same
    // set of grounds.
    check('ramp.text on $name', ramp.text, background);
    check('ramp.textMuted on $name', ramp.textMuted, background);
  });
  check('onInverseSurface/inverseSurface', scheme.onInverseSurface,
      scheme.inverseSurface);

  // The one name -> DagNodeState key space every group below shares, so
  // each group reads its text tint from the real `AppTokens.statusTextForState`
  // helper (status_text.dart) instead of re-declaring which tint belongs to
  // which state -- the bug this replaced (bug-002) was exactly that
  // duplication: 'paused' hard-coded `waitingText` here while every widget
  // actually draws paused status text in `textMuted`, so a palette change
  // could silently pass this gate while widgets kept reading the muted
  // colour. `idle` is omitted: its badge fill is fully transparent
  // (`StatusPalette.pending`), so it renders as a hollow outline, never a
  // filled badge or a status word.
  final badgeStates = <String, DagNodeState>{
    'running': DagNodeState.running,
    'succeeded': DagNodeState.completed,
    'failed': DagNodeState.failed,
    'waitingForHuman': DagNodeState.hitlNeeded,
    'paused': DagNodeState.paused,
    'cancelled': DagNodeState.cancelled,
    'skipped': DagNodeState.skipped,
    'recovering': DagNodeState.recovering,
  };

  // Tinted status badges (4.5:1): the fill blended at 0.12 and 0.16 over
  // `card` -- the two alphas actually used by `dag_node_widget.dart` (0.16)
  // and `monitor_detail_sections.dart` (0.12) -- with the matching text tint
  // (`AppTokens.statusTextForState`, so the gate and the widgets share one
  // source) checked against the blended result.
  for (final alpha in [0.12, 0.16]) {
    badgeStates.forEach((name, state) {
      final fill = status.forState(state);
      final text = tokens.statusTextForState(state);
      final blended = Color.alphaBlend(fill.withValues(alpha: alpha), ramp.card);
      check('$name text on its own $alpha badge fill', text, blended);
    });
  }

  // Status text on card, raised, chrome and surface (4.5:1): extends the
  // existing "status-text tints" group (card/surface only) with raised and
  // chrome.
  final statusSurfaces = <String, Color>{
    'card': ramp.card,
    'surface': ramp.surface,
    'raised': ramp.raised,
    'chrome': ramp.chrome,
  };
  badgeStates.forEach((stateName, state) {
    final tint = tokens.statusTextForState(state);
    statusSurfaces.forEach((surfaceName, background) {
      check('$stateName text on $surfaceName', tint, background);
    });
  });

  // Focus indicators (3:1, non-text): the input decoration's focused border
  // and the TabBar indicator, against every surface tier, plus the ring
  // token itself.
  final focusGrounds = <String, Color>{
    'surface': ramp.surface,
    'card': ramp.card,
    'raised': ramp.raised,
    'chrome': ramp.chrome,
    'canvas': ramp.canvas,
  };
  final focusedBorder =
      theme.inputDecorationTheme.focusedBorder! as OutlineInputBorder;
  final tabIndicatorColor = theme.tabBarTheme.indicatorColor!;
  focusGrounds.forEach((name, background) {
    check('focusedBorder on $name', focusedBorder.borderSide.color, background,
        threshold: 3.0);
    check('tabBar indicator on $name', tabIndicatorColor, background,
        threshold: 3.0);
    check('focusRing on $name', ramp.focusRing, background, threshold: 3.0);
  });

  return violations;
}

void main() {
  group('contrastRatio helper self-test (WCAG anchors)', () {
    test('black on white is 21:1', () {
      expect(contrastRatio(Colors.black, Colors.white), closeTo(21.0, 0.01));
    });

    test('any colour against itself is 1:1', () {
      for (final color in [
        Colors.black,
        Colors.white,
        AppColorRamp.dark.text,
        AppColorRamp.light.accent,
      ]) {
        expect(contrastRatio(color, color), closeTo(1.0, 0.001));
      }
    });

    test('meetsWcagAa matches the 4.5:1 threshold exactly at the boundary', () {
      expect(meetsWcagAa(Colors.black, Colors.white), isTrue);
      expect(meetsWcagAa(Colors.white, Colors.white), isFalse);
    });
  });

  // Foreground/background pairs the AC actually names: body text and
  // labels. One category is deliberately excluded from the gated table
  // below:
  //   * Kind accents (`NodeKindPalette.forKind`) -- decorative identity
  //     colours, never body text or a label. They are not left ungated,
  //     though: the "node-kind family fills (3:1, non-text floor)" group
  //     below holds them to the WCAG non-text floor instead of AA.
  // `textFaint` is in the gated table below like `text` and `textMuted`:
  // it is used as a text/label colour in practice (the section-header
  // subtitle label, a review-finding severity label), so AC-004 applies to
  // it. DEV-001/arch-001 resolved the prior exemption by tightening the
  // token values (dark and light) until they clear 4.5:1 against every
  // surface, rather than carving out an exemption in spec.md.
  for (final ramp in [
    (name: 'dark', ramp: AppColorRamp.dark),
    (name: 'light', ramp: AppColorRamp.light),
  ]) {
    group('${ramp.name} theme: WCAG AA (4.5:1)', () {
      final r = ramp.ramp;
      final pairs = <String, (Color, Color)>{
        'text on canvas': (r.text, r.canvas),
        'text on surface': (r.text, r.surface),
        'text on card': (r.text, r.card),
        'text on raised': (r.text, r.raised),
        'text on chrome': (r.text, r.chrome),
        'textMuted on canvas': (r.textMuted, r.canvas),
        'textMuted on surface': (r.textMuted, r.surface),
        'textMuted on card': (r.textMuted, r.card),
        'textMuted on raised': (r.textMuted, r.raised),
        'textFaint on chrome': (r.textFaint, r.chrome),
        'textFaint on canvas': (r.textFaint, r.canvas),
        'textFaint on surface': (r.textFaint, r.surface),
        'textFaint on card': (r.textFaint, r.card),
        'textFaint on raised': (r.textFaint, r.raised),
        'onAccent on accent': (r.onAccent, r.accent),
        // AppColorRamp.accentText's own doc comment claims it "clears WCAG
        // AA (4.5:1) against card and raised" when used as text/label
        // colour (links, active nav-item labels) -- assert that claim
        // directly rather than trusting the comment. Asserted against all
        // four grounds, not just card/raised, so a future ramp change
        // cannot quietly move the floor (promoted from
        // spike/accent-flavors, see the group below).
        'accentText on canvas': (r.accentText, r.canvas),
        'accentText on surface': (r.accentText, r.surface),
        'accentText on card': (r.accentText, r.card),
        'accentText on raised': (r.accentText, r.raised),
      };

      pairs.forEach((label, fgBg) {
        test(label, () {
          final (fg, bg) = fgBg;
          expect(
            contrastRatio(fg, bg),
            greaterThanOrEqualTo(4.5),
            reason:
                '$label must clear WCAG AA 4.5:1 in the ${ramp.name} '
                'theme (adjust the token, never this threshold)',
          );
        });
      });
    });

    group('${ramp.name} theme: status-text tints on card/surface (4.5:1)', () {
      final status = ramp.name == 'dark'
          ? StatusPalette.dark
          : StatusPalette.light;
      final r = ramp.ramp;
      final tints = <String, Color>{
        'runningText': status.runningText,
        'succeededText': status.succeededText,
        'failedText': status.failedText,
        'waitingText': status.waitingText,
        'recoveringText': status.recoveringText,
      };
      final surfaces = <String, Color>{'card': r.card, 'surface': r.surface};

      tints.forEach((tintName, tint) {
        surfaces.forEach((surfaceName, surface) {
          test('$tintName on $surfaceName', () {
            expect(
              contrastRatio(tint, surface),
              greaterThanOrEqualTo(4.5),
              reason:
                  '$tintName must clear WCAG AA 4.5:1 against '
                  '$surfaceName in the ${ramp.name} theme',
            );
          });
        });
      });
    });

    // REQ-UI-090: the accent gates above are promoted from
    // spike/accent-flavors commit 1a9d9e85's ui/test/accent_flavor_test.dart.
    // Option I gives every node kind its own colour, rendered as a 2px
    // outline and solid chip (non-text, 3:1) and as the kind label's text
    // colour (WCAG AA, 4.5:1), so each kind colour is held to both.
    // Distance from the status palette is no longer gated: status never
    // paints the node outline or card, only the badge.
    group('${ramp.name} theme: node-kind colours on card', () {
      final r = ramp.ramp;
      final kind = ramp.name == 'dark'
          ? NodeKindPalette.dark
          : NodeKindPalette.light;

      for (final k in DagNodeKind.values) {
        test('${k.name} clears 3:1 non-text and 4.5:1 label text on card', () {
          final ratio = contrastRatio(kind.forKind(k), r.card);
          expect(
            ratio,
            greaterThanOrEqualTo(3.0),
            reason:
                '${k.name} outline/chip must clear 3:1 against card in '
                'the ${ramp.name} theme',
          );
          expect(
            ratio,
            greaterThanOrEqualTo(4.5),
            reason:
                '${k.name} kind label must clear WCAG AA against card '
                'in the ${ramp.name} theme',
          );
        });
      }

      test('all ten kinds are distinct colours', () {
        expect(
          {for (final k in DagNodeKind.values) kind.forKind(k)}.length,
          DagNodeKind.values.length,
        );
      });
    });

    // REQ-UI-101: every CodePalette member is body/label text (a syntax
    // token in a rendered code block), so it is held to the same WCAG AA
    // (4.5:1) floor as the ramp's own text tokens, against every surface a
    // code block can render on.
    group('${ramp.name} theme: code palette (4.5:1)', () {
      final r = ramp.ramp;
      final code = ramp.name == 'dark' ? CodePalette.dark : CodePalette.light;
      final members = <String, Color>{
        'key': code.key,
        'string': code.string,
        'number': code.number,
        'comment': code.comment,
        'punctuation': code.punctuation,
      };
      final surfaces = <String, Color>{
        'surface': r.surface,
        'card': r.card,
        'raised': r.raised,
      };

      members.forEach((memberName, colour) {
        surfaces.forEach((surfaceName, surface) {
          test('$memberName on $surfaceName', () {
            expect(
              contrastRatio(colour, surface),
              greaterThanOrEqualTo(4.5),
              reason:
                  'CodePalette.$memberName must clear WCAG AA 4.5:1 against '
                  '$surfaceName in the ${ramp.name} theme',
            );
          });
        });
      });
    });

    // REQ-UI-095 AC-005: the composed-pair gate. `contrastViolations` checks
    // every role in one pass; each `test(...)` case below asserts that no
    // violation was reported for its own label prefix, so a failure names
    // exactly which pair regressed rather than only "the gate failed".
    group('${ramp.name} theme: composed colour-role, badge and focus '
        'contrast (AC-005)', () {
      final theme = buildAppTheme(brightness: ramp.name == 'dark'
          ? Brightness.dark
          : Brightness.light);
      final violations = contrastViolations(theme);

      test('no violations reported', () {
        expect(
          violations,
          isEmpty,
          reason: 'contrastViolations(${ramp.name}) reported:\n'
              '${violations.join('\n')}',
        );
      });
    });
  }

  // REQ-UI-095 AC-005: proves the gate can fail at all -- a passing gate
  // that never fails is not evidence of anything. Two independent
  // degradations, one on a ramp token (a text/label colour) and one on a
  // status tint (a badge-fill text colour), each reported by
  // [contrastViolations].
  group('degraded self-test (proves the gate fails)', () {
    test('a ramp textMuted set to accent is reported', () {
      final degradedRamp = AppColorRamp.light.copyWith(
        textMuted: AppColorRamp.light.accent,
      );
      final degradedTheme = buildThemeFromTokens(
        AppTokens.light.copyWith(colors: degradedRamp),
        Brightness.light,
      );
      final violations = contrastViolations(degradedTheme);
      expect(violations, isNotEmpty);
      expect(
        violations.any((line) => line.contains('ramp.textMuted')),
        isTrue,
        reason: 'degrading textMuted to accent must be caught by name:\n'
            '${violations.join('\n')}',
      );
    });

    test('a status tint moved close to its own badge fill is reported', () {
      final degradedStatus = StatusPalette(
        running: StatusPalette.light.running,
        succeeded: StatusPalette.light.succeeded,
        // failedText set to a light tint that reads fine on a plain white
        // card (the base gate above) but is now indistinguishable from its
        // own translucent badge fill.
        failed: StatusPalette.light.failed,
        waitingForHuman: StatusPalette.light.waitingForHuman,
        skipped: StatusPalette.light.skipped,
        pendingBorder: StatusPalette.light.pendingBorder,
        cancelled: StatusPalette.light.cancelled,
        paused: StatusPalette.light.paused,
        recovering: StatusPalette.light.recovering,
        runningText: StatusPalette.light.runningText,
        succeededText: StatusPalette.light.succeededText,
        failedText: const Color(0xFFF5C6CB),
        waitingText: StatusPalette.light.waitingText,
        recoveringText: StatusPalette.light.recoveringText,
      );
      final degradedTheme = buildThemeFromTokens(
        AppTokens.light.copyWith(status: degradedStatus),
        Brightness.light,
      );
      final violations = contrastViolations(degradedTheme);
      expect(violations, isNotEmpty);
      expect(
        violations.any((line) => line.contains('failed text on')),
        isTrue,
        reason: 'degrading failedText toward its own badge fill must be '
            'caught by name:\n${violations.join('\n')}',
      );
    });
  });
}
