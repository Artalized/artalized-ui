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

// REQ-UI-100 task-07: the compact shell's desktop-only way back, the
// searchable pack-grouped Launch destination and the labelled project
// switcher (TC-008, TC-009).

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_monitor_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/shell_navigation.dart';

const _projectOne = Project(
  id: 'proj-100-shell-a',
  name: 'Alpha Workspace',
  workspacePath: '/tmp/compact-100-a',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _projectTwo = Project(
  id: 'proj-100-shell-b',
  name: 'Beta Workspace',
  workspacePath: '/tmp/compact-100-b',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipelines = [
  Pipeline(
    id: 'pipe-demo',
    pipelineConfig: '.artalized/pipelines/demo.yaml',
    status: 'registered',
    pack: 'artalized/demo',
  ),
  Pipeline(
    id: 'pipe-ref',
    pipelineConfig: '.artalized/pipelines/ref.yaml',
    status: 'registered',
    pack: 'artalized/reference',
  ),
  Pipeline(
    id: 'pipe-mine',
    pipelineConfig: '.artalized/pipelines/mine.yaml',
    status: 'registered',
  ),
];

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

Future<void> _pumpAt(WidgetTester tester, Size size) async {
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  addTearDown(server.stop);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(
        initialProjects: const [_projectOne, _projectTwo],
      ),
      pipelineApiService: FakePipelineApiService(initialPipelines: _pipelines),
      pipelineOverviewApiServiceFactory: () =>
          FakePipelineOverviewApiService(initialPipelines: _pipelines),
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      monitorServiceFactory: (_, _) => FakePipelineMonitorApiService(),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await waitForWorkbench(tester);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-UI-100 AC-008: desktop-only way back', () {
    testWidgets('the placeholder offers Back, which returns to the landing destination', (
      tester,
    ) async {
      await _pumpAt(tester, const Size(1440, 900));
      await openRailDestination(tester, WorkbenchRail.settingsKey);
      expect(find.byType(SettingsScreen), findsOneWidget);

      tester.view.physicalSize = const Size(360, 800);
      await tester.pumpAndSettle();
      expect(
        find.byKey(WorkbenchPageBodyBuilder.desktopOnlyBodyKey),
        findsOneWidget,
      );
      expect(find.text('Back'), findsOneWidget);

      await tester.tap(find.byKey(WorkbenchPageBodyBuilder.desktopOnlyBackKey));
      await tester.pumpAndSettle();
      expect(
        find.byKey(WorkbenchPageBodyBuilder.desktopOnlyBodyKey),
        findsNothing,
      );
      // REQ-UI-111: the phone shell's landing destination is Overview.
      expect(find.byKey(ProjectOverviewTab.rootKey), findsOneWidget);
    });
  });

  group('REQ-UI-100 AC-008: Launch search and pack grouping', () {
    testWidgets('groups by pack with Other last and filters by name or pack', (
      tester,
    ) async {
      await _pumpAt(tester, const Size(360, 800));
      await openCompactDestination(tester, 'launch');

      final demo = tester.getTopLeft(
        find.byKey(const Key('compact-shell-launch-group-artalized/demo')),
      );
      final reference = tester.getTopLeft(
        find.byKey(const Key('compact-shell-launch-group-artalized/reference')),
      );
      final other = tester.getTopLeft(
        find.byKey(const Key('compact-shell-launch-group-Other')),
      );
      expect(demo.dy, lessThan(other.dy));
      expect(reference.dy, lessThan(other.dy));

      await tester.enterText(
        find.byKey(const Key('compact-shell-launch-search')),
        'reference',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('compact-shell-launch-group-artalized/reference')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('compact-shell-launch-group-artalized/demo')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('compact-shell-launch-group-Other')),
        findsNothing,
      );

      await tester.enterText(
        find.byKey(const Key('compact-shell-launch-search')),
        'zzz-no-such-thing',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('compact-shell-launch-no-match')),
        findsOneWidget,
      );
    });
  });

  group('REQ-UI-100 AC-009: labelled project switcher', () {
    testWidgets('the app bar shows the project name and a Switch label', (
      tester,
    ) async {
      await _pumpAt(tester, const Size(360, 800));
      final switcher = find.byKey(CompactShell.appBarProjectSwitcherKey);
      expect(
        find.descendant(of: switcher, matching: find.text('Switch')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: switcher, matching: find.text('Alpha Workspace')),
        findsOneWidget,
      );

      await tester.tap(find.text('Switch'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Beta Workspace').last);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: switcher, matching: find.text('Beta Workspace')),
        findsOneWidget,
      );
    });
  });
}
