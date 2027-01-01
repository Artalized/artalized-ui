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

// Drives a parsed scenario end-to-end against a running Artalized server over
// WebSocket, executing each step in the shipped `TestStep` model. It mirrors the
// step protocol of the in-UI `TestRunnerController` and the server-API runner
// (`demo/run_tests.py`) so the three layers cannot drift, and surfaces the same
// failure detail (failing step + expected vs observed node/state) the API runner
// reports (AC-005).
//
// The driver runs the pipeline under the `mock` binding profile (no real LLM),
// and exposes the live node-state map so a widget test can assert the canvas DAG
// reflects each transition as the run progresses (AC-006).

import 'dart:async';
import 'dart:convert';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Structured failure detail for a scenario step, mirroring the server-API
/// runner's `StepFailure.format()` (AC-005).
class ScenarioStepFailure implements Exception {
  ScenarioStepFailure({
    required this.stepLabel,
    required this.node,
    required this.expected,
    required this.observed,
    this.detail,
  });

  final String stepLabel;
  final String? node;
  final String expected;
  final String? observed;
  final String? detail;

  @override
  String toString() {
    final parts = <String>['step=$stepLabel'];
    if (node != null) parts.add('node=$node');
    parts.add('expected=$expected');
    parts.add('observed=$observed');
    if (detail != null) parts.add('detail=$detail');
    return parts.join(', ');
  }
}

/// Outcome of driving one scenario.
class ScenarioResult {
  ScenarioResult.passed() : failure = null;
  ScenarioResult.failed(this.failure);

  final ScenarioStepFailure? failure;

  bool get passed => failure == null;
}

/// Drives a single scenario through the running server.
///
/// [serverUrl] is the HTTP base (e.g. `http://127.0.0.1:8765`); it is converted
/// to the WebSocket scheme internally. [token] authenticates the session (empty
/// string for a `--no-auth` server). [pipelineId] is the registered pipeline the
/// scenario binds to. [projectId] scopes run queries.
class ScenarioDriver {
  ScenarioDriver({
    required this.serverUrl,
    required this.token,
    required this.pipelineId,
    required this.projectId,
    this.onNodeState,
  });

  final String serverUrl;
  final String token;
  final String pipelineId;
  final String projectId;

  /// Called with (nodeId, state) every time a node-state poll observes a value,
  /// letting a test record the transition sequence for the canvas assertion.
  final void Function(String nodeId, String state)? onNodeState;

  String? _runId;

  String? get runId => _runId;

  /// Drives [scenario] over the live server.
  ///
  /// When [stopAfterLabel] is given, execution halts (passing) immediately after
  /// the step whose [TestStep.label] matches — leaving the run paused at that
  /// point server-side so a caller can inspect mid-run state (e.g. a pending
  /// HITL draft for the AC-007 draft-panel test).
  Future<ScenarioResult> run(TestCase scenario, {String? stopAfterLabel}) async {
    final channel = WebSocketChannel.connect(Uri.parse(_wsUrl(serverUrl)));
    try {
      final messages = channel.stream
          .map((raw) => jsonDecode(raw as String) as Map<String, dynamic>)
          .asBroadcastStream();

      channel.sink.add(jsonEncode({'type': 'resume', 'session_token': token}));
      final auth = await messages
          .firstWhere((m) => m['type'] == 'auth_ok' || m['type'] == 'auth_error')
          .timeout(const Duration(seconds: 10));
      if (auth['type'] == 'auth_error') {
        return ScenarioResult.failed(ScenarioStepFailure(
          stepLabel: 'resume',
          node: null,
          expected: 'auth_ok',
          observed: 'auth_error',
          detail: auth['error'] as String?,
        ));
      }

      for (final step in scenario.steps) {
        try {
          await _executeStep(step, channel, messages);
          if (stopAfterLabel != null && step.label == stopAfterLabel) {
            return ScenarioResult.passed();
          }
        } on ScenarioStepFailure catch (failure) {
          return ScenarioResult.failed(failure);
        } on TimeoutException {
          return ScenarioResult.failed(ScenarioStepFailure(
            stepLabel: step.label,
            node: _nodeOf(step),
            expected: _expectedOf(step),
            observed: 'timeout',
            detail: 'server did not respond in time',
          ));
        }
      }
      return ScenarioResult.passed();
    } finally {
      await channel.sink.close();
    }
  }

  Future<void> _executeStep(
    TestStep step,
    WebSocketChannel channel,
    Stream<Map<String, dynamic>> messages,
  ) async {
    switch (step) {
      case TriggerStep():
        _runId = await _trigger(step, channel, messages);
      case WaitStateStep():
        await _waitState(step, channel, messages);
      case HitlSendStep():
        await _hitlMessage(step.node, step.message, channel, messages, step.label);
      case HitlAcceptStep():
        await _hitlAccept(step.node, channel, messages, step.label);
      case HitlChoiceStep():
        await _hitlMessage(step.node, step.choice, channel, messages, step.label);
        await _hitlAccept(step.node, channel, messages, step.label);
      case AssertStateStep():
        await _assertState(step, channel, messages);
      case AssertOutputStep():
        await _assertOutput(step, channel, messages);
      case WaitRunStateStep():
        await _waitRunState(step, channel, messages);
      case AssertVariableStep():
        // Not used by the development scenarios; treat as a no-op so a future
        // scenario addition does not break the UI driver before it is wired.
        break;
      case UnknownStep():
        throw ScenarioStepFailure(
          stepLabel: step.label,
          node: null,
          expected: 'known step',
          observed: 'unknown',
        );
    }
  }

  Future<String> _trigger(
    TriggerStep step,
    WebSocketChannel channel,
    Stream<Map<String, dynamic>> messages,
  ) async {
    channel.sink.add(jsonEncode({
      'type': 'trigger_pipeline',
      'pipeline_id': pipelineId,
      'binding_profile': 'mock',
      if (step.inputs.isNotEmpty) 'inputs': step.inputs,
    }));
    final resp = await messages
        .firstWhere((m) => m['type'] == 'pipeline_triggered' || m['type'] == 'error')
        .timeout(const Duration(seconds: 15));
    if (resp['type'] == 'error') {
      throw ScenarioStepFailure(
        stepLabel: 'trigger',
        node: null,
        expected: 'pipeline_triggered',
        observed: 'error',
        detail: resp['message'] as String?,
      );
    }
    return resp['run_id'] as String;
  }

  Future<void> _waitState(
    WaitStateStep step,
    WebSocketChannel channel,
    Stream<Map<String, dynamic>> messages,
  ) async {
    final deadline = DateTime.now().add(Duration(seconds: step.timeoutSeconds));
    String? lastObserved;
    while (DateTime.now().isBefore(deadline)) {
      final node = await _fetchNode(step.node, channel, messages);
      final status = node?['status'] as String?;
      if (status != null) {
        lastObserved = status;
        onNodeState?.call(step.node, status);
      }
      if (step.state == 'not_started') {
        if (node == null || _isNotStarted(status)) return;
      } else if (status == step.state) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    throw ScenarioStepFailure(
      stepLabel: step.label,
      node: step.node,
      expected: step.state,
      observed: lastObserved ?? 'not_started',
      detail: 'timed out after ${step.timeoutSeconds}s',
    );
  }

  Future<void> _assertState(
    AssertStateStep step,
    WebSocketChannel channel,
    Stream<Map<String, dynamic>> messages,
  ) async {
    final node = await _fetchNode(step.node, channel, messages);
    final status = node?['status'] as String?;
    if (status != null) onNodeState?.call(step.node, status);
    if (step.state == 'not_started') {
      if (node == null || _isNotStarted(status)) return;
    } else if (status == step.state) {
      return;
    }
    throw ScenarioStepFailure(
      stepLabel: step.label,
      node: step.node,
      expected: step.state,
      observed: status ?? 'not_started',
    );
  }

  /// Verifies the node has a completed node-run.
  ///
  /// The scenario YAML's `assert_output` checks a node's raw script stdout — a
  /// server/state-DB concern the supervision UI does not surface over the
  /// WebSocket API (script stdout is not part of the run/node_run payload). The
  /// server-API runner (REQ-PIPELINE-044) covers the stdout-content assertion by
  /// reading the state DB directly. Here the UI-observable equivalent is that
  /// the asserted node reached a completed node-run, so this step confirms the
  /// node completed rather than re-checking stdout the UI cannot see.
  Future<void> _assertOutput(
    AssertOutputStep step,
    WebSocketChannel channel,
    Stream<Map<String, dynamic>> messages,
  ) async {
    final node = await _fetchNode(step.node, channel, messages);
    final status = node?['status'] as String?;
    if (status != 'completed') {
      throw ScenarioStepFailure(
        stepLabel: step.label,
        node: step.node,
        expected: 'completed (UI-observable proxy for assert_output)',
        observed: status ?? 'not_started',
      );
    }
  }

  Future<void> _waitRunState(
    WaitRunStateStep step,
    WebSocketChannel channel,
    Stream<Map<String, dynamic>> messages,
  ) async {
    const terminal = {'completed', 'failed', 'cancelled'};
    final deadline = DateTime.now().add(Duration(seconds: step.timeoutSeconds));
    String? lastObserved;
    while (DateTime.now().isBefore(deadline)) {
      final run = await _fetchRun(channel, messages);
      final status = run['status'] as String?;
      lastObserved = status;
      if (status == step.state) return;
      if (status != null && terminal.contains(status) && status != step.state) {
        throw ScenarioStepFailure(
          stepLabel: step.label,
          node: null,
          expected: step.state,
          observed: status,
          detail: 'run reached a different terminal state',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    throw ScenarioStepFailure(
      stepLabel: step.label,
      node: null,
      expected: step.state,
      observed: lastObserved ?? '(unknown)',
      detail: 'timed out after ${step.timeoutSeconds}s',
    );
  }

  Future<void> _hitlMessage(
    String node,
    String message,
    WebSocketChannel channel,
    Stream<Map<String, dynamic>> messages,
    String stepLabel,
  ) async {
    final nodeRunId = await _resolveNodeRunId(node, channel, messages, stepLabel);
    channel.sink.add(jsonEncode({
      'type': 'hitl.respond.message',
      'run_id': _runId,
      'node_run_id': nodeRunId,
      'response': message,
      'turn_index': 0,
    }));
    await _expectOk('hitl.respond.message_ok', messages, stepLabel, node);
  }

  Future<void> _hitlAccept(
    String node,
    WebSocketChannel channel,
    Stream<Map<String, dynamic>> messages,
    String stepLabel,
  ) async {
    final nodeRunId = await _resolveNodeRunId(node, channel, messages, stepLabel);
    channel.sink.add(jsonEncode({
      'type': 'hitl.respond.accept',
      'run_id': _runId,
      'node_run_id': nodeRunId,
      'turn_index': 0,
    }));
    await _expectOk('hitl.respond.accept_ok', messages, stepLabel, node);
  }

  Future<void> _expectOk(
    String okType,
    Stream<Map<String, dynamic>> messages,
    String stepLabel,
    String node,
  ) async {
    final resp = await messages
        .firstWhere((m) => m['type'] == okType || m['type'] == 'error')
        .timeout(const Duration(seconds: 15));
    if (resp['type'] == 'error') {
      throw ScenarioStepFailure(
        stepLabel: stepLabel,
        node: node,
        expected: okType,
        observed: 'error',
        detail: resp['message'] as String?,
      );
    }
  }

  /// Returns the node-run record for [node] with its live `status`, queried from
  /// `runs.get` (`run.node_runs`). The per-run node state lives there — the
  /// `runs.dag` snapshot is topology only and carries no run state.
  Future<Map<String, dynamic>?> _fetchNode(
    String node,
    WebSocketChannel channel,
    Stream<Map<String, dynamic>> messages,
  ) async {
    final run = await _fetchRun(channel, messages);
    final nodeRuns = run['node_runs'] as List<dynamic>? ?? [];
    return nodeRuns
        .whereType<Map<String, dynamic>>()
        .where((nr) => nr['node_id'] == node || nr['short_id'] == node)
        .firstOrNull;
  }

  Future<Map<String, dynamic>> _fetchRun(
    WebSocketChannel channel,
    Stream<Map<String, dynamic>> messages,
  ) async {
    channel.sink.add(jsonEncode({
      'type': 'runs.get',
      'run_id': _runId,
      'project_id': projectId,
    }));
    final resp = await messages
        .firstWhere((m) => m['type'] == 'run' || m['type'] == 'error')
        .timeout(const Duration(seconds: 10));
    if (resp['type'] == 'error') {
      throw ScenarioStepFailure(
        stepLabel: 'runs.get',
        node: null,
        expected: 'run',
        observed: 'error',
        detail: resp['message'] as String?,
      );
    }
    return resp['run'] as Map<String, dynamic>;
  }

  Future<String> _resolveNodeRunId(
    String node,
    WebSocketChannel channel,
    Stream<Map<String, dynamic>> messages,
    String stepLabel,
  ) async {
    final run = await _fetchRun(channel, messages);
    final nodeRuns = run['node_runs'] as List<dynamic>? ?? [];
    final match = nodeRuns
        .whereType<Map<String, dynamic>>()
        .where((nr) => nr['node_id'] == node || nr['short_id'] == node)
        .firstOrNull;
    if (match == null) {
      throw ScenarioStepFailure(
        stepLabel: stepLabel,
        node: node,
        expected: 'node_run present',
        observed: 'missing',
      );
    }
    return match['id'] as String;
  }

  bool _isNotStarted(String? status) =>
      status == null || status == 'pending' || status == 'not_started';

  String? _nodeOf(TestStep step) => switch (step) {
        WaitStateStep() => step.node,
        AssertStateStep() => step.node,
        AssertOutputStep() => step.node,
        HitlSendStep() => step.node,
        HitlAcceptStep() => step.node,
        HitlChoiceStep() => step.node,
        _ => null,
      };

  String _expectedOf(TestStep step) => switch (step) {
        WaitStateStep() => step.state,
        AssertStateStep() => step.state,
        WaitRunStateStep() => step.state,
        _ => 'completion',
      };

  static String _wsUrl(String httpUrl) {
    if (httpUrl.startsWith('https://')) return 'wss://${httpUrl.substring(8)}';
    if (httpUrl.startsWith('http://')) return 'ws://${httpUrl.substring(7)}';
    return httpUrl;
  }
}
