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

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/fake_secure_session_store.dart';
import 'helpers/mock_server.dart';

/// REQ-BUG-014: the rendered login screen gives feedback while the Google
/// sign-in is in progress. Every case taps the real Sign in with Google button
/// rather than calling `AuthController.login()`.
MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

Future<void> _showLoginScreen(
  WidgetTester tester,
  AuthClient authClient,
) async {
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  addTearDown(server.stop);

  await tester.pumpWidget(
    ArtalizedApp(
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
      authClient: authClient,
      sessionStore: FakeSecureSessionStore(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.byType(LoginScreen), findsOneWidget);
}

bool _signInButtonEnabled(WidgetTester tester) => tester
    .widget<FilledButton>(find.byKey(LoginScreen.loginButtonKey))
    .enabled;

void _expectIdle(WidgetTester tester) {
  expect(find.byKey(LoginScreen.signInProgressKey), findsNothing);
  expect(find.byKey(LoginScreen.cancelSignInKey), findsNothing);
  expect(_signInButtonEnabled(tester), isTrue);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'TC-001/TC-003: a pending sign-in shows the browser message, disables the '
    'button and ignores repeat clicks and key presses',
    (tester) async {
      final auth = FakeAuthClient(holdLogin: true);
      await _showLoginScreen(tester, auth);
      _expectIdle(tester);

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pump();

      expect(find.byKey(LoginScreen.signInProgressKey), findsOneWidget);
      expect(
        find.textContaining('Finish signing in in your browser'),
        findsOneWidget,
      );
      expect(find.byKey(LoginScreen.cancelSignInKey), findsOneWidget);
      expect(_signInButtonEnabled(tester), isFalse);
      expect(auth.loginCallCount, 1);

      await tester.tap(find.byKey(LoginScreen.loginButtonKey), warnIfMissed: false);
      await tester.tap(find.byKey(LoginScreen.loginButtonKey), warnIfMissed: false);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();

      expect(auth.loginCallCount, 1,
          reason: 'repeat clicks and key presses must start no new sign-in');

      auth.completeLogin();
      await tester.pumpAndSettle();
      expect(find.byType(WorkbenchNoProjectShell), findsOneWidget);
    },
  );

  testWidgets(
    'TC-002: Cancel stops waiting and returns the screen to idle without an '
    'error',
    (tester) async {
      final auth = FakeAuthClient(holdLogin: true);
      await _showLoginScreen(tester, auth);

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pump();
      expect(find.byKey(LoginScreen.signInProgressKey), findsOneWidget);

      await tester.tap(find.byKey(LoginScreen.cancelSignInKey));
      await tester.pumpAndSettle();

      _expectIdle(tester);
      expect(find.byKey(LoginScreen.signInErrorKey), findsNothing);
      expect(find.textContaining('Sign-in failed'), findsNothing);
      expect(auth.cancelCallCount, 1);

      // The user can sign in again after cancelling.
      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pump();
      expect(auth.loginCallCount, 2);
      expect(find.byKey(LoginScreen.signInProgressKey), findsOneWidget);
    },
  );

  testWidgets(
    'TC-004: a failed browser launch replaces the progress message with an '
    'error and re-enables the button',
    (tester) async {
      final auth = FakeAuthClient(holdLogin: true);
      await _showLoginScreen(tester, auth);

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pump();
      expect(find.byKey(LoginScreen.signInProgressKey), findsOneWidget);

      auth.failLogin(AuthException('Failed to launch system browser for OAuth flow'));
      await tester.pumpAndSettle();

      expect(find.byKey(LoginScreen.signInProgressKey), findsNothing);
      expect(find.byKey(LoginScreen.cancelSignInKey), findsNothing);
      expect(find.byKey(LoginScreen.signInErrorKey), findsOneWidget);
      expect(
        find.textContaining('Failed to launch system browser'),
        findsOneWidget,
      );
      expect(_signInButtonEnabled(tester), isTrue);
    },
  );

  testWidgets(
    'TC-004: a sign-in timeout replaces the progress message with an error '
    'and re-enables the button',
    (tester) async {
      final auth = FakeAuthClient(holdLogin: true);
      await _showLoginScreen(tester, auth);

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pump();

      auth.failLogin(AuthException('Timed out waiting for OAuth callback after 300s'));
      await tester.pumpAndSettle();

      expect(find.byKey(LoginScreen.signInProgressKey), findsNothing);
      expect(find.textContaining('Timed out waiting for OAuth callback'),
          findsOneWidget);
      expect(_signInButtonEnabled(tester), isTrue);
    },
  );

  testWidgets(
    'TC-005: the demo fake sign-in shows the in-progress state, honours '
    'Cancel, and can drive the browser-launch failure',
    (tester) async {
      // Held pending long enough to observe and cancel.
      final cancellable = DemoAuthClient(signInDelay: const Duration(seconds: 30));
      await _showLoginScreen(tester, cancellable);

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pump();
      expect(find.byKey(LoginScreen.signInProgressKey), findsOneWidget);
      expect(_signInButtonEnabled(tester), isFalse);

      await tester.tap(find.byKey(LoginScreen.cancelSignInKey));
      await tester.pumpAndSettle();
      _expectIdle(tester);
      expect(find.byKey(LoginScreen.signInErrorKey), findsNothing);
    },
  );

  testWidgets(
    'TC-005: the demo fake sign-in completes after its delay and can fail '
    'the browser launch',
    (tester) async {
      final failing = DemoAuthClient(
        signInDelay: const Duration(milliseconds: 300),
        failBrowserLaunch: true,
      );
      await _showLoginScreen(tester, failing);

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pump();
      expect(find.byKey(LoginScreen.signInProgressKey), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();

      expect(find.byKey(LoginScreen.signInProgressKey), findsNothing);
      expect(find.byKey(LoginScreen.signInErrorKey), findsOneWidget);
      expect(_signInButtonEnabled(tester), isTrue);
    },
  );
}
