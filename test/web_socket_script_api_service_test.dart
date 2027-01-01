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

/// REQ-UI-118: `WebSocketScriptApiService` sends `script.read` and parses the
/// server's replies. The replies are the real ones captured in
/// `integration_test/fixtures/script_wire.json` (kept in step with the handler
/// by server/tests/test_script_read.py), sent over a loopback socket so the
/// JSON round trip is exercised.
class _StubServer {
  _StubServer._(this._server);

  final HttpServer _server;
  final List<Map<String, dynamic>> requests = [];

  String get httpUrl => 'http://127.0.0.1:${_server.port}';

  static Future<_StubServer> start(
    Map<String, dynamic> Function(Map<String, dynamic> request) reply,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final stub = _StubServer._(server);
    server.listen((request) async {
      try {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.listen((raw) {
          final message = jsonDecode(raw as String) as Map<String, dynamic>;
          if (message['type'] == 'resume') {
            socket.add(
              jsonEncode({
                'type': 'auth_ok',
                'session_token': 'test-token',
                'user_id': 'tester',
                'principal': 'user',
              }),
            );
            return;
          }
          if (message['type'] == 'script.read') {
            stub.requests.add(message);
            socket.add(jsonEncode(reply(message)));
          }
        });
      } catch (_) {
        // A force-closed server can fail an in-flight upgrade.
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

Future<WebSocketScriptApiService> _serviceFor(_StubServer server) async {
  final auth = AuthController(_StubAuthClient());
  await auth.login();
  return WebSocketScriptApiService(
    serverConfig: ServerConfig(initialUrl: server.httpUrl),
    authController: auth,
  );
}

Map<String, dynamic> _fixture(String name) {
  final wire =
      jsonDecode(
            File(
              'integration_test/fixtures/script_wire.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  return wire[name] as Map<String, dynamic>;
}

void main() {
  test('a pack script parses with its content, path and source pack', () async {
    final reply = _fixture('read_ok_pack_shell');
    final server = await _StubServer.start((_) => reply);
    addTearDown(server.stop);
    final service = await _serviceFor(server);

    final document = await service.readScript(
      reply['workspace'] as String,
      reply['script_ref'] as String,
    );

    expect(document.content, reply['content']);
    expect(document.path, reply['path']);
    expect(document.pack, 'flowpack');
    expect(server.requests.single, {
      'type': 'script.read',
      'workspace': reply['workspace'],
      'script_ref': reply['script_ref'],
    });
  });

  test('a workspace script parses with no pack', () async {
    final reply = _fixture('read_ok_workspace_python');
    final server = await _StubServer.start((_) => reply);
    addTearDown(server.stop);
    final service = await _serviceFor(server);

    final document = await service.readScript(
      reply['workspace'] as String,
      reply['script_ref'] as String,
    );

    expect(document.pack, isNull);
    expect(document.path, 'demo/scripts/check.py');
  });

  test('a refusal surfaces its code and message', () async {
    final reply = _fixture('read_error_not_found');
    final server = await _StubServer.start((_) => reply);
    addTearDown(server.stop);
    final service = await _serviceFor(server);

    await expectLater(
      service.readScript(
        reply['workspace'] as String,
        reply['script_ref'] as String,
      ),
      throwsA(
        isA<ScriptReadException>()
            .having((e) => e.code, 'code', 'not_found')
            .having((e) => e.message, 'message', reply['message']),
      ),
    );
  });

  test('a reply for another reference is not taken for this one', () async {
    final pack = _fixture('read_ok_pack_shell');
    final workspace = _fixture('read_ok_workspace_python');
    final server = await _StubServer.start(
      (request) =>
          request['script_ref'] == pack['script_ref'] ? workspace : pack,
    );
    addTearDown(server.stop);
    final service = await _serviceFor(server);

    await expectLater(
      service
          .readScript('/ws', pack['script_ref'] as String)
          .timeout(const Duration(milliseconds: 500)),
      throwsA(anything),
    );
  });
}
