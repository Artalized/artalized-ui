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
import '../models/fix_helper.dart';
import '../models/pipeline.dart';
import 'fix_helper_api_service.dart';

const String _helperPipelineFile = 'editor-fix-helper.yaml';
const String _applyNodeId = 'apply';
const Duration _requestTimeout = Duration(seconds: 10);

/// Drives the `editor-fix-helper` pipeline over the public WebSocket API.
/// Field names mirror the server handlers (`_handle_trigger`,
/// `_handle_hitl_get`, `_handle_hitl_review_decide`, `_handle_runs_cancel`).
class WebSocketFixHelperApiService implements FixHelperApiService {
  WebSocketFixHelperApiService({
    required ServerConfig serverConfig,
    required AuthController authController,
  })  : _serverConfig = serverConfig,
        _authController = authController;

  final ServerConfig _serverConfig;
  final AuthController _authController;

  String? _projectId;
  final Map<String, String> _proposedFileByRun = {};

  @override
  Future<String?> findHelperPipelineId(String projectId) async {
    _projectId = projectId;
    final response = await _request(
      {'type': 'list_pipelines', 'project_id': projectId},
      replyType: 'pipelines_list',
    );
    final pipelines = (response['pipelines'] as List<dynamic>? ?? const [])
        .map((p) => Pipeline.fromJson(p as Map<String, dynamic>));
    for (final pipeline in pipelines) {
      if (pipeline.pipelineConfig.endsWith(_helperPipelineFile) &&
          (pipeline.pack ?? '').startsWith('artalized/')) {
        return pipeline.id;
      }
    }
    return null;
  }

  @override
  Future<String> start(String pipelineId, FixHelperRequest request) async {
    final response = await _request(
      {
        'type': 'trigger_pipeline',
        'pipeline_id': pipelineId,
        'inputs': request.toInputs(),
      },
      replyType: 'pipeline_triggered',
    );
    final runId = response['run_id'] as String?;
    if (runId == null) {
      throw FixHelperApiException('Server did not return a run id');
    }
    return runId;
  }

  @override
  Future<void> approve(String runId, String nodeRunId) async {
    await _request(
      {
        'type': 'hitl.review.decide',
        'run_id': runId,
        'node_run_id': nodeRunId,
        'decision': 'approved',
      },
      replyType: 'hitl.review.decide_ok',
    );
  }

  @override
  Future<void> submitEdit(
      String runId, String nodeRunId, String editedContent) async {
    await _request(
      {
        'type': 'hitl.review.decide',
        'run_id': runId,
        'node_run_id': nodeRunId,
        'decision': 'rejected',
        'feedback': jsonEncode({'edited_content': editedContent}),
      },
      replyType: 'hitl.review.decide_ok',
    );
  }

  @override
  Future<void> cancel(String runId) async {
    await _request(
      {
        'type': 'runs.cancel',
        'run_id': runId,
        'project_id': _requireProjectId(),
      },
      replyType: 'runs.cancel_ok',
    );
  }

  @override
  Stream<FixHelperRunEvent> watch(String runId) {
    late final StreamController<FixHelperRunEvent> controller;
    WebSocketChannel? channel;

    Future<void> run() async {
      try {
        final opened = await _open();
        channel = opened.channel;
        await _drive(runId, opened, controller);
      } on FixHelperApiException catch (error) {
        if (!controller.isClosed) controller.add(FixRunFailed(error.message));
      } on TimeoutException {
        if (!controller.isClosed) {
          controller.add(const FixRunFailed('Server did not respond in time'));
        }
      } finally {
        await channel?.sink.close();
        if (!controller.isClosed) await controller.close();
      }
    }

    controller = StreamController<FixHelperRunEvent>(
      onListen: run,
      onCancel: () async {
        await channel?.sink.close();
      },
    );
    return controller.stream;
  }

  Future<void> _drive(
    String runId,
    _Connection connection,
    StreamController<FixHelperRunEvent> events,
  ) async {
    final seenGateTurns = <String>{};
    final done = Completer<void>();

    void emit(FixHelperRunEvent event) {
      if (!events.isClosed) events.add(event);
    }

    void finish() {
      if (!done.isCompleted) done.complete();
    }

    Future<void> fetchProposal(String nodeRunId) async {
      connection.channel.sink.add(jsonEncode({
        'type': 'hitl.get',
        'run_id': runId,
        'node_run_id': nodeRunId,
      }));
    }

    Future<void> readApplyOutcome() async {
      connection.channel.sink.add(jsonEncode({
        'type': 'runs.get',
        'run_id': runId,
        'project_id': _requireProjectId(),
      }));
    }

    final subscription = connection.messages.listen((msg) {
      final type = msg['type'] as String?;
      switch (type) {
        case 'hitl.pending':
          if (msg['run_id'] != runId) return;
          // The server re-broadcasts the open item every second; one fetch
          // per (node run, turn) is enough.
          final key = '${msg['node_run_id']}#${msg['turn_index'] ?? 0}';
          if (seenGateTurns.add(key)) {
            fetchProposal(msg['node_run_id'] as String);
          }
        case 'hitl.get_chunk':
          if (msg['run_id'] != runId || msg['final'] != true) return;
          final proposal = _proposalFromChunk(msg);
          if (proposal == null) {
            emit(const FixRunFailed('The review gate carried no proposal'));
            finish();
            return;
          }
          _proposedFileByRun[runId] = proposal.file;
          emit(FixProposalReady(
            proposal: proposal,
            nodeRunId: msg['node_run_id'] as String,
          ));
        case 'run_state_changed':
          if (msg['run_id'] != runId) return;
          switch (msg['status']) {
            case 'completed':
              readApplyOutcome();
            case 'failed':
              emit(FixRunFailed(
                  (msg['failure_reason'] as String?) ?? 'The run failed'));
              finish();
            case 'incomplete':
              emit(FixRunFailed(
                  (msg['failure_reason'] as String?) ?? 'The run did not deliver'));
              finish();
            case 'cancelled':
              emit(const FixRunCancelled());
              finish();
          }
        case 'run':
          final run = msg['run'];
          if (run is! Map<String, dynamic> || run['id'] != runId) return;
          emit(FixApplied(_applyOutcome(runId, run)));
          finish();
        case 'error':
          emit(FixRunFailed((msg['message'] as String?) ?? 'Server error'));
          finish();
      }
    });

    connection.channel.sink.add(jsonEncode({
      'type': 'runs.subscribe',
      'scope': 'run',
      'scope_id': runId,
    }));

    try {
      await done.future;
    } finally {
      await subscription.cancel();
    }
  }

  FixProposal? _proposalFromChunk(Map<String, dynamic> chunk) {
    final blocks = chunk['content_blocks'];
    String? subject;
    if (blocks is List) {
      for (final block in blocks) {
        if (block is Map<String, dynamic> && block['type'] == 'review') {
          subject = block['in_band_output'] as String?;
        }
      }
    }
    if (subject == null || subject.isEmpty) return null;
    try {
      return FixProposal.parse(subject);
    } on FixHelperProposalFormatException {
      return null;
    }
  }

  // `runs.get` exposes a script node's stdout, not its declared output
  // channels, so the file comes from the proposal the gate showed and the
  // pipeline's own re-validation report is not available; the editor's
  // re-check is authoritative for AC-004.
  FixApplyOutcome _applyOutcome(String runId, Map<String, dynamic> run) {
    var applied = false;
    final nodeRuns = run['node_runs'];
    if (nodeRuns is List) {
      for (final entry in nodeRuns) {
        if (entry is Map<String, dynamic> &&
            (entry['short_id'] ?? entry['node_id']) == _applyNodeId) {
          applied = entry['status'] == 'completed';
        }
      }
    }
    return FixApplyOutcome(
      applied: applied,
      file: _proposedFileByRun[runId] ?? '',
    );
  }

  String _requireProjectId() {
    final projectId = _projectId;
    if (projectId == null) {
      throw FixHelperApiException(
          'findHelperPipelineId must run before project-scoped calls');
    }
    return projectId;
  }

  Future<Map<String, dynamic>> _request(
    Map<String, dynamic> payload, {
    required String replyType,
  }) async {
    final connection = await _open();
    try {
      connection.channel.sink.add(jsonEncode(payload));
      final response = await connection.messages
          .firstWhere(
            (msg) => msg['type'] == replyType || msg['type'] == 'error',
          )
          .timeout(_requestTimeout);
      if (response['type'] == 'error') {
        throw FixHelperApiException(
          (response['message'] as String?) ?? 'Server error',
          code: response['code'] as String?,
        );
      }
      return response;
    } on TimeoutException {
      throw FixHelperApiException('Server did not respond in time');
    } finally {
      await connection.channel.sink.close();
    }
  }

  Future<_Connection> _open() async {
    final token = _authController.token;
    if (token == null) {
      throw FixHelperApiException('Not authenticated');
    }
    final channel =
        WebSocketChannel.connect(Uri.parse(_toWebSocketUrl(_serverConfig.url)));
    // Without awaiting `ready`, a refused or non-upgraded connection surfaces
    // as an uncaught async error instead of a failure the caller can handle.
    try {
      await channel.ready;
    } catch (error) {
      throw FixHelperApiException('Could not reach the server: $error');
    }
    final messages = channel.stream
        .map((raw) => jsonDecode(raw as String) as Map<String, dynamic>)
        .asBroadcastStream();
    channel.sink.add(jsonEncode({'type': 'resume', 'session_token': token}));
    final authResult = await messages
        .firstWhere(
          (msg) => msg['type'] == 'auth_ok' || msg['type'] == 'auth_error',
        )
        .timeout(_requestTimeout);
    if (authResult['type'] == 'auth_error') {
      await channel.sink.close();
      await _authController.logout(because: SignInEnd.unknown);
      throw FixHelperApiException(authResult['error'] as String);
    }
    return _Connection(channel, messages);
  }

  String _toWebSocketUrl(String httpUrl) {
    if (httpUrl.startsWith('https://')) {
      return 'wss://${httpUrl.substring(8)}';
    }
    return 'ws://${httpUrl.substring(7)}';
  }
}

class _Connection {
  _Connection(this.channel, this.messages);

  final WebSocketChannel channel;
  final Stream<Map<String, dynamic>> messages;
}
