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

// REQ-PLATFORM-066 AC-007: the offline demo client shows the same beta label
// beside the version on its login screen as the real client does.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('the demo client login screen shows the beta label',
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

    await tester.pumpWidget(
      buildDemoApp(
        appVersionInfo: versionInfo,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final label = tester
        .widget<Text>(find.byKey(LoginScreen.versionLabelKey))
        .data!;
    expect(label, 'v0.1.0 beta (abc1234) - API major $kClientPublicApiMajor');
  });
}
