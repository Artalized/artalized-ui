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
    'Editing the server URL causes requests to flow to the new URL without a restart',
    (tester) async {
      final initial = await MockServer.start();
      final replacement = await MockServer.start();
      initial.respondTo('/health', _okHealth);
      replacement.respondTo('/health', _okHealth);

      addTearDown(() async {
        await initial.stop();
        await replacement.stop();
      });

      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
          authClient: FakeAuthClient(),
          initialServerUrl: initial.url,
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
          projectApiService: FakeProjectApiService(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pumpAndSettle();

      await pumpUntil(
        tester,
        () => initial.requestsFor('/health').isNotEmpty,
        description: 'initial /health request',
      );

      await tester.tap(find.byKey(WorkbenchNoProjectShell.settingsKey));
      await tester.pumpAndSettle();

      expect(find.byType(SettingsScreen), findsOneWidget);

      await tester.enterText(
        find.byKey(SettingsScreen.serverUrlFieldKey),
        replacement.url,
      );
      await tester.tap(find.byKey(SettingsScreen.saveButtonKey));
      await tester.pumpAndSettle();

      await pumpUntil(
        tester,
        () => replacement.requestsFor('/health').isNotEmpty,
        description: 'replacement /health request',
      );

      expect(
        replacement.requestsFor('/health'),
        isNotEmpty,
        reason: 'updated URL must receive healthcheck requests',
      );
    },
  );

  testWidgets(
    'Entering an invalid URL shows an error and does not crash',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
          authClient: FakeAuthClient(),
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
          projectApiService: FakeProjectApiService(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(WorkbenchNoProjectShell.settingsKey));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(SettingsScreen.serverUrlFieldKey),
        'not a url',
      );
      await tester.tap(find.byKey(SettingsScreen.saveButtonKey));
      await tester.pumpAndSettle();

      expect(find.byKey(SettingsScreen.errorTextKey), findsOneWidget);
    },
  );

  testWidgets(
    'Non-http(s) schemes are rejected with an inline error',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
          authClient: FakeAuthClient(),
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
          projectApiService: FakeProjectApiService(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(WorkbenchNoProjectShell.settingsKey));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(SettingsScreen.serverUrlFieldKey),
        'ftp://example.com',
      );
      await tester.tap(find.byKey(SettingsScreen.saveButtonKey));
      await tester.pumpAndSettle();

      expect(find.byKey(SettingsScreen.errorTextKey), findsOneWidget);
    },
  );
}
