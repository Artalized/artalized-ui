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

import 'package:flutter/foundation.dart';

import 'anonymous_session_client.dart';
import 'auth_client.dart';
import 'local_session_client.dart';
import 'secure_session_store.dart';

/// Why the server ended a sign-in.
enum SignInEnd {
  /// The account may not use the server any more.
  removed,

  /// The account was signed out everywhere.
  signedOut,

  /// The server does not know the sign-in any more, such as after some weeks.
  unknown;

  /// The reason in the code that the server closed a connection with, or null
  /// when that says nothing about the sign-in.
  static SignInEnd? fromCloseCode(int? code) => switch (code) {
    4001 => SignInEnd.removed,
    4002 => SignInEnd.signedOut,
    _ => null,
  };

  /// The reason in the code of a refused sign-in.
  static SignInEnd fromErrorCode(Object? code) =>
      code == 'account_not_authorised' ? SignInEnd.removed : SignInEnd.unknown;
}

class AuthController extends ChangeNotifier {
  AuthController(
    this._client, {
    SecureSessionStore? sessionStore,
    AnonymousSessionClient? anonymousSessionClient,
    LocalSessionClient? localSessionClient,
    Duration sessionReadTimeout = const Duration(seconds: 5),
    Duration logoutStepTimeout = const Duration(seconds: 3),
    Duration anonymousRetryInterval = const Duration(seconds: 5),
  })  : _sessionStore = sessionStore,
        _anonymousSessionClient = anonymousSessionClient,
        _localSessionClient = localSessionClient,
        _sessionReadTimeout = sessionReadTimeout,
        _logoutStepTimeout = logoutStepTimeout,
        _anonymousRetryInterval = anonymousRetryInterval;

  final AuthClient _client;
  SecureSessionStore? _sessionStore;
  final AnonymousSessionClient? _anonymousSessionClient;
  final LocalSessionClient? _localSessionClient;

  // Bounds the keyring read below (see bootstrap()); overridable so a test
  // can exercise the hang-degrades-gracefully path without a real wait.
  final Duration _sessionReadTimeout;

  // Bounds each step of logout() that waits on something outside the app.
  final Duration _logoutStepTimeout;

  // How long to wait before asking a server again that gave no answer.
  final Duration _anonymousRetryInterval;

  // Pending while the server has not said yet whether it needs a sign-in.
  Timer? _anonymousRetry;

  Future<void>? _pendingLogout;

  String? _token;
  String? _userId;
  Object? _lastError;
  Object? _persistenceError;
  SignInEnd? _signInEnd;
  bool _isAnonymousSession = false;
  bool _bootstrapped = false;
  bool _bootstrapping = false;
  bool _disposed = false;

  // True from the moment login() starts until it finishes, fails, or is
  // cancelled. Both the single-flight guard and the login screen's progress
  // state read it.
  bool _loginInProgress = false;

  // Whether the pending sign-in waits for the user's browser.
  bool _loginWaitsForBrowser = false;

  // Identifies the current sign-in attempt so a result arriving after
  // cancelLogin() (or after a rebind) is discarded instead of signing the
  // user in.
  int _loginAttempt = 0;

  // Bumped by rebind() so a bootstrap still in flight for the previous
  // endpoint discards its result instead of applying it to the new one.
  int _generation = 0;

  @override
  void dispose() {
    _disposed = true;
    _anonymousRetry?.cancel();
    super.dispose();
  }

  /// Notifies unless the controller was disposed mid-flight.
  ///
  /// Every mutating path here awaits I/O — a keyring read, a network probe, an
  /// OAuth flow that runs for up to five minutes — so the widget tree can be
  /// torn down (window close, hot restart) before the await resumes.
  void _notifyIfAlive() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  String? get token => _token;
  String? get userId => _userId;

  /// Set only by a failed sign-in attempt (`login()`). Never populated by a
  /// secure-storage failure — see [persistenceError] for that, which is
  /// surfaced separately so a keyring problem is never mislabelled as
  /// "Sign-in failed".
  Object? get lastError => _lastError;

  /// Set when reading or writing the secure session store fails (e.g. a
  /// libsecret failure on Linux). Distinct from [lastError]: this can be set
  /// even when the session itself is fine — a no-auth or OAuth session that
  /// adopted successfully but could not be persisted still leaves the user
  /// authenticated, just unable to survive a restart, which is a different
  /// fact than a rejected sign-in.
  Object? get persistenceError => _persistenceError;

  /// Why the last sign-in ended, when it was not the person who ended it.
  SignInEnd? get signInEnd => _signInEnd;

  /// True while a sign-in is pending.
  bool get isLoginInProgress => _loginInProgress;

  /// True while a sign-in is waiting on the user in their browser.
  bool get isWaitingForBrowser => _loginInProgress && _loginWaitsForBrowser;

  /// Whether [signInLocally] makes sense for the active server.
  bool get canSignInLocally => _localSessionClient?.isOffered ?? false;

  bool get isAuthenticated => _token != null;
  bool get bootstrapped => _bootstrapped;

  /// True when the current session came from the no-auth server probe rather
  /// than a persisted store read or an explicit `login()`. Drives the
  /// top-level "No-auth mode" indicator — that session is scoped to this
  /// server run and was never written to secure storage (see [bootstrap]).
  bool get isAnonymousSession => _isAnonymousSession;

  /// Establishes the startup session. Call once at app startup (before
  /// building the widget tree) so the auth gate sees the resolved state on the
  /// first frame.
  ///
  /// A persisted session wins. Failing that, a no-auth server is asked for its
  /// shared anonymous session: sign-in is optional there, so gating the UI
  /// behind the login screen would lock the user out of a server that is
  /// willing to serve them. Last, a server on this computer is asked to let the
  /// app in as a program of its operator. Neither session is written
  /// to secure storage: the next start asks again, so a server that changed its
  /// mind in the meantime is obeyed.
  Future<void> bootstrap() async {
    if (_bootstrapped || _bootstrapping) {
      // The awaits below span a keyring read and a network probe, so a second
      // caller arriving in that window would otherwise re-run both and race on
      // the resolved session.
      return;
    }
    final store = _sessionStore;
    final anonymousClient = _anonymousSessionClient;
    final localClient = _localSessionClient;
    final generation = _generation;
    _bootstrapping = true;
    if (store == null && anonymousClient == null && localClient == null) {
      // Nothing to resolve, so complete synchronously and notify nobody — the
      // offline demo app and the widget tests take this path during initState,
      // before the provider tree that would receive the notification is built.
      _bootstrapped = true;
      _bootstrapping = false;
      return;
    }
    if (store != null) {
      try {
        // A libsecret/keyring backend can hang instead of throwing (observed
        // in headless/driver-launched sessions with no unlocked keyring), and
        // `store.read()` itself carries no timeout -- an uncaught hang here
        // would block bootstrap, and therefore the whole auth gate, forever.
        // The bounded timeout turns that hang into the same degrade-gracefully
        // path as a thrown keyring error, below.
        final persisted = await store.read().timeout(_sessionReadTimeout);
        if (generation != _generation) {
          return;
        }
        if (persisted != null) {
          _token = persisted.sessionToken;
          _userId = persisted.userId;
        }
      } catch (error) {
        // Secure storage is unavailable (e.g. libsecret failure on Linux) or
        // timed out. Degrade gracefully: leave the user unauthenticated so a
        // fresh OAuth flow (or the anonymous probe below) can proceed.
        // Recorded as `_persistenceError`, not `_lastError` — this is not a
        // rejected sign-in, and LoginScreen's "Sign-in failed" message must
        // not misreport it.
        if (generation != _generation) {
          return;
        }
        _persistenceError = error;
      }
    }
    if (_token == null && anonymousClient != null) {
      try {
        final anonymous = await anonymousClient.resolve();
        if (generation != _generation) {
          return;
        }
        if (anonymous != null) {
          _token = anonymous.token;
          _userId = anonymous.userId;
          _isAnonymousSession = true;
        }
      } catch (_) {
        // The probe is best-effort and the auth gate is held on a blank frame
        // behind it, so a client that throws must not escape here — that would
        // leave the app blank with no way forward. Fall through to the login
        // screen, exactly as a refusal does, and deliberately without recording
        // `_lastError`: the login screen renders that field as "Sign-in failed",
        // which would misreport a background probe as the user's own sign-in.
        // The server may only be slow or down for now, so keep asking.
        if (generation == _generation) {
          _scheduleAnonymousRetry();
        }
      }
    }
    if (generation != _generation) {
      return;
    }
    if (_token == null && localClient != null && localClient.isOffered) {
      try {
        final local = await localClient.signIn();
        if (generation != _generation) {
          return;
        }
        _token = local.token;
        _userId = local.userId;
      } catch (_) {
        // As above: the login screen stands, and offers this as a button that
        // does report why it failed.
        if (generation != _generation) {
          return;
        }
      }
    }
    _bootstrapped = true;
    _bootstrapping = false;
    _notifyIfAlive();
  }

  /// Asks the server for its anonymous session again later. Without this, a
  /// no-auth server that was slow once stays behind the login screen.
  void _scheduleAnonymousRetry() {
    _anonymousRetry?.cancel();
    if (!_disposed) {
      _anonymousRetry = Timer(_anonymousRetryInterval, _retryAnonymousSession);
    }
  }

  Future<void> _retryAnonymousSession() async {
    final client = _anonymousSessionClient;
    if (client == null || _token != null) {
      return;
    }
    if (_loginInProgress) {
      _scheduleAnonymousRetry();
      return;
    }
    final generation = _generation;
    AuthResult? anonymous;
    try {
      anonymous = await client.resolve();
    } catch (_) {
      if (generation == _generation) {
        _scheduleAnonymousRetry();
      }
      return;
    }
    if (anonymous == null ||
        generation != _generation ||
        _token != null ||
        _loginInProgress) {
      return;
    }
    _token = anonymous.token;
    _userId = anonymous.userId;
    _isAnonymousSession = true;
    _lastError = null;
    _notifyIfAlive();
  }

  /// Switches to another endpoint's session store and re-resolves the
  /// session. Unlike [logout] this never clears the previous store, so
  /// switching away from a server does not sign the user out of it.
  Future<void> rebind({required SecureSessionStore? sessionStore}) async {
    _generation++;
    _anonymousRetry?.cancel();
    _pendingLogout = null;
    _sessionStore = sessionStore;
    _token = null;
    _userId = null;
    _lastError = null;
    _persistenceError = null;
    _signInEnd = null;
    _isAnonymousSession = false;
    _bootstrapped = false;
    _bootstrapping = false;
    _loginAttempt++;
    _loginInProgress = false;
    _notifyIfAlive();
    await bootstrap();
  }

  /// Signs in with an account.
  Future<void> login() => _signIn(_client.login, waitsForBrowser: true);

  /// Signs in without an account on a server on this computer.
  Future<void> signInLocally() async {
    final localClient = _localSessionClient;
    if (localClient != null) {
      await _signIn(localClient.signIn, waitsForBrowser: false);
    }
  }

  Future<void> _signIn(
    Future<AuthResult> Function() requestSession, {
    required bool waitsForBrowser,
  }) async {
    if (_loginInProgress) {
      // Single-flight: a second sign-in would launch another browser tab and
      // open another loopback listener that each wait up to five minutes.
      return;
    }
    _lastError = null;
    _persistenceError = null;
    _signInEnd = null;
    _loginInProgress = true;
    _loginWaitsForBrowser = waitsForBrowser;
    final attempt = ++_loginAttempt;
    _notifyIfAlive();
    AuthResult result;
    try {
      result = await requestSession();
    } catch (error) {
      if (attempt != _loginAttempt) {
        // Cancelled (or rebound) while pending: not a failure to report.
        return;
      }
      _loginInProgress = false;
      _token = null;
      _userId = null;
      _lastError = error;
      _notifyIfAlive();
      return;
    }
    if (attempt != _loginAttempt) {
      // A callback that arrived after Cancel must not sign the user in.
      return;
    }
    _loginInProgress = false;
    // The sign-in itself succeeded — from here on a failure is a persistence
    // problem, not a rejected sign-in, so it must not discard the session or
    // populate `_lastError` (which LoginScreen renders as "Sign-in failed").
    _token = result.token;
    _userId = result.userId;
    _isAnonymousSession = false;
    final store = _sessionStore;
    if (store != null && waitsForBrowser) {
      try {
        await store.write(
          PersistedSession(
            sessionToken: result.token,
            userId: result.userId,
          ),
        );
      } catch (error) {
        _persistenceError = error;
      }
    }
    _notifyIfAlive();
  }

  /// Abandons the pending sign-in and returns to idle without recording an
  /// error. Also tells a [CancellableAuthClient] to stop waiting, so the
  /// loopback callback listener is closed rather than left open until the
  /// callback timeout.
  Future<void> cancelLogin() async {
    if (!_loginInProgress) {
      return;
    }
    _loginAttempt++;
    _loginInProgress = false;
    _notifyIfAlive();
    final client = _client;
    if (client is CancellableAuthClient) {
      try {
        await client.cancelLogin();
      } catch (_) {
        // Best-effort: the controller is already idle and the attempt is
        // discarded, so a client that fails to cancel cannot sign anyone in.
      }
    }
  }

  /// Signs the person out: ends the session on the server, then forgets it on
  /// this device. Every step is best-effort and limited in time, so the person
  /// is signed out within seconds also when the server or the keyring hangs.
  ///
  /// A call while a sign-out is pending joins it: every API service signs out
  /// when the server refuses its session, so several calls arrive at once.
  /// [because] is set when the server ended the sign-in; a reason that is known
  /// replaces [SignInEnd.unknown].
  Future<void> logout({SignInEnd? because}) {
    if (_token != null) {
      if (_pendingLogout == null) {
        _signInEnd = because;
      } else if (because != null && _signInEnd == SignInEnd.unknown) {
        _signInEnd = because;
      }
    }
    return _pendingLogout ??= _signOut();
  }

  Future<void> _signOut() async {
    final generation = _generation;
    final store = _sessionStore;
    final token = _token;
    final client = _client;
    if (token != null && client is SessionEndingAuthClient) {
      await _attemptLogoutStep(() => client.endSession(token));
    }
    await _attemptLogoutStep(client.logout);
    if (store != null) {
      await _attemptLogoutStep(store.clear);
    }
    if (generation != _generation) {
      // rebind() switched to another server meanwhile; its session stays.
      return;
    }
    _pendingLogout = null;
    _token = null;
    _userId = null;
    _lastError = null;
    _persistenceError = null;
    _isAnonymousSession = false;
    _notifyIfAlive();
  }

  Future<void> _attemptLogoutStep(Future<void> Function() step) async {
    try {
      await step().timeout(_logoutStepTimeout);
    } catch (_) {
      // Always return the person to the unauthenticated state.
    }
  }
}
