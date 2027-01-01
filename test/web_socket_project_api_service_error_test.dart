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
import 'package:artalized_ui/src/api/web_socket_project_api_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Serves one WebSocket connection, answering the `resume` handshake and then
/// replying to `add_project`/`rename_project` with a scripted envelope.
///
/// A real loopback socket is used rather than a fake channel because the defect
/// under test was in reading the *decoded* envelope: a fake that hands the
/// service a pre-built map would skip the JSON round trip where the missing
/// field actually shows up. It binds to the IPv4 loopback only, so nothing is
/// reachable off this machine.
class _StubServer {
  _StubServer._(this._server);

  final HttpServer _server;

  String get httpUrl => 'http://127.0.0.1:${_server.port}';

  /// [dropsBeforeList] closes that many connections on `list_projects`
  /// without answering, then answers the next one with an empty list.
  static Future<_StubServer> start({
    Map<String, dynamic>? addProjectReply,
    Map<String, dynamic>? renameProjectReply,
    int? dropsBeforeList,
  }) async {
    var listRequests = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      try {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.listen((raw) {
          final message = jsonDecode(raw as String) as Map<String, dynamic>;
          if (message['type'] == 'resume') {
            socket.add(jsonEncode({
              'type': 'auth_ok',
              'session_token': 'test-token',
              'user_id': 'tester',
              'principal': 'user',
            }));
            return;
          }
          if (message['type'] == 'add_project' && addProjectReply != null) {
            socket.add(jsonEncode(addProjectReply));
          }
          if (message['type'] == 'rename_project' && renameProjectReply != null) {
            socket.add(jsonEncode(renameProjectReply));
          }
          if (message['type'] == 'list_projects' && dropsBeforeList != null) {
            listRequests++;
            if (listRequests <= dropsBeforeList) {
              socket.close();
            } else {
              socket.add(jsonEncode({'type': 'projects_list', 'projects': []}));
            }
          }
        });
      } catch (_) {
        // Servers are torn down with force:true, so an in-flight upgrade can
        // legitimately fail. `listen` discards the callback's future, so
        // swallowing here keeps that from surfacing as an unhandled error
        // against whichever test happens to be running.
      }
    });
    return _StubServer._(server);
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

Future<Object> _captureAddProjectError(Map<String, dynamic> reply) async {
  final server = await _StubServer.start(addProjectReply: reply);
  addTearDown(server.stop);

  final service = WebSocketProjectApiService(
    serverConfig: ServerConfig(initialUrl: server.httpUrl),
    authController: await _authenticatedController(),
  );

  try {
    await service.addProject('demo', '/tmp/workspace');
  } catch (error) {
    return error;
  }
  fail('addProject was expected to throw');
}

Future<Object> _captureRenameProjectError(Map<String, dynamic> reply) async {
  final server = await _StubServer.start(renameProjectReply: reply);
  addTearDown(server.stop);

  final service = WebSocketProjectApiService(
    serverConfig: ServerConfig(initialUrl: server.httpUrl),
    authController: await _authenticatedController(),
  );

  try {
    await service.renameProject('project-1', 'new-name');
  } catch (error) {
    return error;
  }
  fail('renameProject was expected to throw');
}

void main() {
  test('surfaces the server-supplied invalid_config message', () async {
    const reason =
        'Workspace has an invalid Artalized configuration (corrupt): VERSION missing';
    final error = await _captureAddProjectError({
      'type': 'error',
      'code': 'invalid_config',
      'kind': 'corrupt',
      'details': 'VERSION missing',
      'message': reason,
    });

    expect(error, isA<ProjectApiException>());
    expect((error as ProjectApiException).message, reason);
  });

  test('falls back to readable text when the envelope carries no message',
      () async {
    // The `message` key is absent, not null -- the shape a server verb that
    // forgets to populate it produces. Reading it as a non-nullable String
    // used to crash with a type error the user could not act on.
    final error = await _captureAddProjectError({
      'type': 'error',
      'code': 'invalid_config',
      'kind': 'corrupt',
      'details': 'VERSION missing',
    });

    expect(error, isA<ProjectApiException>());
    expect((error as ProjectApiException).message, 'Unknown error');
    expect(error.toString(), contains('Unknown error'));
  });

  test('carries the field hint through when the server supplies one', () async {
    final error = await _captureAddProjectError({
      'type': 'error',
      'code': 'duplicate_name',
      'message': 'A project named demo already exists',
      'field': 'name',
    });

    expect(error, isA<ProjectApiException>());
    expect((error as ProjectApiException).field, 'name');
  });

  test('renameProject parses the project_renamed envelope on success', () async {
    final server = await _StubServer.start(renameProjectReply: {
      'type': 'project_renamed',
      'id': 'project-1',
      'name': 'new-name',
      'workspace_path': '/tmp/workspace',
      'owner_id': 'tester',
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': '2026-01-02T00:00:00Z',
      'status': 'idle',
    });
    addTearDown(server.stop);

    final service = WebSocketProjectApiService(
      serverConfig: ServerConfig(initialUrl: server.httpUrl),
      authController: await _authenticatedController(),
    );

    final renamed = await service.renameProject('project-1', 'new-name');

    expect(renamed.id, 'project-1');
    expect(renamed.name, 'new-name');
    expect(renamed.workspacePath, '/tmp/workspace');
    expect(renamed.ownerId, 'tester');
  });

  test('renameProject carries the field hint through on a name collision',
      () async {
    final error = await _captureRenameProjectError({
      'type': 'error',
      'message': "Project name already exists: 'taken'",
      'field': 'name',
    });

    expect(error, isA<ProjectApiException>());
    expect((error as ProjectApiException).field, 'name');
    expect(error.message, contains('taken'));
  });

  test('renameProject falls back to readable text when the envelope carries no message',
      () async {
    final error = await _captureRenameProjectError({
      'type': 'error',
      'code': 'not_found',
      'field': 'project_id',
    });

    expect(error, isA<ProjectApiException>());
    expect((error as ProjectApiException).message, 'Unknown error');
  });

  test(
    'loadProjects fails as unreachable when the host accepts the connection '
    'but never completes the WebSocket upgrade',
    () async {
      // A raw socket that reads nothing and answers nothing: the shape of a
      // stopped server or a black-holed address. Without a bound on the
      // handshake, `loadProjects` (and launch resolution behind it) hangs.
      final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final accepted = <Socket>[];
      silent.listen(accepted.add);
      addTearDown(() async {
        for (final socket in accepted) {
          socket.destroy();
        }
        await silent.close();
      });

      final service = WebSocketProjectApiService(
        serverConfig: ServerConfig(
          initialUrl: 'http://127.0.0.1:${silent.port}',
        ),
        authController: await _authenticatedController(),
        connectTimeout: const Duration(milliseconds: 300),
      );

      await expectLater(
        service.loadProjects().timeout(const Duration(seconds: 5)),
        throwsA(
          isA<ProjectApiException>().having(
            (e) => e.message,
            'message',
            'Server is unreachable',
          ),
        ),
      );
    },
  );

  Future<WebSocketProjectApiService> serviceFor(int dropsBeforeList) async {
    final server = await _StubServer.start(dropsBeforeList: dropsBeforeList);
    addTearDown(server.stop);
    return WebSocketProjectApiService(
      serverConfig: ServerConfig(initialUrl: server.httpUrl),
      authController: await _authenticatedController(),
    );
  }

  test('loadProjects retries once when the connection closes unanswered',
      () async {
    final service = await serviceFor(1);

    expect(await service.loadProjects(), isEmpty);
  });

  test('a connection that keeps closing is reported in words', () async {
    final service = await serviceFor(2);

    await expectLater(
      service.loadProjects(),
      throwsA(
        isA<ProjectApiException>().having(
          (e) => e.message,
          'message',
          'The server closed the connection',
        ),
      ),
    );
  });
}
