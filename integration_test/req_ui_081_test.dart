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
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/shell_navigation.dart';

// REQ-UI-081 AC-002 (live half) + AC-005 (header half): the dark-default
// theme, the live Dark/Light/Follow-system switch (no restart, every open
// screen re-themes) and the caption-style section header (no tinted band)
// all have to be observed through a genuinely live `MaterialApp`, not a
// unit-level `ThemeData` assertion -- that is what `app_theme_test.dart`
// (Task 06) already covers. Modeled on `settings_licence_test.dart` and
// `server_url_test.dart`, the sanctioned "change a setting, assert the app
// reacts" harness for this codebase.

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

const _testProject = Project(
  id: 'proj-081',
  name: 'Theme Project',
  workspacePath: '/tmp/theme-project',
  createdAt: '2026-04-27T00:00:00Z',
  updatedAt: '2026-04-27T00:00:00Z',
  status: 'idle',
);

/// The ambient resolved brightness for the screen currently holding [type],
/// read through the live widget tree rather than assumed from which
/// `ThemeMode` was last selected -- that indirection is the entire point of
/// asserting on "does the open screen actually re-theme", not on the
/// controller's own state.
Brightness _currentBrightness(WidgetTester tester, Type type) =>
    Theme.of(tester.element(find.byType(type))).brightness;

AppTokens _currentTokens(WidgetTester tester, Type type) =>
    Theme.of(tester.element(find.byType(type))).extension<AppTokens>()!;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Dark is the default and theme switching re-themes live',
    (tester) async {
      // Start with no persisted theme-mode preference so the dark default is
      // genuinely exercised, not merely re-confirmed from a prior run.
      SharedPreferences.setMockInitialValues(<String, Object>{});

      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
          authClient: FakeAuthClient(),
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
          projectApiService: FakeProjectApiService(initialProjects: [_testProject]),
          pipelineApiService: FakePipelineApiService(),
          pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(),
          incidentsApiServiceFactory: () => FakeIncidentsApiService(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pumpAndSettle();

      await waitForWorkbench(tester);
      expect(find.byType(WorkbenchShell), findsOneWidget);

      // 1. Dark by default.
      expect(_currentBrightness(tester, WorkbenchShell), Brightness.dark);
      expect(_currentTokens(tester, WorkbenchShell), same(AppTokens.dark));

      // AC-005's "section headers paint no tinted band" property is proven
      // at the unit level in `app_theme_test.dart`: REQ-UI-086 removed
      // ProjectOverviewTab's caption headers and REQ-UI-120 removed the
      // pre-workbench screen that still used the shared `SectionHeader`, so
      // no screen reachable from here renders one any more.
      //
      // 2. Live switch, no restart: reach Settings, select Light, and
      // assert the change is visible on SettingsScreen itself with no
      // second pumpWidget call anywhere in this test.
      await openRailDestination(tester, WorkbenchRail.settingsKey);
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(_currentBrightness(tester, SettingsScreen), Brightness.dark);

      await tester.tap(find.byKey(SettingsScreen.themeModeLightKey));
      await tester.pumpAndSettle();
      expect(_currentBrightness(tester, SettingsScreen), Brightness.light);
      expect(_currentTokens(tester, SettingsScreen), same(AppTokens.light));

      // 4. Persistence: the setting outlives the session -- assert against
      // a *fresh* ThemeModePreferences instance, not the live controller.
      expect(await ThemeModePreferences().load(), ThemeMode.light);

      // 2 continued: the already-open shell (built under the dark theme,
      // never rebuilt via pumpWidget) now resolves the light ramp too -- the
      // "re-themes every open screen" claim.
      expect(_currentBrightness(tester, WorkbenchShell), Brightness.light);
      expect(_currentTokens(tester, WorkbenchShell), same(AppTokens.light));

      // 3. Follow system: select System, then drive the platform brightness
      // both ways and assert the resolved theme tracks it live.
      await openRailDestination(tester, WorkbenchRail.settingsKey);
      await tester.tap(find.byKey(SettingsScreen.themeModeSystemKey));
      await tester.pumpAndSettle();

      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pumpAndSettle();
      expect(_currentBrightness(tester, SettingsScreen), Brightness.dark);

      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await tester.pumpAndSettle();
      expect(_currentBrightness(tester, SettingsScreen), Brightness.light);

      expect(await ThemeModePreferences().load(), ThemeMode.system);
    },
  );
}
