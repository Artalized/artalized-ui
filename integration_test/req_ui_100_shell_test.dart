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

// REQ-UI-100 task-01: below `AppBreakpoints.expandedMin` the sidebar is an
// overlay (not inline) and the rail is icon-only (TC-001 shell half,
// TC-010 shell coverage).

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_packs_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_editor_api_service.dart';
import 'helpers/fake_pipeline_monitor_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/fake_secure_session_store.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

const _project = Project(
  id: 'proj-100-shell',
  name: 'Shell Project',
  workspacePath: '/tmp/shell-100',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'pipe-100-shell',
  pipelineConfig: '.artalized/pipelines/shell.yaml',
  status: 'registered',
);

const _run = PipelineRun(
  id: 'run-100-shell',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

Future<void> _pumpShellAt(WidgetTester tester, Size size) async {
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  addTearDown(server.stop);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(),
      sessionStore: FakeSecureSessionStore(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: const [_project]),
      pipelineApiService: FakePipelineApiService(
        initialPipelines: const [_pipeline],
      ),
      pipelineOverviewApiServiceFactory: () =>
          FakePipelineOverviewApiService(initialPipelines: const [_pipeline]),
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(
        pipelinesByProject: {
          _project.id: const [_pipeline],
        },
        runsByPipeline: {
          _pipeline.id: const [_run],
        },
      ),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      packsApiServiceFactory: () => FakePacksApiService(),
      monitorServiceFactory: (_, _) => FakePipelineMonitorApiService(),
      editorApiService: FakePipelineEditorApiService(),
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

  group('REQ-UI-100 AC-001: medium shell', () {
    testWidgets(
      'at 800 px the sidebar is an overlay that keeps the tab host full width '
      'and the scrim closes it',
      (tester) async {
        await _pumpShellAt(tester, const Size(800, 900));

        expect(find.byKey(WorkbenchShell.sidebarSlotKey), findsNothing);
        expect(find.byKey(WorkbenchShell.sidebarSplitterKey), findsNothing);
        final closedHostRect = tester.getRect(
          find.byKey(WorkbenchShell.pageHostSlotKey),
        );
        final railRight = tester.getRect(find.byKey(WorkbenchShell.railSlotKey)).right;
        final edgeBarRight = tester
            .getRect(find.byKey(WorkbenchShell.sidebarExpandToggleKey))
            .right;
        expect(closedHostRect.left, closeTo(edgeBarRight, 0.5));
        expect(edgeBarRight, greaterThan(railRight));

        await tester.tap(find.byKey(WorkbenchShell.sidebarExpandToggleKey));
        await tester.pumpAndSettle();
        expect(find.byKey(WorkbenchShell.sidebarSlotKey), findsOneWidget);
        expect(
          tester.getRect(find.byKey(WorkbenchShell.pageHostSlotKey)),
          closedHostRect,
          reason: 'the overlay must not shrink the tab host',
        );

        await tester.tapAt(
          tester.getTopRight(find.byKey(WorkbenchShell.sidebarScrimKey)) -
              const Offset(10, -100),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(WorkbenchShell.sidebarSlotKey), findsNothing);
      },
    );

    testWidgets('Escape and the collapse button close the overlay', (
      tester,
    ) async {
      await _pumpShellAt(tester, const Size(800, 900));
      await tester.tap(find.byKey(WorkbenchShell.sidebarExpandToggleKey));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(WorkbenchShell.sidebarSlotKey), findsNothing);

      await tester.tap(find.byKey(WorkbenchShell.sidebarExpandToggleKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(WorkbenchShell.sidebarCollapseToggleKey));
      await tester.pumpAndSettle();
      expect(find.byKey(WorkbenchShell.sidebarSlotKey), findsNothing);
    });

    testWidgets('opening a run from the overlaid sidebar closes it', (
      tester,
    ) async {
      await _pumpShellAt(tester, const Size(800, 900));
      await tester.tap(find.byKey(WorkbenchShell.sidebarExpandToggleKey));
      await tester.pumpAndSettle();
      final row = find.descendant(
        of: find.byKey(WorkbenchShell.sidebarSlotKey),
        matching: find.byType(WorkbenchRunRow),
      );
      await pumpUntil(
        tester,
        () => row.evaluate().isNotEmpty,
        description: 'the run in the sidebar',
      );
      await tester.tap(row);
      // Not `pumpAndSettle`: a running run keeps its indicator moving.
      await pumpUntil(
        tester,
        () => find.byType(PipelineMonitorScreen).evaluate().isNotEmpty,
        description: 'the run on screen',
      );
      expect(find.byKey(WorkbenchShell.sidebarSlotKey), findsNothing);
    });

    testWidgets('the rail is icon-only at 800 px and labelled at 1440 px', (
      tester,
    ) async {
      await _pumpShellAt(tester, const Size(800, 900));
      // The destination key carries the tooltip only while the rail is
      // icon-only; the label type says whether a label is drawn under it.
      Finder overviewTooltip() => find.descendant(
        of: find.byKey(WorkbenchRail.overviewKey),
        matching: find.byTooltip('Overview'),
      );
      NavigationRailLabelType? labelType() => tester
          .widget<NavigationRail>(
            find.descendant(
              of: find.byKey(WorkbenchShell.railSlotKey),
              matching: find.byType(NavigationRail),
            ),
          )
          .labelType;
      expect(find.byKey(WorkbenchRail.overviewKey), findsOneWidget);
      expect(overviewTooltip(), findsOneWidget);
      expect(labelType(), NavigationRailLabelType.none);

      tester.view.physicalSize = const Size(1440, 900);
      await tester.pumpAndSettle();
      expect(find.byKey(WorkbenchRail.overviewKey), findsOneWidget);
      expect(overviewTooltip(), findsNothing);
      expect(labelType(), NavigationRailLabelType.all);
      // Inline, resizable sidebar at expanded width.
      expect(find.byKey(WorkbenchShell.sidebarSlotKey), findsOneWidget);
      expect(find.byKey(WorkbenchShell.sidebarSplitterKey), findsOneWidget);
    });
  });
}
