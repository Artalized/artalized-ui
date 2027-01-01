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
import '../models/hitl_input.dart';
import '../models/pack.dart';
import 'pipeline_launcher_api_service.dart';

class WebSocketPipelineLauncherApiService
    implements PipelineLauncherApiService {
  WebSocketPipelineLauncherApiService({
    required ServerConfig serverConfig,
    required AuthController authController,
  })  : _serverConfig = serverConfig,
        _authController = authController;

  final ServerConfig _serverConfig;
  final AuthController _authController;

  @override
  Future<List<InputDescriptor>> scanInputs(String pipelineId) async {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'pipeline.scan_inputs',
        'pipeline_id': pipelineId,
      }));
      final response = await messages
          .firstWhere(
            (msg) =>
                msg['type'] == 'pipeline.scan_inputs' || msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 10));
      if (response['type'] == 'error') {
        throw PipelineLauncherApiException(response['message'] as String);
      }
      final raw = response['descriptors'] as List<dynamic>? ?? const [];
      return raw
          .map((e) => InputDescriptor.fromJson(e as Map<String, dynamic>))
          .toList(growable: false);
    });
  }

  @override
  Future<List<String>> listBranches(String pipelineId) async {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'branches.list',
        'pipeline_id': pipelineId,
      }));
      final response = await messages
          .firstWhere(
            (msg) => msg['type'] == 'branches.list' || msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 10));
      if (response['type'] == 'error') {
        throw PipelineLauncherApiException(response['message'] as String);
      }
      final raw = response['branches'] as List<dynamic>? ?? const [];
      return raw.map((e) => e as String).toList(growable: false);
    });
  }

  @override
  Future<List<String>> listBindingProfiles(String pipelineId) async {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'pipeline.bindings.list',
        'pipeline_id': pipelineId,
      }));
      final response = await messages
          .firstWhere(
            (msg) =>
                msg['type'] == 'pipeline.bindings.list' || msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 10));
      if (response['type'] == 'error') {
        throw PipelineLauncherApiException(response['message'] as String);
      }
      final raw = response['profiles'] as List<dynamic>? ?? const [];
      return raw.map((e) => e as String).toList(growable: false);
    });
  }

  @override
  Future<String?> triggerPipeline(
    String pipelineId, {
    Map<String, String> inputs = const {},
    String? bindingProfile,
  }) async {
    return _withAuth((channel, messages) async {
      final payload = <String, dynamic>{
        'type': 'trigger_pipeline',
        'pipeline_id': pipelineId,
      };
      if (inputs.isNotEmpty) {
        payload['inputs'] = inputs;
      }
      if (bindingProfile != null) {
        payload['binding_profile'] = bindingProfile;
      }
      channel.sink.add(jsonEncode(payload));
      final response = await messages
          .firstWhere(
            (msg) =>
                msg['type'] == 'pipeline_triggered' || msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 10));
      if (response['type'] == 'error') {
        throw PipelineLauncherApiException(
          response['message'] as String,
          missingPermissions: MissingPackPermissions.tryParse(response),
        );
      }
      return response['run_id'] as String?;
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
      throw PipelineLauncherApiException('Not authenticated');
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
        throw PipelineLauncherApiException(authResult['error'] as String);
      }

      return await callback(channel, messages);
    } on TimeoutException {
      throw PipelineLauncherApiException('Server did not respond in time');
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
