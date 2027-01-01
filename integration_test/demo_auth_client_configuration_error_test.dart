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
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_secure_session_store.dart';
import 'helpers/mock_server.dart';

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'TC-005: DemoAuthClient.raiseConfigurationError drives the same '
    'build-misconfiguration rendering as the real OAuth guard '
    '(REQ-UI-065 AC-005)',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      final auth = DemoAuthClient(raiseConfigurationError: true);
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

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pumpAndSettle();

      // Same distinguishable rendering as the FakeAuthClient-driven case
      // (oauth_test.dart TC-003), proving the demo fake service is a valid
      // stand-in for exercising this path offline.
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
    'DemoAuthClient defaults to the happy path (offline demo behavior '
    'unchanged)',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      final auth = DemoAuthClient();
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

      expect(find.byType(WorkbenchNoProjectShell), findsOneWidget);
      expect(find.byType(LoginScreen), findsNothing);
    },
  );
}
