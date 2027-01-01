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
import '../models/pipeline.dart';
import 'pipeline_api_service.dart';

class WebSocketPipelineApiService implements PipelineApiService {
  WebSocketPipelineApiService({
    required ServerConfig serverConfig,
    required AuthController authController,
  })  : _serverConfig = serverConfig,
        _authController = authController;

  final ServerConfig _serverConfig;
  final AuthController _authController;

  @override
  Future<List<Pipeline>> listPipelines(String projectId) async {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'list_pipelines',
        'project_id': projectId,
      }));
      final response = await messages
          .firstWhere(
            (msg) => msg['type'] == 'pipelines_list' || msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 10));
      if (response['type'] == 'error') {
        throw PipelineApiException(response['message'] as String);
      }
      return (response['pipelines'] as List<dynamic>)
          .map((p) => Pipeline.fromJson(p as Map<String, dynamic>))
          .toList();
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
      throw PipelineApiException('Not authenticated');
    }

    final wsUrl = _toWebSocketUrl(_serverConfig.url);
    final channel = WebSocketChannel.connect(Uri.parse(wsUrl));

    try {
      final messages = channel.stream
          .map((raw) => jsonDecode(raw as String) as Map<String, dynamic>)
          .asBroadcastStream();

      channel.sink.add(jsonEncode({'type': 'resume', 'session_token': token}));

      final authResult = await messages
          .firstWhere(
            (msg) => msg['type'] == 'auth_ok' || msg['type'] == 'auth_error',
          )
          .timeout(const Duration(seconds: 10));
      if (authResult['type'] == 'auth_error') {
        await _authController.logout(because: SignInEnd.unknown);
        throw PipelineApiException(authResult['error'] as String);
      }

      return await callback(channel, messages);
    } on TimeoutException {
      throw PipelineApiException('Server did not respond in time');
    } finally {
      await channel.sink.close();
    }
  }

  String _toWebSocketUrl(String httpUrl) {
    if (httpUrl.startsWith('https://')) {
      return 'wss://${httpUrl.substring(8)}';
    }
    return 'ws://${httpUrl.substring(7)}';
  }
}
