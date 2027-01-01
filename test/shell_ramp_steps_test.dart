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

// REQ-UI-101 AC-002: the shell's chrome regions (sidebar, bottom panel,
// status bar) each paint the ramp step task-03 assigned them, in both
// themes -- not a Material default (`canvasColor` or
// `surfaceContainerHighest`) that happens to look similar. Modelled on the
// `WorkbenchShell` harness in `responsive_overflow_test.dart` (same fakes,
// same provider wiring) so this pumps the real shell rather than a stub.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../integration_test/helpers/fake_auth_client.dart';
import '../integration_test/helpers/fake_editor_launch_service.dart';
import '../integration_test/helpers/fake_incidents_api_service.dart';
import '../integration_test/helpers/fake_pipeline_api_service.dart';
import '../integration_test/helpers/fake_pipeline_monitor_api_service.dart';
import '../integration_test/helpers/fake_pipeline_overview_api_service.dart';
import '../integration_test/helpers/fake_project_api_service.dart';
import '../integration_test/helpers/fake_running_pipelines_api_service.dart';

const _project = Project(
  id: 'proj-ramp-steps',
  name: 'Ramp Steps Project',
  workspacePath: '/tmp/ramp-steps-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'pipe-ramp-steps',
  pipelineConfig: '.artalized/pipelines/ramp-steps.yaml',
  status: 'registered',
);

const _runningRun = PipelineRun(
  id: 'run-ramp-steps-active',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

class _TestRunnerFake implements TestRunnerApiService {
  @override
  Future<List<TestCaseSummary>> listTestCases(String pipelineId) async => const [];

  @override
  Future<TestCase> readTestCase(String pipelineId, String caseName) =>
      throw UnimplementedError();
}

Widget _shellHarness(ThemeData theme) {
  final auth = AuthController(FakeAuthClient());
  final serverConfig = ServerConfig(initialUrl: 'http://localhost:8765');
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthController>.value(value: auth),
      ChangeNotifierProvider<ServerConfig>.value(value: serverConfig),
      ChangeNotifierProvider<ConnectionController>(
        create: (_) => ConnectionController(
          serverConfig: serverConfig,
          authController: auth,
          requestTimeout: const Duration(milliseconds: 200),
        ),
      ),
      ChangeNotifierProvider<ProjectListController>(
        create: (_) => ProjectListController(
          FakeProjectApiService(initialProjects: const [_project]),
        )..loadProjects(),
      ),
      Provider<RunningPipelinesApiServiceFactory>.value(
        value: () => FakeRunningPipelinesApiService(
          pipelinesByProject: {
            _project.id: [_pipeline],
          },
          runsByPipeline: {
            _pipeline.id: [_runningRun],
          },
        ),
      ),
      Provider<TestRunnerApiService>.value(value: _TestRunnerFake()),
      Provider<IncidentsApiServiceFactory>.value(
        value: () => FakeIncidentsApiService(initialIncidents: const []),
      ),
      Provider<PipelineApiService>.value(value: FakePipelineApiService()),
      Provider<EditorLaunchServiceFactory>.value(
        value: () => FakeEditorLaunchService(available: false),
      ),
      Provider<PipelineOverviewApiServiceFactory>.value(
        value: () => FakePipelineOverviewApiService(
          initialPipelines: const [_pipeline],
        ),
      ),
      Provider<MonitorServiceFactory>.value(
        value: (projectId, pipelineId) => FakePipelineMonitorApiService(),
      ),
      Provider<LaunchedRunsRegistry>.value(value: LaunchedRunsRegistry()),
    ],
    child: MaterialApp(
      theme: theme,
      home: WorkbenchShell(project: _project),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  for (final entry in {
    'dark': (buildDarkAppTheme(), AppTokens.dark),
    'light': (buildLightAppTheme(), AppTokens.light),
  }.entries) {
    final themeName = entry.key;
    final theme = entry.value.$1;
    final tokens = entry.value.$2;

    testWidgets(
      '$themeName: status bar sits on chrome',
      (tester) async {
        addTearDown(tester.view.reset);
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(_shellHarness(theme));
        await tester.pumpAndSettle();

        final statusBarContainer = find
            .descendant(
              of: find.byKey(WorkbenchShell.statusBarSlotKey),
              matching: find.byType(Container),
            )
            .first;
        expect(
          tester.widget<Container>(statusBarContainer).color,
          tokens.colors.chrome,
        );
      },
    );

    testWidgets(
      '$themeName: sidebar sits on surface',
      (tester) async {
        addTearDown(tester.view.reset);
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(_shellHarness(theme));
        await tester.pumpAndSettle();

        final sidebarMaterial = find
            .descendant(
              of: find.byKey(WorkbenchShell.sidebarSlotKey),
              matching: find.byType(Material),
            )
            .first;
        expect(
          tester.widget<Material>(sidebarMaterial).color,
          tokens.colors.surface,
        );
      },
    );

    testWidgets(
      '$themeName: bottom panel sits on surface',
      (tester) async {
        addTearDown(tester.view.reset);
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(_shellHarness(theme));
        await tester.pumpAndSettle();

        // REQ-UI-099 AC-008: the panel renders nothing without content, so
        // open a run tab (REQ-UI-128: a destination is not a tab) and
        // register content for it before reading the ramp.
        final slot = tester.element(
          find.byKey(WorkbenchShell.bottomPanelSlotKey),
        );
        final pageController = Provider.of<WorkbenchPageController>(
          slot,
          listen: false,
        );
        pageController.open(
          WorkbenchPage(
            id: 'runMonitor:ramp',
            kind: WorkbenchPageKind.runMonitor,
            title: 'ramp',
            pipelineId: _pipeline.id,
          ),
        );
        await tester.pumpAndSettle();
        final activeTabId = pageController.activePage!.id;
        Provider.of<WorkbenchBottomPanelController>(
          slot,
          listen: false,
        ).register(
          activeTabId,
          title: 'Ramp content',
          panes: [
            WorkbenchBottomPanelPane(
              id: 'ramp',
              label: 'Ramp content',
              builder: (_) => const SizedBox.shrink(),
            ),
          ],
        );
        await tester.pumpAndSettle();

        final bottomPanelMaterial = find
            .descendant(
              of: find.byKey(WorkbenchShell.bottomPanelSlotKey),
              matching: find.byType(Material),
            )
            .first;
        expect(
          tester.widget<Material>(bottomPanelMaterial).color,
          tokens.colors.surface,
        );
      },
    );
  }
}
