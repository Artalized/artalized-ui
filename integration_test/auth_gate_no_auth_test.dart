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
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

/// Replies to the anonymous-session probe's `resume` frame exactly like a
/// real server does: `auth_ok` (carrying a shared anonymous session) when
/// [noAuth] is true, `auth_error` otherwise. The payload shape mirrors
/// `ui/test/web_socket_anonymous_session_client_test.dart`'s `_StubServer`,
/// which is the reference for the real server wire shape used by
/// `WebSocketAnonymousSessionClient`.
void _registerAuthHandshake(MockServer server, {required bool noAuth}) {
  server.respondToWebSocket('/', (session) async {
    final msg = await session.receiveJson();
    if (msg['type'] != 'resume') {
      return;
    }
    if (noAuth) {
      session.sendJson({
        'type': 'auth_ok',
        'session_token': 'anon-token',
        'user_id': 'anonymous',
        'principal': 'user',
      });
    } else {
      session.sendJson({
        'type': 'auth_error',
        'error': 'Missing required field: session_token',
      });
    }
  });
}

/// A [SecureSessionStore] whose `read()` always fails, simulating a libsecret
/// failure (e.g. on WSL/WSLg) without touching the real platform keyring.
class _ThrowingReadSessionStore implements SecureSessionStore {
  @override
  Future<PersistedSession?> read() async =>
      throw StateError('libsecret unavailable');

  @override
  Future<void> write(PersistedSession session) async {}

  @override
  Future<void> clear() async {}
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'No-auth server: full app pump reaches WorkbenchNoProjectShell without OAuth, '
    'and the no-auth banner stays visible on a screen pushed on top of it',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      _registerAuthHandshake(server, noAuth: true);
      addTearDown(server.stop);

      await tester.pumpWidget(
        ArtalizedApp(
          initialServerUrl: server.url,
          anonymousSessionClientFactory: (resolver) =>
              WebSocketAnonymousSessionClient(serverUrlResolver: resolver),
          projectApiService: FakeProjectApiService(),
          runningPipelinesApiServiceFactory: () =>
              FakeRunningPipelinesApiService(),
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
        ),
      );
      await tester.pumpAndSettle();

      // AC-002: reaches the authenticated experience without any OAuth round
      // trip -- no authClient.login() was ever invoked, and no LoginScreen
      // was ever shown.
      expect(find.byType(WorkbenchNoProjectShell), findsOneWidget);
      expect(find.byType(LoginScreen), findsNothing);

      // AC-004: the persistent no-auth indicator is visible on WorkbenchNoProjectShell.
      expect(find.byKey(SessionStatusBanner.noAuthBadgeKey), findsOneWidget);

      // AC-004: still visible on a screen pushed on top of WorkbenchNoProjectShell --
      // it lives above the Navigator, not inside any one screen's Scaffold.
      await tester.tap(find.byKey(WorkbenchNoProjectShell.settingsKey));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.byKey(SessionStatusBanner.noAuthBadgeKey), findsOneWidget);
    },
  );

  testWidgets(
    'Authenticating server: full app pump still shows the login screen, '
    'the no-auth banner is absent, and a real login still works',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      _registerAuthHandshake(server, noAuth: false);
      addTearDown(server.stop);

      final auth = FakeAuthClient();

      await tester.pumpWidget(
        ArtalizedApp(
          initialServerUrl: server.url,
          authClient: auth,
          anonymousSessionClientFactory: (resolver) =>
              WebSocketAnonymousSessionClient(serverUrlResolver: resolver),
          projectApiService: FakeProjectApiService(),
          runningPipelinesApiServiceFactory: () =>
              FakeRunningPipelinesApiService(),
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
        ),
      );
      await tester.pumpAndSettle();

      // AC-003: behaviour against an authenticating server is unchanged --
      // the login screen stands, and the no-auth path never weakens it.
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(WorkbenchNoProjectShell), findsNothing);
      expect(find.byKey(SessionStatusBanner.noAuthBadgeKey), findsNothing);

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pumpAndSettle();

      expect(find.byType(WorkbenchNoProjectShell), findsOneWidget);
      expect(auth.loginCallCount, 1);
      // A real sign-in is not an anonymous session, so the no-auth badge
      // must not appear for it.
      expect(find.byKey(SessionStatusBanner.noAuthBadgeKey), findsNothing);
    },
  );

  testWidgets(
    'Secure-store failure during bootstrap still permits the no-auth '
    'session and surfaces a notice distinct from "Sign-in failed"',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      _registerAuthHandshake(server, noAuth: true);
      addTearDown(server.stop);

      await tester.pumpWidget(
        ArtalizedApp(
          initialServerUrl: server.url,
          sessionStore: _ThrowingReadSessionStore(),
          anonymousSessionClientFactory: (resolver) =>
              WebSocketAnonymousSessionClient(serverUrlResolver: resolver),
          projectApiService: FakeProjectApiService(),
          runningPipelinesApiServiceFactory: () =>
              FakeRunningPipelinesApiService(),
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
        ),
      );
      await tester.pumpAndSettle();

      // AC-005: a session appropriate to the server's mode is still
      // permitted despite the storage failure.
      expect(find.byType(WorkbenchNoProjectShell), findsOneWidget);
      expect(find.byType(LoginScreen), findsNothing);

      // AC-005: the failure is surfaced, and worded distinctly from a
      // failed sign-in attempt.
      expect(
        find.byKey(SessionStatusBanner.persistenceErrorBannerKey),
        findsOneWidget,
      );
      expect(find.textContaining('Sign-in failed'), findsNothing);
    },
  );

  testWidgets(
    'Secure-store failure during bootstrap is still surfaced when the '
    'anonymous probe also fails and the user lands on the login screen',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      // AC-005's "and when it is not" branch: the server requires sign-in, so
      // the anonymous probe resolves to null after the read failure -- there
      // is no successful session to pair the persistence error with.
      _registerAuthHandshake(server, noAuth: false);
      addTearDown(server.stop);

      await tester.pumpWidget(
        ArtalizedApp(
          initialServerUrl: server.url,
          sessionStore: _ThrowingReadSessionStore(),
          anonymousSessionClientFactory: (resolver) =>
              WebSocketAnonymousSessionClient(serverUrlResolver: resolver),
          projectApiService: FakeProjectApiService(),
          runningPipelinesApiServiceFactory: () =>
              FakeRunningPipelinesApiService(),
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
        ),
      );
      await tester.pumpAndSettle();

      // No session follows the storage failure, so the user lands on the
      // login screen rather than WorkbenchNoProjectShell.
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(WorkbenchNoProjectShell), findsNothing);

      // AC-005: the persistence-error banner is still surfaced -- it must not
      // be silently dropped just because no session followed the failure --
      // and it reads distinctly from a rejected sign-in, since the user never
      // attempted one.
      expect(
        find.byKey(SessionStatusBanner.persistenceErrorBannerKey),
        findsOneWidget,
      );
      expect(find.textContaining('Sign-in failed'), findsNothing);
    },
  );
}
