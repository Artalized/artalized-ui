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

import 'package:artalized_ui/src/auth/auth_client.dart';
import 'package:artalized_ui/src/auth/auth_controller.dart';
import 'package:artalized_ui/src/config/server_config.dart';
import 'package:artalized_ui/src/running/running_pipelines_api_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// A loopback server that authenticates the client and answers `runs.list` the
/// way [onRunsList] says, so the wire form of the project-wide listing and the
/// older-server refusal are exercised end to end rather than through a fake.
class _StubServer {
  _StubServer._(this._server);

  final HttpServer _server;
  final List<Map<String, dynamic>> runsListRequests = [];

  String get httpUrl => 'http://127.0.0.1:${_server.port}';

  static Future<_StubServer> start(
    Map<String, dynamic> Function(Map<String, dynamic> request) onRunsList,
  ) async {
    final httpServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final stub = _StubServer._(httpServer);
    httpServer.listen((request) async {
      try {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.listen((raw) {
          final message = jsonDecode(raw as String) as Map<String, dynamic>;
          switch (message['type'] as String?) {
            case 'resume':
              socket.add(
                jsonEncode({
                  'type': 'auth_ok',
                  'session_token': 'test-token',
                  'user_id': 'tester',
                  'principal': 'user',
                }),
              );
            case 'runs.list':
              stub.runsListRequests.add(message);
              socket.add(jsonEncode(onRunsList(message)));
          }
        });
      } catch (_) {
        // Torn down with force:true, so an in-flight upgrade can fail.
      }
    });
    return stub;
  }

  Future<void> stop() => _server.close(force: true);
}

class _NoopAuthClient implements AuthClient {
  @override
  Future<AuthResult> login() async =>
      const AuthResult(token: 'test-token', userId: 'tester');

  @override
  Future<void> logout() async {}
}

class _TokenAuthController extends AuthController {
  _TokenAuthController() : super(_NoopAuthClient());

  @override
  String? get token => 'test-token';
}

Future<WebSocketRunningPipelinesApiService> _connect(_StubServer server) async {
  final service = WebSocketRunningPipelinesApiService(
    serverConfig: ServerConfig(initialUrl: server.httpUrl),
    authController: _TokenAuthController(),
  );
  addTearDown(service.dispose);
  await service.initialize();
  return service;
}

void main() {
  test('listRunsForProject sends one runs.list naming the project and the '
      'statuses, and reads each run with its pipeline', () async {
    final server = await _StubServer.start(
      (_) => {
        'type': 'runs_list',
        'runs': [
          {
            'id': 'run-1',
            'pipeline_id': 'pipeline-a',
            'pipeline_name': 'alpha',
            'run_number': 3,
            'branch_name': 'main',
            'status': 'running',
            'start_timestamp': '2026-12-16T10:00:00Z',
          },
          {
            'id': 'run-2',
            'pipeline_id': 'pipeline-b',
            'pipeline_name': 'beta',
            'run_number': 1,
            'branch_name': null,
            'status': 'paused',
            'start_timestamp': '2026-12-16T09:00:00Z',
          },
        ],
        'page': 0,
        'page_size': 100,
        'has_more': false,
      },
    );
    addTearDown(server.stop);
    final service = await _connect(server);

    final listed = await service.listRunsForProject(
      'proj-1',
      statuses: const ['running', 'paused'],
    );

    final request = server.runsListRequests.single;
    expect(request['project_id'], 'proj-1');
    expect(request['statuses'], ['running', 'paused']);
    expect(request.containsKey('pipeline_id'), isFalse);
    expect(listed.map((entry) => entry.run.id), ['run-1', 'run-2']);
    expect(listed.map((entry) => entry.pipelineId), [
      'pipeline-a',
      'pipeline-b',
    ]);
    expect(listed.map((entry) => entry.pipelineName), ['alpha', 'beta']);
    expect(listed.first.run.runNumber, 3);
  });

  test('a server that predates the project-wide form fails only that request '
      'with ProjectRunListingUnsupported', () async {
    final server = await _StubServer.start((request) {
      if (request['pipeline_id'] == null) {
        return {
          'type': 'error',
          'message': 'Missing required field: pipeline_id',
          'field': 'pipeline_id',
        };
      }
      return {'type': 'runs_list', 'runs': <Object>[]};
    });
    addTearDown(server.stop);
    final service = await _connect(server);

    await expectLater(
      service.listRunsForProject('proj-1', statuses: const ['running']),
      throwsA(isA<ProjectRunListingUnsupported>()),
    );

    // The connection and its other requests are unaffected.
    expect(await service.listRunsForPipeline('proj-1', 'pipeline-a'), isEmpty);
  });
}
