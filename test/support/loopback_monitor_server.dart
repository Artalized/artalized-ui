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

/// A loopback WebSocket server that signs the monitor service in, confirms its
/// subscription and answers every other request with what the test returns.
class LoopbackMonitorServer {
  LoopbackMonitorServer._(this._server, this._answer);

  final HttpServer _server;
  final Map<String, dynamic> Function(Map<String, dynamic> request) _answer;
  final List<WebSocket> _sockets = [];

  /// Every request after the sign-in, oldest first.
  final List<Map<String, dynamic>> received = [];

  static Future<LoopbackMonitorServer> start(
    Map<String, dynamic> Function(Map<String, dynamic> request) answer,
  ) async {
    final httpServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final server = LoopbackMonitorServer._(httpServer, answer);
    httpServer.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      server._sockets.add(socket);
      socket.listen((raw) {
        final message = jsonDecode(raw as String) as Map<String, dynamic>;
        socket.add(jsonEncode(server._reply(message)));
      });
    });
    return server;
  }

  Map<String, dynamic> _reply(Map<String, dynamic> message) {
    final Map<String, dynamic> reply;
    switch (message['type']) {
      case 'resume':
        reply = const {'type': 'auth_ok'};
      case 'runs.subscribe':
        reply = {
          'type': 'runs_subscribed',
          'scope': message['scope'],
          'scope_id': message['scope_id'],
        };
      default:
        received.add(message);
        reply = _answer(message);
    }
    return reply;
  }

  Future<WebSocketPipelineMonitorApiService> connect({
    required String projectId,
    required String pipelineId,
  }) async {
    final service = WebSocketPipelineMonitorApiService(
      serverConfig: ServerConfig(initialUrl: 'http://127.0.0.1:${_server.port}'),
      authController: _SignedInAuthController(),
    );
    await service.initialize(projectId, pipelineId);
    return service;
  }

  Future<void> dropConnections() async {
    for (final socket in _sockets) {
      await socket.close();
    }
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

class _SignedInAuthController extends AuthController {
  _SignedInAuthController() : super(_NoopAuthClient());

  @override
  String? get token => 'test-token';
}
