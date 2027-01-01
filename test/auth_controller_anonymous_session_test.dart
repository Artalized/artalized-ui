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

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubAuthClient implements AuthClient {
  @override
  Future<AuthResult> login() async =>
      const AuthResult(token: 'login-token', userId: 'user-1');

  @override
  Future<void> logout() async {}
}

class _FailingAuthClient implements AuthClient {
  @override
  Future<AuthResult> login() async => throw AuthException('rejected');

  @override
  Future<void> logout() async {}
}

class _StubAnonymousSessionClient implements AnonymousSessionClient {
  _StubAnonymousSessionClient(this._session);

  final AuthResult? _session;
  int resolveCallCount = 0;

  @override
  Future<AuthResult?> resolve() async {
    resolveCallCount += 1;
    return _session;
  }
}

class _ThrowingAnonymousSessionClient implements AnonymousSessionClient {
  @override
  Future<AuthResult?> resolve() async => throw StateError('probe exploded');
}

/// Gives no answer to the first [silentCalls] calls, then answers [_answer].
class _SlowAnonymousSessionClient implements AnonymousSessionClient {
  _SlowAnonymousSessionClient(this._answer);

  final AuthResult? _answer;
  static const silentCalls = 2;
  int calls = 0;

  @override
  Future<AuthResult?> resolve() async {
    calls += 1;
    if (calls <= silentCalls) throw TimeoutException('no answer');
    return _answer;
  }
}

class _StubSessionStore implements SecureSessionStore {
  _StubSessionStore(this._session);

  PersistedSession? _session;

  @override
  Future<PersistedSession?> read() async => _session;

  @override
  Future<void> write(PersistedSession session) async => _session = session;

  @override
  Future<void> clear() async => _session = null;
}

/// A `read()` that never completes, simulating a wedged keyring platform
/// channel (observed as a libsecret hang in headless/driver-launched
/// sessions) rather than a thrown error.
class _HangingSessionStore implements SecureSessionStore {
  @override
  Future<PersistedSession?> read() => Completer<PersistedSession?>().future;

  @override
  Future<void> write(PersistedSession session) async {}

  @override
  Future<void> clear() async {}
}

/// Fails only the operation named at construction, so a test can isolate a
/// read failure from a write failure without the other path masking it.
class _FailingSessionStore implements SecureSessionStore {
  _FailingSessionStore({this.failRead = false, this.failWrite = false});

  final bool failRead;
  final bool failWrite;

  @override
  Future<PersistedSession?> read() async {
    if (failRead) {
      throw StateError('keyring read failed');
    }
    return null;
  }

  @override
  Future<void> write(PersistedSession session) async {
    if (failWrite) {
      throw StateError('keyring write failed');
    }
  }

  @override
  Future<void> clear() async {}
}

void main() {
  group('a server that gave no answer at first', () {
    const interval = Duration(milliseconds: 10);

    Future<void> letRetriesRun() =>
        Future<void>.delayed(const Duration(milliseconds: 150));

    AuthController controllerFor(AnonymousSessionClient client) {
      final controller = AuthController(
        _StubAuthClient(),
        anonymousSessionClient: client,
        anonymousRetryInterval: interval,
      );
      addTearDown(controller.dispose);
      return controller;
    }

    test('is entered without a sign-in once it says so', () async {
      final client = _SlowAnonymousSessionClient(
        const AuthResult(token: 'anon', userId: 'anonymous'),
      );
      final controller = controllerFor(client);
      await controller.bootstrap();
      expect(controller.bootstrapped, isTrue);
      expect(controller.isAuthenticated, isFalse);

      await letRetriesRun();
      expect(controller.token, 'anon');
      expect(controller.isAnonymousSession, isTrue);
      expect(client.calls, 3);
    });

    test('is not asked again once it wants a sign-in', () async {
      final client = _SlowAnonymousSessionClient(null);
      final controller = controllerFor(client);
      await controller.bootstrap();
      await letRetriesRun();
      expect(controller.isAuthenticated, isFalse);
      expect(client.calls, 3);
    });

    test('does not replace an account that signed in meanwhile', () async {
      final client = _SlowAnonymousSessionClient(
        const AuthResult(token: 'anon', userId: 'anonymous'),
      );
      final controller = controllerFor(client);
      await controller.bootstrap();
      await controller.login();
      await letRetriesRun();
      expect(controller.token, 'login-token');
      expect(controller.isAnonymousSession, isFalse);
    });
  });

  test('bootstrap adopts the anonymous session a no-auth server returns',
      () async {
    final anonymous = _StubAnonymousSessionClient(
      const AuthResult(token: 'anon-token', userId: 'anonymous'),
    );
    final controller = AuthController(
      _StubAuthClient(),
      anonymousSessionClient: anonymous,
    );

    await controller.bootstrap();

    expect(controller.isAuthenticated, isTrue);
    expect(controller.token, 'anon-token');
    expect(controller.userId, 'anonymous');
    expect(anonymous.resolveCallCount, 1);
  });

  test('bootstrap stays unauthenticated when the server requires sign-in',
      () async {
    final anonymous = _StubAnonymousSessionClient(null);
    final controller = AuthController(
      _StubAuthClient(),
      anonymousSessionClient: anonymous,
    );

    await controller.bootstrap();

    expect(controller.isAuthenticated, isFalse);
    expect(controller.token, isNull);
    expect(anonymous.resolveCallCount, 1);
  });

  test('a persisted session wins over the anonymous probe', () async {
    final anonymous = _StubAnonymousSessionClient(
      const AuthResult(token: 'anon-token', userId: 'anonymous'),
    );
    final controller = AuthController(
      _StubAuthClient(),
      sessionStore: _StubSessionStore(
        const PersistedSession(sessionToken: 'stored-token', userId: 'user-1'),
      ),
      anonymousSessionClient: anonymous,
    );

    await controller.bootstrap();

    expect(controller.token, 'stored-token');
    expect(controller.userId, 'user-1');
    expect(anonymous.resolveCallCount, 0);
  });

  test('no anonymous client leaves the unauthenticated startup path unchanged',
      () async {
    final controller = AuthController(_StubAuthClient());

    await controller.bootstrap();

    expect(controller.bootstrapped, isTrue);
    expect(controller.isAuthenticated, isFalse);
  });

  test('a probe that throws still completes bootstrap', () async {
    // The auth gate renders a blank frame until `bootstrapped` flips, so an
    // escaping exception here would leave the app permanently blank rather
    // than on the login screen.
    final controller = AuthController(
      _StubAuthClient(),
      anonymousSessionClient: _ThrowingAnonymousSessionClient(),
    );

    await controller.bootstrap();

    expect(controller.bootstrapped, isTrue);
    expect(controller.isAuthenticated, isFalse);
    // Not recorded: LoginScreen renders `lastError` as "Sign-in failed: ...",
    // so a background probe failure must not masquerade as the user's own
    // sign-in attempt before they have even pressed the button.
    expect(controller.lastError, isNull);
  });

  test('bootstrap completes without notifying when there is nothing to resolve',
      () async {
    // This is the offline-demo and widget-test shape. It must stay synchronous:
    // `bootstrap()` is called from initState, so a notification here would
    // reach listeners registered during another widget's initState.
    final controller = AuthController(_StubAuthClient());
    var notifications = 0;
    controller.addListener(() => notifications += 1);

    final pending = controller.bootstrap();

    expect(controller.bootstrapped, isTrue,
        reason: 'must complete before the first await yields');
    await pending;
    expect(notifications, 0);
  });

  test('isAnonymousSession is true only for a session adopted from the probe',
      () async {
    final anonymousController = AuthController(
      _StubAuthClient(),
      anonymousSessionClient: _StubAnonymousSessionClient(
        const AuthResult(token: 'anon-token', userId: 'anonymous'),
      ),
    );
    await anonymousController.bootstrap();
    expect(anonymousController.isAnonymousSession, isTrue);

    final persistedController = AuthController(
      _StubAuthClient(),
      sessionStore: _StubSessionStore(
        const PersistedSession(sessionToken: 'stored-token', userId: 'user-1'),
      ),
      anonymousSessionClient: _StubAnonymousSessionClient(
        const AuthResult(token: 'anon-token', userId: 'anonymous'),
      ),
    );
    await persistedController.bootstrap();
    expect(persistedController.isAnonymousSession, isFalse);

    final loggedInController = AuthController(_StubAuthClient());
    await loggedInController.bootstrap();
    await loggedInController.login();
    expect(loggedInController.isAnonymousSession, isFalse);
  });

  test(
      'a secure-store read failure during bootstrap sets persistenceError, '
      'not lastError, and still permits the anonymous session', () async {
    final controller = AuthController(
      _StubAuthClient(),
      sessionStore: _FailingSessionStore(failRead: true),
      anonymousSessionClient: _StubAnonymousSessionClient(
        const AuthResult(token: 'anon-token', userId: 'anonymous'),
      ),
    );

    await controller.bootstrap();

    expect(controller.isAuthenticated, isTrue,
        reason:
            'the anonymous probe must still be consulted after a read failure');
    expect(controller.token, 'anon-token');
    expect(controller.persistenceError, isNotNull);
    expect(controller.lastError, isNull,
        reason: 'LoginScreen renders lastError as "Sign-in failed", which '
            'would mislabel a storage failure');
  });

  test(
      'a secure-store read that never completes degrades to persistenceError '
      'within the configured timeout, instead of hanging bootstrap forever',
      () async {
    final controller = AuthController(
      _StubAuthClient(),
      sessionStore: _HangingSessionStore(),
      anonymousSessionClient: _StubAnonymousSessionClient(
        const AuthResult(token: 'anon-token', userId: 'anonymous'),
      ),
      sessionReadTimeout: const Duration(milliseconds: 10),
    );

    await controller.bootstrap();

    expect(controller.bootstrapped, isTrue);
    expect(controller.persistenceError, isNotNull);
    expect(controller.token, 'anon-token',
        reason: 'the anonymous probe must still be consulted after a '
            'timed-out read');
  });

  test(
      'a secure-store write failure after a successful login keeps the '
      'session and sets persistenceError, not lastError', () async {
    final controller = AuthController(
      _StubAuthClient(),
      sessionStore: _FailingSessionStore(failWrite: true),
    );
    await controller.bootstrap();

    await controller.login();

    expect(controller.isAuthenticated, isTrue,
        reason: 'a write failure must not discard an already-successful login');
    expect(controller.token, 'login-token');
    expect(controller.userId, 'user-1');
    expect(controller.persistenceError, isNotNull);
    expect(controller.lastError, isNull);
  });

  test('a failed login still nulls the session and sets lastError as before',
      () async {
    final controller = AuthController(
      _FailingAuthClient(),
      sessionStore: _FailingSessionStore(failWrite: true),
    );
    await controller.bootstrap();

    await controller.login();

    expect(controller.isAuthenticated, isFalse);
    expect(controller.token, isNull);
    expect(controller.lastError, isNotNull);
  });

  test(
      'a secure-store read failure during bootstrap sets persistenceError '
      'even when no session follows it', () async {
    // Distinct from the "followed by a successful session" case above: here
    // there is no anonymous client at all, so bootstrap has no way to land an
    // anonymous session after the read failure. The persistence-error banner
    // must still be surfaced (SessionStatusBanner renders it regardless of
    // auth.isAuthenticated) rather than silently dropped because no session
    // followed the failure.
    final controller = AuthController(
      _StubAuthClient(),
      sessionStore: _FailingSessionStore(failRead: true),
    );

    await controller.bootstrap();

    expect(controller.isAuthenticated, isFalse);
    expect(controller.persistenceError, isNotNull);
    expect(controller.lastError, isNull,
        reason: 'LoginScreen renders lastError as "Sign-in failed", which '
            'would mislabel a storage failure even when it is not paired '
            'with a session');
  });

  test('logout clears persistenceError and isAnonymousSession', () async {
    final controller = AuthController(
      _StubAuthClient(),
      anonymousSessionClient: _StubAnonymousSessionClient(
        const AuthResult(token: 'anon-token', userId: 'anonymous'),
      ),
      sessionStore: _FailingSessionStore(failRead: true),
    );
    await controller.bootstrap();
    expect(controller.persistenceError, isNotNull);
    expect(controller.isAnonymousSession, isTrue);

    await controller.logout();

    expect(controller.persistenceError, isNull);
    expect(controller.isAnonymousSession, isFalse);
    expect(controller.isAuthenticated, isFalse);
  });
}
