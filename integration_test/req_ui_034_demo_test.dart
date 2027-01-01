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

// Integration test for the REQ-UI-034 offline demo wiring (feedback Bug #1).
//
// Regression guard for "demo build shows no projects": the offline demo
// entrypoint (`lib/main_demo.dart` -> buildDemoApp) must boot without a live
// server and let the demo walkthrough reach the unified launcher form, with
// the launcher descriptors served by the in-memory demo fakes (AC-008).

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    // The launcher screen reads/writes last-supplied values via
    // SharedPreferences (AC-006); mock it so the offline build has a backing
    // store under `flutter test`.
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'TC-010: offline demo build reaches the unified launcher form without a '
    'live server -- feedback Bug #1 / AC-008',
    (tester) async {
      await tester.pumpWidget(buildDemoApp());
      await tester.pumpAndSettle();

      // Auth gate lands on the login screen; the demo auth client authenticates
      // instantly when "Sign in" is tapped (no real OAuth, no server).
      expect(find.byKey(LoginScreen.loginButtonKey), findsOneWidget);
      await tester.tap(find.byKey(LoginScreen.loginButtonKey));

      // REQ-UI-094/REQ-UI-120: the demo opens straight into a project's
      // workbench shell -- the bug this test guards ("No projects yet")
      // would instead now show as the shell never mounting (or the
      // no-project shell appearing), or mounting with an empty pipelines
      // table.
      await pumpUntil(
        tester,
        () => find.byKey(WorkbenchRail.overviewKey).evaluate().isNotEmpty,
        description: 'resumed demo project shell after demo login',
      );
      await tester.pumpAndSettle();
      expect(find.byType(WorkbenchShell), findsOneWidget);
      expect(find.byType(WorkbenchNoProjectShell), findsNothing);

      // Open the resumed shell's Pipelines destination -> the pipeline
      // overview (REQ-UI-082: the shell itself mounts with no tabs open).
      await openRailDestination(tester, WorkbenchRail.overviewKey);
      // REQ-UI-086: the table lists every seeded demo pipeline (nine rows,
      // most below the fold), so target the specific row this test means to
      // drive rather than ".first" -- `demo-agent-dialogue` is also the only
      // one `DemoPipelineLauncherApiService.scanInputs` keys its descriptor
      // set to (see that file's own rationale), so tapping any other row's
      // Run button would open a form with none of the fields asserted below.
      final agentDialogueRow = find.byKey(
        const ValueKey('available-demo-agent-dialogue'),
      );
      await pumpUntil(
        tester,
        () => agentDialogueRow.evaluate().isNotEmpty,
        description: 'agent-dialogue row in the pipelines table',
      );
      expect(find.byType(ProjectOverviewTab), findsOneWidget);
      await tester.ensureVisible(agentDialogueRow);
      await tester.pumpAndSettle();

      // Invoke Run on the agent-dialogue row directly rather than
      // `tester.tap`: nine rows deep in a scrollable list, the Run button's
      // own `Tooltip` reliably wins the geometric hit test at this offset
      // once the preceding scroll gesture leaves the pointer hovering over
      // it -- a widget-testing artifact unrelated to what this case verifies
      // (the launcher form's content, not gesture-recognition plumbing,
      // which `pipeline_launcher_test.dart` already covers directly).
      final runButton = tester.widget<OutlinedButton>(
        find.descendant(
          of: agentDialogueRow,
          matching: find.byKey(ProjectOverviewTab.runPipelineKey),
        ),
      );
      runButton.onPressed!();
      await tester.pump();
      await pumpUntil(
        tester,
        () =>
            find.byKey(PipelineLauncherScreen.fieldKey('topic')).evaluate().isNotEmpty,
        description: 'launcher form rendered with demo descriptors',
      );

      await tester.pumpAndSettle();

      // The unified form renders one control per descriptor type plus the
      // informational dynamic row (AC-002 / AC-003), all served offline.
      expect(find.byType(PipelineLauncherScreen), findsOneWidget);
      expect(
        find.byKey(PipelineLauncherScreen.fieldKey('topic')),
        findsOneWidget,
      );

      // REQ-UI-086: the docked panel gives the launcher form far less height
      // than a full-screen route did, so its own internal `ListView` only
      // mounts elements within its (short) viewport plus cache extent --
      // every descriptor past the first one or two requires scrolling the
      // form's own scrollable into view before `find.byKey` can see it,
      // exactly like `full_stack_ui_driver.dart`'s established pattern for
      // the pipelines table below the fold.
      final formScrollable = find
          .descendant(
            of: find.byType(PipelineLauncherScreen),
            matching: find.byType(Scrollable),
          )
          .first;
      Future<void> scrollToAndExpectOne(Finder target) async {
        await tester.scrollUntilVisible(
          target,
          200,
          scrollable: formScrollable,
          maxScrolls: 200,
        );
        expect(target, findsOneWidget);
      }

      await scrollToAndExpectOne(
        find.byKey(PipelineLauncherScreen.fieldKey('notes')),
      );
      await scrollToAndExpectOne(
        find.byKey(PipelineLauncherScreen.fieldKey('max_iterations')),
      );
      await scrollToAndExpectOne(
        find.byKey(PipelineLauncherScreen.fieldKey('dry_run')),
      );
      await scrollToAndExpectOne(
        find.byKey(PipelineLauncherScreen.dynamicRowKey('review_node')),
      );
      expect(
        find.byKey(PipelineLauncherScreen.submitButtonKey),
        findsOneWidget,
      );
    },
  );
}
