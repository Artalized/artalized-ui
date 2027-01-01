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

// REQ-PLATFORM-018: unit tests for the test runner model and controller.
//
// Covers:
//   AC-003 — controller transitions on load; case selection; agent toggle
//   AC-004 — step result lifecycle (TestStepResult copyWith)
//   AC-007 — agent mode toggle (mock vs real)

import 'package:artalized_ui/src/auth/auth_client.dart';
import 'package:artalized_ui/src/auth/auth_controller.dart';
import 'package:artalized_ui/src/config/server_config.dart';
import 'package:artalized_ui/src/models/pipeline.dart';
import 'package:artalized_ui/src/models/project.dart';
import 'package:artalized_ui/src/test_runner/test_case_model.dart';
import 'package:artalized_ui/src/test_runner/test_runner_api_service.dart';
import 'package:artalized_ui/src/test_runner/test_runner_controller.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAuthClient implements AuthClient {
  @override
  Future<AuthResult> login() async => const AuthResult(token: 't', userId: 'u');

  @override
  Future<void> logout() async {}
}

class _FakeTestRunnerApiService implements TestRunnerApiService {
  _FakeTestRunnerApiService({
    this.testCases = const [],
    this.shouldThrow = false,
  });

  final List<TestCaseSummary> testCases;
  final bool shouldThrow;

  @override
  Future<List<TestCaseSummary>> listTestCases(String pipelineId) async {
    if (shouldThrow) throw TestRunnerApiException('Network error');
    return testCases;
  }

  @override
  Future<TestCase> readTestCase(String pipelineId, String caseName) async {
    if (shouldThrow) throw TestRunnerApiException('Network error');
    return const TestCase(name: '', description: '', agent: 'mock', steps: []);
  }
}

Pipeline _pipe(String status) => Pipeline(
      id: 'pipeline-1',
      pipelineConfig: 'pipelines/development.yaml',
      status: status,
    );

const _project = Project(
  id: 'project-1',
  name: 'Test Project',
  workspacePath: '/ws',
  createdAt: '2025-01-01T00:00:00Z',
  updatedAt: '2025-01-01T00:00:00Z',
  status: 'active',
);

TestRunnerController _makeController({
  List<TestCaseSummary> testCases = const [],
  bool shouldThrow = false,
  String pipelineStatus = 'registered',
}) {
  return TestRunnerController(
    project: _project,
    pipeline: _pipe(pipelineStatus),
    apiService: _FakeTestRunnerApiService(
      testCases: testCases,
      shouldThrow: shouldThrow,
    ),
    serverConfig: ServerConfig(initialUrl: 'ws://localhost:8765'),
    authController: AuthController(_FakeAuthClient()),
  );
}

void main() {
  group('TestCaseModel', () {
    test('TestStep.fromJson parses trigger', () {
      final step = TestStep.fromJson({'trigger': {'inputs': {'key': 'val'}}});
      expect(step, isA<TriggerStep>());
      expect((step as TriggerStep).inputs, {'key': 'val'});
    });

    test('TestStep.fromJson parses wait_state', () {
      final step = TestStep.fromJson({
        'wait_state': {'node': 'build', 'state': 'completed', 'timeout_s': 45},
      });
      expect(step, isA<WaitStateStep>());
      final ws = step as WaitStateStep;
      expect(ws.node, 'build');
      expect(ws.state, 'completed');
      expect(ws.timeoutSeconds, 45);
    });

    test('TestStep.fromJson defaults timeout to 30 for wait_state', () {
      final step = TestStep.fromJson({
        'wait_state': {'node': 'n', 'state': 'running'},
      });
      expect((step as WaitStateStep).timeoutSeconds, 30);
    });

    test('TestStep.fromJson parses hitl_send', () {
      final step = TestStep.fromJson({
        'hitl_send': {'node': 'review', 'message': 'approve'},
      });
      expect(step, isA<HitlSendStep>());
      expect((step as HitlSendStep).message, 'approve');
    });

    test('TestStep.fromJson parses hitl_accept', () {
      final step = TestStep.fromJson({'hitl_accept': {'node': 'review'}});
      expect(step, isA<HitlAcceptStep>());
      expect((step as HitlAcceptStep).node, 'review');
    });

    test('TestStep.fromJson parses hitl_choice', () {
      final step = TestStep.fromJson({
        'hitl_choice': {'node': 'approve', 'choice': 'Approve'},
      });
      expect(step, isA<HitlChoiceStep>());
      expect((step as HitlChoiceStep).choice, 'Approve');
    });

    test('TestStep.fromJson parses assert_output with string contains', () {
      final step = TestStep.fromJson({
        'assert_output': {'node': 'notify', 'contains': 'approved'},
      });
      expect(step, isA<AssertOutputStep>());
      expect((step as AssertOutputStep).contains, ['approved']);
    });

    test('TestStep.fromJson parses assert_output with list contains', () {
      final step = TestStep.fromJson({
        'assert_output': {
          'node': 'notify',
          'contains': ['alpha', 'beta'],
        },
      });
      expect((step as AssertOutputStep).contains, ['alpha', 'beta']);
    });

    test('TestStep.fromJson parses assert_state', () {
      final step = TestStep.fromJson({
        'assert_state': {'node': 'build', 'state': 'completed'},
      });
      expect(step, isA<AssertStateStep>());
      expect((step as AssertStateStep).state, 'completed');
    });

    test('TestStep.fromJson parses assert_variable', () {
      final step = TestStep.fromJson({
        'assert_variable': {'node': 'review', 'key': 'decision', 'value': 'approved'},
      });
      expect(step, isA<AssertVariableStep>());
      final av = step as AssertVariableStep;
      expect(av.key, 'decision');
      expect(av.value, 'approved');
    });

    test('TestStep.fromJson parses wait_run_state', () {
      final step = TestStep.fromJson({
        'wait_run_state': {'state': 'completed'},
      });
      expect(step, isA<WaitRunStateStep>());
      expect((step as WaitRunStateStep).state, 'completed');
    });

    test('TestStep.fromJson parses wait_run_state default timeout to 60', () {
      final step = TestStep.fromJson({'wait_run_state': {'state': 'completed'}});
      expect((step as WaitRunStateStep).timeoutSeconds, 60);
    });

    test('TestStep.fromJson returns UnknownStep for unrecognised key', () {
      final step = TestStep.fromJson({'future_step': {'foo': 'bar'}});
      expect(step, isA<UnknownStep>());
    });

    test('TestCase.fromJson defaults agent to mock', () {
      final tc = TestCase.fromJson({'name': 'Test', 'steps': []});
      expect(tc.agent, 'mock');
      expect(tc.steps, isEmpty);
    });

    test('TestCase.fromJson parses explicit agent value', () {
      final tc = TestCase.fromJson({
        'name': 'T',
        'agent': 'real',
        'steps': [],
      });
      expect(tc.agent, 'real');
    });

    test('TestCase.fromJson parses steps list', () {
      final tc = TestCase.fromJson({
        'name': 'T',
        'steps': [
          {'trigger': {}},
          {'wait_state': {'node': 'n', 'state': 's'}},
        ],
      });
      expect(tc.steps, hasLength(2));
      expect(tc.steps[0], isA<TriggerStep>());
      expect(tc.steps[1], isA<WaitStateStep>());
    });

    test('TestStepResult copyWith updates status, preserves step', () {
      const step = TriggerStep();
      const result = TestStepResult(step: step, status: TestStepStatus.pending);
      final updated = result.copyWith(status: TestStepStatus.pass);
      expect(updated.step, same(step));
      expect(updated.status, TestStepStatus.pass);
      expect(updated.failureReason, isNull);
    });

    test('TestStepResult copyWith sets failureReason', () {
      const step = TriggerStep();
      const result = TestStepResult(step: step, status: TestStepStatus.running);
      final updated = result.copyWith(
        status: TestStepStatus.fail,
        failureReason: 'timed out',
      );
      expect(updated.failureReason, 'timed out');
    });
  });

  group('TestRunnerController', () {
    test('starts in loading phase', () {
      final controller = _makeController();
      expect(controller.phase, TestRunnerPhase.loading);
      controller.dispose();
    });

    test('loads test cases and transitions to selecting phase', () async {
      const summary = TestCaseSummary(
        filename: 'happy.yaml',
        name: 'Happy Path',
        description: 'Full run',
      );
      final controller = _makeController(testCases: [summary]);
      controller.initialize();
      await Future.delayed(Duration.zero);
      expect(controller.phase, TestRunnerPhase.selecting);
      expect(controller.testCases, hasLength(1));
      expect(controller.selectedCase?.filename, 'happy.yaml');
      controller.dispose();
    });

    test('auto-selects first case after loading', () async {
      final cases = [
        const TestCaseSummary(filename: 'a.yaml', name: 'A', description: ''),
        const TestCaseSummary(filename: 'b.yaml', name: 'B', description: ''),
      ];
      final controller = _makeController(testCases: cases);
      controller.initialize();
      await Future.delayed(Duration.zero);
      expect(controller.selectedCase?.filename, 'a.yaml');
      controller.dispose();
    });

    test('sets error string and transitions to selecting on load failure', () async {
      final controller = _makeController(shouldThrow: true);
      controller.initialize();
      await Future.delayed(Duration.zero);
      expect(controller.phase, TestRunnerPhase.selecting);
      expect(controller.error, isNotNull);
      expect(controller.testCases, isEmpty);
      controller.dispose();
    });

    test('useMockAgent defaults to true', () {
      final controller = _makeController();
      expect(controller.useMockAgent, isTrue);
      controller.dispose();
    });

    test('setUseMockAgent toggles agent mode', () {
      final controller = _makeController();
      controller.setUseMockAgent(false);
      expect(controller.useMockAgent, isFalse);
      controller.setUseMockAgent(true);
      expect(controller.useMockAgent, isTrue);
      controller.dispose();
    });

    test('selectCase updates selectedCase', () async {
      const caseA = TestCaseSummary(filename: 'a.yaml', name: 'A', description: '');
      const caseB = TestCaseSummary(filename: 'b.yaml', name: 'B', description: '');
      final controller = _makeController(testCases: [caseA, caseB]);
      controller.initialize();
      await Future.delayed(Duration.zero);
      controller.selectCase(caseB);
      expect(controller.selectedCase?.filename, 'b.yaml');
      controller.dispose();
    });

    test('stepResults is empty before a run starts', () async {
      final controller = _makeController(
        testCases: [
          const TestCaseSummary(filename: 'x.yaml', name: 'X', description: ''),
        ],
      );
      controller.initialize();
      await Future.delayed(Duration.zero);
      expect(controller.stepResults, isEmpty);
      controller.dispose();
    });
  });
}
