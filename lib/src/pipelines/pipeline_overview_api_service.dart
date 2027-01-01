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

import '../auth/auth_client.dart';
import '../auth/auth_controller.dart';
import '../connection/live_connection.dart';
import '../connection/runs_list_requests.dart';
import '../config/server_config.dart';
import '../models/pipeline.dart';
import '../models/pipeline_run.dart';
import 'pipeline_api_service.dart';

@immutable
class RunStateChange {
  const RunStateChange({
    required this.runId,
    required this.pipelineId,
    required this.status,
    this.projectId,
    this.runNumber = 0,
    this.startedAt,
    this.endedAt,
  });

  factory RunStateChange.fromJson(Map<String, dynamic> json) => RunStateChange(
    runId: json['run_id'] as String,
    pipelineId: json['pipeline_id'] as String,
    status: json['status'] as String,
    projectId: json['project_id'] as String?,
    runNumber: (json['run_number'] as int?) ?? 0,
    startedAt: json['started_at'] as String?,
    endedAt: json['ended_at'] as String?,
  );

  final String runId;
  final String pipelineId;
  final String status;

  /// REQ-UI-099 bug-003: the run's per-pipeline number, so a run first seen
  /// through this broadcast reads as `#N` rather than an id fragment. `0`
  /// when the sender did not include it.
  final int runNumber;

  /// REQ-BUG-037: the run's recorded start and end time (the `started_at` and
  /// `ended_at` wire fields, ISO-8601 UTC), exactly as the server stored them.
  /// Null when the sender did not include them (a server that predates the
  /// fields) and, for [endedAt], while the run has not ended. A consumer never
  /// substitutes the moment the frame arrived for either.
  final String? startedAt;
  final String? endedAt;

  /// Optional in legacy callers; the server's `run_state_changed` payload
  /// always includes it, but per-project consumers (REQ-UI-014) constructed
  /// instances without it before REQ-UI-019.
  final String? projectId;
}

@immutable
class NodeRunStateChange {
  const NodeRunStateChange({
    required this.runId,
    required this.nodeRunId,
    required this.nodeId,
    String? nodeShortId,
    required this.nodeName,
    required this.status,
  }) : nodeShortId = nodeShortId ?? nodeId;

  factory NodeRunStateChange.fromJson(Map<String, dynamic> json) {
    final nodeId = (json['node_id'] as String?) ?? (json['node_run_id'] as String);
    return NodeRunStateChange(
      runId: json['run_id'] as String,
      nodeRunId: json['node_run_id'] as String,
      nodeId: nodeId,
      nodeShortId: json['short_id'] as String?,
      nodeName: (json['node_name'] as String?) ?? nodeId,
      status: json['status'] as String,
    );
  }

  final String runId;
  final String nodeRunId;

  /// The engine's storage id for the node. Stable across a run, but NOT the
  /// id the DAG snapshot keys its nodes by -- see [nodeShortId].
  final String nodeId;

  /// The DAG short id (the `short_id` wire field), which is what
  /// `DagSnapshot.nodes`, `hitl.pending` items and
  /// `PipelineMonitorController.selectNode` are all keyed by. Falls back to
  /// [nodeId] for legacy frames that carry no `short_id`, matching the
  /// server rows where `node_id` IS the short id (bug-001).
  final String nodeShortId;

  /// Human-readable display label. Never a selection key.
  final String nodeName;
  final String status;
}

@immutable
class RunningRunSummary {
  const RunningRunSummary({
    required this.pipelineId,
    required this.run,
  });

  final String pipelineId;
  final PipelineRun run;
}

/// A page of a pipeline's terminal runs; [hasMore] is the server's `has_more`.
@immutable
class TerminalRunsPage {
  const TerminalRunsPage(this.runs, {this.hasMore = false});

  final List<RunningRunSummary> runs;
  final bool hasMore;
}

typedef PipelineOverviewApiServiceFactory = PipelineOverviewApiService
    Function();

abstract class PipelineOverviewApiService {
  Future<void> initialize(String projectId);

  Future<List<Pipeline>> listPipelines();

  Future<List<RunningRunSummary>> listRunningRuns(List<Pipeline> pipelines);

  /// One page of [pipeline]'s terminal runs, newest first.
  Future<TerminalRunsPage> listTerminalRuns(Pipeline pipeline, {int page = 0});

  Future<void> subscribeRun(String runId);

  Future<void> unsubscribeRun(String runId);

  Stream<RunStateChange> get runStateChanges;

  Stream<NodeRunStateChange> get nodeRunStateChanges;

  void dispose();
}

class WebSocketPipelineOverviewApiService
    with LiveConnectionSource
    implements PipelineOverviewApiService {
  WebSocketPipelineOverviewApiService({
    required ServerConfig serverConfig,
    required AuthController authController,
    WebSocketConnector connector = defaultWebSocketConnector,
    ReconnectDelay? reconnectDelay,
  }) : _serverConfig = serverConfig,
       _authController = authController,
       _connector = connector {
    _reconnector = Reconnector(attempt: _reopen, delay: reconnectDelay);
  }

  final WebSocketConnector _connector;
  late final Reconnector _reconnector;

  final ServerConfig _serverConfig;
  final AuthController _authController;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  bool _isConnected = false;

  String? _projectId;

  Completer<List<Pipeline>>? _pipelinesCompleter;
  final _runsRequests = RunsListRequests();
  final Map<String, Completer<void>> _subscribeCompleters = {};

  final _runStateController = StreamController<RunStateChange>.broadcast();
  final _nodeRunStateController =
      StreamController<NodeRunStateChange>.broadcast();

  @override
  Stream<RunStateChange> get runStateChanges => _runStateController.stream;

  @override
  Stream<NodeRunStateChange> get nodeRunStateChanges =>
      _nodeRunStateController.stream;

  @override
  Stream<LiveConnectionState> get connectionStates => _reconnector.states;

  @override
  Future<void> initialize(String projectId) async {
    _projectId = projectId;
    await _connect();
    await _subscribeProject(projectId);
  }

  @override
  Future<List<Pipeline>> listPipelines() async {
    _assertConnected();
    final pending = _pipelinesCompleter;
    if (pending != null) return pending.future;
    final completer = Completer<List<Pipeline>>();
    _pipelinesCompleter = completer;
    _channel!.sink.add(jsonEncode({
      'type': 'list_pipelines',
      'project_id': _projectId,
    }));
    return completer.future;
  }

  @override
  Future<List<RunningRunSummary>> listRunningRuns(
    List<Pipeline> pipelines,
  ) async {
    // bug-013: each request is matched by its own id, so these do not collide
    // in flight -- issuing them concurrently instead of
    // awaiting one pipeline's round-trip before starting the next removes an
    // N+1 sequential wait from the overview's first paint.
    final runsByPipeline = await Future.wait(
      pipelines.map((pipeline) => _listRunsForPipeline(pipeline.id)),
    );
    final results = <RunningRunSummary>[];
    for (var i = 0; i < pipelines.length; i++) {
      for (final run in runsByPipeline[i]) {
        if (_isRunning(run.status)) {
          results.add(RunningRunSummary(pipelineId: pipelines[i].id, run: run));
        }
      }
    }
    return results;
  }

  bool _isRunning(String status) =>
      status == 'queued' ||
      status == 'running' ||
      status == 'retrying' ||
      status == 'paused';

  // REQ-UI-071 / REQ-BUG-039: the terminal statuses are filtered on the
  // server, so every page is all history and `has_more` speaks of history.
  static const _terminalStatuses = [
    'completed',
    'failed',
    'cancelled',
    'incomplete',
  ];

  @override
  Future<TerminalRunsPage> listTerminalRuns(
    Pipeline pipeline, {
    int page = 0,
  }) async {
    final reply = await _listRuns(pipeline.id, {
      'statuses': _terminalStatuses,
      'page': page,
    });
    return TerminalRunsPage([
      for (final run in _runsOf(reply))
        if (isTerminalRunStatus(run.status))
          RunningRunSummary(pipelineId: pipeline.id, run: run),
    ], hasMore: reply['has_more'] == true);
  }

  Future<List<PipelineRun>> _listRunsForPipeline(String pipelineId) async =>
      _runsOf(await _listRuns(pipelineId));

  List<PipelineRun> _runsOf(Map<String, dynamic> reply) => [
    for (final run in reply['runs'] as List<dynamic>)
      PipelineRun.fromJson(run as Map<String, dynamic>),
  ];

  Future<Map<String, dynamic>> _listRuns(
    String pipelineId, [
    Map<String, dynamic> filters = const {},
  ]) {
    _assertConnected();
    final request = _runsRequests.open();
    _channel!.sink.add(jsonEncode({
      'type': 'runs.list',
      'request_id': request.id,
      'pipeline_id': pipelineId,
      'project_id': _projectId,
      ...filters,
    }));
    return request.reply;
  }

  Future<void> _subscribeProject(String projectId) async {
    final key = 'project:$projectId';
    final completer = Completer<void>();
    _subscribeCompleters[key] = completer;
    _channel!.sink.add(jsonEncode({
      'type': 'runs.subscribe',
      'scope': 'project',
      'scope_id': projectId,
    }));
    return completer.future;
  }

  @override
  Future<void> subscribeRun(String runId) async {
    _assertConnected();
    final key = 'run:$runId';
    if (_subscribeCompleters.containsKey(key)) return _subscribeCompleters[key]!.future;
    final completer = Completer<void>();
    _subscribeCompleters[key] = completer;
    _channel!.sink.add(jsonEncode({
      'type': 'runs.subscribe',
      'scope': 'run',
      'scope_id': runId,
    }));
    return completer.future;
  }

  @override
  Future<void> unsubscribeRun(String runId) async {
    // A dropped connection took its subscriptions with it.
    if (!_isConnected) return;
    _channel!.sink.add(jsonEncode({
      'type': 'runs.unsubscribe',
      'scope': 'run',
      'scope_id': runId,
    }));
  }

  @override
  void dispose() {
    _reconnector.dispose();
    _subscription?.cancel();
    _channel?.sink.close();
    _runStateController.close();
    _nodeRunStateController.close();
    _isConnected = false;
  }

  void _assertConnected() {
    if (_channel == null || !_isConnected) {
      throw PipelineApiException(
        'WebSocketPipelineOverviewApiService not connected',
      );
    }
  }

  Future<void> _connect() async {
    final token = _authController.token;
    if (token == null) {
      throw PipelineApiException('Not authenticated');
    }

    final wsUrl = _toWebSocketUrl(_serverConfig.url);
    _discardChannel();
    final channel = _connector(Uri.parse(wsUrl));
    _channel = channel;
    // A refused connection is reported through the stream as well.
    unawaited(channel.ready.catchError((_) {}));

    final authCompleter = Completer<void>();
    bool authenticated = false;

    _subscription = _channel!.stream.listen(
      (raw) {
        final msg = jsonDecode(raw as String) as Map<String, dynamic>;
        if (!authenticated) {
          if (msg['type'] == 'auth_ok') {
            authenticated = true;
            _isConnected = true;
            authCompleter.complete();
          } else if (msg['type'] == 'auth_error') {
            authCompleter.completeError(
              PipelineApiException(msg['error'] as String? ?? 'auth_error'),
            );
          }
          return;
        }
        _routeMessage(msg);
      },
      onError: (Object error) {
        if (!authCompleter.isCompleted) authCompleter.completeError(error);
        _onClosed(error);
      },
      onDone: () {
        if (!authCompleter.isCompleted) {
          authCompleter.completeError(
            PipelineApiException('WebSocket closed before auth'),
          );
        }
        _onClosed(PipelineApiException('WebSocket connection closed'));
      },
    );

    _channel!.sink.add(jsonEncode({'type': 'resume', 'session_token': token}));
    await authCompleter.future;
  }

  void _onClosed(Object error) {
    final wasConnected = _isConnected;
    _isConnected = false;
    _failPendingCompleters(error);
    if (wasConnected) _reconnector.connectionLost();
  }

  // The server forgets a connection's subscriptions when it closes; run
  // subscriptions are renewed by the caller as it fetches the runs again.
  Future<void> _reopen() async {
    await _connect();
    await _subscribeProject(_projectId!);
    if (!_isConnected) {
      throw PipelineApiException('WebSocket connection closed');
    }
  }

  void _discardChannel() {
    _subscription?.cancel();
    _subscription = null;
    final closing = _channel?.sink.close();
    if (closing != null) unawaited(closing.catchError((_) {}));
    _isConnected = false;
  }

  void _routeMessage(Map<String, dynamic> msg) {
    switch (msg['type'] as String?) {
      case 'pipelines_list':
        _pipelinesCompleter?.complete(
          (msg['pipelines'] as List<dynamic>)
              .map((p) => Pipeline.fromJson(p as Map<String, dynamic>))
              .toList(),
        );
        _pipelinesCompleter = null;
      case 'runs_list':
        _runsRequests.complete(msg);
      case 'runs_subscribed':
        final scope = msg['scope'] as String?;
        final scopeId = msg['scope_id'] as String?;
        final key = '$scope:$scopeId';
        _subscribeCompleters.remove(key)?.complete();
      case 'run_state_changed':
        if (!_runStateController.isClosed) {
          _runStateController.add(RunStateChange.fromJson(msg));
        }
      case 'node_run_state_changed':
        if (!_nodeRunStateController.isClosed) {
          _nodeRunStateController.add(NodeRunStateChange.fromJson(msg));
        }
      case 'error':
        final error = PipelineApiException(
          msg['message'] as String? ?? 'error',
        );
        final requestId = msg['request_id'];
        if (requestId is String && _runsRequests.fail(requestId, error)) return;
        _failPendingCompleters(error);
    }
  }

  void _failPendingCompleters(Object error) {
    _pipelinesCompleter?.completeError(error);
    _pipelinesCompleter = null;
    _runsRequests.failAll(error);
    for (final completer in _subscribeCompleters.values) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    _subscribeCompleters.clear();
  }

  String _toWebSocketUrl(String httpUrl) {
    if (httpUrl.startsWith('https://')) {
      return 'wss://${httpUrl.substring(8)}';
    }
    return 'ws://${httpUrl.substring(7)}';
  }
}
