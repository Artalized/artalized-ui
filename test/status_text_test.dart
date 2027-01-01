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

// REQ-UI-095 AC-003: `AppTokens.statusTextForState`/`statusTextForRunStatus`
// (status_text.dart) is the one place a status *word* reads its text colour
// from -- as opposed to `StatusPalette.forState`, tuned for a badge/dot
// fill. This asserts the documented tint per DagNodeState/run-status and
// that every tint clears WCAG AA against every surface a status word
// actually renders on (card, raised, chrome).

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AC-003: statusTextForState returns the documented tint per state', () {
    for (final tokens in [AppTokens.dark, AppTokens.light]) {
      final label = tokens == AppTokens.dark ? 'dark' : 'light';
      final status = tokens.status;
      final expected = <DagNodeState, Color>{
        DagNodeState.running: status.runningText,
        DagNodeState.completed: status.succeededText,
        DagNodeState.failed: status.failedText,
        DagNodeState.hitlNeeded: status.waitingText,
        // REQ-PIPELINE-112: a run that did not deliver reads in the same
        // attention tint as a held run, not the failure red.
        DagNodeState.incomplete: status.waitingText,
        // REQ-UI-114: a node under Agent Watchdog recovery has its own tint.
        DagNodeState.recovering: status.recoveringText,
        // The spec Notes default: paused (and the other neutral states)
        // render in textMuted, not a status.forState fill.
        DagNodeState.paused: tokens.colors.textMuted,
        DagNodeState.idle: tokens.colors.textMuted,
        DagNodeState.cancelled: tokens.colors.textMuted,
        DagNodeState.skipped: tokens.colors.textMuted,
      };

      for (final state in DagNodeState.values) {
        test('$label ${state.name}', () {
          expect(tokens.statusTextForState(state), expected[state]);
        });
      }
    }
  });

  group('AC-003: statusTextForRunStatus mirrors StatusPalette.forRunStatus\'s '
      'key space', () {
    const runStatuses = [
      'running',
      'retrying',
      'hitl_needed',
      'completed',
      'failed',
      'cancelled',
      'skipped',
      'pending',
      'registered',
      'some-unknown-status',
    ];

    for (final tokens in [AppTokens.dark, AppTokens.light]) {
      final label = tokens == AppTokens.dark ? 'dark' : 'light';
      for (final runStatus in runStatuses) {
        test('$label "$runStatus" matches statusTextForState(runStatusToState('
            '$runStatus))', () {
          expect(
            tokens.statusTextForRunStatus(runStatus),
            tokens.statusTextForState(runStatusToState(runStatus)),
          );
        });
      }
    }
  });

  group('AC-003: every status text tint clears WCAG AA (4.5:1) against '
      'card, raised and chrome', () {
    for (final tokens in [AppTokens.dark, AppTokens.light]) {
      final label = tokens == AppTokens.dark ? 'dark' : 'light';
      final ramp = tokens.colors;

      for (final state in DagNodeState.values) {
        test('$label ${state.name} tint on card/raised/chrome', () {
          final tint = tokens.statusTextForState(state);
          for (final MapEntry(:key, :value) in {
            'card': ramp.card,
            'raised': ramp.raised,
            'chrome': ramp.chrome,
          }.entries) {
            expect(
              contrastRatio(tint, value),
              greaterThanOrEqualTo(4.5),
              reason:
                  '${state.name} text tint fails 4.5:1 against $key in '
                  '$label',
            );
          }
        });
      }
    }
  });

  group('AC-003: a finished-run row renders its status word in the status text '
      'tint, not the badge fill', () {
    // DEV-001: this reproduces the sidebar/tab-body finished-run row's own
    // `Text(status, style: TextStyle(color: ...))` expression exactly
    // (`context.tokens.statusTextForRunStatus(status)`), rather than
    // pumping the full `WorkbenchSidebar`/`WorkbenchPageBodyBuilder` tree --
    // both require a project, tab controller and four further
    // ChangeNotifier controllers with no existing fakes in this test
    // package (only integration_test/helpers has the API-service fakes
    // those controllers wrap). Recorded as a deviation in task-03.md.
    Widget buildFinishedRunRow(Brightness brightness, String status) =>
        MaterialApp(
          theme: buildAppTheme(brightness: brightness),
          home: Builder(
            builder: (context) => Scaffold(
              body: Text(
                status,
                key: const Key('finished-run-status-text'),
                style: TextStyle(
                  color: context.tokens.statusTextForRunStatus(status),
                ),
              ),
            ),
          ),
        );

    for (final brightness in Brightness.values) {
      final label = brightness == Brightness.dark ? 'dark' : 'light';
      final tokens = brightness == Brightness.dark
          ? AppTokens.dark
          : AppTokens.light;

      testWidgets(
        '$label failed run: status Text colour is tokens.status.failedText',
        (tester) async {
          await tester.pumpWidget(buildFinishedRunRow(brightness, 'failed'));

          final text = tester.widget<Text>(
            find.byKey(const Key('finished-run-status-text')),
          );
          expect(text.style?.color, tokens.status.failedText);
        },
      );
    }
  });
}
