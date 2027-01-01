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

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../auth/auth_controller.dart';
import '../config/server_config.dart';
import 'skill_api_service.dart';

/// WebSocket-backed [SkillApiService]; holds one authenticated connection
/// and reconnects once when a call finds it closed.
class WebSocketSkillApiService implements SkillApiService {
  WebSocketSkillApiService({
    required ServerConfig serverConfig,
    required AuthController authController,
  })  : _serverConfig = serverConfig,
        _authController = authController;

  final ServerConfig _serverConfig;
  final AuthController _authController;

  static const _timeout = Duration(seconds: 10);

  @override
  Future<SkillDocument> readSkill(
    String workspace,
    String skillRef, {
    SkillBinding? binding,
  }) {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'skill.read',
        'workspace': workspace,
        'skill_ref': skillRef,
        ...bindingFields(binding),
      }));
      final response = await _awaitReply(
          messages, skillRef, 'skill.read_ok', 'skill.read_error');
      if (response['type'] == 'skill.read_error') {
        throw SkillReadException(
          response['code'] as String? ?? 'error',
          response['message'] as String? ?? 'Failed to read skill',
        );
      }
      return SkillDocument(
        skillRef: skillRef,
        content: response['content'] as String,
        contentHash: response['content_hash'] as String,
        path: response['path'] as String? ?? '',
        readOnly: response['read_only'] as bool? ?? false,
        readOnlyReason: response['read_only_reason'] as String?,
      );
    });
  }

  @override
  Future<SkillSaveResult> writeSkill(
    String workspace,
    String skillRef,
    String content, {
    String? expectedHash,
    SkillBinding? binding,
  }) {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'skill.write',
        'workspace': workspace,
        'skill_ref': skillRef,
        'content': content,
        'expected_hash': expectedHash,
        ...bindingFields(binding),
      }));
      final response = await _awaitReply(
          messages, skillRef, 'skill.write_ok', 'skill.write_error');
      if (response['type'] == 'skill.write_ok') {
        return SkillSaveOk(response['content_hash'] as String);
      }
      final code = response['code'] as String? ?? 'error';
      if (code == 'conflict') {
        return SkillSaveConflict(response['current_hash'] as String? ?? '');
      }
      return SkillSaveRefused(
        code,
        response['message'] as String? ?? 'Failed to save skill',
      );
    });
  }

  /// The request fields that carry [binding] on the wire.
  @visibleForTesting
  static Map<String, String> bindingFields(SkillBinding? binding) {
    if (binding == null) return const {};
    final pipelineId = binding.pipelineId;
    final runId = binding.runId;
    final nodeRunId = binding.nodeRunId;
    return {
      if (pipelineId != null) 'pipeline_id': pipelineId,
      if (binding.bindingProfile != null)
        'binding_profile': binding.bindingProfile!,
      if (runId != null) 'run_id': runId,
      if (nodeRunId != null) 'node_run_id': nodeRunId,
    };
  }

  Future<Map<String, dynamic>> _awaitReply(
    Stream<Map<String, dynamic>> messages,
    String skillRef,
    String okType,
    String errorType,
  ) {
    return messages
        .firstWhere((msg) =>
            (msg['type'] == okType || msg['type'] == errorType) &&
            msg['skill_ref'] == skillRef)
        .timeout(_timeout);
  }

  Future<_Connection>? _connectionFuture;

  Future<_Connection> _connect() async {
    final token = _authController.token;
    if (token == null) {
      throw const SkillReadException('unauthenticated', 'Not authenticated');
    }
    final channel =
        WebSocketChannel.connect(Uri.parse(_toWebSocketUrl(_serverConfig.url)));
    final messages = channel.stream
        .map((raw) => jsonDecode(raw as String) as Map<String, dynamic>)
        .asBroadcastStream();
    try {
      channel.sink.add(jsonEncode({'type': 'resume', 'session_token': token}));
      final authResult = await messages
          .firstWhere(
              (msg) => msg['type'] == 'auth_ok' || msg['type'] == 'auth_error')
          .timeout(_timeout);
      if (authResult['type'] == 'auth_error') {
        await channel.sink.close();
        throw SkillReadException(
            'unauthenticated', authResult['error'] as String? ?? 'Auth failed');
      }
      return _Connection(channel, messages);
    } on TimeoutException {
      await channel.sink.close();
      throw const SkillReadException(
          'timeout', 'Server did not respond in time');
    }
  }

  Future<T> _withAuth<T>(
    Future<T> Function(
      WebSocketChannel channel,
      Stream<Map<String, dynamic>> messages,
    ) callback, {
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
      throw const SkillReadException(
          'timeout', 'Server did not respond in time');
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
