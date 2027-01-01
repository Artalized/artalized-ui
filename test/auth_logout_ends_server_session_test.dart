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
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const _limit = Duration(milliseconds: 300);

/// Far above [_limit], far below what a person would wait for.
const _signedOutWithin = Duration(seconds: 4);

/// A real WebSocket server that records every message, in [events] too so a
/// test can tell what came first.
class _Server {
  _Server._(this._server, this.messages);

  final HttpServer _server;
  final List<Map<String, dynamic>> messages;

  String get url => 'http://127.0.0.1:${_server.port}';

  static Future<_Server> start({
    required List<String> events,
    bool answers = true,
    Future<void>? answerAfter,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final messages = <Map<String, dynamic>>[];
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((raw) async {
        messages.add(jsonDecode(raw as String) as Map<String, dynamic>);
        events.add('server received a message');
        await answerAfter;
        if (answers) {
          socket.add(jsonEncode({'type': 'logged_out'}));
        }
      });
    });
    addTearDown(() => server.close(force: true));
    return _Server._(server, messages);
  }
}

class _Store implements SecureSessionStore {
  _Store(this.token, {this.events, this.clearHangs = false});

  String? token;
  final List<String>? events;
  final bool clearHangs;

  @override
  Future<PersistedSession?> read() async {
    final stored = token;
    return stored == null
        ? null
        : PersistedSession(sessionToken: stored, userId: 'user');
  }

  @override
  Future<void> write(PersistedSession session) async =>
      token = session.sessionToken;

  @override
  Future<void> clear() async {
    events?.add('store cleared');
    if (clearHangs) {
      await Completer<void>().future;
    }
    token = null;
  }
}

Future<AuthController> _signedIn(String Function() url, _Store store) async {
  final controller = AuthController(
    OAuthAuthClient(
      clientId: 'id',
      clientSecret: 'secret',
      serverUrlResolver: url,
      endSessionTimeout: _limit,
    ),
    sessionStore: store,
    logoutStepTimeout: _limit * 2,
  );
  await controller.bootstrap();
  expect(controller.isAuthenticated, isTrue);
  return controller;
}

void main() {
  test('sign-out ends the session on the server before the token is forgotten',
      () async {
    final events = <String>[];
    final server = await _Server.start(events: events);
    final store = _Store('my-token', events: events);
    final controller = await _signedIn(() => server.url, store);

    await controller.logout();

    expect(server.messages, [
      {'type': 'logout', 'session_token': 'my-token'},
    ]);
    expect(events, ['server received a message', 'store cleared']);
    expect(controller.isAuthenticated, isFalse);
    expect(store.token, isNull);
  });

  test('an unreachable server does not keep the person signed in', () async {
    final closed = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final url = 'http://127.0.0.1:${closed.port}';
    await closed.close();
    final store = _Store('my-token');
    final controller = await _signedIn(() => url, store);

    await controller.logout().timeout(_signedOutWithin);

    expect(controller.isAuthenticated, isFalse);
    expect(store.token, isNull);
  });

  test('a server that never answers does not keep the person signed in',
      () async {
    final server = await _Server.start(events: [], answers: false);
    final store = _Store('my-token');
    final controller = await _signedIn(() => server.url, store);

    await controller.logout().timeout(_signedOutWithin);

    expect(server.messages, hasLength(1));
    expect(controller.isAuthenticated, isFalse);
    expect(store.token, isNull);
  });

  test('a session store that hangs does not keep the person signed in',
      () async {
    final server = await _Server.start(events: []);
    final controller =
        await _signedIn(() => server.url, _Store('my-token', clearHangs: true));

    await controller.logout().timeout(_signedOutWithin);

    expect(controller.isAuthenticated, isFalse);
  });

  test('simultaneous sign-outs send one logout', () async {
    final server = await _Server.start(events: []);
    final controller = await _signedIn(() => server.url, _Store('my-token'));

    await Future.wait([controller.logout(), controller.logout()]);

    expect(server.messages, hasLength(1));
    expect(controller.isAuthenticated, isFalse);
  });

  test('switching server during a sign-out keeps the session of the new server',
      () async {
    final answer = Completer<void>();
    final oldServer =
        await _Server.start(events: [], answerAfter: answer.future);
    final newServer = await _Server.start(events: []);
    var url = oldServer.url;
    final oldStore = _Store('old-token');
    final newStore = _Store('new-token');
    final controller = await _signedIn(() => url, oldStore);

    final signOut = controller.logout();
    url = newServer.url;
    await controller.rebind(sessionStore: newStore);
    answer.complete();
    await signOut;

    expect(oldServer.messages.single['session_token'], 'old-token');
    expect(newServer.messages, isEmpty);
    expect(oldStore.token, isNull);
    expect(newStore.token, 'new-token');
    expect(controller.token, 'new-token');

    await controller.logout();
    expect(newServer.messages.single['session_token'], 'new-token');
    expect(controller.isAuthenticated, isFalse);
  });
}
