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

// Sign-in without an account on a server on this computer.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

const _localServer = 'http://localhost:8765';
const _granted = AuthResult(token: 'local-token', userId: 'local-owner');

/// Answers every message with [reply] and records the messages and the headers.
class _StubServer {
  _StubServer._(this._server);

  final HttpServer _server;
  final messages = <Object?>[];
  final origins = <String?>[];

  String get url => 'http://127.0.0.1:${_server.port}';

  static Future<_StubServer> start(Map<String, Object?> reply) async {
    final server = _StubServer._(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    server._server.listen((request) async {
      server.origins.add(request.headers.value('origin'));
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((raw) {
        server.messages.add(jsonDecode(raw as String));
        socket.add(jsonEncode(reply));
      });
    });
    addTearDown(() => server._server.close(force: true));
    return server;
  }
}

class _LocalClient implements LocalSessionClient {
  _LocalClient(this.answer);

  Future<AuthResult> Function() answer;
  int calls = 0;

  @override
  bool isOffered = true;

  @override
  Future<AuthResult> signIn() {
    calls += 1;
    return answer();
  }
}

class _GoogleClient implements AuthClient {
  @override
  Future<AuthResult> login() async =>
      const AuthResult(token: 'google-token', userId: 'google-user');

  @override
  Future<void> logout() async {}
}

class _MemoryStore implements SecureSessionStore {
  _MemoryStore([this.session]);

  PersistedSession? session;

  @override
  Future<PersistedSession?> read() async => session;

  @override
  Future<void> write(PersistedSession value) async => session = value;

  @override
  Future<void> clear() async => session = null;
}

Future<AuthResult> _refuse() async => throw AuthException('refused');

Future<void> _pumpLogin(WidgetTester tester, AuthController auth) =>
    tester.pumpWidget(
      MaterialApp(
        home: MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthController>.value(value: auth),
            ChangeNotifierProvider<AppVersionInfo>(
              create: (_) => AppVersionInfo(),
            ),
            ChangeNotifierProvider<ServerConfig>(
              create: (_) => ServerConfig(initialUrl: _localServer),
            ),
            Provider<QrScanner>.value(value: const _NoScanner()),
          ],
          child: const LoginScreen(),
        ),
      ),
    );

class _NoScanner implements QrScanner {
  const _NoScanner();

  @override
  bool get isSupported => false;

  @override
  Future<String?> scan(BuildContext context) async => null;
}

void main() {
  group('the client', () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    bool offered(String url, TargetPlatform platform) {
      debugDefaultTargetPlatformOverride = platform;
      return WebSocketLocalSessionClient(
        serverUrlResolver: () => url,
      ).isOffered;
    }

    test('is offered on a desktop for a server on this computer only', () {
      for (final platform in [
        TargetPlatform.linux,
        TargetPlatform.macOS,
        TargetPlatform.windows,
      ]) {
        expect(offered(_localServer, platform), isTrue);
        expect(offered('http://127.0.0.1:9000', platform), isTrue);
        expect(offered('http://[::1]:8765', platform), isTrue);
        expect(offered('https://artalized.example.com', platform), isFalse);
        expect(offered('http://192.168.1.20:8765', platform), isFalse);
        expect(offered('http://localhost.example.com', platform), isFalse);
        expect(offered('http://[::1', platform), isFalse);
      }
    });

    test('is not offered on a phone', () {
      expect(offered(_localServer, TargetPlatform.android), isFalse);
      expect(offered(_localServer, TargetPlatform.iOS), isFalse);
    });

    test('asks without a credential and without posing as a website', () async {
      final server = await _StubServer.start({
        'type': 'auth_ok',
        'session_token': 'local-token',
        'user_id': 'local-owner',
      });
      final session = await WebSocketLocalSessionClient(
        serverUrlResolver: () => server.url,
      ).signIn();
      expect(session.token, 'local-token');
      expect(session.userId, 'local-owner');
      expect(server.messages, [
        {'type': 'auth'},
      ]);
      expect(server.origins, [null]);
    });

    test('says that a server that refuses wants Google', () async {
      final server = await _StubServer.start({'type': 'auth_error'});
      await expectLater(
        WebSocketLocalSessionClient(
          serverUrlResolver: () => server.url,
        ).signIn(),
        throwsA(
          isA<AuthException>().having(
            (error) => error.message,
            'message',
            contains('Google sign-in'),
          ),
        ),
      );
    });

    test('says that a server does not answer', () async {
      await expectLater(
        WebSocketLocalSessionClient(
          serverUrlResolver: () => 'http://127.0.0.1:1',
        ).signIn(),
        throwsA(
          isA<AuthException>().having(
            (error) => error.message,
            'message',
            contains('does not answer'),
          ),
        ),
      );
    });
  });

  group('the controller', () {
    test('signs in by itself at the start and stores nothing', () async {
      final store = _MemoryStore();
      final auth = AuthController(
        _GoogleClient(),
        sessionStore: store,
        localSessionClient: _LocalClient(() async => _granted),
      );
      await auth.bootstrap();
      expect(auth.token, 'local-token');
      expect(auth.isAnonymousSession, isFalse);
      expect(store.session, isNull);
    });

    test('keeps a stored Google session', () async {
      final local = _LocalClient(() async => _granted);
      final auth = AuthController(
        _GoogleClient(),
        sessionStore: _MemoryStore(
          const PersistedSession(sessionToken: 'stored', userId: 'google-user'),
        ),
        localSessionClient: local,
      );
      await auth.bootstrap();
      expect(auth.token, 'stored');
      expect(local.calls, 0);
    });

    test('does not ask a server elsewhere', () async {
      final local = _LocalClient(() async => _granted)..isOffered = false;
      final auth = AuthController(_GoogleClient(), localSessionClient: local);
      await auth.bootstrap();
      expect(auth.isAuthenticated, isFalse);
      expect(auth.canSignInLocally, isFalse);
      expect(local.calls, 0);
    });

    test('a refusal at the start leads to the login screen', () async {
      final auth = AuthController(
        _GoogleClient(),
        localSessionClient: _LocalClient(_refuse),
      );
      await auth.bootstrap();
      expect(auth.bootstrapped, isTrue);
      expect(auth.isAuthenticated, isFalse);
      expect(auth.lastError, isNull);
    });

    test('an answer for the previous server is dropped', () async {
      final pending = Completer<AuthResult>();
      final local = _LocalClient(() => pending.future);
      final auth = AuthController(_GoogleClient(), localSessionClient: local);
      final start = auth.bootstrap();
      await pumpEventQueue();
      local.isOffered = false;
      await auth.rebind(sessionStore: null);
      pending.complete(_granted);
      await start;
      expect(auth.isAuthenticated, isFalse);
    });

    test('signing out stays signed out', () async {
      final local = _LocalClient(() async => _granted);
      final auth = AuthController(_GoogleClient(), localSessionClient: local);
      await auth.bootstrap();
      await auth.logout();
      expect(auth.isAuthenticated, isFalse);
      expect(local.calls, 1);
    });
  });

  group('the login screen', () {
    testWidgets('offers both ways in for a server on this computer', (
      tester,
    ) async {
      final store = _MemoryStore();
      final auth = AuthController(
        _GoogleClient(),
        sessionStore: store,
        localSessionClient: _LocalClient(() async => _granted),
      );
      await _pumpLogin(tester, auth);
      expect(find.byKey(LoginScreen.loginButtonKey), findsOneWidget);
      await tester.tap(find.byKey(LoginScreen.continueLocallyKey));
      await tester.pumpAndSettle();
      expect(auth.token, 'local-token');
      expect(store.session, isNull);
      await auth.logout();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pumpAndSettle();
      expect(auth.token, 'google-token');
      expect(store.session?.userId, 'google-user');
    });

    testWidgets('offers only Google for a server elsewhere', (tester) async {
      final local = _LocalClient(_refuse)..isOffered = false;
      final auth = AuthController(_GoogleClient(), localSessionClient: local);
      await _pumpLogin(tester, auth);
      expect(find.byKey(LoginScreen.continueLocallyKey), findsNothing);
      expect(find.byKey(LoginScreen.loginButtonKey), findsOneWidget);
    });

    testWidgets('says why it failed and does not mention the browser', (
      tester,
    ) async {
      final pending = Completer<AuthResult>();
      final auth = AuthController(
        _GoogleClient(),
        localSessionClient: _LocalClient(() => pending.future),
      );
      await _pumpLogin(tester, auth);
      await tester.tap(find.byKey(LoginScreen.continueLocallyKey));
      await tester.pump();
      expect(find.byKey(LoginScreen.signInProgressKey), findsNothing);
      pending.completeError(AuthException('refused'));
      await tester.pumpAndSettle();
      expect(find.text('Sign-in failed: refused'), findsOneWidget);
    });

    testWidgets('says why the last sign-in ended', (tester) async {
      final auth = AuthController(
        _GoogleClient(),
        localSessionClient: _LocalClient(
          () async => const AuthResult(token: 't', userId: 'u'),
        ),
      );
      await auth.signInLocally();
      await auth.logout(because: SignInEnd.removed);
      await _pumpLogin(tester, auth);
      expect(
        find.textContaining('Your access to this server has ended.'),
        findsOneWidget,
      );
      await auth.signInLocally();
      await auth.logout(because: SignInEnd.signedOut);
      await tester.pumpAndSettle();
      expect(
        find.text('Your sign-in has ended. Sign in again.'),
        findsOneWidget,
      );
      await auth.signInLocally();
      await auth.logout();
      await tester.pumpAndSettle();
      expect(find.byKey(LoginScreen.signInEndKey), findsNothing);
    });

    testWidgets('shows only the advice to an account that is not allowed', (
      tester,
    ) async {
      final refusal = AccountNotAuthorisedException(email: 'robin@example.com');
      final auth = AuthController(
        _GoogleClient(),
        localSessionClient: _LocalClient(() async => throw refusal),
      );
      await _pumpLogin(tester, auth);
      await tester.tap(find.byKey(LoginScreen.continueLocallyKey));
      await tester.pumpAndSettle();
      expect(find.text(refusal.message), findsOneWidget);
    });
  });
}
