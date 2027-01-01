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

// AC-002, AC-006: drives the canonical review_reject scenario end-to-end through
// the UI against the running mock-profile server and asserts the UI reflects the
// rejection-branch terminal state — decide routes to notify (not build), so the
// notify node completes while build never starts. The scenario definition is the
// same YAML the REQ-PIPELINE-044 server-API runner consumes (AC-003).

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/scenario_test_harness.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'TC-002 AC-002/AC-006: review_reject reaches the rejection-branch terminal '
    'state; canvas reflects node transitions',
    (tester) async {
      await runScenarioThroughUi(
        tester,
        stem: 'review_reject',
        expectCanvasTransitions: const {
          'describe': [DagNodeState.hitlNeeded],
          'approve': [DagNodeState.hitlNeeded],
          'review': [DagNodeState.hitlNeeded],
          'decide': [DagNodeState.completed],
          // Rejection branch: notify completes, build is never entered. The
          // scenario's assert_state on build (not_started) is enforced by the
          // driver; here we assert the notify terminal node on the canvas.
          'notify': [DagNodeState.completed],
        },
      );
    },
  );
}
