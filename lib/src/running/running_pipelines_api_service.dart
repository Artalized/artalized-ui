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

import '../copy/status_labels.dart';
import '../auth/auth_client.dart';
import '../auth/auth_controller.dart';
import '../connection/live_connection.dart';
import '../connection/runs_list_requests.dart';
import '../config/server_config.dart';
import '../models/dag_snapshot.dart';
import '../models/pipeline.dart';
import '../models/pipeline_run.dart';
import '../pipelines/pipeline_api_service.dart';
import '../pipelines/pipeline_overview_api_service.dart'
    show NodeRunStateChange, RunStateChange, RunningRunSummary;

/// A run of a project-wide `runs.list`, with the pipeline it belongs to.
@immutable
class ProjectRun {
  const ProjectRun({
    required this.run,
    required this.pipelineId,
    this.pipelineName,
  });

  factory ProjectRun.fromJson(Map<String, dynamic> json) => ProjectRun(
    run: PipelineRun.fromJson(json),
    pipelineId: json['pipeline_id'] as String,
    pipelineName: json['pipeline_name'] as String?,
  );

  final PipelineRun run;
  final String pipelineId;

  /// Null when the server did not name the pipeline.
  final String? pipelineName;
}

/// The server refused a `runs.list` that names no pipeline, as a server that
/// predates the project-wide form does.
class ProjectRunListingUnsupported extends PipelineApiException {
  ProjectRunListingUnsupported()
    : super('runs.list without a pipeline_id is not supported by this server');
}

/// Cross-project running-pipelines API surface.
///
/// Owns a single authenticated WebSocket connection and exposes per-project
/// subscription primitives. Reuses [RunStateChange] / [NodeRunStateChange] /
/// [RunningRunSummary] from the per-project overview module to avoid model
/// duplication.
abstract class RunningPipelinesApiService {
  Future<void> initialize();

  /// Subscribe to `runs.subscribe scope=project` for the given project. No-op
  /// if already subscribed.
  Future<void> subscribeProject(String projectId);

  /// Cancel the per-project subscription. No-op if not subscribed.
  Future<void> unsubscribeProject(String projectId);

  /// `list_pipelines` for the given project. Used to populate / refresh the
  /// pipeline-name lookup table.
  Future<List<Pipeline>> listPipelines(String projectId);

  /// `runs.list` for a single pipeline; the controller filters down to the
  /// running subset to seed initial rows.
  Future<List<PipelineRun>> listRunsForPipeline(
    String projectId,
    String pipelineId,
  );

  /// One `runs.list` naming only [projectId]: the project's runs whose status
  /// is any of [statuses], across all its pipelines, newest first. Each run
  /// carries the id and name of its pipeline, so a caller needs neither
  /// `list_pipelines` nor one `runs.list` per pipeline.
  ///
  /// Throws [ProjectRunListingUnsupported] when the server predates the
  /// project-wide form; the caller then falls back to [listPipelines] and
  /// [listRunsForPipeline].
  Future<List<ProjectRun>> listRunsForProject(
    String projectId, {
    required List<String> statuses,
  });

  Future<void> subscribeRun(String runId);

  Future<void> unsubscribeRun(String runId);

  /// The run's DAG snapshot -- REQ-UI-093 AC-002's sole source of a run's
  /// true total node count (see task-02's Rationale: `runs.list`/broadcasts
  /// never carry one, and `runs.get` node_runs are executed attempts, so
  /// not-yet-started nodes are missing and retries appear twice). Callers
  /// must treat a thrown error as "total unknown" rather than propagate it.
  Future<DagSnapshot> getDag(String runId, String projectId);

  Stream<RunStateChange> get runStateChanges;

  Stream<NodeRunStateChange> get nodeRunStateChanges;

  void dispose();
}

typedef RunningPipelinesApiServiceFactory =
    RunningPipelinesApiService Function();

class WebSocketRunningPipelinesApiService
    with LiveConnectionSource
    implements RunningPipelinesApiService {
  WebSocketRunningPipelinesApiService({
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

  // Set by the first `auth_ok`: from then on a closed connection is being
  // restored rather than never having existed.
  bool _everConnected = false;

  // The project subscriptions to renew on a new connection.
  final Set<String> _subscribedProjectIds = {};

  // Pending request bookkeeping. `runs.list` replies name their request;
  // `list_pipelines` replies are matched in send order.
  final Map<String, Completer<List<Pipeline>>> _pipelinesCompleters = {};
  final _runsRequests = RunsListRequests();
  // The project-wide listings in flight, so a duplicate call joins one.
  final Map<String, Future<List<Map<String, dynamic>>>> _projectRuns = {};
  final Map<String, Completer<void>> _subscribeCompleters = {};
  final Map<String, Completer<DagSnapshot>> _dagCompleters = {};

  // Tracks the order list_pipelines requests were sent in so server replies
  // (which do not carry project_id back) can be matched FIFO.
  final List<String> _pendingPipelineProjectIds = [];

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
  Future<void> initialize() async {
    if (_isConnected) return;
    await _connect();
  }

  @override
  Future<void> subscribeProject(String projectId) async {
    _subscribedProjectIds.add(projectId);
    // While reconnecting, the new connection subscribes it.
    if (!_isConnected && _everConnected) return;
    await _sendProjectSubscribe(projectId);
  }

  Future<void> _sendProjectSubscribe(String projectId) async {
    _assertConnected();
    final key = 'project:$projectId';
    if (_subscribeCompleters.containsKey(key)) {
      return _subscribeCompleters[key]!.future;
    }
    final completer = Completer<void>();
    _subscribeCompleters[key] = completer;
    _channel!.sink.add(
      jsonEncode({
        'type': 'runs.subscribe',
        'scope': 'project',
        'scope_id': projectId,
      }),
    );
    return completer.future;
  }

  @override
  Future<void> unsubscribeProject(String projectId) async {
    _subscribedProjectIds.remove(projectId);
    if (!_isConnected || _channel == null) return;
    _channel!.sink.add(
      jsonEncode({
        'type': 'runs.unsubscribe',
        'scope': 'project',
        'scope_id': projectId,
      }),
    );
  }

  @override
  Future<List<Pipeline>> listPipelines(String projectId) async {
    _assertConnected();
    // Coalesce duplicate concurrent calls for the same project: a second
    // caller piggybacks on the in-flight request rather than enqueuing a
    // duplicate `list_pipelines` send and orphaning the prior completer.
    final pending = _pipelinesCompleters[projectId];
    if (pending != null) return pending.future;
    final completer = Completer<List<Pipeline>>();
    _pipelinesCompleters[projectId] = completer;
    _pendingPipelineProjectIds.add(projectId);
    _channel!.sink.add(
      jsonEncode({'type': 'list_pipelines', 'project_id': projectId}),
    );
    return completer.future;
  }

  @override
  Future<List<PipelineRun>> listRunsForPipeline(
    String projectId,
    String pipelineId,
  ) async {
    final runs = await _listRuns({
      'pipeline_id': pipelineId,
      'project_id': projectId,
    });
    return runs.map(PipelineRun.fromJson).toList();
  }

  // The server's newest-first page cap; a project never has more active runs
  // than this in practice, so one page carries them all.
  static const _projectRunsPageSize = 100;

  // Tells a project-wide request's id apart, for the older-server refusal.
  static const _projectRunsPrefix = 'runs-project-';

  @override
  Future<List<ProjectRun>> listRunsForProject(
    String projectId, {
    required List<String> statuses,
  }) async {
    final runs = await (_projectRuns[projectId] ??= _listRuns(
      {
        'project_id': projectId,
        'statuses': statuses,
        'page_size': _projectRunsPageSize,
      },
      _projectRunsPrefix,
    ).whenComplete(() {
      // A block body: returning the removed future would await itself.
      _projectRuns.remove(projectId);
    }));
    return runs.map(ProjectRun.fromJson).toList();
  }

  Future<List<Map<String, dynamic>>> _listRuns(
    Map<String, dynamic> fields, [
    String prefix = 'runs-',
  ]) async {
    _assertConnected();
    final request = _runsRequests.open(prefix);
    _channel!.sink.add(
      jsonEncode({'type': 'runs.list', 'request_id': request.id, ...fields}),
    );
    final reply = await request.reply;
    return (reply['runs'] as List<dynamic>).cast<Map<String, dynamic>>();
  }

  @override
  Future<void> subscribeRun(String runId) async {
    // The caller subscribes again when it re-reads the runs.
    if (!_isConnected && _everConnected) return;
    _assertConnected();
    final key = 'run:$runId';
    if (_subscribeCompleters.containsKey(key)) {
      return _subscribeCompleters[key]!.future;
    }
    final completer = Completer<void>();
    _subscribeCompleters[key] = completer;
    _channel!.sink.add(
      jsonEncode({'type': 'runs.subscribe', 'scope': 'run', 'scope_id': runId}),
    );
    return completer.future;
  }

  @override
  Future<void> unsubscribeRun(String runId) async {
    if (!_isConnected || _channel == null) return;
    _channel!.sink.add(
      jsonEncode({
        'type': 'runs.unsubscribe',
        'scope': 'run',
        'scope_id': runId,
      }),
    );
  }

  @override
  Future<DagSnapshot> getDag(String runId, String projectId) async {
    _assertConnected();
    final pending = _dagCompleters[runId];
    if (pending != null) return pending.future;
    final completer = Completer<DagSnapshot>();
    _dagCompleters[runId] = completer;
    _channel!.sink.add(
      jsonEncode({
        'type': 'runs.dag',
        'run_id': runId,
        'project_id': projectId,
      }),
    );
    return completer.future;
  }

  @override
  void dispose() {
    _reconnector.dispose();
    _subscription?.cancel();
    _channel?.sink.close();
    if (!_runStateController.isClosed) _runStateController.close();
    if (!_nodeRunStateController.isClosed) _nodeRunStateController.close();
    _isConnected = false;
  }

  void _assertConnected() {
    if (_channel == null || !_isConnected) {
      throw PipelineApiException(
        'WebSocketRunningPipelinesApiService not connected',
      );
    }
  }

  Future<void> _connect() async {
    final token = _authController.token;
    if (token == null) {
      throw PipelineApiException('Not authenticated');
    }

    final wsUrl = _toWebSocketUrl(_serverConfig.url);
    final authCompleter = Completer<void>();
    bool authenticated = false;

    // Run channel construction + subscription wiring inside a guarded zone so
    // any error raised by the underlying transport (e.g., HTTP upgrade
    // failure when the server is not a WebSocket endpoint) is caught here
    // rather than escaping as an unhandled async error to the surrounding
    // test framework. The stream listener's onError is the primary error
    // path; this zone-guard is a belt-and-suspenders for the construction
    // phase, where the package may emit errors via internal Future chains
    // that are not observed by stream.listen.
    _discardChannel();
    runZonedGuarded(
      () {
        final channel = _connector(Uri.parse(wsUrl));
        _channel = channel;
        // A refused connection is reported through the stream as well.
        unawaited(_channel!.ready.catchError((_) {}));
        _subscription = _channel!.stream.listen(
          (raw) {
            final msg = jsonDecode(raw as String) as Map<String, dynamic>;
            if (!authenticated) {
              if (msg['type'] == 'auth_ok') {
                authenticated = true;
                _isConnected = true;
                _everConnected = true;
                authCompleter.complete();
              } else if (msg['type'] == 'auth_error') {
                authCompleter.completeError(
                  PipelineApiException(msg['error'] as String? ?? 'auth_error'),
                );
                // The sign-in has ended, so reconnecting can never succeed.
                // This connection is always open, so it is the one that
                // notices. A newer sign-in stays.
                if (_authController.token == token) {
                  unawaited(
                    _authController.logout(
                      because: SignInEnd.fromErrorCode(msg['code']),
                    ),
                  );
                }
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
            final end = SignInEnd.fromCloseCode(channel.closeCode);
            if (end != null && _authController.token == token) {
              unawaited(_authController.logout(because: end));
            }
          },
        );
        _channel!.sink.add(
          jsonEncode({'type': 'resume', 'session_token': token}),
        );
      },
      (error, stack) {
        if (!authCompleter.isCompleted) authCompleter.completeError(error);
        _onClosed(error);
      },
    );

    await authCompleter.future;
  }

  void _onClosed(Object error) {
    final wasConnected = _isConnected;
    _isConnected = false;
    _failPendingCompleters(error);
    if (wasConnected) _reconnector.connectionLost();
  }

  // The server forgets a connection's subscriptions when it closes; run
  // subscriptions are renewed by the caller as it reads the runs again.
  Future<void> _reopen() async {
    await _connect();
    for (final projectId in _subscribedProjectIds.toList()) {
      await _sendProjectSubscribe(projectId);
    }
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
        // Server doesn't echo project_id back; FIFO-match against the order we
        // sent list_pipelines requests in.
        if (_pendingPipelineProjectIds.isNotEmpty) {
          final projectId = _pendingPipelineProjectIds.removeAt(0);
          final completer = _pipelinesCompleters.remove(projectId);
          completer?.complete(
            (msg['pipelines'] as List<dynamic>)
                .map((p) => Pipeline.fromJson(p as Map<String, dynamic>))
                .toList(),
          );
        }
      case 'runs_list':
        _runsRequests.complete(msg);
      case 'run_dag':
        final dag = DagSnapshot.fromJson(msg['dag'] as Map<String, dynamic>);
        _dagCompleters.remove(dag.runId)?.complete(dag);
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
        // A server that predates the project-wide `runs.list` names the
        // missing `pipeline_id`; that refusal belongs to the one request that
        // omitted it and must not fail every other request in flight.
        final requestId = msg['request_id'] as String?;
        if (msg['field'] == 'pipeline_id' &&
            _failProjectRunsRequest(requestId)) {
          return;
        }
        final error = PipelineApiException(
          msg['message'] as String? ?? 'error',
        );
        if (requestId != null && _runsRequests.fail(requestId, error)) return;
        _failPendingCompleters(error);
    }
  }

  bool _failProjectRunsRequest(String? requestId) {
    final error = ProjectRunListingUnsupported();
    if (requestId == null) {
      return _runsRequests.failFirst(_projectRunsPrefix, error);
    }
    return requestId.startsWith(_projectRunsPrefix) &&
        _runsRequests.fail(requestId, error);
  }

  void _failPendingCompleters(Object error) {
    for (final completer in _pipelinesCompleters.values) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    _pipelinesCompleters.clear();
    _pendingPipelineProjectIds.clear();
    _runsRequests.failAll(error);
    for (final completer in _subscribeCompleters.values) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    _subscribeCompleters.clear();
    for (final completer in _dagCompleters.values) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    _dagCompleters.clear();
  }

  String _toWebSocketUrl(String httpUrl) {
    if (httpUrl.startsWith('https://')) {
      return 'wss://${httpUrl.substring(8)}';
    }
    return 'ws://${httpUrl.substring(7)}';
  }
}

/// One node of a run that is paused on `hitl_needed`.
///
/// The display [name] and the DAG [shortId] are deliberately separate fields:
/// they are frequently equal in small pipelines, which is exactly why
/// conflating them hides the defect until a pipeline gives its nodes real
/// labels (bug-001).
@immutable
class HitlNeededNode {
  const HitlNeededNode({required this.shortId, required this.name});

  /// The id `DagSnapshot.nodes`, `hitl.pending` and
  /// `PipelineMonitorController.selectNode` are keyed by.
  final String shortId;

  /// The human-readable label rendered in the sidebar.
  final String name;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HitlNeededNode && shortId == other.shortId && name == other.name;

  @override
  int get hashCode => Object.hash(shortId, name);
}

/// View model for a single running-pipeline row in the cross-project section.
@immutable
class RunningPipelineRow {
  const RunningPipelineRow({
    required this.runId,
    required this.projectId,
    required this.projectName,
    required this.pipelineId,
    required this.pipelineName,
    required this.pipelineKnown,
    required this.run,
    required this.currentNodeName,
    this.hitlNeededNodes = const <HitlNeededNode>[],
    this.completedNodeCount = 0,
    this.totalNodeCount,
  });

  final String runId;
  final String projectId;
  final String projectName;
  final String pipelineId;
  final String pipelineName;

  /// False when pipeline metadata has not yet landed and [pipelineName] is the
  /// "Loading…" placeholder. Drives navigation: if metadata is unknown, tap
  /// still navigates to the monitor screen using a synthesized [Pipeline]
  /// (the monitor screen will refresh its own state).
  final bool pipelineKnown;

  final PipelineRun run;
  final String currentNodeName;

  /// REQ-UI-082: every node currently paused on `hitl_needed` for this run,
  /// driving the workbench's waiting-for-you aggregate
  /// (`WorkbenchActivityController`). Empty when nothing is waiting.
  ///
  /// Carries the DAG short id alongside the display name because the two are
  /// not interchangeable: the sidebar shows the name but has to navigate by
  /// the id (bug-001).
  final List<HitlNeededNode> hitlNeededNodes;

  /// Display names only, in [hitlNeededNodes] order. Never use one of these
  /// as a node selection key -- take [HitlNeededNode.shortId] for that.
  List<String> get hitlNeededNodeNames =>
      hitlNeededNodes.map((n) => n.name).toList(growable: false);

  /// Count of nodes observed reaching a terminal-success status
  /// (`succeeded`/`completed`) for this run, keyed by DAG short id so a
  /// retried node (a fresh `node_run_id` for the same short id) never
  /// counts twice.
  final int completedNodeCount;

  /// Total node count from the run's DAG snapshot, or `null` while that
  /// snapshot has not landed yet (never retried in a loop; see
  /// `RunningPipelinesController`'s `_seedRunDag`).
  final int? totalNodeCount;

  String get shortRunId =>
      runId.length > 8 ? runId.substring(runId.length - 8) : runId;

  /// REQ-UI-099 bug-001: the status every desktop run list shows for this
  /// row -- [hitlNeededRunStatus] ("Waiting for you") while any node is
  /// paused on a human gate, otherwise the engine's run status. The engine
  /// keeps such a run `running`, so rendering [PipelineRun.status] directly
  /// made the sidebar say "Running" where Needs you and the Runs page said
  /// "Waiting for you" for the same run.
  String get displayStatus =>
      hitlNeededNodes.isNotEmpty ? hitlNeededRunStatus : run.status;
}
