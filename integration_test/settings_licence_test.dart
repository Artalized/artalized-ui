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
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/fake_auth_client.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/mock_server.dart';

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

Future<void> _openLicencePage(
  WidgetTester tester,
  MockServer server,
  AppVersionInfo versionInfo,
) async {
  await tester.pumpWidget(
    ArtalizedApp(
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(),
      appVersionInfo: versionInfo,
    ),
  );
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(WorkbenchNoProjectShell.settingsKey));
  await tester.pumpAndSettle();

  expect(find.byType(SettingsScreen), findsOneWidget);

  await tester.ensureVisible(find.byKey(SettingsScreen.licenceButtonKey));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(SettingsScreen.licenceButtonKey));
  await tester.pumpAndSettle();
}

AppVersionInfo _versionInfo({String? buildCommit}) => AppVersionInfo(
      packageInfo: PackageInfo(
        appName: 'Artalized',
        packageName: 'com.artalized.artalizedUi',
        version: '0.1.0',
        buildNumber: '1',
      ),
      buildCommit: buildCommit,
    );

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'The client licence is reachable from Settings without leaving the app',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      await _openLicencePage(tester, server, _versionInfo());

      // showLicensePage pushes a route within the same MaterialApp -- it
      // must not leave the app (no new window/route outside the Navigator).
      expect(find.byType(LicensePage), findsOneWidget);

      // The client's own LICENSE file is registered as a LicenseEntry and
      // shown once its detail page is opened. `find.text('artalized_ui')`
      // also matches the app-title header text on this page, so target the
      // tappable package entry specifically.
      await tester.tap(find.widgetWithText(ListTile, 'artalized_ui'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Apache License'),
        findsWidgets,
      );
    },
  );

  testWidgets(
    'REQ-PLATFORM-056 AC-005 / REQ-PLATFORM-066 AC-006: the licence page shows the release version, beta label, build commit and API major',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      await _openLicencePage(
        tester,
        server,
        _versionInfo(buildCommit: 'abc1234'),
      );

      expect(find.byType(LicensePage), findsOneWidget);
      expect(
        find.text('v0.1.0 beta (abc1234) - API major $kClientPublicApiMajor'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'REQ-PLATFORM-056 AC-005: a build without a commit shows an explicit unknown marker',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      // This test build is compiled without --dart-define, so the commit is
      // the compile-time default and must surface as `unknown`, not blank.
      await _openLicencePage(tester, server, _versionInfo());

      expect(
        find.text('v0.1.0 beta (unknown) - API major $kClientPublicApiMajor'),
        findsOneWidget,
      );
    },
  );
}
