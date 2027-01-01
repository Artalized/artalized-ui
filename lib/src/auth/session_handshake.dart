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

import 'auth_client.dart';

/// Opens a connection to [serverUrl], sends [message] and returns the session
/// the server answers with, or null when it answers `auth_error`.
///
/// Connecting and awaiting the reply share one deadline of [timeout] rather
/// than taking it each. Every other outcome -- an unreachable server, a
/// malformed address or a malformed reply -- throws.
Future<AuthResult?> requestSession({
  required String Function() serverUrlResolver,
  required Map<String, Object?> message,
  required WebSocketConnector webSocketConnector,
  required Duration timeout,
}) =>
    _handshake(serverUrlResolver, message, webSocketConnector).timeout(timeout);

Future<AuthResult?> _handshake(
  String Function() serverUrlResolver,
  Map<String, Object?> message,
  WebSocketConnector webSocketConnector,
) async {
  final channel = webSocketConnector(toWebSocketUrl(serverUrlResolver()));
  try {
    // Awaiting `ready` is what keeps a failed connect from completing its
    // readiness future with nothing listening, which Dart would surface as an
    // unhandled async error on every cold start against a server that is down.
    await channel.ready;
    channel.sink.add(jsonEncode(message));
    // Match on the handshake frames specifically. Taking whatever arrives
    // first would let any unrelated server-initiated frame be read as the
    // reply.
    final raw = await channel.stream.firstWhere((raw) {
      final type = _decodeType(raw);
      return type == 'auth_ok' || type == 'auth_error';
    });
    final reply = jsonDecode(raw as String) as Map<String, dynamic>;
    if (reply['type'] == 'auth_error') {
      return null;
    }
    final sessionToken = reply['session_token'];
    final userId = reply['user_id'];
    if (sessionToken is! String || userId is! String) {
      throw AuthException('Malformed auth_ok payload from server: $reply');
    }
    return AuthResult(token: sessionToken, userId: userId);
  } finally {
    // Best-effort, and deliberately not awaited: on a connection that never
    // completed its handshake the close future can stay pending until the OS
    // connect timeout, which would hold the caller far past its own budget.
    unawaited(channel.sink.close().catchError((_) {}));
  }
}

String? _decodeType(dynamic raw) {
  if (raw is! String) {
    return null;
  }
  try {
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic> ? decoded['type'] as String? : null;
  } catch (_) {
    return null;
  }
}
