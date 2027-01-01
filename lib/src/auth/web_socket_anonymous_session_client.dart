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

import 'anonymous_session_client.dart';
import 'auth_client.dart';
import 'session_handshake.dart';

class WebSocketAnonymousSessionClient implements AnonymousSessionClient {
  WebSocketAnonymousSessionClient({
    required String Function() serverUrlResolver,
    WebSocketConnector? webSocketConnector,
    Duration timeout = const Duration(seconds: 5),
  })  : _serverUrlResolver = serverUrlResolver,
        _webSocketConnector = webSocketConnector ?? defaultWebSocketConnector,
        _timeout = timeout;

  final String Function() _serverUrlResolver;
  final WebSocketConnector _webSocketConnector;
  final Duration _timeout;

  /// Probes the server with a `resume` that carries no session token.
  ///
  /// That single message separates the two modes without a dedicated endpoint:
  /// a no-auth server binds its shared anonymous session and answers `auth_ok`,
  /// while an authenticating server answers `auth_error` because the token
  /// field is required. Anything else -- an unreachable server, a refused
  /// connection, a malformed reply -- teaches the client nothing about the mode,
  /// so it throws and the caller may ask again.
  ///
  /// This runs unconditionally at startup with the auth gate held on a blank
  /// frame behind it, so it must never outlive [_timeout]. Connecting and
  /// awaiting the reply therefore share one deadline rather than taking
  /// [_timeout] each: two sequential budgets would double the worst-case blank
  /// frame against a host that accepts the socket but never handshakes.
  @override
  Future<AuthResult?> resolve() => requestSession(
    serverUrlResolver: _serverUrlResolver,
    message: const {'type': 'resume'},
    webSocketConnector: _webSocketConnector,
    timeout: _timeout,
  );
}
