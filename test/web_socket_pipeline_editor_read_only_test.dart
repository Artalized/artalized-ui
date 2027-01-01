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

/// REQ-UI-102 AC-1: verifies `readPipeline` parses the server's `read_only`
/// / `read_only_reason` fields on `pipeline.read_ok`, including the older-
/// server case where the `read_only` key is absent entirely.
///
/// A real loopback socket is used (as in
/// `web_socket_project_api_service_error_test.dart`) so the JSON round trip
/// -- where a missing key actually shows up -- is exercised, not skipped by
/// handing the service a pre-built map.
class _StubServer {
  _StubServer._(this._server);

  final HttpServer _server;

  String get httpUrl => 'http://127.0.0.1:${_server.port}';

  static Future<_StubServer> start(Map<String, dynamic> readReply) async {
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
          if (message['type'] == 'pipeline.read') {
            socket.add(jsonEncode(readReply));
          }
        });
      } catch (_) {
        // A force-closed server can fail an in-flight upgrade; swallowing
        // keeps that from surfacing against whichever test is running.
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

void main() {
  test('read_only: true with a reason parses as readOnly', () async {
    final server = await _StubServer.start({
      'type': 'pipeline.read_ok',
      'workspace': '/tmp/ws',
      'pipeline_config': 'reference:pipelines/example.yaml',
      'yaml': 'pipeline:\n  id: example\n  nodes: {}\n',
      'read_only': true,
      'read_only_reason': "Pipeline belongs to pack 'reference'.",
    });
    addTearDown(server.stop);

    final service = WebSocketPipelineEditorApiService(
      serverConfig: ServerConfig(initialUrl: server.httpUrl),
      authController: await _authenticatedController(),
    );

    final result =
        await service.readPipeline('/tmp/ws', 'reference:pipelines/example.yaml');

    expect(result.readOnly, isTrue);
    expect(result.readOnlyReason, "Pipeline belongs to pack 'reference'.");
  });

  test('a payload with no read_only key parses as editable', () async {
    // Simulates an older server predating this field.
    final server = await _StubServer.start({
      'type': 'pipeline.read_ok',
      'workspace': '/tmp/ws',
      'pipeline_config': '.artalized/pipelines/dev.yaml',
      'yaml': 'pipeline:\n  id: dev\n  nodes: {}\n',
    });
    addTearDown(server.stop);

    final service = WebSocketPipelineEditorApiService(
      serverConfig: ServerConfig(initialUrl: server.httpUrl),
      authController: await _authenticatedController(),
    );

    final result =
        await service.readPipeline('/tmp/ws', '.artalized/pipelines/dev.yaml');

    expect(result.readOnly, isFalse);
    expect(result.readOnlyReason, isNull);
  });

  test('prefab_types is read from the pipeline.read_ok reply (REQ-BUG-022)',
      () async {
    final server = await _StubServer.start({
      'type': 'pipeline.read_ok',
      'workspace': '/tmp/ws',
      'pipeline_config': '.artalized/pipelines/dev.yaml',
      'yaml': 'pipeline:\n  id: dev\n  nodes: {}\n',
      'prefab_types': {'translate': 'script', 'bad': 7},
    });
    addTearDown(server.stop);

    final service = WebSocketPipelineEditorApiService(
      serverConfig: ServerConfig(initialUrl: server.httpUrl),
      authController: await _authenticatedController(),
    );

    final result =
        await service.readPipeline('/tmp/ws', '.artalized/pipelines/dev.yaml');

    expect(result.prefabTypes, {'translate': 'script'});
  });
}
