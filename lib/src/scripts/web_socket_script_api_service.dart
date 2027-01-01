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
import 'script_api_service.dart';

/// Reads scripts through the server's `script.read` verb over one
/// authenticated WebSocket connection, reconnecting when it closes.
class WebSocketScriptApiService implements ScriptApiService {
  WebSocketScriptApiService({
    required ServerConfig serverConfig,
    required AuthController authController,
  }) : _serverConfig = serverConfig,
       _authController = authController;

  final ServerConfig _serverConfig;
  final AuthController _authController;

  static const _timeout = Duration(seconds: 10);

  @override
  Future<ScriptDocument> readScript(String workspace, String scriptRef) {
    return _withAuth((channel, messages) async {
      channel.sink.add(
        jsonEncode({
          'type': 'script.read',
          'workspace': workspace,
          'script_ref': scriptRef,
        }),
      );
      final response = await messages
          .firstWhere(
            (msg) =>
                (msg['type'] == 'script.read_ok' ||
                    msg['type'] == 'script.read_error') &&
                msg['script_ref'] == scriptRef,
          )
          .timeout(_timeout);
      if (response['type'] == 'script.read_error') {
        throw ScriptReadException(
          response['code'] as String? ?? 'error',
          response['message'] as String? ?? 'Failed to read script',
        );
      }
      return ScriptDocument(
        scriptRef: scriptRef,
        content: response['content'] as String,
        path: response['path'] as String? ?? '',
        pack: response['pack'] as String?,
      );
    });
  }

  Future<_Connection>? _connectionFuture;

  Future<_Connection> _connect() async {
    final token = _authController.token;
    if (token == null) {
      throw const ScriptReadException('unauthenticated', 'Not authenticated');
    }
    final channel = WebSocketChannel.connect(
      Uri.parse(_toWebSocketUrl(_serverConfig.url)),
    );
    final messages = channel.stream
        .map((raw) => jsonDecode(raw as String) as Map<String, dynamic>)
        .asBroadcastStream();
    try {
      channel.sink.add(jsonEncode({'type': 'resume', 'session_token': token}));
      final authResult = await messages
          .firstWhere(
            (msg) => msg['type'] == 'auth_ok' || msg['type'] == 'auth_error',
          )
          .timeout(_timeout);
      if (authResult['type'] == 'auth_error') {
        await channel.sink.close();
        throw ScriptReadException(
          'unauthenticated',
          authResult['error'] as String? ?? 'Auth failed',
        );
      }
      return _Connection(channel, messages);
    } on TimeoutException {
      await channel.sink.close();
      throw const ScriptReadException(
        'timeout',
        'Server did not respond in time',
      );
    }
  }

  Future<T> _withAuth<T>(
    Future<T> Function(
      WebSocketChannel channel,
      Stream<Map<String, dynamic>> messages,
    )
    callback, {
    bool isRetry = false,
  }) async {
    _connectionFuture ??= _connect();
    final _Connection connection;
    try {
      connection = await _connectionFuture!;
    } catch (_) {
      _connectionFuture = null;
      rethrow;
    }
    try {
      return await callback(connection.channel, connection.messages);
    } on TimeoutException {
      throw const ScriptReadException(
        'timeout',
        'Server did not respond in time',
      );
    } catch (_) {
      if (!isRetry && connection.channel.closeCode != null) {
        _connectionFuture = null;
        return _withAuth(callback, isRetry: true);
      }
      rethrow;
    }
  }

  String _toWebSocketUrl(String httpUrl) {
    if (httpUrl.startsWith('https://')) {
      return 'wss://${httpUrl.substring(8)}';
    }
    return 'ws://${httpUrl.substring(7)}';
  }
}

class _Connection {
  _Connection(this.channel, this.messages);

  final WebSocketChannel channel;
  final Stream<Map<String, dynamic>> messages;
}
