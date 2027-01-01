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

import 'package:web_socket_channel/web_socket_channel.dart';

/// Opens a WebSocket to [wsUrl]. Injectable so tests can drive a handshake
/// without a real socket.
typedef WebSocketConnector = WebSocketChannel Function(Uri wsUrl);

WebSocketChannel defaultWebSocketConnector(Uri wsUrl) =>
    WebSocketChannel.connect(wsUrl);

/// Maps an `http(s)` server URL onto the `ws(s)` URL of the same server.
///
/// Shared by every auth client that speaks the WebSocket handshake, so the
/// scheme mapping has one definition rather than one per caller.
Uri toWebSocketUrl(String httpUrl) {
  final uri = Uri.parse(httpUrl);
  final scheme = uri.scheme == 'https' ? 'wss' : 'ws';
  return uri.replace(scheme: scheme);
}

abstract class AuthClient {
  Future<AuthResult> login();
  Future<void> logout();
}

/// An [AuthClient] whose in-flight [AuthClient.login] can be abandoned by the
/// user. Kept a separate capability, not a member of [AuthClient], because
/// only a client that waits on something external (a browser callback) has
/// anything to stop; instant or scripted clients need not implement it.
abstract class CancellableAuthClient implements AuthClient {
  /// Stops the pending [login] and releases whatever it holds open (for the
  /// OAuth client, the loopback callback listener). The pending [login] future
  /// completes with an [AuthCancelledException]. A no-op when no sign-in is in
  /// progress.
  Future<void> cancelLogin();
}

/// An [AuthClient] that can end a session on the server. Kept a separate
/// capability for the same reason as [CancellableAuthClient]: a scripted client
/// has no server session to end.
abstract class SessionEndingAuthClient implements AuthClient {
  /// Tells the server to end the session of [sessionToken]. Completes within a
  /// few seconds, with an error when the server could not be told.
  Future<void> endSession(String sessionToken);
}

class AuthResult {
  const AuthResult({required this.token, required this.userId});

  final String token;
  final String userId;
}

class AuthException implements Exception {
  AuthException(this.message);

  final String message;

  @override
  String toString() => 'AuthException: $message';
}

/// Thrown when sign-in cannot proceed because of a build-time misconfiguration
/// (e.g. a missing OAuth client secret) rather than a rejected or failed
/// sign-in attempt. The distinct type lets the sign-in screen render an
/// actionable "this build is misconfigured" message instead of the generic
/// sign-in-failure text, so a user can tell the two apart.
class AuthConfigurationException extends AuthException {
  AuthConfigurationException(super.message);

  @override
  String toString() => 'AuthConfigurationException: $message';
}

/// Thrown when the server refuses the account because its owner did not allow
/// it. The sign-in itself worked, so the sign-in screen shows [message] as it is.
class AccountNotAuthorisedException extends AuthException {
  /// [isRequested] tells whether the owner sees that this account wants to
  /// sign in.
  AccountNotAuthorisedException({String? email, bool isRequested = false})
    : super(
        isRequested
            ? '${email ?? 'This account'} has no access to this server yet. '
                  'Its owner can see that you want to sign in. Try again once '
                  'they have let you in, or use another Google account.'
            : email == null
            ? 'This account may not sign in to this server. Ask its owner to '
                  'add your address under Settings, People.'
            : '$email may not sign in to this server. Ask its owner to add '
                  'this address under Settings, People.',
      );

  @override
  String toString() => 'AccountNotAuthorisedException: $message';
}

/// Thrown by a pending [AuthClient.login] when the user cancelled it. A
/// cancelled sign-in is not a failure: `AuthController` discards it instead of
/// recording it as `lastError`.
class AuthCancelledException extends AuthException {
  AuthCancelledException() : super('Sign-in cancelled');

  @override
  String toString() => 'AuthCancelledException: $message';
}
