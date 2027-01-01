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

String _dialogPayload(WidgetTester tester) => tester
    .widget<PairingQrView>(find.byKey(PairingQrDialog.qrKey))
    .payload;

Future<void> _openPairDialog(WidgetTester tester) async {
  await tester.tap(find.byKey(SettingsScreen.pairDeviceKey));
  await tester.pumpAndSettle();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Pair a device shows the active address and no secret', (
    tester,
  ) async {
    final first = await MockServer.start();
    final second = await MockServer.start();
    first.respondTo('/health', _okHealth);
    second.respondTo('/health', _okHealth);
    addTearDown(() async {
      await first.stop();
      await second.stop();
    });

    await tester.pumpWidget(
      ArtalizedApp(
        runningPipelinesApiServiceFactory: () =>
            FakeRunningPipelinesApiService(),
        authClient: FakeAuthClient(token: 'fake-token-abc', userId: 'test-user'),
        initialServerUrl: first.url,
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

    await _openPairDialog(tester);
    expect(_dialogPayload(tester), first.url);
    await tester.tap(find.byKey(PairingQrDialog.closeKey));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(SettingsScreen.serverUrlFieldKey),
      second.url,
    );
    await tester.tap(find.byKey(SettingsScreen.saveButtonKey));
    await tester.pumpAndSettle();

    await _openPairDialog(tester);
    final payload = _dialogPayload(tester);
    expect(payload, second.url);
    expect(payload, isNot(contains('fake-token-abc')));
    expect(payload, isNot(contains('test-user')));
    expect(payload, isNot(contains('@')));
    expect(payload, isNot(contains('?')));
    expect(payload, isNot(contains('#')));
    await tester.tap(find.byKey(PairingQrDialog.closeKey));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(SettingsScreen.serverUrlFieldKey),
      first.url,
    );
    await tester.tap(find.byKey(SettingsScreen.saveButtonKey));
    await tester.pump();
    expect(find.text('Server URL updated'), findsWidgets);
  });
}
