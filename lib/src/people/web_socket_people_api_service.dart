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

import '../auth/auth_client.dart';
import '../auth/auth_controller.dart';
import '../config/server_config.dart';
import '../models/server_account.dart';
import 'people_api_service.dart';

/// Talks to the account verbs of the server over a short-lived connection per
/// call, like [WebSocketPacksApiService].
class WebSocketPeopleApiService implements PeopleApiService {
  WebSocketPeopleApiService({
    required ServerConfig serverConfig,
    required AuthController authController,
    Duration timeout = const Duration(seconds: 10),
  }) : _serverConfig = serverConfig,
       _authController = authController,
       _timeout = timeout;

  final ServerConfig _serverConfig;
  final AuthController _authController;
  final Duration _timeout;

  @override
  Future<ServerPeople> list() async =>
      ServerPeople.fromJson(await _ask({'type': 'accounts_list'}, 'accounts'));

  @override
  Future<void> add(String email) =>
      _ask({'type': 'account_add', 'email': email}, 'account_added');

  @override
  Future<void> remove(String email) =>
      _ask({'type': 'account_remove', 'email': email}, 'account_removed');

  @override
  Future<void> signOut(String email) =>
      _ask({'type': 'account_sign_out', 'email': email}, 'account_signed_out');

  @override
  Future<void> ignoreRequest(String email) => _ask({
    'type': 'account_request_ignore',
    'email': email,
  }, 'account_request_ignored');

  Future<Map<String, dynamic>> _ask(
    Map<String, dynamic> request,
    String replyType,
  ) async {
    final token = _authController.token;
    if (token == null) {
      throw PeopleApiException('Not signed in');
    }
    final channel = WebSocketChannel.connect(toWebSocketUrl(_serverConfig.url));
    try {
      await channel.ready.timeout(_timeout);
      final messages = channel.stream
          .map((raw) => jsonDecode(raw as String) as Map<String, dynamic>)
          .asBroadcastStream();
      Future<Map<String, dynamic>> send(
        Map<String, dynamic> message,
        Set<String> replies,
      ) {
        channel.sink.add(jsonEncode(message));
        return messages
            .firstWhere((reply) => replies.contains(reply['type']))
            .timeout(_timeout);
      }

      final signedIn = await send(
        {'type': 'resume', 'session_token': token},
        {'auth_ok', 'auth_error'},
      );
      if (signedIn['type'] == 'auth_error') {
        await _authController.logout(because: SignInEnd.unknown);
        throw PeopleApiException(signedIn['error'] as String);
      }
      final reply = await send(request, {replyType, 'error'});
      if (reply['type'] == 'error') {
        throw PeopleApiException(
          reply['message'] as String? ?? 'Unknown error',
          code: reply['code'] as String?,
        );
      }
      return reply;
    } on TimeoutException {
      throw PeopleApiException('The server did not respond in time');
    } on WebSocketChannelException {
      throw PeopleApiException('The server cannot be reached');
    } on StateError {
      throw PeopleApiException('The server closed the connection');
    } finally {
      // Not awaited: closing a connection that never opened does not complete.
      unawaited(channel.sink.close());
    }
  }
}
