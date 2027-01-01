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
import '../models/add_project_result.dart';
import '../models/project.dart';
import '../projects/project_api_service.dart';

class WebSocketProjectApiService implements ProjectApiService {
  WebSocketProjectApiService({
    required ServerConfig serverConfig,
    required AuthController authController,
    Duration connectTimeout = const Duration(seconds: 5),
  })  : _serverConfig = serverConfig,
        _authController = authController,
        _connectTimeout = connectTimeout;

  final ServerConfig _serverConfig;
  final AuthController _authController;

  /// Bounds the connection handshake. A host that accepts the TCP connection
  /// but never completes the WebSocket upgrade (a stopped server, a
  /// black-holed address) would otherwise hold `channel.ready` open forever,
  /// and with it the launch resolution that waits on the project list.
  final Duration _connectTimeout;

  @override
  Future<List<Project>> loadProjects() async {
    try {
      return await _listProjects();
    } on _ConnectionClosed {
      // Listing changes nothing on the server, so a connection dropped before
      // the answer arrived is worth exactly one more attempt.
      return _listProjects();
    }
  }

  Future<List<Project>> _listProjects() async {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({'type': 'list_projects'}));
      final response = await _reply(messages, {'projects_list', 'error'});
      if (response['type'] == 'error') {
        throw ProjectApiException(
          response['message'] as String? ?? 'Unknown error',
        );
      }
      return (response['projects'] as List<dynamic>)
          .map((p) => Project.fromJson(p as Map<String, dynamic>))
          .toList();
    });
  }

  @override
  Future<AddProjectResult> addProject(
    String name,
    String workspacePath, {
    String ignoreMode = 'tracked',
    String? configRoot,
  }) async {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'add_project',
        'name': name,
        'workspace_path': workspacePath,
        // Omitted by default so a default request is unchanged on the wire.
        if (ignoreMode != 'tracked') 'ignore_mode': ignoreMode,
        if (configRoot != null) 'config_root': configRoot,
      }));
      final response = await _reply(messages, {'project_added', 'error'});
      if (response['type'] == 'error') {
        throw ProjectApiException(
          response['message'] as String? ?? 'Unknown error',
          field: response['field'] as String?,
          code: response['code'] as String?,
          kind: response['kind'] as String?,
          details: response['details'] as String?,
          workspacePath: response['workspace_path'] as String?,
        );
      }
      return AddProjectResult.fromJson(response);
    });
  }

  @override
  Future<void> repairProjectConfig(String workspacePath) async {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'repair_project_config',
        'workspace_path': workspacePath,
      }));
      final response = await _reply(messages, {'project_config_repaired', 'error'});
      if (response['type'] == 'error') {
        throw ProjectApiException(
          response['message'] as String? ?? 'Unknown error',
          field: response['field'] as String?,
        );
      }
    });
  }

  @override
  Future<Project> renameProject(String projectId, String newName) async {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'rename_project',
        'project_id': projectId,
        'name': newName,
      }));
      final response = await _reply(messages, {'project_renamed', 'error'});
      if (response['type'] == 'error') {
        throw ProjectApiException(
          response['message'] as String? ?? 'Unknown error',
          field: response['field'] as String?,
          code: response['code'] as String?,
        );
      }
      return Project.fromJson(response);
    });
  }

  @override
  Future<RemoveProjectResult> removeProject(String projectId) async {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'remove_project',
        'project_id': projectId,
      }));
      final response = await _reply(messages, {'project_removed', 'error'});
      if (response['type'] == 'error') {
        throw ProjectApiException(
          response['message'] as String? ?? 'Unknown error',
          field: response['field'] as String?,
          code: response['code'] as String?,
        );
      }
      return RemoveProjectResult.fromJson(response);
    });
  }

  Future<T> _withAuth<T>(
    Future<T> Function(
      WebSocketChannel channel,
      Stream<Map<String, dynamic>> messages,
    ) callback,
  ) async {
    final token = _authController.token;
    if (token == null) {
      throw ProjectApiException('Not authenticated');
    }

    final wsUrl = _toWebSocketUrl(_serverConfig.url);
    final channel = WebSocketChannel.connect(Uri.parse(wsUrl));
    var connected = false;

    try {
      // Surfaces a refused or unresolvable connection (a saved endpoint that
      // is down) as an API error instead of an unhandled async exception.
      try {
        await channel.ready.timeout(_connectTimeout);
        connected = true;
      } on Object {
        throw ProjectApiException('Server is unreachable');
      }
      final messages = channel.stream
          .map((raw) => jsonDecode(raw as String) as Map<String, dynamic>)
          .asBroadcastStream();

      channel.sink.add(jsonEncode({'type': 'resume', 'session_token': token}));

      final authResult = await _reply(messages, {'auth_ok', 'auth_error'});
      if (authResult['type'] == 'auth_error') {
        // Session is no longer valid on the server (e.g. server restarted and
        // the in-memory session store was lost). Clear the stale local token so
        // AuthGate redirects to the login screen for a fresh OAuth flow.
        await _authController.logout(because: SignInEnd.unknown);
        throw ProjectApiException(authResult['error'] as String);
      }

      return await callback(channel, messages);
    } on TimeoutException {
      throw ProjectApiException('Server did not respond in time');
    } finally {
      // Closing a never-opened sink can wait forever, so only an open
      // connection is awaited; a failed one is closed in the background.
      if (connected) {
        await channel.sink.close();
      } else {
        unawaited(channel.sink.close());
      }
    }
  }

  /// The first message of one of [types]. A connection that closes without
  /// sending one is reported as such, not as `firstWhere`'s bare `StateError`.
  Future<Map<String, dynamic>> _reply(
    Stream<Map<String, dynamic>> messages,
    Set<String> types,
  ) {
    return messages
        .firstWhere(
          (msg) => types.contains(msg['type']),
          orElse: () => throw _ConnectionClosed(),
        )
        .timeout(const Duration(seconds: 10));
  }

  String _toWebSocketUrl(String httpUrl) {
    if (httpUrl.startsWith('https://')) {
      return 'wss://${httpUrl.substring(8)}';
    }
    return 'ws://${httpUrl.substring(7)}';
  }
}

class _ConnectionClosed extends ProjectApiException {
  _ConnectionClosed() : super('The server closed the connection');
}
