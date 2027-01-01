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

/// REQ-UI-119: `readPipeline` parses the `node_overlays` map of the server's
/// `pipeline.read_ok` reply. The reply is the real one captured in
/// `integration_test/fixtures/overlay_wire.json`, sent over a loopback socket
/// so the JSON round trip (where an absent key shows up) is exercised.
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
        // A force-closed server can fail an in-flight upgrade.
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

Future<PipelineReadResult> _read(Map<String, dynamic> reply) async {
  final server = await _StubServer.start(reply);
  addTearDown(server.stop);
  final auth = AuthController(_StubAuthClient());
  await auth.login();
  final service = WebSocketPipelineEditorApiService(
    serverConfig: ServerConfig(initialUrl: server.httpUrl),
    authController: auth,
  );
  return service.readPipeline('/tmp/ws', 'reference:pipelines/example.yaml');
}

void main() {
  test('node_overlays of the real pipeline.read_ok reply parse per node', () async {
    final fixture = jsonDecode(
      File('integration_test/fixtures/overlay_wire.json').readAsStringSync(),
    ) as Map<String, dynamic>;

    final result = await _read(fixture['pipeline_read_ok'] as Map<String, dynamic>);

    expect(result.nodeOverlays.keys, containsAll(['step', 'override']));
    expect(result.nodeOverlays.containsKey('begin'), isFalse);
    expect(result.nodeOverlays['override']!.changes.last.entry, 'nodes.override.tools');
  });

  test('a reply without node_overlays parses to no markers', () async {
    final result = await _read({
      'type': 'pipeline.read_ok',
      'workspace': '/tmp/ws',
      'pipeline_config': 'reference:pipelines/example.yaml',
      'yaml': 'pipeline:\n  id: example\n  nodes: {}\n',
    });

    expect(result.nodeOverlays, isEmpty);
  });
}
