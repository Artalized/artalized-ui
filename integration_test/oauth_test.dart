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
import 'package:integration_test/integration_test.dart';

import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/fake_auth_client.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_secure_session_store.dart';
import 'helpers/mock_server.dart';

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'TC-002: tapping the login button transitions to authenticated state '
    '(OAuth and server handshake mocked via FakeAuthClient)',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      final auth = FakeAuthClient(token: 'session-tok', userId: 'user-123');
      final store = FakeSecureSessionStore();

      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
          authClient: auth,
          sessionStore: store,
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
          projectApiService: FakeProjectApiService(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(WorkbenchNoProjectShell), findsNothing);

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pumpAndSettle();

      expect(find.byType(WorkbenchNoProjectShell), findsOneWidget);
      expect(find.byType(LoginScreen), findsNothing);
      expect(auth.loginCallCount, 1);
      // Session was persisted to secure storage on successful login.
      expect(store.writeCount, 1);
      expect(store.current?.sessionToken, 'session-tok');
      expect(store.current?.userId, 'user-123');
    },
  );

  testWidgets(
    'TC-003: a persisted session in secure storage skips the login screen on '
    'cold launch (no fresh OAuth flow invoked)',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      final auth = FakeAuthClient(token: 'fresh-tok', userId: 'fresh-user');
      // Pre-populate the secure store with a previously-persisted session.
      final store = FakeSecureSessionStore(
        initial: const PersistedSession(
          sessionToken: 'persisted-tok',
          userId: 'persisted-user',
        ),
      );

      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
          authClient: auth,
          sessionStore: store,
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
          projectApiService: FakeProjectApiService(),
        ),
      );
      await tester.pumpAndSettle();

      // Lands directly on WorkbenchNoProjectShell without ever showing LoginScreen and
      // without invoking the OAuth client.
      expect(find.byType(WorkbenchNoProjectShell), findsOneWidget);
      expect(find.byType(LoginScreen), findsNothing);
      expect(auth.loginCallCount, 0);
      // The persisted session was read once at bootstrap.
      expect(store.readCount, greaterThanOrEqualTo(1));
    },
  );

  testWidgets(
    'TC-004: sign-out clears the persisted session and a subsequent restart '
    'does not auto-login',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      final auth = FakeAuthClient(token: 'fresh-tok', userId: 'fresh-user');
      final store = FakeSecureSessionStore(
        initial: const PersistedSession(
          sessionToken: 'persisted-tok',
          userId: 'persisted-user',
        ),
      );

      // First mount: lands on WorkbenchNoProjectShell because of the persisted session.
      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
          authClient: auth,
          sessionStore: store,
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
          projectApiService: FakeProjectApiService(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(WorkbenchNoProjectShell), findsOneWidget);

      // Tap sign-out. Storage is cleared, login screen is shown.
      await tester.tap(find.byKey(WorkbenchNoProjectShell.signOutKey));
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(WorkbenchNoProjectShell), findsNothing);
      expect(store.clearCount, 1);
      expect(store.current, isNull);
      expect(auth.logoutCallCount, 1);

      // Simulate an app restart by mounting a fresh ArtalizedApp instance
      // backed by the SAME (now empty) secure storage. The login screen must
      // still be shown — no auto-login from a stale session.
      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
          authClient: auth,
          sessionStore: store,
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
          projectApiService: FakeProjectApiService(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(WorkbenchNoProjectShell), findsNothing);
      // Login was never called during the restart cycle.
      expect(auth.loginCallCount, 0);
    },
  );

  testWidgets(
    'TC-005: AuthGate routes any unauthenticated state to LoginScreen, '
    'regardless of the path that produced it',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      final auth = FakeAuthClient(token: 'session-tok', userId: 'user-1');
      final store = FakeSecureSessionStore();

      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
          authClient: auth,
          sessionStore: store,
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
          projectApiService: FakeProjectApiService(),
        ),
      );
      await tester.pumpAndSettle();

      // Path 1: cold launch with no session -> LoginScreen.
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(WorkbenchNoProjectShell), findsNothing);

      // Login -> WorkbenchNoProjectShell.
      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pumpAndSettle();
      expect(find.byType(WorkbenchNoProjectShell), findsOneWidget);

      // Path 2: programmatic logout -> back to LoginScreen.
      await tester.tap(find.byKey(WorkbenchNoProjectShell.signOutKey));
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(WorkbenchNoProjectShell), findsNothing);
    },
  );

  testWidgets(
    'TC-010: AuthGate does not flash LoginScreen while bootstrap is pending '
    'when a persisted session exists',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      final auth = FakeAuthClient(token: 'fresh-tok', userId: 'fresh-user');
      // Gate the secure-store read on a Completer so the bootstrap future
      // cannot resolve until we complete it. This is deterministic across
      // widget-test and live bindings — no clock-timing assumptions.
      final readGate = Completer<void>();
      final store = FakeSecureSessionStore(
        initial: const PersistedSession(
          sessionToken: 'persisted-tok',
          userId: 'persisted-user',
        ),
        readGate: readGate,
      );

      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
          authClient: auth,
          sessionStore: store,
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
          projectApiService: FakeProjectApiService(),
        ),
      );
      // Flush one frame — bootstrap is still awaiting the gate, so
      // AuthController.bootstrapped is false. AuthGate must render a blank
      // placeholder instead of LoginScreen (the pre-fix behavior).
      await tester.pump();
      expect(find.byType(LoginScreen), findsNothing);
      expect(find.byType(WorkbenchNoProjectShell), findsNothing);

      // Release the gate and settle — AuthGate now sees a persisted session
      // and routes to WorkbenchNoProjectShell without ever having shown LoginScreen.
      readGate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(WorkbenchNoProjectShell), findsOneWidget);
      expect(find.byType(LoginScreen), findsNothing);
      expect(auth.loginCallCount, 0);
    },
  );

  testWidgets(
    'TC-011: bootstrap() degrades gracefully when the secure store throws '
    '(app lands on LoginScreen instead of surfacing an unhandled future)',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      final auth = FakeAuthClient(token: 'fresh-tok', userId: 'fresh-user');
      final store = FakeSecureSessionStore(
        readError: StateError('libsecret unavailable'),
      );

      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
          authClient: auth,
          sessionStore: store,
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
          projectApiService: FakeProjectApiService(),
        ),
      );
      await tester.pumpAndSettle();

      // No auto-login, and the app is in a stable authenticated-capable state
      // instead of bubbling the storage error up as an unhandled future.
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(WorkbenchNoProjectShell), findsNothing);
      expect(auth.loginCallCount, 0);
    },
  );

  testWidgets(
    'TC-003: a build-misconfiguration sign-in failure renders distinctly '
    'from a generic sign-in failure',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      final auth = FakeAuthClient(shouldFailConfiguration: true);
      final store = FakeSecureSessionStore();

      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
          authClient: auth,
          sessionStore: store,
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
          projectApiService: FakeProjectApiService(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pumpAndSettle();

      // Stays on LoginScreen and renders the configuration-error text, not
      // the generic sign-in-failure text.
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byKey(LoginScreen.configurationErrorKey), findsOneWidget);
      expect(find.byKey(LoginScreen.signInErrorKey), findsNothing);
      expect(
        find.textContaining('This build is misconfigured'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'TC-003: a generic sign-in failure still renders the plain sign-in-failed '
    'text, not the configuration-error rendering',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      final auth = FakeAuthClient(shouldFail: true);
      final store = FakeSecureSessionStore();

      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
          authClient: auth,
          sessionStore: store,
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
          projectApiService: FakeProjectApiService(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pumpAndSettle();

      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byKey(LoginScreen.signInErrorKey), findsOneWidget);
      expect(find.byKey(LoginScreen.configurationErrorKey), findsNothing);
      expect(find.textContaining('Sign-in failed'), findsOneWidget);
    },
  );

  // TC-005 (REQ-UI-065 AC-005): the demo fake auth service driving this same
  // configuration-error rendering is covered by
  // `demo_auth_client_configuration_error_test.dart`, added alongside the
  // DemoAuthClient.raiseConfigurationError option.
}
