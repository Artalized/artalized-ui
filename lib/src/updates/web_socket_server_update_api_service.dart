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
import '../endpoints/endpoint_probe.dart';
import 'server_update_api_service.dart';
import 'server_update_status.dart';

/// Sends the update calls over a fresh, short-lived authenticated connection
/// each, like [WebSocketPacksApiService]. The API major of the server is never
/// a condition here: a client that moved to a new major reaches the previous
/// one this way to upgrade it.
class WebSocketServerUpdateApiService implements ServerUpdateApiService {
  WebSocketServerUpdateApiService({
    required ServerConfig serverConfig,
    required AuthController authController,
    EndpointProbe? probe,
  }) : _serverConfig = serverConfig,
       _authController = authController,
       _probe = probe ?? EndpointProbe();

  static const Duration _connectTimeout = Duration(seconds: 10);
  static const Duration _checkTimeout = Duration(seconds: 30);

  /// The server answers once its supervisor took over, which it allows 30
  /// seconds.
  static const Duration _upgradeTimeout = Duration(seconds: 60);

  /// How a server answers a message type it does not know. That error has no
  /// code.
  static const String _unknownTypeMessage = 'Unknown message type';

  final ServerConfig _serverConfig;
  final AuthController _authController;
  final EndpointProbe _probe;

  @override
  Future<ServerUpdateStatus> check() async {
    final reply = await _request({'type': 'update.check'}, const {
      'update.check_ok',
    }, _checkTimeout);
    if (reply['type'] != 'error') {
      return ServerUpdateStatus.fromJson(reply);
    }
    final message = reply['message'];
    if (message is String && message.startsWith(_unknownTypeMessage)) {
      return _tooOld();
    }
    throw _refusal(reply);
  }

  @override
  Future<ServerUpgradeReply> upgrade({
    required String targetVersion,
    required int clientPublicApiMajor,
    required bool confirm,
  }) async {
    final reply = await _request({
      'type': 'server.upgrade',
      'target_version': targetVersion,
      'client_public_api_major': clientPublicApiMajor,
      'confirm': confirm,
    }, const {
      'server.upgrade_warning',
      'server.upgrade_started',
    }, _upgradeTimeout);
    return switch (reply) {
      {'type': 'server.upgrade_warning', 'running_pipelines': final List runs} =>
        ServerUpgradeWarning(List.unmodifiable(runs.map(_activeRun))),
      {
        'type': 'server.upgrade_started',
        'attempt_id': final String attemptId,
        'target_version': final String target,
      } =>
        ServerUpgradeStarted(attemptId: attemptId, targetVersion: target),
      _ => throw _refusal(reply),
    };
  }

  /// The discovery document names the version and major of a server that
  /// cannot answer the check.
  Future<ServerUpdateStatus> _tooOld() async {
    final discovered = await _probe.probe(_serverConfig.url);
    return ServerUpdateStatus.unavailable(
      isTooOld: true,
      runningVersion: discovered.serverVersion,
      runningPublicApiMajor: discovered.publicApiMajor,
    );
  }

  ActiveRun _activeRun(Object? json) => switch (json) {
    {'name': final String name, 'workspace_path': final String path} =>
      ActiveRun(name: name, workspacePath: path),
    _ => const ActiveRun(name: 'Unnamed run', workspacePath: ''),
  };

  ServerUpdateException _refusal(Map<String, dynamic> reply) {
    final message = reply['message'];
    final code = reply['code'];
    return ServerUpdateException(
      message is String ? message : 'The server gave an unexpected answer.',
      code: code is String ? code : null,
    );
  }

  /// The first message of one of [replyTypes], or the server's error.
  Future<Map<String, dynamic>> _request(
    Map<String, dynamic> request,
    Set<String> replyTypes,
    Duration timeout,
  ) async {
    final token = _authController.token;
    if (token == null) {
      throw const ServerUpdateException('You are not signed in.');
    }
    WebSocketChannel? channel;
    try {
      channel = WebSocketChannel.connect(_webSocketUri());
      await channel.ready.timeout(_connectTimeout);
      final messages = channel.stream
          .map((raw) => jsonDecode(raw as String) as Map<String, dynamic>)
          .asBroadcastStream();
      channel.sink.add(jsonEncode({'type': 'resume', 'session_token': token}));
      final session = await _first(messages, const {
        'auth_ok',
        'auth_error',
      }, _connectTimeout);
      if (session['type'] == 'auth_error') {
        await _authController.logout(because: SignInEnd.unknown);
        throw const ServerUpdateException('Your sign-in has expired.');
      }
      channel.sink.add(jsonEncode(request));
      return await _first(messages, {...replyTypes, 'error'}, timeout);
    } on ServerUpdateException {
      rethrow;
    } catch (_) {
      // Refused, closed, timed out or not the protocol: no answer either way.
      throw const ServerUpdateException('The server did not answer.');
    } finally {
      unawaited(channel?.sink.close());
    }
  }

  Future<Map<String, dynamic>> _first(
    Stream<Map<String, dynamic>> messages,
    Set<String> types,
    Duration timeout,
  ) => messages
      .firstWhere((message) => types.contains(message['type']))
      .timeout(timeout);

  Uri _webSocketUri() {
    final uri = Uri.parse(_serverConfig.url);
    return uri.replace(scheme: uri.scheme == 'https' ? 'wss' : 'ws');
  }
}
