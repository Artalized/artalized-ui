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
import '../connection/runs_list_requests.dart';
import '../models/incident.dart';

typedef IncidentsApiServiceFactory = IncidentsApiService Function();

// REQ-UI-070: the cross-run/cross-pipeline incidents backlog surface. Distinct
// from [MonitorIncidentSource] (pipeline_monitor_api_service.dart), which is
// deliberately run-scoped for the single-run Failure Detail block --
// this service lists the engine's incident store workspace-wide, with the
// `resolved` / `pipeline_id` filters the monitor's mixin does not need.
abstract class IncidentsApiService {
  Future<void> initialize();

  // Sends `incidents.list`, optionally filtered by [resolved], [pipelineId]
  // and [projectId]. With a [projectId] only incidents whose run belongs to
  // that project are returned, each with its [Incident.runPipelineId]. No
  // pagination -- the server returns the full filtered set in one response
  // (REQ-UI-070's resolved-during-breakdown decision: no client-side
  // pagination or retention policy).
  Future<List<Incident>> listIncidents({
    bool? resolved,
    String? pipelineId,
    String? projectId,
  });

  // Sends `incidents.resolve_many` for [incidentIds] of [projectId] and returns
  // the ids the server closed.
  Future<List<int>> resolveIncidents(
    List<int> incidentIds, {
    required String projectId,
  });

  // Server-initiated push emitted when the server first records an incident
  // row (`incident_created`, broadcast to every authenticated connection --
  // no run/project subscription is needed to receive it).
  Stream<Incident> get incidentCreated;

  // Server-initiated push with the ids of incidents, of any project, that
  // stopped being open (`incidents_closed`): their step succeeded in a later
  // run, or someone resolved them.
  Stream<List<int>> get incidentsClosed;

  void dispose();
}

class IncidentsApiException implements Exception {
  IncidentsApiException(this.message);

  final String message;

  @override
  String toString() => 'IncidentsApiException: $message';
}

// Wire contract:
//   incidents.list    -> incidents_list           (listIncidents completer)
//   incidents.resolve_many -> incidents_resolved   (resolveIncidents completer)
//                      -> incident_created          (incidentCreated stream)
//                      -> incidents_closed          (incidentsClosed stream)
//   runs.list, list_pipelines                       (whose run is it, below)
//
// REQ-BUG-016: `incidents.list` and `incidents.resolve_many` carry the project id,
// but a server that predates the field ignores it and lists every project's
// incidents. So the runs of a listed incident are looked up in the project's
// own `runs.list`, which every server scopes, and an incident whose run is not
// there is dropped. The same rows name the run's registry pipeline, which the
// incident itself does not carry. On a server that scopes the list the lookup
// drops nothing and ends as soon as each run's pipeline is known.
class WebSocketIncidentsApiService implements IncidentsApiService {
  WebSocketIncidentsApiService({
    required ServerConfig serverConfig,
    required AuthController authController,
  })  : _serverConfig = serverConfig,
        _authController = authController;

  final ServerConfig _serverConfig;
  final AuthController _authController;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  bool _isConnected = false;

  Completer<List<Incident>>? _listIncidentsCompleter;
  Completer<List<int>>? _resolveIncidentsCompleter;
  Completer<List<String>>? _listPipelineIdsCompleter;
  final _runsRequests = RunsListRequests();

  // The server's page cap for `runs.list`.
  static const _runsPageSize = 100;

  // By project: the pipeline of each run found in it, null for a run that is
  // not in the project. A run never moves, so an answer is kept.
  final Map<String, Map<String, String?>> _runPipelineIds = {};

  final _incidentCreatedController = StreamController<Incident>.broadcast();
  final _incidentsClosedController = StreamController<List<int>>.broadcast();

  @override
  Stream<Incident> get incidentCreated => _incidentCreatedController.stream;

  @override
  Stream<List<int>> get incidentsClosed => _incidentsClosedController.stream;

  @override
  Future<void> initialize() async {
    await _connect();
  }

  @override
  Future<List<Incident>> listIncidents({
    bool? resolved,
    String? pipelineId,
    String? projectId,
  }) async {
    _assertConnected();
    final completer = Completer<List<Incident>>();
    _listIncidentsCompleter = completer;
    _channel!.sink.add(jsonEncode({
      'type': 'incidents.list',
      'resolved': ?resolved,
      'pipeline_id': ?pipelineId,
      'project_id': ?projectId,
    }));
    final incidents = await completer.future;
    if (projectId == null) return incidents;
    return _ownedBy(projectId, incidents);
  }

  Future<List<Incident>> _ownedBy(
    String projectId,
    List<Incident> incidents,
  ) async {
    final known = _runPipelineIds.putIfAbsent(projectId, () => {});
    final unknown = {
      for (final incident in incidents)
        if (!known.containsKey(incident.rootRunId)) incident.rootRunId,
    };
    if (unknown.isNotEmpty) {
      final found = await _findRuns(projectId, unknown);
      for (final runId in unknown) {
        known[runId] = found[runId];
      }
    }
    return [
      for (final incident in incidents)
        if (known[incident.rootRunId] case final runPipelineId?)
          incident.copyWith(runPipelineId: runPipelineId),
    ];
  }

  // The pipeline of each of [runIds] that is a run of [projectId].
  Future<Map<String, String>> _findRuns(
    String projectId,
    Set<String> runIds,
  ) async {
    try {
      return await _findRunsIn({'project_id': projectId}, runIds);
    } on _ProjectRunsUnsupported {
      // A server that predates the project-wide `runs.list`.
      final found = <String, String>{};
      for (final pipelineId in await _listPipelineIds(projectId)) {
        if (found.length == runIds.length) break;
        found.addAll(
          await _findRunsIn(
            {'project_id': projectId, 'pipeline_id': pipelineId},
            runIds.difference(found.keys.toSet()),
          ),
        );
      }
      return found;
    }
  }

  // Pages through the runs [scope] names, newest first, until every one of
  // [runIds] is found or the runs end.
  Future<Map<String, String>> _findRunsIn(
    Map<String, String> scope,
    Set<String> runIds,
  ) async {
    final found = <String, String>{};
    for (var page = 0; ; page++) {
      _assertConnected();
      final request = _runsRequests.open();
      _channel!.sink.add(jsonEncode({
        'type': 'runs.list',
        'request_id': request.id,
        ...scope,
        'page': page,
        'page_size': _runsPageSize,
      }));
      final reply = await request.reply;
      final runs = (reply['runs'] as List<dynamic>).cast<Map<String, dynamic>>();
      for (final run in runs) {
        final runId = run['id'] as String;
        if (runIds.contains(runId)) found[runId] = run['pipeline_id'] as String;
      }
      final hasMore = reply['has_more'] as bool? ?? false;
      if (found.length == runIds.length || !hasMore) return found;
    }
  }

  Future<List<String>> _listPipelineIds(String projectId) {
    _assertConnected();
    final completer = _listPipelineIdsCompleter = Completer<List<String>>();
    _channel!.sink.add(
      jsonEncode({'type': 'list_pipelines', 'project_id': projectId}),
    );
    return completer.future;
  }

  @override
  Future<List<int>> resolveIncidents(
    List<int> incidentIds, {
    required String projectId,
  }) {
    _assertConnected();
    final completer = _resolveIncidentsCompleter = Completer<List<int>>();
    _channel!.sink.add(
      jsonEncode({
        'type': 'incidents.resolve_many',
        'incident_ids': incidentIds,
        'project_id': projectId,
      }),
    );
    return completer.future;
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _channel?.sink.close();
    _incidentCreatedController.close();
    _incidentsClosedController.close();
    _isConnected = false;
  }

  void _assertConnected() {
    if (_channel == null || !_isConnected) {
      throw IncidentsApiException('WebSocketIncidentsApiService not connected');
    }
  }

  Future<void> _connect() async {
    final token = _authController.token;
    if (token == null) {
      throw IncidentsApiException('Not authenticated');
    }

    final wsUrl = _toWebSocketUrl(_serverConfig.url);
    _channel = WebSocketChannel.connect(Uri.parse(wsUrl));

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
              IncidentsApiException(msg['error'] as String? ?? 'auth_error'),
            );
          }
          return;
        }
        _routeMessage(msg);
      },
      onError: (Object error) {
        _isConnected = false;
        if (!authCompleter.isCompleted) authCompleter.completeError(error);
        _failPendingCompleters(error);
      },
      onDone: () {
        _isConnected = false;
        if (!authCompleter.isCompleted) {
          authCompleter.completeError(
            IncidentsApiException('WebSocket closed before auth'),
          );
        }
        _failPendingCompleters(
          IncidentsApiException('WebSocket connection closed'),
        );
      },
    );

    _channel!.sink.add(jsonEncode({'type': 'resume', 'session_token': token}));
    await authCompleter.future;
  }

  void _routeMessage(Map<String, dynamic> msg) {
    switch (msg['type'] as String?) {
      case 'incidents_list':
        _listIncidentsCompleter?.complete(
          (msg['incidents'] as List<dynamic>? ?? const [])
              .map((i) => Incident.fromJson(i as Map<String, dynamic>))
              .toList(),
        );
        _listIncidentsCompleter = null;
      case 'incidents_resolved':
        _resolveIncidentsCompleter?.complete(_incidentIds(msg));
        _resolveIncidentsCompleter = null;
      case 'incidents_closed':
        if (!_incidentsClosedController.isClosed) {
          _incidentsClosedController.add(_incidentIds(msg));
        }
      case 'incident_created':
        if (!_incidentCreatedController.isClosed) {
          _incidentCreatedController.add(
            Incident.fromJson(msg['incident'] as Map<String, dynamic>),
          );
        }
      case 'runs_list':
        _runsRequests.complete(msg);
      case 'pipelines_list':
        _listPipelineIdsCompleter?.complete([
          for (final pipeline in msg['pipelines'] as List<dynamic>)
            (pipeline as Map<String, dynamic>)['id'] as String,
        ]);
        _listPipelineIdsCompleter = null;
      case 'error':
        final requestId = msg['request_id'] as String?;
        final error = msg['field'] == 'pipeline_id'
            ? _ProjectRunsUnsupported()
            : IncidentsApiException(msg['message'] as String? ?? 'error');
        if (requestId != null && _runsRequests.fail(requestId, error)) return;
        _failPendingCompleters(error);
    }
  }

  List<int> _incidentIds(Map<String, dynamic> msg) =>
      (msg['incident_ids'] as List<dynamic>).cast<int>();

  void _failPendingCompleters(Object error) {
    if (_listIncidentsCompleter != null &&
        !_listIncidentsCompleter!.isCompleted) {
      _listIncidentsCompleter!.completeError(error);
    }
    _listIncidentsCompleter = null;
    _resolveIncidentsCompleter?.completeError(error);
    _resolveIncidentsCompleter = null;
    _listPipelineIdsCompleter?.completeError(error);
    _listPipelineIdsCompleter = null;
    _runsRequests.failAll(error);
  }

  String _toWebSocketUrl(String httpUrl) {
    if (httpUrl.startsWith('https://')) {
      return 'wss://${httpUrl.substring(8)}';
    }
    return 'ws://${httpUrl.substring(7)}';
  }
}

/// The server refused a `runs.list` that names no pipeline.
class _ProjectRunsUnsupported extends IncidentsApiException {
  _ProjectRunsUnsupported()
    : super('This server cannot list the runs of a whole project.');
}
