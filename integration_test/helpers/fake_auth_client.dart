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

class FakeAuthClient implements CancellableAuthClient {
  FakeAuthClient({
    this.token = 'fake-token-abc',
    this.userId = 'test-user',
    this.shouldFail = false,
    this.shouldFailConfiguration = false,
    this.logoutShouldFail = false,
    this.holdLogin = false,
  });

  final String token;
  final String userId;
  final bool shouldFail;

  /// When true, [login] throws [AuthConfigurationException] instead of the
  /// plain [AuthException] `shouldFail` produces — drives the sign-in
  /// screen's build-misconfiguration rendering (REQ-UI-065 AC-003) without
  /// depending on the real `OAuthAuthClient` guard.
  final bool shouldFailConfiguration;
  final bool logoutShouldFail;

  /// When true, [login] stays pending (a sign-in waiting on the browser) until
  /// the test calls [completeLogin] or [failLogin], or the user cancels --
  /// REQ-BUG-014's in-progress, cancelled and failed states, deterministically.
  final bool holdLogin;

  int loginCallCount = 0;
  int logoutCallCount = 0;
  int cancelCallCount = 0;

  Completer<AuthResult>? _pendingLogin;

  /// Resolves the held [login] with a successful session.
  void completeLogin() =>
      _pendingLogin?.complete(AuthResult(token: token, userId: userId));

  /// Rejects the held [login], e.g. a browser-launch failure or a timeout.
  void failLogin(Object error) => _pendingLogin?.completeError(error);

  @override
  Future<void> cancelLogin() async {
    cancelCallCount++;
    final pending = _pendingLogin;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(AuthCancelledException());
    }
  }

  @override
  Future<AuthResult> login() async {
    loginCallCount++;
    if (holdLogin) {
      final pending = Completer<AuthResult>();
      _pendingLogin = pending;
      return pending.future;
    }
    if (shouldFailConfiguration) {
      throw AuthConfigurationException('injected configuration failure');
    }
    if (shouldFail) {
      throw AuthException('injected failure');
    }
    return AuthResult(token: token, userId: userId);
  }

  @override
  Future<void> logout() async {
    logoutCallCount++;
    if (logoutShouldFail) {
      throw AuthException('injected logout failure');
    }
  }
}
