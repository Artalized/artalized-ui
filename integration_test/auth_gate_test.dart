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

import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/fake_auth_client.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Injected successful login unlocks protected content and /health stays unauthenticated',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      final auth = FakeAuthClient(token: 'token-xyz-123');

      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
          authClient: auth,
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

      await pumpUntil(
        tester,
        () => server.requestsFor('/health').isNotEmpty,
        description: '/health request after login',
      );

      final authorization =
          server.requestsFor('/health').first.header('authorization');
      // The session token travels in the WebSocket auth handshake. A header here would force a
      // CORS preflight in the browser.
      expect(authorization, isNull);
    },
  );

  testWidgets(
    'Logout returns to the login screen and clears protected content',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      final auth = FakeAuthClient();

      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
          authClient: auth,
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
          projectApiService: FakeProjectApiService(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pumpAndSettle();

      expect(find.byType(WorkbenchNoProjectShell), findsOneWidget);

      await tester.tap(find.byKey(WorkbenchNoProjectShell.signOutKey));
      await tester.pumpAndSettle();

      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(WorkbenchNoProjectShell), findsNothing);
      expect(auth.logoutCallCount, 1);
    },
  );

  testWidgets(
    'Logout still returns to the login screen when the client throws',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      final auth = FakeAuthClient(logoutShouldFail: true);

      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
          authClient: auth,
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
          projectApiService: FakeProjectApiService(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pumpAndSettle();

      expect(find.byType(WorkbenchNoProjectShell), findsOneWidget);

      await tester.tap(find.byKey(WorkbenchNoProjectShell.signOutKey));
      await tester.pumpAndSettle();

      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(WorkbenchNoProjectShell), findsNothing);
      expect(auth.logoutCallCount, 1);
    },
  );

  testWidgets(
    'Failed login keeps the user on the login screen and surfaces the error',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      final auth = FakeAuthClient(shouldFail: true);

      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
          authClient: auth,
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
      expect(find.byType(WorkbenchNoProjectShell), findsNothing);
      expect(find.textContaining('Sign-in failed'), findsOneWidget);
    },
  );
}
