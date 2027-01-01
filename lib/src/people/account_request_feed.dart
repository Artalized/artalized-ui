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
import '../connection/live_connection.dart';
import '../models/account_request.dart';

/// Tells the owner of a server who tries to sign in without access.
abstract class AccountRequestFeed {
  /// All requests that wait, now and after every change. Silent for anybody
  /// but the owner.
  Stream<List<AccountRequest>> get requests;

  void start();

  void dispose();
}

typedef AccountRequestFeedFactory = AccountRequestFeed Function();

/// Subscribes over a connection of its own. A server that refuses, because the
/// person is not its owner or because it does not know the request, is not
/// asked again.
class WebSocketAccountRequestFeed implements AccountRequestFeed {
  WebSocketAccountRequestFeed({
    required ServerConfig serverConfig,
    required AuthController authController,
    WebSocketConnector connector = defaultWebSocketConnector,
    ReconnectDelay? reconnectDelay,
  }) : _serverConfig = serverConfig,
       _authController = authController,
       _connector = connector {
    _reconnector = Reconnector(attempt: _connect, delay: reconnectDelay);
  }

  final ServerConfig _serverConfig;
  final AuthController _authController;
  final WebSocketConnector _connector;
  late final Reconnector _reconnector;
  final _requests = StreamController<List<AccountRequest>>.broadcast();
  WebSocketChannel? _channel;
  bool _isFinished = false;

  @override
  Stream<List<AccountRequest>> get requests => _requests.stream;

  @override
  void start() {
    unawaited(_connect().catchError((_) => _reconnector.connectionLost()));
  }

  /// Completes once the server has answered the subscription.
  Future<void> _connect() async {
    final token = _authController.token;
    if (token == null || _isFinished) {
      return;
    }
    final answered = Completer<void>();
    unawaited(_channel?.sink.close());
    final channel = _connector(toWebSocketUrl(_serverConfig.url));
    _channel = channel;
    void lost([Object? _, StackTrace? _]) {
      if (!answered.isCompleted) {
        answered.completeError(StateError('connection closed'));
      } else if (!_isFinished && identical(_channel, channel)) {
        _reconnector.connectionLost();
      }
    }

    channel.stream.listen(
      (raw) {
        final message = jsonDecode(raw as String) as Map<String, dynamic>;
        switch (message['type']) {
          case 'auth_ok':
            channel.sink.add(jsonEncode({'type': 'accounts.subscribe'}));
          case 'accounts.subscribed' || 'account_requests_changed':
            if (!answered.isCompleted) answered.complete();
            if (!_requests.isClosed) {
              _requests.add(AccountRequest.listFromJson(message));
            }
          case 'auth_error' || 'error':
            _isFinished = true;
            if (!answered.isCompleted) answered.complete();
            unawaited(channel.sink.close());
        }
      },
      onError: lost,
      onDone: lost,
      cancelOnError: true,
    );
    // A refused connection is reported through the stream as well.
    unawaited(channel.ready.catchError((_) {}));
    channel.sink.add(jsonEncode({'type': 'resume', 'session_token': token}));
    await answered.future;
  }

  @override
  void dispose() {
    _isFinished = true;
    _reconnector.dispose();
    unawaited(_channel?.sink.close());
    unawaited(_requests.close());
  }
}
