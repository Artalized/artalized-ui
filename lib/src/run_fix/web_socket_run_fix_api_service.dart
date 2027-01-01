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

import 'package:web_socket_channel/web_socket_channel.dart';

import '../auth/auth_controller.dart';
import '../config/server_config.dart';
import '../copy/status_labels.dart';
import '../models/pipeline.dart';
import '../models/run_fix.dart';
import 'run_fix_api_service.dart';

const Duration _requestTimeout = Duration(seconds: 10);

// The server compares every directory the run touched before it answers
// `runs.continue`, which can take well over the ordinary request timeout.
const Duration _continueTimeout = Duration(seconds: 180);

const Duration _reconnectDelay = Duration(seconds: 2);

// A connection that died without closing sends no more events; reading the run
// at this interval finds that out.
const Duration _idleCheckInterval = Duration(seconds: 15);

const _stepByNodeId = {
  'stage': RunFixStep.readingFailure,
  'propose': RunFixStep.explaining,
  'render': RunFixStep.preparing,
  'apply': RunFixStep.applying,
};

/// [RunFixApiService] over the server's WebSocket API. Every request opens its
/// own connection; [watch] holds one for as long as it is listened to.
class WebSocketRunFixApiService implements RunFixApiService {
  WebSocketRunFixApiService({
    required ServerConfig serverConfig,
    required AuthController authController,
  }) : _serverConfig = serverConfig,
       _authController = authController;

  final ServerConfig _serverConfig;
  final AuthController _authController;

  @override
  Future<Pipeline?> findHelper(String projectId) async {
    final pipelines = await _listPipelines(projectId);
    return pipelines
        .where((p) => p.pipelineConfig == runFixHelperPipelineConfig)
        .firstOrNull;
  }

  @override
  Future<({String helperRunId, String nodeId})> start({
    required String projectId,
    required String runId,
    String? nodeId,
  }) async {
    final response = await _request({
      'type': 'runs.fix',
      'project_id': projectId,
      'run_id': runId,
      'node_id': ?nodeId,
    }, replyType: 'runs.fix_ok');
    final helperRunId = response['helper_run_id'];
    if (helperRunId is! String) {
      throw RunFixApiException('The server named no helper run');
    }
    return (
      helperRunId: helperRunId,
      nodeId: response['node_id'] as String? ?? nodeId ?? '',
    );
  }

  @override
  Future<void> approve(String helperRunId, String nodeRunId) =>
      _decide(helperRunId, nodeRunId, decision: 'approved');

  @override
  Future<void> submitEdit(
    String helperRunId,
    String nodeRunId,
    String editedContent,
  ) => _decide(
    helperRunId,
    nodeRunId,
    decision: 'rejected',
    feedback: jsonEncode({'edited_content': editedContent}),
  );

  Future<void> _decide(
    String helperRunId,
    String nodeRunId, {
    required String decision,
    String? feedback,
  }) => _request({
    'type': 'hitl.review.decide',
    'run_id': helperRunId,
    'node_run_id': nodeRunId,
    'decision': decision,
    'feedback': ?feedback,
  }, replyType: 'hitl.review.decide_ok');

  @override
  Future<void> cancel({
    required String projectId,
    required String helperRunId,
  }) => _request({
    'type': 'runs.cancel',
    'run_id': helperRunId,
    'project_id': projectId,
  }, replyType: 'runs.cancel_ok');

  @override
  Future<String> continueRun({
    required String projectId,
    required String runId,
  }) async {
    final response = await _request(
      {
        'type': 'runs.continue',
        'project_id': projectId,
        'run_id': runId,
        'accept_workspace_changes': true,
      },
      replyType: 'runs.continue_ok',
      timeout: _continueTimeout,
    );
    final continuationId = response['continuation_run_id'];
    if (continuationId is! String) {
      throw RunFixApiException('The server named no continuation run');
    }
    return continuationId;
  }

  @override
  Future<({Pipeline pipeline, String runId})> startNewRun({
    required String projectId,
    required RunFixNewTrigger trigger,
    String? bindingProfile,
  }) async {
    final pipelines = await _listPipelines(projectId);
    final pipeline = pipelines
        .where((p) => p.pipelineConfig == trigger.pipelineConfig)
        .firstOrNull;
    if (pipeline == null) {
      throw RunFixApiException(
        '${trigger.pipelineConfig} is not registered in this project. '
        'Register it, then start it from the launcher.',
      );
    }
    final response = await _request({
      'type': 'trigger_pipeline',
      'pipeline_id': pipeline.id,
      if (trigger.inputs.isNotEmpty) 'inputs': trigger.inputs,
      'binding_profile': ?bindingProfile,
    }, replyType: 'pipeline_triggered');
    final runId = response['run_id'];
    if (runId is! String) {
      throw RunFixApiException('The server named no new run');
    }
    return (pipeline: pipeline, runId: runId);
  }

  Future<List<Pipeline>> _listPipelines(String projectId) async {
    final response = await _request({
      'type': 'list_pipelines',
      'project_id': projectId,
    }, replyType: 'pipelines_list');
    return [
      for (final json in response['pipelines'] as List<dynamic>? ?? const [])
        Pipeline.fromJson(json as Map<String, dynamic>),
    ];
  }

  @override
  Stream<RunFixEvent> watch({
    required String projectId,
    required String helperRunId,
  }) => _HelperRunWatch(
    projectId: projectId,
    helperRunId: helperRunId,
    open: _open,
  ).events;

  Future<Map<String, dynamic>> _request(
    Map<String, dynamic> payload, {
    required String replyType,
    Duration timeout = _requestTimeout,
  }) async {
    final connection = await _open();
    try {
      return await connection.request(
        payload,
        isReply: (message) => message['type'] == replyType,
        timeout: timeout,
      );
    } finally {
      await connection.close();
    }
  }

  Future<_Connection> _open() async {
    final token = _authController.token;
    if (token == null) {
      throw RunFixApiException('Not authenticated');
    }
    final channel = WebSocketChannel.connect(
      Uri.parse(_toWebSocketUrl(_serverConfig.url)),
    );
    // Without awaiting `ready`, a refused connection surfaces as an uncaught
    // async error instead of a failure the caller can handle.
    try {
      await channel.ready;
    } catch (error) {
      throw _ConnectionLost('Could not reach the server: $error');
    }
    final connection = _Connection(channel);
    try {
      final reply = await connection.next(
        {'type': 'resume', 'session_token': token},
        (message) =>
            message['type'] == 'auth_ok' || message['type'] == 'auth_error',
        _requestTimeout,
      );
      if (reply['type'] == 'auth_error') {
        await _authController.logout(because: SignInEnd.unknown);
        throw RunFixApiException(reply['error'] as String? ?? 'Signed out');
      }
    } catch (_) {
      await connection.close();
      rethrow;
    }
    return connection;
  }

  String _toWebSocketUrl(String httpUrl) => httpUrl.startsWith('https://')
      ? 'wss://${httpUrl.substring(8)}'
      : 'ws://${httpUrl.substring(7)}';
}

/// The connection failed or went silent, as opposed to a refusal by the server.
class _ConnectionLost extends RunFixApiException {
  _ConnectionLost(super.message);
}

class _Connection {
  _Connection(this._channel)
    : messages = _channel.stream
          .map((raw) => jsonDecode(raw as String) as Map<String, dynamic>)
          .asBroadcastStream();

  final WebSocketChannel _channel;
  final Stream<Map<String, dynamic>> messages;

  void send(Map<String, dynamic> payload) =>
      _channel.sink.add(jsonEncode(payload));

  /// Sends [payload] and returns the first message [accepts] takes.
  Future<Map<String, dynamic>> next(
    Map<String, dynamic> payload,
    bool Function(Map<String, dynamic>) accepts,
    Duration timeout,
  ) async {
    try {
      send(payload);
      return await messages.firstWhere(accepts).timeout(timeout);
    } on TimeoutException {
      throw _ConnectionLost('Server did not respond in time');
    } on StateError {
      throw _ConnectionLost('The connection to the server was lost');
    }
  }

  /// Sends [payload] and returns its reply, or throws the server's refusal.
  Future<Map<String, dynamic>> request(
    Map<String, dynamic> payload, {
    required bool Function(Map<String, dynamic>) isReply,
    Duration timeout = _requestTimeout,
  }) async {
    final reply = await next(
      payload,
      (message) => message['type'] == 'error' || isReply(message),
      timeout,
    );
    if (reply['type'] == 'error' && !isReply(reply)) throw _refusal(reply);
    return reply;
  }

  static RunFixApiException _refusal(Map<String, dynamic> error) {
    final message = error['message'] as String? ?? 'Server error';
    final failedNodes = error['failed_nodes'];
    // A server without the verb answers with a bare message and no code.
    final unsupported =
        error['code'] == null && message.startsWith('Unknown message type');
    return unsupported
        ? RunFixApiException(
            'This server does not support the AI helper for failed runs',
            code: RunFixApiException.codeUnsupported,
          )
        : RunFixApiException(
            message,
            code: error['code'] as String?,
            failedNodes: failedNodes is List
                ? failedNodes.whereType<String>().toList(growable: false)
                : const [],
          );
  }

  Future<void> close() => _channel.sink.close();
}

/// Follows one helper run. The run record (`runs.get`) is the only source of
/// truth; pushed events merely say when to read it again, so an event missed
/// while the connection was down changes nothing.
class _HelperRunWatch {
  _HelperRunWatch({
    required this.projectId,
    required this.helperRunId,
    required Future<_Connection> Function() open,
  }) : _open = open {
    _events = StreamController<RunFixEvent>(
      onListen: () => unawaited(_run()),
      onCancel: _stop,
    );
  }

  final String projectId;
  final String helperRunId;
  final Future<_Connection> Function() _open;
  late final StreamController<RunFixEvent> _events;

  // The gate openings already shown, as `<node run id>#<turn>`. An edited
  // proposal re-opens the same node run on its next turn.
  final Set<String> _shownGates = {};
  Completer<void>? _wake;
  bool _changed = false;
  bool _stopped = false;
  _Connection? _connection;

  Stream<RunFixEvent> get events => _events.stream;

  Future<void> _stop() async {
    _stopped = true;
    _signalChange();
    await _connection?.close();
  }

  void _emit(RunFixEvent event) {
    if (!_stopped && !_events.isClosed) _events.add(event);
  }

  void _signalChange() {
    _changed = true;
    final wake = _wake;
    if (wake != null && !wake.isCompleted) wake.complete();
  }

  Future<void> _run() async {
    var ended = false;
    while (!ended && !_stopped) {
      try {
        ended = await _follow();
      } on _ConnectionLost {
        _emit(const RunFixReconnecting());
        if (!_stopped) await Future<void>.delayed(_reconnectDelay);
      } on RunFixApiException catch (error) {
        _emit(RunFixFailed(error.message));
        ended = true;
      }
    }
    if (!_events.isClosed) await _events.close();
  }

  /// Follows the run over one connection; true once the run has ended.
  Future<bool> _follow() async {
    final connection = await _open();
    _connection = connection;
    final subscription = connection.messages.listen(
      _onMessage,
      onDone: _signalChange,
      onError: (Object _) => _signalChange(),
    );
    try {
      connection.send({
        'type': 'runs.subscribe',
        'scope': 'run',
        'scope_id': helperRunId,
      });
      var ended = false;
      while (!ended && !_stopped) {
        _changed = false;
        ended = await _readRun(connection);
        if (!ended) await _nextChange();
      }
      return ended;
    } finally {
      await subscription.cancel();
      await connection.close();
    }
  }

  void _onMessage(Map<String, dynamic> message) {
    if (message['run_id'] != helperRunId) return;
    switch (message['type']) {
      case 'run_state_changed' || 'node_run_state_changed':
        _signalChange();
      // The server repeats an open gate every second.
      case 'hitl.pending' when !_shownGates.contains(_gateKey(message)):
        _signalChange();
    }
  }

  Future<void> _nextChange() async {
    if (_changed || _stopped) return;
    final wake = Completer<void>();
    _wake = wake;
    final idleCheck = Timer(_idleCheckInterval, _signalChange);
    await wake.future;
    idleCheck.cancel();
    _wake = null;
  }

  static String _gateKey(Map<String, dynamic> message) =>
      '${message['node_run_id']}#${message['turn_index'] ?? 0}';

  Future<bool> _readRun(_Connection connection) async {
    final reply = await connection.request(
      {'type': 'runs.get', 'run_id': helperRunId, 'project_id': projectId},
      isReply: (message) =>
          message['type'] == 'run' &&
          (message['run'] as Map<String, dynamic>)['id'] == helperRunId,
    );
    final run = reply['run'] as Map<String, dynamic>;
    final outcome = _outcomeOf(run);
    if (outcome != null) {
      _emit(outcome);
    } else {
      await _readProgress(connection, run);
    }
    return outcome != null;
  }

  static RunFixEvent? _outcomeOf(Map<String, dynamic> run) =>
      switch (run['status']) {
        'completed' => RunFixCompleted(
          RunFixDocument.parseResult(run['result']),
        ),
        'failed' || 'incomplete' => RunFixFailed(
          run['failure_reason'] as String? ?? 'The helper run failed',
        ),
        'cancelled' => const RunFixCancelled(),
        _ => null,
      };

  Future<void> _readProgress(
    _Connection connection,
    Map<String, dynamic> run,
  ) async {
    final nodeRuns = [
      for (final entry in run['node_runs'] as List<dynamic>? ?? const [])
        if (entry is Map<String, dynamic>) entry,
    ];
    final gate = nodeRuns
        .where((nodeRun) => nodeRun['status'] == hitlNeededRunStatus)
        .firstOrNull;
    if (gate != null) {
      await _readGate(connection, gate['id'] as String);
      return;
    }
    final running = nodeRuns
        .where((nodeRun) => nodeRun['status'] == 'running')
        .map((nodeRun) => _stepByNodeId[nodeRun['short_id']])
        .nonNulls
        .lastOrNull;
    _emit(RunFixProgress(running));
  }

  Future<void> _readGate(_Connection connection, String nodeRunId) async {
    final Map<String, dynamic> chunk;
    try {
      chunk = await connection.request(
        {'type': 'hitl.get', 'run_id': helperRunId, 'node_run_id': nodeRunId},
        isReply: (message) =>
            message['type'] == 'hitl.get_chunk' &&
            message['node_run_id'] == nodeRunId &&
            message['final'] == true,
      );
    } on _ConnectionLost {
      rethrow;
    } on RunFixApiException {
      // Decided between the two reads; the next change shows where the run is.
      return;
    }
    if (!_shownGates.add(_gateKey(chunk))) return;
    final review = (chunk['content_blocks'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .where((block) => block['type'] == 'review')
        .firstOrNull;
    _emit(
      RunFixProposalReady(
        proposal: RunFixDocument.parseProposal(review?['in_band_output']),
        nodeRunId: nodeRunId,
      ),
    );
  }
}
