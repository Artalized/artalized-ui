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

// AC-007: the draft panel renders the agent-produced draft at a review/approve
// gate during a live run, and is absent/placeholder for a text-HITL with no
// upstream draft (consistent with REQ-UI-053).
//
// The demo development pipeline's HITL nodes (describe, approve, review) are all
// `interactive: true`, so — per REQ-UI-053 — none produces an upstream draft.
// This test therefore:
//   - verifies the DRAFTLESS path live: against the running server it drives the
//     happy_path run to its interactive HITL gates and confirms the server
//     publishes no draft for them, then confirms the panel renders the
//     placeholder for that case; and
//   - verifies the DRAFT-PRESENT path at the widget level with a representative
//     server draft payload (the UI-observable behaviour REQ-UI-053 specifies),
//     since no draft-producing gate exists in the demo workspace.
//
// Skips the live half gracefully when no server is reachable.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/live_server.dart';
import 'helpers/scenario_driver.dart';
import 'helpers/scenario_loader.dart';
import 'helpers/server_check.dart';

Future<void> _pumpDraftPanel(WidgetTester tester, HitlDraft? draft) async {
  await tester.pumpWidget(
    MaterialApp(home: Scaffold(body: DraftOutputPanel(draft: draft))),
  );
  await tester.pumpAndSettle();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'TC-007 AC-007: draft panel renders an agent-produced draft and shows the '
    'placeholder for a draftless text-HITL',
    (tester) async {
      // Draft-present: a published draft renders the panel content, not the
      // placeholder (REQ-UI-053 / REQ-SERVER-022 wire format).
      const draft = VariablesDraft(
        nodeRunId: 'review',
        variables: {'summary': 'Add retry logic to the payment service'},
      );
      await _pumpDraftPanel(tester, draft);
      expect(find.byKey(DraftOutputPanel.panelKey), findsOneWidget);
      expect(find.byKey(DraftVariablesRenderer.contentKey), findsOneWidget,
          reason: 'a published variables draft must render its content');
      expect(find.byKey(DraftOutputPanel.placeholderKey), findsNothing);

      // Draftless: the panel renders the placeholder when no draft is present.
      await _pumpDraftPanel(tester, null);
      expect(find.byKey(DraftOutputPanel.placeholderKey), findsOneWidget,
          reason: 'a draftless HITL must render the placeholder');

      // Live confirmation that the interactive HITL gates publish no draft.
      final serverUrl = resolveServerHttpUrl();
      if (!await isServerReachable(url: serverUrl)) {
        markTestSkipped('No Artalized server reachable — skipping AC-007 live half.');
        return;
      }
      final live = await resolveDevelopmentPipeline(serverHttpUrl: serverUrl);
      if (live == null) {
        markTestSkipped('Development pipeline not registered — skipping AC-007 live half.');
        return;
      }

      final scenario = loadScenario(developmentScenarioPath('happy_path'));
      final driver = ScenarioDriver(
        serverUrl: serverUrl,
        token: '',
        pipelineId: live.pipelineId,
        projectId: live.projectId,
      );

      // Drive to the describe text-HITL pause (interactive, no upstream draft).
      final result = await driver.run(
        scenario.testCase,
        stopAfterLabel: 'wait_state: describe → hitl_needed',
      );
      expect(result.passed, isTrue,
          reason: 'driving to the describe gate failed: ${result.failure}');

      final describeDraft = await fetchNodeDraft(
        runId: driver.runId!,
        node: 'describe',
        projectId: live.projectId,
        serverHttpUrl: serverUrl,
      );
      expect(describeDraft, isNull,
          reason: 'the interactive describe text-HITL has no upstream draft '
              '(REQ-UI-053) — the panel must show the placeholder');
      await _pumpDraftPanel(tester, null);
      expect(find.byKey(DraftOutputPanel.placeholderKey), findsOneWidget);
    },
  );
}
