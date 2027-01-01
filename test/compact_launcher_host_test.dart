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

// REQ-UI-093 task-05: the launcher entry point in the compact (360px)
// shell -- the Launch destination's picker list -- must open
// `PipelineLauncherScreen` through the same nested `CompactContentHost` task-01 built for the run monitor, not a
// root-navigator push or a fullscreen dialog. The bottom
// `NavigationBar` stays visible, no back arrow renders, and cancelling
// returns to the destination that was showing before the launcher opened.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../integration_test/helpers/fake_auth_client.dart';
import '../integration_test/helpers/fake_editor_launch_service.dart';
import '../integration_test/helpers/fake_incidents_api_service.dart';
import '../integration_test/helpers/fake_pipeline_api_service.dart';
import '../integration_test/helpers/fake_pipeline_launcher_api_service.dart';
import '../integration_test/helpers/fake_pipeline_monitor_api_service.dart';
import '../integration_test/helpers/fake_pipeline_overview_api_service.dart';
import '../integration_test/helpers/fake_project_api_service.dart';
import '../integration_test/helpers/fake_running_pipelines_api_service.dart';

const _project = Project(
  id: 'proj-093-launcher-host',
  name: 'Launcher Host Project',
  workspacePath: '/tmp/launcher-host-093',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipelineAlpha = Pipeline(
  id: 'pipe-093-launcher-alpha',
  pipelineConfig: '.artalized/pipelines/alpha.yaml',
  status: 'registered',
);

// A non-empty, single-choice descriptor list so the launcher renders a form
// and stays open rather than triggering immediately (AC-005's empty-list
// shortcut) -- there is nothing to assert a back arrow's absence against in
// a screen that closed itself before the test could look.
const _scan = [
  InputDescriptor(
    inputId: 'branch',
    label: 'Branch',
    type: InputType.text,
    isRequired: true,
  ),
];

Widget _shellHarness() {
  final auth = AuthController(FakeAuthClient());
  final serverConfig = ServerConfig(initialUrl: 'http://localhost:8765');
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthController>.value(value: auth),
      ChangeNotifierProvider<ServerConfig>.value(value: serverConfig),
      ChangeNotifierProvider<FeatureFlags>(create: (_) => FeatureFlags()),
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
            _project.id: [_pipelineAlpha],
          },
          runsByPipeline: const {},
        ),
      ),
      Provider<IncidentsApiServiceFactory>.value(
        value: () => FakeIncidentsApiService(initialIncidents: const []),
      ),
      Provider<PipelineApiService>.value(value: FakePipelineApiService()),
      Provider<EditorLaunchServiceFactory>.value(
        value: () => FakeEditorLaunchService(available: false),
      ),
      Provider<PipelineOverviewApiServiceFactory>.value(
        value: () => FakePipelineOverviewApiService(
          initialPipelines: const [_pipelineAlpha],
          initialRunning: const [],
          initialTerminal: const [],
        ),
      ),
      Provider<MonitorServiceFactory>.value(
        value: (projectId, pipelineId) => FakePipelineMonitorApiService(),
      ),
      Provider<PipelineLauncherApiService>.value(
        value: FakePipelineLauncherApiService(scan: _scan),
      ),
      Provider<TestRunnerApiService>.value(value: _TestRunnerFake()),
      Provider<LaunchedRunsRegistry>.value(value: LaunchedRunsRegistry()),
    ],
    child: MaterialApp(home: WorkbenchShell(project: _project)),
  );
}

// REQ-UI-092 wired `TestRunnerApiService` into `WorkbenchShell.initState`;
// this harness only exercises REQ-UI-093's compact-shell launcher hosting,
// so an empty fixture is enough to satisfy the provider lookup.
class _TestRunnerFake implements TestRunnerApiService {
  @override
  Future<List<TestCaseSummary>> listTestCases(String pipelineId) async => const [];

  @override
  Future<TestCase> readTestCase(String pipelineId, String caseName) {
    throw UnimplementedError();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<void> setCompactWidth(WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  void expectHostedLauncherOpen() {
    expect(find.byKey(CompactShell.navBarKey), findsOneWidget);
    expect(find.byType(PipelineLauncherScreen), findsOneWidget);
    expect(find.byIcon(Icons.arrow_back), findsNothing);
    expect(find.byType(BackButton), findsNothing);
  }

  testWidgets(
    'opening the launcher from the Launch destination stays in-shell and '
    'cancel returns to Launch',
    (tester) async {
      await setCompactWidth(tester);
      await tester.pumpWidget(_shellHarness());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(CompactShell.destinationKey('launch')));
      await tester.pumpAndSettle();
      expect(find.byKey(_CompactLaunchViewKeys.rowKey(_pipelineAlpha.id)), findsOneWidget);

      await tester.tap(find.byKey(_CompactLaunchViewKeys.rowKey(_pipelineAlpha.id)));
      await tester.pumpAndSettle();

      expectHostedLauncherOpen();

      await tester.tap(find.byKey(PipelineLauncherScreen.cancelButtonKey));
      await tester.pumpAndSettle();

      expect(find.byType(PipelineLauncherScreen), findsNothing);
      expect(find.byKey(_CompactLaunchViewKeys.listKey), findsOneWidget);
      expect(find.byKey(CompactShell.navBarKey), findsOneWidget);
    },
  );

  testWidgets(
    'a successful trigger from the Launch destination switches to Runs',
    (tester) async {
      await setCompactWidth(tester);
      await tester.pumpWidget(_shellHarness());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(CompactShell.destinationKey('launch')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_CompactLaunchViewKeys.rowKey(_pipelineAlpha.id)));
      await tester.pumpAndSettle();

      expectHostedLauncherOpen();

      // Fill the required field and submit -- `_scan` declares one
      // required text input, so a bare tap on Submit would fail client-side
      // validation and never reach `_closeAfterLaunch(true)`.
      await tester.enterText(
        find.byKey(PipelineLauncherScreen.fieldKey('branch')),
        'main',
      );
      // A settling pump so the field's `onChanged` (and the Submit button's
      // `_canLaunch` gate it feeds) is reflected before the tap below --
      // without it the tap can land while the button is still disabled.
      await tester.pump();
      await tester.tap(find.byKey(PipelineLauncherScreen.submitButtonKey));
      await tester.pumpAndSettle();

      // AC-001 (task-05, subtask 3): a successful trigger lands on Runs
      // with the nav bar still visible, not back on the Launch picker.
      expect(find.byType(PipelineLauncherScreen), findsNothing);
      expect(find.byType(CompactRunsView), findsOneWidget);
      expect(find.byKey(_CompactLaunchViewKeys.listKey), findsNothing);
      expect(find.byKey(CompactShell.navBarKey), findsOneWidget);
    },
  );
}

// `_CompactLaunchView`'s row/list keys are private to `compact_shell.dart`
// but structurally identical (`compact-shell-launch-row-<id>`,
// `compact-shell-launch-list`) -- mirrored here rather than widening that
// widget's key visibility for one test file.
class _CompactLaunchViewKeys {
  static const listKey = Key('compact-shell-launch-list');
  static Key rowKey(String pipelineId) =>
      Key('compact-shell-launch-row-$pipelineId');
}
