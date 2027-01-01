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

import 'package:flutter/foundation.dart';

import '../endpoints/endpoint_address_parser.dart';
import 'auth_client.dart';
import 'session_handshake.dart';

/// Signs in without an account on a server that runs on this computer.
///
/// The server treats every program of its operator as the owner, so the app
/// needs no Google account there. Whether that holds is the server's decision:
/// it refuses in remote-access mode, for example, and Google remains the way in.
abstract class LocalSessionClient {
  /// Whether the active server is on this computer, so that asking makes sense.
  bool get isOffered;

  /// Throws an [AuthException] with a message for the user when the server
  /// refuses or does not answer.
  Future<AuthResult> signIn();
}

class WebSocketLocalSessionClient implements LocalSessionClient {
  WebSocketLocalSessionClient({
    required String Function() serverUrlResolver,
    WebSocketConnector? webSocketConnector,
    Duration timeout = const Duration(seconds: 5),
  }) : _serverUrlResolver = serverUrlResolver,
       _webSocketConnector = webSocketConnector ?? defaultWebSocketConnector,
       _timeout = timeout;

  // A phone never runs the server, and the server trusts no browser page.
  static const _desktopPlatforms = {
    TargetPlatform.linux,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  };

  final String Function() _serverUrlResolver;
  final WebSocketConnector _webSocketConnector;
  final Duration _timeout;

  @override
  bool get isOffered {
    final serverUri = Uri.tryParse(_serverUrlResolver());
    return !kIsWeb &&
        _desktopPlatforms.contains(defaultTargetPlatform) &&
        serverUri != null &&
        EndpointAddressParser.isLoopback(serverUri);
  }

  @override
  Future<AuthResult> signIn() async {
    final AuthResult? session;
    try {
      // An `auth` without an ID token is how a local program asks to be let in.
      session = await requestSession(
        serverUrlResolver: _serverUrlResolver,
        message: const {'type': 'auth'},
        webSocketConnector: _webSocketConnector,
        timeout: _timeout,
      );
    } catch (_) {
      throw AuthException(
        'The server at ${_serverUrlResolver()} does not answer. Is it running?',
      );
    }
    if (session == null) {
      throw AuthException(
        'This server asks for a Google sign-in, also on this computer. It does '
        'that when remote access is on, for example.',
      );
    }
    return session;
  }
}
