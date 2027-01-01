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

// REQ-UI-088 AC-005 -- integration-test coverage for the sign-in tagline
// (AC-004), the sign-in brand mark (AC-007), and the project-aware
// window/tab title (AC-002).
//
// AC-001's native platform-metadata strings and AC-003's icons have no
// Dart-visible surface -- they are covered by build verification and manual
// test-plan entries (TC-001, TC-004) instead. This suite never greps native
// source files to stand in for that.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/shell_navigation.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('REQ-UI-088: sign-in tagline (AC-004)', () {
    const firstHalf = 'Deterministic orchestration,\n';
    const secondHalf = 'non-deterministic intelligence';

    testWidgets(
      'renders the keyed house-style tagline, split at the comma between '
      'muted and accent text, replacing the old generic subtitle',
      (tester) async {
        await tester.pumpWidget(
          ArtalizedApp(
            runningPipelinesApiServiceFactory: () =>
                FakeRunningPipelinesApiService(),
            authClient: FakeAuthClient(),
            initialServerUrl: 'http://127.0.0.1:1',
            projectApiService: FakeProjectApiService(),
          ),
        );
        await tester.pumpAndSettle();

        final taglineFinder = find.byKey(LoginScreen.taglineKey);
        expect(taglineFinder, findsOneWidget);
        final richText = tester.widget<Text>(taglineFinder);
        final span = richText.textSpan! as TextSpan;
        final spans = span.children!.cast<TextSpan>();
        expect(spans[0].text, firstHalf);
        expect(spans[1].text, secondHalf);
        expect(
          spans[0].style?.color,
          isNot(spans[1].style?.color),
          reason: 'the two halves must be styled with different colours '
              '(textMuted / accentText), per doc/house-style.md',
        );
        expect(
          find.text('Sign in to access your workspace'),
          findsNothing,
          reason: 'the old subtitle must be replaced, not stacked alongside '
              'the new tagline',
        );
      },
    );
  });

  group('REQ-UI-088: sign-in brand mark (AC-007)', () {
    testWidgets(
      'renders the keyed house-style wordmark lockup (art-AI-zed)',
      (tester) async {
        await tester.pumpWidget(
          ArtalizedApp(
            runningPipelinesApiServiceFactory: () =>
                FakeRunningPipelinesApiService(),
            authClient: FakeAuthClient(),
            initialServerUrl: 'http://127.0.0.1:1',
            projectApiService: FakeProjectApiService(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(LoginScreen.brandMarkKey), findsOneWidget);
      },
    );

    testWidgets(
      'renders in the offline demo build as well',
      (tester) async {
        await tester.pumpWidget(buildDemoApp());
        await tester.pumpAndSettle();

        expect(find.byKey(LoginScreen.brandMarkKey), findsOneWidget);
      },
    );
  });

  group('REQ-UI-088: project-aware window title (AC-002)', () {
    test('buildWindowTitle returns the plain brand name with no project', () {
      expect(buildWindowTitle(null), 'Artalized');
      expect(buildWindowTitle(''), 'Artalized');
      expect(buildWindowTitle('   '), 'Artalized');
    });

    test('buildWindowTitle scopes the title to the given project', () {
      final title = buildWindowTitle('Demo project');
      expect(title, 'Artalized — Demo project');
      // Assert the separator's actual code point so a look-alike en dash
      // or hyphen cannot pass this test.
      expect(title.codeUnitAt(10), 0x2014);
    });

    test(
      'WindowTitleController tracks push/pop of the topmost project scope',
      () {
        final controller = WindowTitleController();
        expect(controller.title, 'Artalized');

        controller.pushProject('Demo project');
        expect(controller.title, 'Artalized — Demo project');

        controller.popProject('Demo project');
        expect(controller.title, 'Artalized');
      },
    );
  });

  group('REQ-UI-088: project-aware title on a live project scope', () {
    testWidgets(
      'launch opens the demo project and the shared WindowTitleController '
      'names it',
      (tester) async {
        // The demo remembers the last active project through real
        // SharedPreferences, which survives across test processes: start
        // clean so launch deterministically opens the Demo Project.
        SharedPreferences.setMockInitialValues(<String, Object>{});
        await tester.pumpWidget(buildDemoApp());
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(LoginScreen.loginButtonKey));
        // REQ-UI-120: launch opens the offline demo's project directly, so
        // there is no pre-project "Artalized" phase to observe.
        await waitForWorkbench(tester);

        final controller = tester
            .element(find.byType(WorkbenchShell))
            .read<WindowTitleController>();
        expect(controller.title, 'Artalized — Demo Project');
      },
    );
  });
}
