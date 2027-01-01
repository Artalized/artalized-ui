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

import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../integration_test/helpers/fake_auth_client.dart';
import '../integration_test/helpers/fake_incidents_api_service.dart';
import '../integration_test/helpers/fake_pipeline_api_service.dart';

// REQ-BUG-016: the incidents client shows only the selected project's
// incidents, against a server that scopes `incidents.list` by project_id and
// against one that ignores the field.

Map<String, dynamic> _incidentJson(
  int id,
  String runId, {
  bool resolved = false,
}) => {
  'id': id,
  'run_id': runId,
  // The engine config's id, which is never a registry pipeline id.
  'pipeline_id': 'engine-config',
  'node_id': 'deploy',
  'node_type': 'script',
  'failure_reason': 'Failure $id',
  'severity': 'error',
  'resolved': resolved,
  'occurrence_count': 1,
  'created_at': '2026-01-01T10:00:00Z',
  'last_occurred_at': '2026-01-01T10:00:00Z',
};

Map<String, dynamic> _runJson(String id, String pipelineId) => {
  'id': id,
  'pipeline_id': pipelineId,
  'run_number': 1,
  'status': 'failed',
  'start_timestamp': '2026-01-01T09:00:00Z',
};

/// A loopback server that answers as the platform does: `incidents.list`
/// ignores `project_id` unless [scopesIncidents], `runs.list` is always scoped
/// by it, pages at [pageSize] and echoes the request id.
class _StubServer {
  _StubServer._(this._server);

  final HttpServer _server;
  final List<Map<String, dynamic>> requests = [];

  bool scopesIncidents = false;
  bool listsProjectRuns = true;
  int pageSize = 100;
  List<Map<String, dynamic>> incidents = [];

  /// Registry pipeline ids by project, and runs newest first by pipeline.
  Map<String, List<String>> pipelinesByProject = {};
  Map<String, List<String>> runsByPipeline = {};

  static Future<_StubServer> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final stub = _StubServer._(server);
    server.listen((request) async {
      try {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.listen((raw) {
          final message = jsonDecode(raw as String) as Map<String, dynamic>;
          final reply = message['type'] == 'resume'
              ? {'type': 'auth_ok'}
              : stub._answer(message);
          socket.add(jsonEncode({...reply, 'request_id': ?message['request_id']}));
        });
      } catch (_) {
        // Torn down with force:true, so an in-flight upgrade can fail.
      }
    });
    addTearDown(() => server.close(force: true));
    return stub;
  }

  List<Map<String, dynamic>> _projectRuns(String? projectId, String? pipelineId) => [
    for (final pipeline in pipelinesByProject[projectId] ?? const <String>[])
      if (pipelineId == null || pipelineId == pipeline)
        for (final run in runsByPipeline[pipeline] ?? const <String>[])
          _runJson(run, pipeline),
  ];

  Map<String, dynamic> _answer(Map<String, dynamic> message) {
    requests.add(message);
    final projectId = message['project_id'] as String?;
    switch (message['type']) {
      case 'incidents.list':
        final owned = _projectRuns(projectId, null).map((run) => run['id']);
        return {
          'type': 'incidents_list',
          'incidents': [
            for (final incident in incidents)
              if (!scopesIncidents ||
                  owned.contains((incident['run_id'] as String).split('/').first))
                incident,
          ],
        };
      case 'incidents.resolve_many':
        return {
          'type': 'incidents_resolved',
          'incident_ids': message['incident_ids'],
        };
      case 'list_pipelines':
        return {
          'type': 'pipelines_list',
          'pipelines': [
            for (final id in pipelinesByProject[projectId] ?? const <String>[])
              {'id': id, 'pipeline_config': '$id.yaml', 'status': 'registered'},
          ],
        };
      case 'runs.list':
        final pipelineId = message['pipeline_id'] as String?;
        if (pipelineId == null && !listsProjectRuns) {
          return {
            'type': 'error',
            'message': 'Missing required field: pipeline_id',
            'field': 'pipeline_id',
          };
        }
        final runs = _projectRuns(projectId, pipelineId);
        final page = message['page'] as int? ?? 0;
        return {
          'type': 'runs_list',
          'runs': runs.skip(page * pageSize).take(pageSize).toList(),
          'page': page,
          'page_size': pageSize,
          'has_more': runs.length > (page + 1) * pageSize,
        };
    }
    throw StateError('unexpected request $message');
  }

  int requestCount(String type) =>
      requests.where((request) => request['type'] == type).length;
}

Future<WebSocketIncidentsApiService> _connect(_StubServer server) async {
  final auth = AuthController(FakeAuthClient());
  await auth.login();
  final service = WebSocketIncidentsApiService(
    serverConfig: ServerConfig(
      initialUrl: 'http://127.0.0.1:${server._server.port}',
    ),
    authController: auth,
  );
  addTearDown(service.dispose);
  await service.initialize();
  return service;
}

Future<_StubServer> _twoProjectServer() async {
  final server = await _StubServer.start();
  server
    ..pipelinesByProject = {
      'alpha': ['reg-deploy', 'reg-nightly'],
      'beta': ['reg-beta'],
    }
    ..runsByPipeline = {
      'reg-deploy': ['run-a2', 'run-a1'],
      'reg-nightly': ['run-n1'],
      'reg-beta': ['run-b1'],
    }
    ..incidents = [
      _incidentJson(1, 'run-a1'),
      _incidentJson(2, 'run-b1'),
      _incidentJson(3, 'run-n1/call-node#attempt2'),
      // A run whose row is gone belongs to no project.
      _incidentJson(4, 'run-deleted'),
    ];
  return server;
}

Incident _incident(int id, String runId) =>
    Incident.fromJson(_incidentJson(id, runId));

void main() {
  group('WebSocketIncidentsApiService.listIncidents(projectId:)', () {
    for (final scopes in [false, true]) {
      test('returns only that project\'s incidents, each with the pipeline its '
          'run belongs to, when the server '
          '${scopes ? 'scopes the list' : 'ignores project_id'}', () async {
        final server = await _twoProjectServer()
          ..scopesIncidents = scopes;
        final service = await _connect(server);

        final alpha = await service.listIncidents(projectId: 'alpha');
        final beta = await service.listIncidents(projectId: 'beta');

        expect(
          {for (final incident in alpha) incident.id: incident.runPipelineId},
          {1: 'reg-deploy', 3: 'reg-nightly'},
        );
        expect(
          {for (final incident in beta) incident.id: incident.runPipelineId},
          {2: 'reg-beta'},
        );
        expect(
          server.requests
              .where((request) => request['type'] == 'incidents.list')
              .map((request) => request['project_id']),
          ['alpha', 'beta'],
        );
      });
    }

    test('without a project id asks for every incident and no run', () async {
      final server = await _twoProjectServer();
      final service = await _connect(server);

      expect(await service.listIncidents(), hasLength(4));
      expect(server.requests.single.containsKey('project_id'), isFalse);
    });

    test('reads runs a page at a time and only until every run is found, and '
        'never asks for a known run again', () async {
      final server = await _twoProjectServer()
        ..pageSize = 1
        ..incidents = [_incidentJson(1, 'run-a1')];
      final service = await _connect(server);

      await service.listIncidents(projectId: 'alpha');
      expect(server.requestCount('runs.list'), 2);

      await service.listIncidents(projectId: 'alpha');
      expect(server.requestCount('runs.list'), 2);

      server.incidents.add(_incidentJson(2, 'run-b1'));
      expect(await service.listIncidents(projectId: 'alpha'), hasLength(1));
      expect(server.requestCount('runs.list'), 5);
      await service.listIncidents(projectId: 'alpha');
      expect(server.requestCount('runs.list'), 5);
    });

    test('asks per pipeline when the server cannot list a project\'s '
        'runs', () async {
      final server = await _twoProjectServer()
        ..listsProjectRuns = false;
      final service = await _connect(server);

      final alpha = await service.listIncidents(projectId: 'alpha');

      expect(alpha.map((incident) => incident.id), [1, 3]);
    });

    test('clearing names the incidents and the project', () async {
      final server = await _twoProjectServer();
      final service = await _connect(server);
      await service.listIncidents(projectId: 'alpha');

      final resolvedIds = await service.resolveIncidents([
        1,
      ], projectId: 'alpha');

      expect(server.requests.last, {
        'type': 'incidents.resolve_many',
        'incident_ids': [1],
        'project_id': 'alpha',
      });
      expect(resolvedIds, [1]);
    });
  });

  group('IncidentsController', () {
    Future<(IncidentsController, FakeIncidentsApiService)> build() async {
      final api = FakeIncidentsApiService(
        initialIncidents: [_incident(1, 'run-a1'), _incident(2, 'run-b1')],
        projectByIncidentId: {1: 'alpha', 2: 'beta'},
      );
      final controller = IncidentsController(
        api: api,
        pipelineApi: FakePipelineApiService(),
        projectId: 'alpha',
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      return (controller, api);
    }

    test('lists and counts the selected project\'s incidents only', () async {
      final (controller, api) = await build();

      expect(controller.groups.map((group) => group.newest.id), [1]);
      expect(controller.openCount, 1);
      expect(api.listRequests.single['project_id'], 'alpha');
    });

    test('a live incident counts only in the project that owns it', () async {
      final (controller, api) = await build();

      api
        ..emitIncidentCreated(_incident(3, 'run-b2'), projectId: 'beta')
        ..emitIncidentCreated(_incident(4, 'run-a2'), projectId: 'alpha');
      await pumpEventQueue();

      expect(controller.groups.map((group) => group.newest.id).toSet(), {1, 4});
      expect(controller.openCount, 2);
    });

    test('clears within the selected project', () async {
      final (controller, api) = await build();

      await controller.clear(controller.clearableIds);

      expect(api.resolveRequests, [
        [1],
      ]);

      expect(api.resolveProjectIds, ['alpha']);
      expect(controller.openCount, 0);
    });
  });

  group('IncidentGroup', () {
    Incident incident(
      int id,
      String runId, {
      String reason = 'boom',
      bool resolved = false,
      int occurrences = 1,
    }) => Incident.fromJson({
      ..._incidentJson(id, runId, resolved: resolved),
      'failure_reason': reason,
      'occurrence_count': occurrences,
      'last_occurred_at': '2026-01-01T10:0$id:00Z',
    });

    test('the same failure of a step in several runs is one group, shown by '
        'its newest incident', () {
      final group = IncidentGroup.of([
        incident(1, 'run-1', occurrences: 2),
        incident(3, 'run-3'),
        incident(2, 'run-2'),
      ]).single;

      expect(group.newest.id, 3);
      expect(group.runCount, 3);
      expect(group.occurrenceCount, 4);
    });

    test('a retried sub-pipeline call is the same step', () {
      expect(
        IncidentGroup.of([
          incident(1, 'run-1/call'),
          incident(2, 'run-1/call#attempt2'),
        ]),
        hasLength(1),
      );
    });

    test('another reason, another call and a resolved one stay apart', () {
      expect(
        IncidentGroup.of([
          incident(1, 'run-1'),
          incident(2, 'run-2', reason: 'other'),
          incident(3, 'run-3/call'),
          incident(4, 'run-4', resolved: true),
        ]),
        hasLength(4),
      );
    });

    test('an incident that closes by itself leaves the open count', () async {
      final api = FakeIncidentsApiService(
        initialIncidents: [incident(1, 'run-1'), incident(2, 'run-2')],
      );
      final controller = IncidentsController(
        api: api,
        pipelineApi: FakePipelineApiService(),
        projectId: 'alpha',
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      expect(controller.openCount, 1);

      api.emitIncidentsClosed([1, 2]);
      await pumpEventQueue();

      expect(controller.openCount, 0);
    });
  });

  group('Incident', () {
    test('a sub-pipeline incident opens its root run', () {
      final incident = _incident(1, 'run-a1/call-node#attempt2');
      expect(incident.rootRunId, 'run-a1');
      expect(incident.openNodeId, isNull);
      expect(_incident(1, 'run-a1').openNodeId, 'deploy');
    });
  });

  test('the demo scopes by the project id a request carries, in any order', () async {
    final service = DemoIncidentsApiService();
    addTearDown(service.dispose);

    final sandbox = await service.listIncidents(
      projectId: 'demo-project-sandbox',
    );
    final demo = await service.listIncidents(projectId: 'demo-project');
    Set<int> ids(List<Incident> incidents) =>
        incidents.map((incident) => incident.id).toSet();

    expect(sandbox, isNotEmpty);
    expect(demo, isNotEmpty);
    expect(ids(sandbox).intersection(ids(demo)), isEmpty);
    expect(await service.listIncidents(), containsAll(<Incident>[...sandbox, ...demo]));
  });
}
