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

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../auth/auth_controller.dart';
import '../config/server_config.dart';
import '../models/pipeline.dart';
import '../models/project.dart';
import 'test_case_model.dart';
import 'test_runner_api_service.dart';

/// Manages the state and execution lifecycle for the pipeline test runner
/// dialog (REQ-PLATFORM-018 AC-003, AC-004).
///
/// Phases:
///   1. [TestRunnerPhase.loading] — fetching the list of test cases from server
///   2. [TestRunnerPhase.selecting] — user selects a test case and agent mode
///   3. [TestRunnerPhase.running] — test execution in progress (live step feed)
///   4. [TestRunnerPhase.done] — execution finished (pass or fail)
class TestRunnerController extends ChangeNotifier {
  TestRunnerController({
    required this.project,
    required this.pipeline,
    required TestRunnerApiService apiService,
    required ServerConfig serverConfig,
    required AuthController authController,
  })  : _apiService = apiService,
        _serverConfig = serverConfig,
        _authController = authController;

  final Project project;
  final Pipeline pipeline;
  final TestRunnerApiService _apiService;
  final ServerConfig _serverConfig;
  final AuthController _authController;

  TestRunnerPhase _phase = TestRunnerPhase.loading;
  String? _error;
  List<TestCaseSummary> _testCases = [];
  TestCaseSummary? _selectedCase;
  bool _useMockAgent = true;
  List<TestStepResult> _stepResults = [];
  // ID of a run that was active when the test run started. Exposed to the UI
  // so a warning banner can inform the user. The server does not currently
  // support run cancellation; the prior run continues executing (Issue #2,
  // OQ-002 limitation: cancel not yet supported by the server API).
  String? _priorActiveRunId;

  // Active WebSocket channel kept alive for the duration of a test run.
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _channelSub;
  bool _disposed = false;

  TestRunnerPhase get phase => _phase;
  String? get error => _error;
  List<TestCaseSummary> get testCases => List.unmodifiable(_testCases);
  TestCaseSummary? get selectedCase => _selectedCase;
  bool get useMockAgent => _useMockAgent;
  List<TestStepResult> get stepResults => List.unmodifiable(_stepResults);
  String? get priorActiveRunId => _priorActiveRunId;

  // Widget keys for integration tests.
  static const testCaseListKey = Key('test-runner-case-list');
  static const agentToggleKey = Key('test-runner-agent-toggle');
  static const runButtonKey = Key('test-runner-run-button');
  static const closeButtonKey = Key('test-runner-close-button');
  static const stepListKey = Key('test-runner-step-list');

  void initialize() {
    _loadTestCases();
  }

  Future<void> _loadTestCases() async {
    if (_disposed) return;
    _phase = TestRunnerPhase.loading;
    _error = null;
    notifyListeners();
    try {
      final cases = await _apiService.listTestCases(pipeline.id);
      if (_disposed) return;
      _testCases = cases;
      _selectedCase = cases.isNotEmpty ? cases.first : null;
      _phase = TestRunnerPhase.selecting;
    } catch (e) {
      if (_disposed) return;
      _error = e.toString();
      _phase = TestRunnerPhase.selecting;
    }
    notifyListeners();
  }

  void selectCase(TestCaseSummary summary) {
    _selectedCase = summary;
    notifyListeners();
  }

  void setUseMockAgent(bool value) {
    _useMockAgent = value;
    notifyListeners();
  }

  Future<void> startRun() async {
    final selected = _selectedCase;
    if (selected == null) return;
    if (_disposed) return;

    _phase = TestRunnerPhase.running;
    _stepResults = [];
    _priorActiveRunId = null;
    _error = null;
    notifyListeners();

    try {
      final testCase = await _apiService.readTestCase(pipeline.id, selected.filename);
      if (_disposed) return;
      _stepResults = testCase.steps
          .map((s) => TestStepResult(step: s, status: TestStepStatus.pending))
          .toList();
      notifyListeners();

      await _executeTestCase(testCase);
    } catch (e) {
      if (_disposed) return;
      _error = e.toString();
    }

    if (!_disposed) {
      _phase = TestRunnerPhase.done;
      notifyListeners();
    }
  }

  Future<void> _executeTestCase(TestCase testCase) async {
    final token = _authController.token;
    if (token == null) throw TestRunnerApiException('Not authenticated');

    final wsUrl = _toWebSocketUrl(_serverConfig.url);
    final channel = WebSocketChannel.connect(Uri.parse(wsUrl));
    _channel = channel;

    try {
      final messages = channel.stream
          .map((raw) => jsonDecode(raw as String) as Map<String, dynamic>)
          .asBroadcastStream();

      // Authenticate.
      channel.sink.add(jsonEncode({'type': 'resume', 'session_token': token}));
      final authResult = await messages
          .firstWhere(
            (msg) => msg['type'] == 'auth_ok' || msg['type'] == 'auth_error',
          )
          .timeout(const Duration(seconds: 10));
      if (authResult['type'] == 'auth_error') {
        throw TestRunnerApiException(authResult['error'] as String);
      }

      // OQ-002 resolution (b, partial): detect and surface prior active runs.
      // A full cancel requires a server-side cancel command not yet available.
      await _cancelActiveRunIfAny(channel, messages);

      String? runId;
      bool firstFailure = false;

      for (var i = 0; i < _stepResults.length; i++) {
        if (_disposed) return;
        if (firstFailure) {
          _updateStep(i, TestStepStatus.skipped);
          continue;
        }

        _updateStep(i, TestStepStatus.running);

        try {
          runId = await _executeStep(
            step: _stepResults[i].step,
            channel: channel,
            messages: messages,
            runId: runId,
          );
          _updateStep(i, TestStepStatus.pass);
        } catch (e) {
          _updateStep(i, TestStepStatus.fail, reason: e.toString());
          firstFailure = true;
        }
      }
    } on TimeoutException {
      throw TestRunnerApiException('Server did not respond in time');
    } finally {
      _channel = null;
      await channel.sink.close();
    }
  }

  Future<void> _cancelActiveRunIfAny(
    WebSocketChannel channel,
    Stream<Map<String, dynamic>> messages,
  ) async {
    channel.sink.add(jsonEncode({
      'type': 'runs.list',
      'pipeline_id': pipeline.id,
      'project_id': project.id,
      'status': 'running',
      'page_size': 1,
    }));

    final resp = await messages
        .firstWhere(
          (msg) => msg['type'] == 'runs_list' || msg['type'] == 'error',
        )
        .timeout(const Duration(seconds: 10));

    if (resp['type'] == 'error') return;

    final runs = resp['runs'] as List<dynamic>? ?? [];
    if (runs.isNotEmpty) {
      final runId = (runs.first as Map<String, dynamic>)['id'] as String?;
      if (runId != null) {
        // Store for display in warning banner. The run is NOT cancelled —
        // the server API does not yet support run cancellation.
        _priorActiveRunId = runId;
      }
    }
  }

  /// Executes a single test step and returns the current [runId].
  Future<String?> _executeStep({
    required TestStep step,
    required WebSocketChannel channel,
    required Stream<Map<String, dynamic>> messages,
    required String? runId,
  }) async {
    if (step is TriggerStep) {
      return _executeTrigger(step, channel, messages);
    }
    if (step is WaitStateStep) {
      await _executeWaitState(step, channel, messages, runId!);
      return runId;
    }
    if (step is HitlSendStep) {
      await _executeHitlSend(step, channel, messages, runId!);
      return runId;
    }
    if (step is HitlAcceptStep) {
      await _executeHitlAccept(step, channel, messages, runId!);
      return runId;
    }
    if (step is HitlChoiceStep) {
      await _executeHitlChoice(step, channel, messages, runId!);
      return runId;
    }
    if (step is AssertOutputStep) {
      await _executeAssertOutput(step, channel, messages, runId!);
      return runId;
    }
    if (step is AssertStateStep) {
      await _executeAssertState(step, channel, messages, runId!);
      return runId;
    }
    if (step is AssertVariableStep) {
      await _executeAssertVariable(step, channel, messages, runId!);
      return runId;
    }
    if (step is WaitRunStateStep) {
      await _executeWaitRunState(step, channel, messages, runId!);
      return runId;
    }
    throw TestRunnerApiException('Unknown step type: ${step.runtimeType}');
  }

  // AC-007: trigger with binding_profile based on agent mode.
  Future<String> _executeTrigger(
    TriggerStep step,
    WebSocketChannel channel,
    Stream<Map<String, dynamic>> messages,
  ) async {
    final bindingProfile = _useMockAgent ? 'mock' : 'default';
    channel.sink.add(jsonEncode({
      'type': 'trigger_pipeline',
      'pipeline_id': pipeline.id,
      'binding_profile': bindingProfile,
      if (step.inputs.isNotEmpty) 'inputs': step.inputs,
    }));
    final resp = await messages
        .firstWhere(
          (msg) =>
              msg['type'] == 'pipeline_triggered' || msg['type'] == 'error',
        )
        .timeout(const Duration(seconds: 15));
    if (resp['type'] == 'error') {
      throw TestRunnerApiException(resp['message'] as String);
    }
    return resp['run_id'] as String;
  }

  Future<void> _executeWaitState(
    WaitStateStep step,
    WebSocketChannel channel,
    Stream<Map<String, dynamic>> messages,
    String runId,
  ) async {
    final deadline = DateTime.now().add(Duration(seconds: step.timeoutSeconds));
    while (DateTime.now().isBefore(deadline)) {
      if (_disposed) return;
      channel.sink.add(jsonEncode({
        'type': 'runs.dag',
        'run_id': runId,
        'project_id': project.id,
      }));
      final resp = await messages
          .firstWhere(
            (msg) => msg['type'] == 'run_dag' || msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 10));
      if (resp['type'] == 'error') {
        throw TestRunnerApiException(resp['message'] as String);
      }
      final dag = resp['dag'] as Map<String, dynamic>;
      final nodes = dag['nodes'] as List<dynamic>? ?? [];
      final target = nodes
          .whereType<Map<String, dynamic>>()
          .where((n) => n['id'] == step.node || n['short_id'] == step.node)
          .firstOrNull;

      // not_started is a synthetic state meaning the node never ran.
      if (step.state == 'not_started') {
        if (target == null || _isNotStarted(target['status'] as String?)) {
          return;
        }
        throw TestRunnerApiException(
          'Node ${step.node} has state ${target['status']} but expected not_started',
        );
      }

      if (target != null && target['status'] == step.state) return;
      await Future.delayed(const Duration(milliseconds: 750));
    }
    throw TestRunnerApiException(
      'Timeout waiting for node ${step.node} to reach ${step.state}',
    );
  }

  Future<void> _executeHitlSend(
    HitlSendStep step,
    WebSocketChannel channel,
    Stream<Map<String, dynamic>> messages,
    String runId,
  ) async {
    final nodeRunId = await _resolveNodeRunId(step.node, channel, messages, runId);
    channel.sink.add(jsonEncode({
      'type': 'hitl.respond.message',
      'run_id': runId,
      'node_run_id': nodeRunId,
      'response': step.message,
      'turn_index': 0,
    }));
    final resp = await messages
        .firstWhere(
          (msg) =>
              msg['type'] == 'hitl.respond.message_ok' ||
              msg['type'] == 'error',
        )
        .timeout(const Duration(seconds: 15));
    if (resp['type'] == 'error') {
      throw TestRunnerApiException(resp['message'] as String);
    }
  }

  Future<void> _executeHitlAccept(
    HitlAcceptStep step,
    WebSocketChannel channel,
    Stream<Map<String, dynamic>> messages,
    String runId,
  ) async {
    final nodeRunId = await _resolveNodeRunId(step.node, channel, messages, runId);
    channel.sink.add(jsonEncode({
      'type': 'hitl.respond.accept',
      'run_id': runId,
      'node_run_id': nodeRunId,
      'turn_index': 0,
    }));
    final resp = await messages
        .firstWhere(
          (msg) =>
              msg['type'] == 'hitl.respond.accept_ok' ||
              msg['type'] == 'error',
        )
        .timeout(const Duration(seconds: 15));
    if (resp['type'] == 'error') {
      throw TestRunnerApiException(resp['message'] as String);
    }
  }

  // hitl_choice: the mock review node accepts a message containing the choice
  // text, then hitl_accept finalises it. For real nodes, send the choice as
  // the HITL message and then accept.
  Future<void> _executeHitlChoice(
    HitlChoiceStep step,
    WebSocketChannel channel,
    Stream<Map<String, dynamic>> messages,
    String runId,
  ) async {
    final nodeRunId = await _resolveNodeRunId(step.node, channel, messages, runId);
    channel.sink.add(jsonEncode({
      'type': 'hitl.respond.message',
      'run_id': runId,
      'node_run_id': nodeRunId,
      'response': step.choice,
      'turn_index': 0,
    }));
    final sendResp = await messages
        .firstWhere(
          (msg) =>
              msg['type'] == 'hitl.respond.message_ok' ||
              msg['type'] == 'error',
        )
        .timeout(const Duration(seconds: 15));
    if (sendResp['type'] == 'error') {
      throw TestRunnerApiException(sendResp['message'] as String);
    }
    channel.sink.add(jsonEncode({
      'type': 'hitl.respond.accept',
      'run_id': runId,
      'node_run_id': nodeRunId,
      'turn_index': 0,
    }));
    final acceptResp = await messages
        .firstWhere(
          (msg) =>
              msg['type'] == 'hitl.respond.accept_ok' ||
              msg['type'] == 'error',
        )
        .timeout(const Duration(seconds: 15));
    if (acceptResp['type'] == 'error') {
      throw TestRunnerApiException(acceptResp['message'] as String);
    }
  }

  Future<void> _executeAssertOutput(
    AssertOutputStep step,
    WebSocketChannel channel,
    Stream<Map<String, dynamic>> messages,
    String runId,
  ) async {
    channel.sink.add(jsonEncode({
      'type': 'runs.get',
      'run_id': runId,
      'project_id': project.id,
    }));
    final resp = await messages
        .firstWhere((msg) => msg['type'] == 'run' || msg['type'] == 'error')
        .timeout(const Duration(seconds: 10));
    if (resp['type'] == 'error') {
      throw TestRunnerApiException(resp['message'] as String);
    }
    final run = resp['run'] as Map<String, dynamic>;
    final nodeRuns = run['node_runs'] as List<dynamic>? ?? [];
    final target = nodeRuns
        .whereType<Map<String, dynamic>>()
        .where((nr) => nr['node_id'] == step.node || nr['short_id'] == step.node)
        .firstOrNull;
    if (target == null) {
      throw TestRunnerApiException(
        'Node ${step.node} has no node_run entry for assert_output',
      );
    }
    final output = (target['output'] as String? ?? '').toLowerCase();
    for (final expected in step.contains) {
      if (!output.contains(expected.toLowerCase())) {
        throw TestRunnerApiException(
          'Output of ${step.node} does not contain "$expected"; '
          'actual output: ${target['output'] ?? "(empty)"}',
        );
      }
    }
  }

  Future<void> _executeAssertState(
    AssertStateStep step,
    WebSocketChannel channel,
    Stream<Map<String, dynamic>> messages,
    String runId,
  ) async {
    channel.sink.add(jsonEncode({
      'type': 'runs.dag',
      'run_id': runId,
      'project_id': project.id,
    }));
    final resp = await messages
        .firstWhere(
          (msg) => msg['type'] == 'run_dag' || msg['type'] == 'error',
        )
        .timeout(const Duration(seconds: 10));
    if (resp['type'] == 'error') {
      throw TestRunnerApiException(resp['message'] as String);
    }
    final dag = resp['dag'] as Map<String, dynamic>;
    final nodes = dag['nodes'] as List<dynamic>? ?? [];
    final target = nodes
        .whereType<Map<String, dynamic>>()
        .where((n) => n['id'] == step.node || n['short_id'] == step.node)
        .firstOrNull;

    if (step.state == 'not_started') {
      if (target == null || _isNotStarted(target['status'] as String?)) return;
      throw TestRunnerApiException(
        'Node ${step.node} has state ${target['status']} but expected not_started',
      );
    }

    final actualState = target?['status'] as String?;
    if (actualState != step.state) {
      throw TestRunnerApiException(
        'Node ${step.node} is in state ${actualState ?? "not present"}, '
        'expected ${step.state}',
      );
    }
  }

  Future<void> _executeAssertVariable(
    AssertVariableStep step,
    WebSocketChannel channel,
    Stream<Map<String, dynamic>> messages,
    String runId,
  ) async {
    final nodeRunId = await _resolveNodeRunId(step.node, channel, messages, runId);
    channel.sink.add(jsonEncode({
      'type': 'node_run.draft.get',
      'node_run_id': nodeRunId,
    }));
    final resp = await messages
        .firstWhere(
          (msg) =>
              msg['type'] == 'node_run.draft' || msg['type'] == 'error',
        )
        .timeout(const Duration(seconds: 10));
    if (resp['type'] == 'error') {
      throw TestRunnerApiException(resp['message'] as String);
    }
    final draft = resp['draft'] as Map<String, dynamic>?;
    if (draft == null) {
      throw TestRunnerApiException(
        'No draft available for node ${step.node} (assert_variable)',
      );
    }
    final variables = draft['variables'] as Map<String, dynamic>? ?? {};
    final actual = variables[step.key]?.toString();
    if (actual != step.value) {
      throw TestRunnerApiException(
        'Variable ${step.node}.${step.key} = ${actual ?? "(missing)"}, '
        'expected "${step.value}"',
      );
    }
  }

  Future<void> _executeWaitRunState(
    WaitRunStateStep step,
    WebSocketChannel channel,
    Stream<Map<String, dynamic>> messages,
    String runId,
  ) async {
    final deadline = DateTime.now().add(Duration(seconds: step.timeoutSeconds));
    while (DateTime.now().isBefore(deadline)) {
      if (_disposed) return;
      channel.sink.add(jsonEncode({
        'type': 'runs.get',
        'run_id': runId,
        'project_id': project.id,
      }));
      final resp = await messages
          .firstWhere(
            (msg) => msg['type'] == 'run' || msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 10));
      if (resp['type'] == 'error') {
        throw TestRunnerApiException(resp['message'] as String);
      }
      final run = resp['run'] as Map<String, dynamic>;
      if (run['status'] == step.state) return;
      await Future.delayed(const Duration(milliseconds: 750));
    }
    throw TestRunnerApiException(
      'Timeout waiting for run to reach state ${step.state}',
    );
  }

  Future<String> _resolveNodeRunId(
    String nodeId,
    WebSocketChannel channel,
    Stream<Map<String, dynamic>> messages,
    String runId,
  ) async {
    channel.sink.add(jsonEncode({
      'type': 'runs.get',
      'run_id': runId,
      'project_id': project.id,
    }));
    final resp = await messages
        .firstWhere((msg) => msg['type'] == 'run' || msg['type'] == 'error')
        .timeout(const Duration(seconds: 10));
    if (resp['type'] == 'error') {
      throw TestRunnerApiException(resp['message'] as String);
    }
    final run = resp['run'] as Map<String, dynamic>;
    final nodeRuns = run['node_runs'] as List<dynamic>? ?? [];
    final match = nodeRuns
        .whereType<Map<String, dynamic>>()
        .where(
          (nr) =>
              nr['node_id'] == nodeId || nr['short_id'] == nodeId,
        )
        .firstOrNull;
    if (match == null) {
      throw TestRunnerApiException(
        'No node_run found for node $nodeId in run $runId',
      );
    }
    return match['id'] as String;
  }

  bool _isNotStarted(String? status) {
    return status == null || status == 'pending' || status == 'not_started';
  }

  void _updateStep(int index, TestStepStatus status, {String? reason}) {
    if (_disposed) return;
    final existing = _stepResults[index];
    _stepResults[index] = existing.copyWith(
      status: status,
      failureReason: reason,
    );
    notifyListeners();
  }

  // Cancels the in-flight test run from the client side: closes the WebSocket
  // and marks pending steps as skipped. Note: the server-side pipeline run
  // continues executing because the server API does not currently support run
  // cancellation (AC-004 / Issue #4: client-side cleanup only).
  void cancelRun() {
    final ch = _channel;
    if (ch != null) {
      ch.sink.close();
      _channel = null;
    }
    // Mark all running/pending steps as skipped.
    for (var i = 0; i < _stepResults.length; i++) {
      final r = _stepResults[i];
      if (r.status == TestStepStatus.running ||
          r.status == TestStepStatus.pending) {
        _stepResults[i] = r.copyWith(status: TestStepStatus.skipped);
      }
    }
    _phase = TestRunnerPhase.done;
    notifyListeners();
  }

  String _toWebSocketUrl(String httpUrl) {
    if (httpUrl.startsWith('https://')) {
      return 'wss://${httpUrl.substring(8)}';
    }
    return 'ws://${httpUrl.substring(7)}';
  }

  @override
  void dispose() {
    _disposed = true;
    _channelSub?.cancel();
    _channel?.sink.close();
    super.dispose();
  }
}

enum TestRunnerPhase { loading, selecting, running, done }
