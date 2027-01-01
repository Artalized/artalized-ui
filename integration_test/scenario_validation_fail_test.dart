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

// AC-002, AC-006: drives the canonical validation_fail scenario end-to-end
// through the UI against the running mock-profile server and asserts the UI
// reflects the validation-failure terminal state — validate completes, the
// failure-branch notify_fail node completes, and sub_check is never entered. The
// scenario definition is the same YAML the REQ-PIPELINE-044 server-API runner
// consumes (AC-003).

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/scenario_test_harness.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'TC-002 AC-002/AC-006: validation_fail reaches the validation-failure '
    'terminal state; canvas reflects node transitions',
    (tester) async {
      await runScenarioThroughUi(
        tester,
        stem: 'validation_fail',
        expectCanvasTransitions: const {
          'describe': [DagNodeState.hitlNeeded],
          'validate': [DagNodeState.completed],
          // Failure branch: notify_fail completes; sub_check never starts (the
          // driver enforces the scenario's assert_state not_started on it).
          'notify_fail': [DagNodeState.completed],
        },
      );
    },
  );
}
