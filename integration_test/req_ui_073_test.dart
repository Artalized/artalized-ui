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

// REQ-UI-073: client application distribution.
//
// AC-004 integration test — the login screen (the one pre-authentication
// screen in this app) renders the running build's own version and the
// public add-on API major it speaks, so a user can tell whether their
// client matches the deployment they are about to connect to before they
// sign in.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'AC-004: the login screen shows the build version and public API major',
    (tester) async {
      final versionInfo = AppVersionInfo(
        packageInfo: PackageInfo(
          appName: 'Artalized',
          packageName: 'com.artalized.artalizedUi',
          version: '1.2.3',
          buildNumber: '7',
        ),
      );

      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: () =>
              FakeRunningPipelinesApiService(),
          authClient: FakeAuthClient(),
          initialServerUrl: 'http://127.0.0.1:1',
          projectApiService: FakeProjectApiService(),
          appVersionInfo: versionInfo,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(LoginScreen), findsOneWidget);
      expect(
        find.byKey(LoginScreen.versionLabelKey),
        findsOneWidget,
        reason: 'AC-004: version + public API major reported pre-auth',
      );
      expect(
        find.text('v1.2.3 beta (unknown) - API major $kClientPublicApiMajor'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'the version label stays hidden while AppVersionInfo has not loaded yet',
    (tester) async {
      // Never resolves within the test -- exercises the null-label branch
      // (no version yet) without waiting on a real platform channel.
      final versionInfo = _NeverLoadingAppVersionInfo();

      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: () =>
              FakeRunningPipelinesApiService(),
          authClient: FakeAuthClient(),
          initialServerUrl: 'http://127.0.0.1:1',
          projectApiService: FakeProjectApiService(),
          appVersionInfo: versionInfo,
        ),
      );
      await tester.pump();

      expect(find.byKey(LoginScreen.versionLabelKey), findsNothing);
    },
  );
}

/// An [AppVersionInfo] whose async platform lookup is skipped entirely, so
/// [AppVersionInfo.displayLabel] stays `null` for the lifetime of the test.
class _NeverLoadingAppVersionInfo extends AppVersionInfo {
  _NeverLoadingAppVersionInfo()
      : super(
          packageInfo: PackageInfo(
            appName: '',
            packageName: '',
            version: '',
            buildNumber: '',
          ),
        );

  @override
  String? get version => null;

  @override
  String? get displayLabel => null;
}
