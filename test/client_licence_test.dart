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

// The client is Apache 2.0 licensed: the in-app licence page carries the
// repository's own LICENSE file, and no screen asks how the client is used.

import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/config/client_license.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

final _versionInfo = AppVersionInfo(
  packageInfo: PackageInfo(
    appName: 'Artalized',
    packageName: 'com.artalized.artalizedUi',
    version: '0.1.0',
    buildNumber: '1',
  ),
);

void main() {
  testWidgets('the licence page carries the repository licence file', (
    tester,
  ) async {
    registerClientLicense();

    final entry = await tester.runAsync(
      () => LicenseRegistry.licenses.firstWhere(
        (entry) => entry.packages.contains('artalized_ui'),
      ),
    );

    final shown = entry!.paragraphs.map((paragraph) => paragraph.text).join(' ');
    final file = File('LICENSE').readAsStringSync();
    String words(String text) => text.split(RegExp(r'\s+')).join(' ').trim();
    expect(words(shown), words(file));
    expect(shown, contains('Apache License'));
  });

  testWidgets('the About screen names the licence and offers no paid one', (
    tester,
  ) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<AppVersionInfo>.value(
        value: _versionInfo,
        child: const MaterialApp(home: AboutScreen()),
      ),
    );

    expect(find.text(clientLicenceName), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
  });

  testWidgets('the app opens on the sign-in screen without a licence question', (
    tester,
  ) async {
    await tester.pumpWidget(buildDemoApp(appVersionInfo: _versionInfo));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.byKey(LoginScreen.loginButtonKey).hitTestable(),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });
}
