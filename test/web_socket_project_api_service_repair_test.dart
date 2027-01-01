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

// REQ-FEATURE-003 TC-004: exercises the client's `add_project` ->
// `repair_project_config` -> `add_project` retry path against a real
// WebSocket connection (not a mocked fixture), for both the corrupt and
// outdated `invalid_config` kinds, and TC-005's repair-failure path.

import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/api/web_socket_project_api_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Serves one WebSocket connection, replying to `add_project` with a scripted
/// `invalid_config` error until `repair_project_config` for the same path is
/// received, after which `add_project` succeeds — mirroring the real
/// server's `inspect_artalized_config` / `base_deploy` contract
/// (server/artalized_server/api.py).
class _RepairStubServer {
  _RepairStubServer._(this._server);

  final HttpServer _server;
  final List<String> receivedTypes = [];
  bool _repaired = false;

  /// When set, `repair_project_config` replies with a generic `error`
  /// instead of `project_config_repaired`, simulating TC-005.
  bool repairFails = false;

  /// Full `add_project` frames received, for wire-shape assertions.
  final List<Map<String, dynamic>> addProjectFrames = [];

  String get httpUrl => 'http://127.0.0.1:${_server.port}';

  static Future<_RepairStubServer> start({required String kind}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final stub = _RepairStubServer._(server);
    server.listen((request) async {
      try {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.listen((raw) {
          final message = jsonDecode(raw as String) as Map<String, dynamic>;
          final type = message['type'] as String;
          stub.receivedTypes.add(type);
          if (type == 'resume') {
            socket.add(jsonEncode({
              'type': 'auth_ok',
              'session_token': 'test-token',
              'user_id': 'tester',
              'principal': 'user',
            }));
            return;
          }
          if (type == 'add_project') {
            stub.addProjectFrames.add(message);
            if (!stub._repaired) {
              socket.add(jsonEncode({
                'type': 'error',
                'code': 'invalid_config',
                'kind': kind,
                'details': 'reason: $kind',
                'workspace_path': message['workspace_path'],
                'message': 'Workspace has an invalid Artalized configuration '
                    '($kind): reason: $kind',
              }));
              return;
            }
            socket.add(jsonEncode({
              'packs_installed': <String>[],
              'pipelines_registered': 0,
              'pipeline_errors': <dynamic>[],
              'type': 'project_added',
            }));
            return;
          }
          if (type == 'repair_project_config') {
            if (stub.repairFails) {
              socket.add(jsonEncode({
                'type': 'error',
                'message': 'deploy failed: disk full',
              }));
              return;
            }
            stub._repaired = true;
            socket.add(jsonEncode({
              'type': 'project_config_repaired',
              'workspace_path': message['workspace_path'],
            }));
          }
        });
      } catch (_) {
        // Server torn down mid-upgrade during test cleanup — not a failure.
      }
    });
    return stub;
  }

  Future<void> stop() => _server.close(force: true);
}

class _StubAuthClient implements AuthClient {
  @override
  Future<AuthResult> login() async =>
      const AuthResult(token: 'test-token', userId: 'tester');

  @override
  Future<void> logout() async {}
}

Future<AuthController> _authenticatedController() async {
  final controller = AuthController(_StubAuthClient());
  await controller.login();
  return controller;
}

void main() {
  for (final kind in ['corrupt', 'outdated']) {
    test(
      'repair-then-retry succeeds end-to-end for a $kind workspace (TC-004)',
      () async {
        final server = await _RepairStubServer.start(kind: kind);
        addTearDown(server.stop);

        final service = WebSocketProjectApiService(
          serverConfig: ServerConfig(initialUrl: server.httpUrl),
          authController: await _authenticatedController(),
        );

        const workspacePath = '/tmp/needs-repair';
        Object? firstFailure;
        try {
          await service.addProject('demo', workspacePath);
        } catch (error) {
          firstFailure = error;
        }

        expect(firstFailure, isA<ProjectApiException>());
        final error = firstFailure as ProjectApiException;
        expect(error.isRepairableConfig, isTrue);
        expect(error.kind, kind);
        expect(error.workspacePath, workspacePath);

        await service.repairProjectConfig(error.workspacePath!);
        final result = await service.addProject('demo', workspacePath);

        expect(result, isA<AddProjectResult>());
        expect(
          server.receivedTypes,
          ['resume', 'add_project', 'resume', 'repair_project_config',
            'resume', 'add_project'],
        );
      },
    );
  }

  test(
    'a repair_project_config failure surfaces instead of retrying add_project (TC-005)',
    () async {
      final server = await _RepairStubServer.start(kind: 'corrupt')
        ..repairFails = true;
      addTearDown(server.stop);

      final service = WebSocketProjectApiService(
        serverConfig: ServerConfig(initialUrl: server.httpUrl),
        authController: await _authenticatedController(),
      );

      const workspacePath = '/tmp/needs-repair';
      await expectLater(
        service.addProject('demo', workspacePath),
        throwsA(isA<ProjectApiException>()),
      );

      await expectLater(
        service.repairProjectConfig(workspacePath),
        throwsA(
          isA<ProjectApiException>().having(
            (e) => e.message,
            'message',
            'deploy failed: disk full',
          ),
        ),
      );
      expect(server.receivedTypes, isNot(contains('project_config_repaired')));
    },
  );

  test('add_project frame carries ignore_mode only when requested (AC-003, AC-005)',
      () async {
    final server = await _RepairStubServer.start(kind: 'corrupt')
      .._repaired = true;
    addTearDown(server.stop);
    final service = WebSocketProjectApiService(
      serverConfig: ServerConfig(initialUrl: server.httpUrl),
      authController: await _authenticatedController(),
    );

    await service.addProject('demo', '/tmp/a');
    await service.addProject('demo', '/tmp/b', ignoreMode: 'local-exclude');

    expect(server.addProjectFrames[0].containsKey('ignore_mode'), isFalse);
    expect(server.addProjectFrames[1]['ignore_mode'], 'local-exclude');
  });
}
