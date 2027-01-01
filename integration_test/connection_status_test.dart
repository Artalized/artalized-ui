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

MockResponse _downHealth(MockRequest _) =>
    const MockResponse(statusCode: 503, body: 'unavailable');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Client shows disconnect status and auto-reconnects when server returns',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
          authClient: FakeAuthClient(),
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 150),
          connectionRequestTimeout: const Duration(milliseconds: 500),
          projectApiService: FakeProjectApiService(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pumpAndSettle();

      await pumpUntil(
        tester,
        () => find.text('Disconnected — retrying').evaluate().isEmpty &&
            find.text('Connecting to server...').evaluate().isEmpty,
        description: 'initial connected state',
      );

      server.respondTo('/health', _downHealth);

      await pumpUntil(
        tester,
        () => find.text('Disconnected — retrying').evaluate().isNotEmpty,
        description: 'disconnected banner after server goes down',
      );

      expect(find.byType(WorkbenchNoProjectShell), findsOneWidget);

      server.respondTo('/health', _okHealth);

      await pumpUntil(
        tester,
        () => find.text('Disconnected — retrying').evaluate().isEmpty,
        description: 'auto-reconnect after server returns',
      );

      expect(find.byType(WorkbenchNoProjectShell), findsOneWidget);
    },
  );

  testWidgets(
    'Client survives when the server is fully stopped (TCP failure)',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      var stopped = false;
      addTearDown(() async {
        if (!stopped) {
          await server.stop();
        }
      });

      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
          authClient: FakeAuthClient(),
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 150),
          connectionRequestTimeout: const Duration(milliseconds: 500),
          projectApiService: FakeProjectApiService(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pumpAndSettle();

      await pumpUntil(
        tester,
        () => find.text('Disconnected — retrying').evaluate().isEmpty &&
            find.text('Connecting to server...').evaluate().isEmpty,
        description: 'initial connected state',
      );

      await server.stop();
      stopped = true;

      await pumpUntil(
        tester,
        () => find.text('Disconnected — retrying').evaluate().isNotEmpty,
        description: 'disconnected banner after TCP-level failure',
        timeout: const Duration(seconds: 6),
      );

      expect(find.byType(WorkbenchNoProjectShell), findsOneWidget);
    },
  );
}
