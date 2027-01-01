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

// AC-003, AC-005: server-independent contract tests for the scenario UI suite.
//
//  - AC-003 (single source of truth): the UI tests parse the SAME canonical
//    scenario YAMLs the REQ-PIPELINE-044 server-API runner consumes, directly
//    from `demo/pipelines/development/tests/`. There is no UI-only copy, so a
//    scenario change needs no parallel authoring. These tests assert the
//    canonical files load and parse into the shared step model.
//
//  - AC-005 (failure detail): a failing scenario step reports the failing step
//    and expected-vs-observed UI state (node and state), mirroring the API
//    runner's failure detail. This drives the ScenarioDriver against an
//    in-process MockServer that reports a wrong node state and asserts the
//    structured failure.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/mock_server.dart';
import 'helpers/scenario_driver.dart';
import 'helpers/scenario_loader.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('AC-003: scenario single-source contract', () {
    test('the three canonical development scenarios load and parse', () {
      final scenarios = loadDevelopmentScenarios();
      expect(scenarios.length, 3);

      final names = scenarios.map((s) => s.testCase.name).toList();
      expect(names, containsAll(<String>['Happy Path', 'Review Rejection']));

      // Every scenario binds to the mock agent (mock binding profile, AC-004)
      // and carries at least a trigger plus a terminal assertion.
      for (final loaded in scenarios) {
        expect(loaded.testCase.agent, 'mock',
            reason: '${loaded.path} must run under the mock binding profile');
        expect(loaded.testCase.steps.whereType<TriggerStep>(), isNotEmpty,
            reason: '${loaded.path} must trigger the pipeline');
        // No unknown steps — the UI driver understands every canonical step.
        expect(loaded.testCase.steps.whereType<UnknownStep>(), isEmpty,
            reason: '${loaded.path} contains a step the UI driver cannot run');
      }
    });

    test('happy_path parses the full HITL choreography in order', () {
      final scenario = loadScenario(developmentScenarioPath('happy_path'));
      final labels = scenario.testCase.steps.map((s) => s.label).toList();
      expect(labels.first, 'trigger');
      expect(labels, contains('hitl_send: describe'));
      expect(labels, contains('hitl_choice: approve → yes'));
      expect(labels, contains('wait_run_state: completed'));
    });
  });

  group('AC-005: failing scenario reports failing step + expected vs observed',
      () {
    testWidgets('driver surfaces step, node, expected and observed on failure',
        (tester) async {
      final server = await MockServer.start();
      addTearDown(server.stop);

      // A minimal server that authenticates, triggers a run, then always
      // reports the queried node in `running` via runs.get (the run/node_run
      // state source) — so a wait for `completed` fails with a known observed
      // state.
      server.respondToWebSocket('/', (session) async {
        await session.receiveJson(); // resume
        session.sendJson({'type': 'auth_ok'});
        while (true) {
          final Map<String, dynamic> msg;
          try {
            msg = await session.receiveJson();
          } catch (_) {
            return;
          }
          switch (msg['type']) {
            case 'trigger_pipeline':
              session.sendJson({'type': 'pipeline_triggered', 'run_id': 'run-x'});
            case 'runs.get':
              session.sendJson({
                'type': 'run',
                'run': {
                  'id': 'run-x',
                  'status': 'running',
                  'node_runs': [
                    {'short_id': 'analyse', 'status': 'running'},
                  ],
                },
              });
            default:
              session.sendJson({'type': 'error', 'message': 'unexpected'});
          }
        }
      });

      final driver = ScenarioDriver(
        serverUrl: server.url,
        token: '',
        pipelineId: 'pipe-x',
        projectId: 'proj-x',
      );

      // A tiny scenario: trigger, then wait for analyse=completed with a short
      // timeout. The server keeps analyse `running`, so the step fails.
      final scenario = TestCase(
        name: 'failing',
        description: '',
        agent: 'mock',
        steps: const [
          TriggerStep(),
          WaitStateStep(node: 'analyse', state: 'completed', timeoutSeconds: 2),
        ],
      );

      final result = await driver.run(scenario);

      expect(result.passed, isFalse);
      final failure = result.failure!;
      expect(failure.stepLabel, 'wait_state: analyse → completed');
      expect(failure.node, 'analyse');
      expect(failure.expected, 'completed');
      expect(failure.observed, 'running');

      final formatted = failure.toString();
      expect(formatted, contains('node=analyse'));
      expect(formatted, contains('expected=completed'));
      expect(formatted, contains('observed=running'));
    });
  });
}
