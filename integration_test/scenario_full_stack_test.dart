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

// REQ-UI-057: the full-stack UI-to-engine end-to-end test.
//
// The real Flutter application — `ArtalizedApp` with its real WebSocket
// services, no fake API services, no `ScenarioDriver` on the run path — is
// booted against a live `--no-auth`, `binding_profile: mock` server. It then:
//
//   * triggers the canonical `happy_path` run from the real launcher screen by
//     entering the scenario's declared inputs and tapping Run (AC-002);
//   * answers the `describe` text gate, the `approve` choice gate and the
//     `review` gate through the real node-thread HITL widgets (AC-003);
//   * observes every node-state transition on the real monitor screen, read off
//     the `DagNodeWidget`s the app rendered (AC-002);
//   * asserts the run reached `completed` in BOTH the server run store, queried
//     over the API, and the monitor view (AC-004).
//
// The scenario definition is the canonical
// `demo/pipelines/development/tests/happy_path.yaml`, loaded through
// `helpers/scenario_loader.dart` — the same file the REQ-PIPELINE-044
// server-API runner consumes, so the two e2e layers cannot drift (AC-007).
//
// Skips gracefully when no server is reachable, so the ordinary
// `flutter test integration_test` suite stays green without one (AC-008).
//
// One command launches the server, runs this test and tears the server down:
//
//   ./ui/run_scenario_tests.sh --with-server integration_test/scenario_full_stack_test.dart
//
// It is deliberately not wired into a CI workflow — CI is disabled on this
// project as a standing budget decision, not a technical limitation (AC-005).

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/full_stack_ui_driver.dart';
import 'helpers/live_server.dart';
import 'helpers/scenario_loader.dart';
import 'helpers/server_check.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'TC-001..TC-004 AC-001/AC-002/AC-003/AC-004/AC-007: the real app drives '
    'happy_path from the launcher to a completed run, answering every HITL '
    'gate through the UI',
    (tester) async {
      final serverUrl = resolveServerHttpUrl();
      if (!await isServerReachable(url: serverUrl)) {
        markTestSkipped(
          'No Artalized server reachable at $serverUrl — run '
          '"./ui/run_scenario_tests.sh --with-server '
          'integration_test/scenario_full_stack_test.dart" to run the '
          'full-stack e2e test.',
        );
        return;
      }

      final live = await resolveDevelopmentPipeline(serverHttpUrl: serverUrl);
      if (live == null) {
        markTestSkipped(
          'Development pipeline not registered on the live server — run '
          '"./demo/init.sh --no-auth" first.',
        );
        return;
      }

      // AC-007: the canonical scenario YAML is the single source of truth.
      final scenario = loadScenario(developmentScenarioPath('happy_path'));

      final outcome = await runScenarioThroughRealApp(
        tester,
        scenario: scenario,
        live: live,
        serverHttpUrl: serverUrl,
      );

      // AC-004 (UI half): the monitor rendered the approved-branch terminal
      // node as completed, and the un-taken sinks as skipped — a repaint the
      // monitor performs only once the run's status is terminal.
      expect(
        outcome.renderedTerminalStates['build'],
        DagNodeState.completed,
        reason: 'the monitor screen must render "build" as completed when the '
            'approved branch finishes',
      );
      expect(
        renderedNodeState(tester, 'notify'),
        DagNodeState.skipped,
        reason: 'the monitor screen must repaint the un-taken "notify" sink as '
            'skipped once the run terminates',
      );
      expect(
        find.byKey(PipelineMonitorScreen.runFailureBannerKey),
        findsNothing,
        reason: 'the monitor screen must not render a run-failure banner for a '
            'run that completed',
      );

      // AC-004 (server half): the same run, read straight from the server run
      // store over the API, reports `completed`.
      final serverStatus = await fetchRunStatus(
        runId: outcome.runId,
        projectId: live.projectId,
        pipelineId: live.pipelineId,
        serverHttpUrl: serverUrl,
      );
      expect(
        serverStatus,
        'completed',
        reason: 'the server run store must report run ${outcome.runId} as '
            'completed, agreeing with the UI monitor view',
      );
    },
    // A full mock-profile run with three HITL round trips through the UI is
    // slower than the default widget-test budget allows.
    timeout: const Timeout(Duration(minutes: 8)),
  );
}
