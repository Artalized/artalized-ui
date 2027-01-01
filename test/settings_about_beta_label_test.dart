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

// REQ-PLATFORM-066 AC-006/AC-005: the Settings About (licence) page shows the
// beta label beside the version and the add-on API major, reached by tapping
// the real Settings affordance.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import '../integration_test/helpers/fake_auth_client.dart';

Widget _settingsHarness(AppVersionInfo versionInfo) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthController>(
        create: (_) => AuthController(FakeAuthClient()),
      ),
      ChangeNotifierProvider<AppVersionInfo>.value(value: versionInfo),
      ChangeNotifierProvider<ServerConfig>(
        create: (_) => ServerConfig(initialUrl: 'http://localhost:8765'),
      ),
      ChangeNotifierProvider<ThemeModeController>(
        create: (_) => ThemeModeController(),
      ),
    ],
    child: const MaterialApp(home: SettingsScreen()),
  );
}

void main() {
  testWidgets('the Settings About page shows the beta label beside the version',
      (tester) async {
    final versionInfo = AppVersionInfo(
      packageInfo: PackageInfo(
        appName: 'Artalized',
        packageName: 'com.artalized.artalizedUi',
        version: '0.1.0',
        buildNumber: '1',
      ),
      buildCommit: 'abc1234',
    );

    await tester.pumpWidget(_settingsHarness(versionInfo));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(SettingsScreen.licenceButtonKey));
    await tester.tap(find.byKey(SettingsScreen.licenceButtonKey));
    await tester.pumpAndSettle();

    expect(find.byType(LicensePage), findsOneWidget);
    const expected = 'v0.1.0 beta (abc1234) - API major $kClientPublicApiMajor';
    expect(find.text(expected), findsOneWidget);
    expect(find.textContaining(r'${'), findsNothing);
    expect(find.textContaining('{{'), findsNothing);
  });
}
