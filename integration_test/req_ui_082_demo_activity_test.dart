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

// REQ-UI-082 AC-008 / review finding bug-003: the offline demo's status bar
// must move on its own.
//
// The regression this guards crossed a seam that no unit test on either side
// could see: `DemoRunningPipelinesApiService` declared the two stream
// controllers `RunningPipelinesController` subscribes to but never fed them,
// so `WorkbenchActivityController`'s aggregates -- and therefore the status
// bar -- were frozen at their seeded values for the whole demo session while
// every fake still returned correct non-empty data. This test drives the
// REAL demo fakes through the REAL shell and asserts the rendered status bar
// values change with no user interaction at all after the project is opened.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

// Fast enough to observe several full loops inside a test's patience, while
// exercising the same ticker the demo-paced default drives.
const _testActivityPhase = Duration(milliseconds: 250);

String _textOf(WidgetTester tester, Key key) =>
    tester.widget<Text>(find.byKey(key)).data ?? '';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'TC-008: the offline demo shell\'s active-run and waiting-for-you '
    'status bar values change with no user action -- bug-003',
    (tester) async {
      await tester.pumpWidget(
        ArtalizedApp(
          authClient: DemoAuthClient(),
          httpClient: DemoHttpClient(),
          projectApiService: DemoProjectApiService(),
          pipelineApiService: DemoPipelineApiService(),
          pipelineLauncherApiService: DemoPipelineLauncherApiService(),
          editorApiService: DemoPipelineEditorApiService(),
          monitorServiceFactory: (_, _) => DemoPipelineMonitorApiService(),
          pipelineOverviewApiServiceFactory: () =>
              DemoPipelineOverviewApiService(),
          runningPipelinesApiServiceFactory: () =>
              DemoRunningPipelinesApiService(
                activityPhase: _testActivityPhase,
              ),
          packsApiServiceFactory: () => DemoPacksApiService(),
          incidentsApiServiceFactory: () => DemoIncidentsApiService(),
        ),
      );
      await pumpUntil(
        tester,
        () => find.byKey(LoginScreen.loginButtonKey).evaluate().isNotEmpty,
        description: 'demo login screen',
      );

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      // REQ-UI-120: launch opens the demo's home project directly (this
      // harness records no last active project); the seeded activity lives
      // in the Demo Project, so switch to it through the rail menu.
      await waitForWorkbench(tester);
      await switchProjectFromSidebar(tester, 'demo-project');
      await pumpUntil(
        tester,
        () =>
            find.byKey(WorkbenchShell.statusBarSlotKey).evaluate().isNotEmpty,
        description: 'workbench shell status bar mounted',
      );

      // From here on: no taps, no drags, no refresh -- only the passage of
      // time. Sample both live counters until each has been observed at more
      // than one value.
      final activeRunValues = <String>{};
      final waitingForYouValues = <String>{};
      await pumpUntil(
        tester,
        () {
          activeRunValues.add(
            _textOf(tester, WorkbenchStatusBar.activeRunCountKey),
          );
          waitingForYouValues.add(
            _textOf(tester, WorkbenchStatusBar.waitingForYouCountKey),
          );
          return activeRunValues.length > 1 && waitingForYouValues.length > 1;
        },
        timeout: const Duration(seconds: 30),
        step: const Duration(milliseconds: 50),
        description:
            'status bar active-run and waiting-for-you values to each take '
            'more than one distinct value with no user action',
      );

      expect(
        activeRunValues.length,
        greaterThan(1),
        reason: 'observed active-run values: $activeRunValues',
      );
      expect(
        waitingForYouValues.length,
        greaterThan(1),
        reason: 'observed waiting-for-you values: $waitingForYouValues',
      );
    },
  );
}
