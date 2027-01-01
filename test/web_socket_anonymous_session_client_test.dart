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

import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// Serves one WebSocket connection, replies with [reply] to the first message
/// it receives, and records what was sent. A real socket is used rather than a
/// fake channel so the probe's URL conversion, message shape and reply parsing
/// are all exercised end to end.
class _StubServer {
  _StubServer._(this._server, this.receivedMessages);

  final HttpServer _server;
  final List<Map<String, dynamic>> receivedMessages;

  String get httpUrl => 'http://127.0.0.1:${_server.port}';

  static Future<_StubServer> start(Object? reply) =>
      startScripted(reply == null ? const [] : [reply]);

  /// Sends [replies] in order once the probe's message arrives, so a test can
  /// place unrelated traffic ahead of the handshake reply.
  static Future<_StubServer> startScripted(List<Object> replies) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final received = <Map<String, dynamic>>[];
    server.listen((request) async {
      try {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.listen((raw) {
          received.add(jsonDecode(raw as String) as Map<String, dynamic>);
          for (final reply in replies) {
            socket.add(jsonEncode(reply));
          }
        });
      } catch (_) {
        // The suite tears servers down with force:true, so an in-flight
        // upgrade can legitimately fail. `listen` discards the callback's
        // future, so swallowing here is what keeps that from surfacing as an
        // unhandled error against whichever test happens to be running.
      }
    });
    return _StubServer._(server, received);
  }

  Future<void> stop() => _server.close(force: true);
}

void main() {
  test('adopts the session from an auth_ok reply and sends a token-free resume',
      () async {
    final server = await _StubServer.start({
      'type': 'auth_ok',
      'session_token': 'anon-token',
      'user_id': 'anonymous',
      'principal': 'user',
    });
    addTearDown(server.stop);

    final client = WebSocketAnonymousSessionClient(
      serverUrlResolver: () => server.httpUrl,
    );
    final session = await client.resolve();

    expect(session, isNotNull);
    expect(session!.token, 'anon-token');
    expect(session.userId, 'anonymous');
    expect(server.receivedMessages.single, {'type': 'resume'});
    expect(
      server.receivedMessages.single.containsKey('session_token'),
      isFalse,
      reason: 'the probe must carry no session token',
    );
  });

  test('resolves to null when the server demands a real sign-in', () async {
    final server = await _StubServer.start({
      'type': 'auth_error',
      'error': 'Missing required field: session_token',
    });
    addTearDown(server.stop);

    final client = WebSocketAnonymousSessionClient(
      serverUrlResolver: () => server.httpUrl,
    );

    expect(await client.resolve(), isNull);
  });

  test('throws on a malformed auth_ok',
      () async {
    final server = await _StubServer.start({'type': 'auth_ok'});
    addTearDown(server.stop);

    final client = WebSocketAnonymousSessionClient(
      serverUrlResolver: () => server.httpUrl,
    );

    await expectLater(client.resolve(), throwsA(anything));
  });

  test('throws when the connection is refused', () async {
    final client = WebSocketAnonymousSessionClient(
      serverUrlResolver: () => 'http://127.0.0.1:1',
      webSocketConnector: (wsUrl) =>
          throw const SocketException('Connection refused'),
      timeout: const Duration(seconds: 2),
    );

    await expectLater(client.resolve(), throwsA(anything));
  });

  test('throws on a malformed server URL',
      () async {
    // `discoverServerUrl()` reads .artalized/dev.json without validating it,
    // so a malformed URL can reach the probe.
    final client = WebSocketAnonymousSessionClient(
      serverUrlResolver: () => 'http://[::1',
      timeout: const Duration(seconds: 2),
    );

    await expectLater(client.resolve(), throwsA(anything));
  });

  test('ignores an unrelated frame that arrives before the handshake reply',
      () async {
    final server = await _StubServer.startScripted([
      {'type': 'run_state_changed', 'run_id': 'r1'},
      {'type': 'auth_ok', 'session_token': 'anon-token', 'user_id': 'anonymous'},
    ]);
    addTearDown(server.stop);

    final client = WebSocketAnonymousSessionClient(
      serverUrlResolver: () => server.httpUrl,
      timeout: const Duration(seconds: 2),
    );

    expect((await client.resolve())?.token, 'anon-token');
  });

  test('throws in time when the server never replies',
      () async {
    final server = await _StubServer.start(null);
    addTearDown(server.stop);

    final client = WebSocketAnonymousSessionClient(
      serverUrlResolver: () => server.httpUrl,
      timeout: const Duration(milliseconds: 200),
    );

    await expectLater(client.resolve(), throwsA(anything));
  });

  test('converts the scheme via Uri rather than by stripping a fixed prefix',
      () async {
    final server = await _StubServer.start({
      'type': 'auth_ok',
      'session_token': 'anon-token',
      'user_id': 'anonymous',
    });
    addTearDown(server.stop);

    // An uppercase scheme reaches the client because SettingsScreen lowercases
    // only for its validation check and stores the raw string. Stripping a
    // fixed seven characters would yield `ws:///127.0.0.1:<port>` — the wrong
    // host — so a successful adoption here is what proves the Uri path.
    final client = WebSocketAnonymousSessionClient(
      serverUrlResolver: () => server.httpUrl.replaceFirst('http', 'HTTP'),
      timeout: const Duration(seconds: 2),
    );

    expect((await client.resolve())?.token, 'anon-token');
  });
}
