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
import 'test_case_model.dart';
import 'test_runner_api_service.dart';

class WebSocketTestRunnerApiService implements TestRunnerApiService {
  WebSocketTestRunnerApiService({
    required ServerConfig serverConfig,
    required AuthController authController,
  })  : _serverConfig = serverConfig,
        _authController = authController;

  final ServerConfig _serverConfig;
  final AuthController _authController;

  @override
  Future<List<TestCaseSummary>> listTestCases(String pipelineId) {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'pipeline.test.list',
        'pipeline_id': pipelineId,
      }));
      final response = await messages
          .firstWhere(
            (msg) =>
                msg['type'] == 'pipeline.test.list' ||
                msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 10));
      if (response['type'] == 'error') {
        throw TestRunnerApiException(response['message'] as String);
      }
      return (response['test_cases'] as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .map(TestCaseSummary.fromJson)
          .toList();
    });
  }

  @override
  Future<TestCase> readTestCase(String pipelineId, String caseName) {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'pipeline.test.read',
        'pipeline_id': pipelineId,
        'case_name': caseName,
      }));
      final response = await messages
          .firstWhere(
            (msg) =>
                msg['type'] == 'pipeline.test.read' ||
                msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 10));
      if (response['type'] == 'error') {
        throw TestRunnerApiException(response['message'] as String);
      }
      return TestCase.fromJson(
        response['test_case'] as Map<String, dynamic>,
      );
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
      throw TestRunnerApiException('Not authenticated');
    }
    final wsUrl = _toWebSocketUrl(_serverConfig.url);
    final channel = WebSocketChannel.connect(Uri.parse(wsUrl));
    try {
      // REQ-UI-092: bound the connection phase itself, not just the
      // subsequent message exchange. Without awaiting `channel.ready`, a
      // server that never completes (or outright refuses) the WebSocket
      // upgrade — e.g. an HTTP-only mock server in a test harness, or a
      // dropped connection — leaves nothing here to time out: the
      // `messages.firstWhere(...).timeout(...)` below only bounds waiting
      // for a *message*, not waiting for the *connection*, so a stuck or
      // rejected upgrade could otherwise hang indefinitely (surfacing as a
      // `pumpAndSettle` timeout in tests, or a frozen UI in production)
      // rather than failing fast with a catchable exception.
      try {
        await channel.ready.timeout(const Duration(seconds: 10));
      } on TimeoutException {
        throw TestRunnerApiException('Server did not respond in time');
      } catch (e) {
        throw TestRunnerApiException('Could not connect: $e');
      }
      final messages = channel.stream
          .map((raw) => jsonDecode(raw as String) as Map<String, dynamic>)
          .asBroadcastStream();
      channel.sink.add(
        jsonEncode({'type': 'resume', 'session_token': token}),
      );
      final authResult = await messages
          .firstWhere(
            (msg) =>
                msg['type'] == 'auth_ok' || msg['type'] == 'auth_error',
          )
          .timeout(const Duration(seconds: 10));
      if (authResult['type'] == 'auth_error') {
        throw TestRunnerApiException(authResult['error'] as String);
      }
      return await callback(channel, messages);
    } on TimeoutException {
      throw TestRunnerApiException('Server did not respond in time');
    } finally {
      unawaited(channel.sink.close());
    }
  }

  String _toWebSocketUrl(String httpUrl) {
    if (httpUrl.startsWith('https://')) {
      return 'wss://${httpUrl.substring(8)}';
    }
    return 'ws://${httpUrl.substring(7)}';
  }
}
