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

/// REQ-BUG-014: the controller's in-flight sign-in state.
class _HeldClient implements CancellableAuthClient {
  int loginCalls = 0;
  int cancelCalls = 0;
  Completer<AuthResult>? pending;

  @override
  Future<AuthResult> login() {
    loginCalls++;
    final completer = Completer<AuthResult>();
    pending = completer;
    return completer.future;
  }

  @override
  Future<void> cancelLogin() async {
    cancelCalls++;
  }

  @override
  Future<void> logout() async {}
}

void main() {
  test('AC-001: isLoginInProgress is true while the sign-in is pending', () async {
    final client = _HeldClient();
    final controller = AuthController(client);
    expect(controller.isLoginInProgress, isFalse);

    final sign = controller.login();
    expect(controller.isLoginInProgress, isTrue);

    client.pending!.complete(const AuthResult(token: 't', userId: 'u'));
    await sign;
    expect(controller.isLoginInProgress, isFalse);
    expect(controller.isAuthenticated, isTrue);
  });

  test('AC-003: a second login() while one is pending starts nothing', () async {
    final client = _HeldClient();
    final controller = AuthController(client);

    final first = controller.login();
    await controller.login();
    await controller.login();

    expect(client.loginCalls, 1);
    client.pending!.complete(const AuthResult(token: 't', userId: 'u'));
    await first;
  });

  test('AC-002: cancelLogin returns to idle with no error and tells the client',
      () async {
    final client = _HeldClient();
    final controller = AuthController(client);

    final sign = controller.login();
    await controller.cancelLogin();

    expect(controller.isLoginInProgress, isFalse);
    expect(controller.lastError, isNull);
    expect(client.cancelCalls, 1);

    client.pending!.completeError(AuthCancelledException());
    await sign;
    expect(controller.lastError, isNull,
        reason: 'a cancelled sign-in is not a failure');
  });

  test('AC-002: a sign-in result arriving after Cancel does not sign in',
      () async {
    final client = _HeldClient();
    final controller = AuthController(client);

    final sign = controller.login();
    await controller.cancelLogin();
    client.pending!.complete(const AuthResult(token: 't', userId: 'u'));
    await sign;

    expect(controller.isAuthenticated, isFalse);
    expect(controller.isLoginInProgress, isFalse);
  });

  test('AC-002: after Cancel a fresh sign-in can start and the abandoned '
      'attempt finishing late does not disturb it', () async {
    final client = _HeldClient();
    final controller = AuthController(client);

    final first = controller.login();
    final abandoned = client.pending!;
    await controller.cancelLogin();
    final second = controller.login();

    expect(client.loginCalls, 2);
    expect(controller.isLoginInProgress, isTrue);

    abandoned.complete(const AuthResult(token: 'old', userId: 'old'));
    await first;
    expect(controller.isAuthenticated, isFalse);
    expect(controller.isLoginInProgress, isTrue);

    client.pending!.complete(const AuthResult(token: 'new', userId: 'new'));
    await second;
    expect(controller.token, 'new');
  });

  test('AC-004: a failed sign-in clears the in-progress state and records the '
      'error', () async {
    final client = _HeldClient();
    final controller = AuthController(client);

    final sign = controller.login();
    client.pending!.completeError(AuthException('Failed to launch system browser'));
    await sign;

    expect(controller.isLoginInProgress, isFalse);
    expect(controller.lastError, isA<AuthException>());
  });
}
