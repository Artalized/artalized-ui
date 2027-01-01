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

// Integration tests for REQ-UI-041:
//   - tap a pipeline card on the per-project pipeline overview list ->
//     navigates to the pipeline editor (no run, no HITL scan)
//   - the trailing affordance is an explicit Run button (replacing the
//     previous Edit label) and is the only entry point into the
//     PipelineLauncherScreen + `trigger_pipeline` server message
//   - the global pipelines view (active runs only) renders no Edit and
//     no Run affordance and is otherwise unchanged

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_launcher_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _testProject = Project(
  id: 'proj-1',
  name: 'REQ-UI-041 Project',
  workspacePath: '/tmp/req-ui-041',
  createdAt: '2026-04-27T00:00:00Z',
  updatedAt: '2026-04-27T00:00:00Z',
  status: 'idle',
);

const _alpha = Pipeline(
  id: 'pipe-alpha',
  pipelineConfig: '.artalized/pipelines/alpha.yaml',
  status: 'registered',
);
const _beta = Pipeline(
  id: 'pipe-beta',
  pipelineConfig: '.artalized/pipelines/beta.yaml',
  status: 'registered',
);

const _runningRun = PipelineRun(
  id: 'run-aaaaaaaa-1234',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-04-27T00:00:00Z',
);

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

// Minimal WebSocket handler that satisfies the monitor screen's connect/auth
// /list-runs handshake. Installed on every test so that any navigation
// that reaches `PipelineMonitorScreen` does not blow up on the real
// WebSocket connect path. The entire body is wrapped so that the
// teardown-time WebSocket close does not bubble a stray async error into
// the next test's failure window.
void _installMonitorWsHandler(MockServer server) {
  server.respondToWebSocket('/', (session) async {
    try {
      await session.receiveJson();
      session.sendJson({'type': 'auth_ok'});
      await session.receiveJson();
      session.sendJson({'type': 'runs.list', 'runs': []});
      await session.done;
    } catch (_) {
      // Ignore: the only error we expect here is the client-side close
      // raised by `receiveJson` during test teardown.
    }
  });
}

// Counting wrapper around the standard fake launcher service so a test
// can assert that `pipeline.scan_inputs` was (or was not) issued — the
// shared fake exposes triggerCalls but not scanCalls.
class _CountingLauncher implements PipelineLauncherApiService {
  _CountingLauncher({List<InputDescriptor>? scan})
      : _inner = FakePipelineLauncherApiService(scan: scan);

  final FakePipelineLauncherApiService _inner;
  int scanCalls = 0;

  List<TriggerCall> get triggerCalls => _inner.triggerCalls;

  @override
  Future<List<InputDescriptor>> scanInputs(String pipelineId) {
    scanCalls++;
    return _inner.scanInputs(pipelineId);
  }

  @override
  Future<List<String>> listBranches(String pipelineId) =>
      _inner.listBranches(pipelineId);

  @override
  Future<List<String>> listBindingProfiles(String pipelineId) =>
      _inner.listBindingProfiles(pipelineId);

  @override
  Future<String?> triggerPipeline(
    String pipelineId, {
    Map<String, String> inputs = const {},
    String? bindingProfile,
  }) =>
      _inner.triggerPipeline(
        pipelineId,
        inputs: inputs,
        bindingProfile: bindingProfile,
        );
}

// Minimal editor service so the screen mounts without trying to open
// a real WebSocket. The screen only needs `readPipeline` to return a
// valid (or invalid) YAML — the tests in this file never exercise
// save / review / browse paths.
class _FakeEditorApiService implements PipelineEditorApiService {

  @override
  Future<List<BindingCopyTarget>> bindingCopyTargets(
    String workspace,
    String sourcePipelineConfig,
  ) async => const <BindingCopyTarget>[];

  @override
  Future<List<String>> copyBindings(
    String workspace,
    String sourcePipelineConfig,
  ) async => const <String>[];
  static const _yaml = '''
pipeline:
  id: req-ui-041

  nodes:
    start:
      type: start
      run_lane: main
''';

  @override
  Future<PipelineReadResult> readPipeline(String workspace, String pipelineConfig) async =>
      PipelineReadResult(yaml: _yaml);

  @override
  Future<String?> writePipeline(
      String workspace, String pipelineConfig, String yaml) async {
    return null;
  }

  // REQ-PIPELINE-071 AC-011: on-demand stub run -- not exercised by
  // this fixture's tests, so a null report is sufficient.
  @override
  Future<StubRunReport?> stubRunPipeline(
          String workspace, String pipelineConfig) async =>
      null;

  @override
  Future<PipelineValidationResult> validatePipeline(
          String workspace, String pipelineConfig, String yaml) async =>
      const PipelineValidationResult(valid: true);

  @override
  Future<ReviewReport?> reviewPipeline(
          String workspace, String pipelineConfig) async =>
      null;

  @override
  Future<WorkspaceBrowseResult> browseWorkspace(
          String projectId, String path) async =>
      const WorkspaceBrowseResult(path: '', entries: []);

  @override
  Future<Map<String, String>> readArtializedModels(String workspace) async =>
      const {};

  @override
  Future<Map<String, String>> readArtializedConfigKeys(String workspace) async =>
      const {};

  @override
  Future<List<ContractInfo>> readWorkspaceContracts(String workspace) async =>
      const [];
}

Widget _buildApp({
  required MockServer server,
  required _CountingLauncher launcher,
  List<Pipeline> pipelines = const [_alpha],
  FakeRunningPipelinesApiService? runningPipelinesApi,
}) {
  return ArtalizedApp(
    authClient: FakeAuthClient(),
    initialServerUrl: server.url,
    connectionPollInterval: const Duration(milliseconds: 200),
    connectionRequestTimeout: const Duration(seconds: 1),
    projectApiService: FakeProjectApiService(initialProjects: [_testProject]),
    pipelineApiService: FakePipelineApiService(initialPipelines: pipelines),
    pipelineLauncherApiService: launcher,
    pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
          initialPipelines: pipelines,
        ),
    runningPipelinesApiServiceFactory:
        () => runningPipelinesApi ?? FakeRunningPipelinesApiService(),
    incidentsApiServiceFactory: () => FakeIncidentsApiService(),
    editorApiService: _FakeEditorApiService(),
  );
}

Future<void> _loginAndOpenOverview(WidgetTester tester) async {
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openProjectInShell(tester);
  await pumpUntil(
    tester,
    () =>
        find.byKey(ProjectOverviewTab.availableTileKey).evaluate().isNotEmpty,
    description: 'available pipeline tile',
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // REQ-UI-082: WorkbenchShell persists per-project tab/geometry state
  // through real SharedPreferences by default -- unmocked, that store
  // is backed by an on-disk file that survives across separate
  // `flutter test` process invocations (and is shared by every test
  // file that happens to reuse a project id), so a tab left open by an
  // earlier run can silently restore into this one. Reset per test so
  // every project shell here starts from a clean slate.
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-UI-041: tap-to-edit / Run-button-to-trigger', () {
    testWidgets(
      'TC-001: tapping a pipeline card navigates to the editor and does not '
      'trigger a run (AC-001)',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        _installMonitorWsHandler(server);
        addTearDown(server.stop);

        final launcher = _CountingLauncher();
        await tester.pumpWidget(_buildApp(server: server, launcher: launcher));
        await tester.pumpAndSettle();
        await _loginAndOpenOverview(tester);

        await tester.tap(find.byKey(ProjectOverviewTab.availableTileKey));
        await tester.pumpAndSettle();

        expect(find.byType(PipelineEditorScreen), findsOneWidget);
        expect(find.byType(PipelineLauncherScreen), findsNothing);
        expect(launcher.triggerCalls, isEmpty,
            reason: 'card tap must NOT send trigger_pipeline');
      },
    );

    testWidgets(
      'TC-002: each card renders a Run button (no Edit label); tapping Run '
      'reaches the launcher and trigger_pipeline is forwarded (AC-002)',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        _installMonitorWsHandler(server);
        addTearDown(server.stop);

        final launcher = _CountingLauncher();
        await tester.pumpWidget(
          _buildApp(
            server: server,
            launcher: launcher,
            pipelines: const [_alpha, _beta],
          ),
        );
        await tester.pumpAndSettle();
        await _loginAndOpenOverview(tester);

        // One Run button per card; no "Edit" label remains on the overview.
        expect(
          find.byKey(ProjectOverviewTab.runPipelineKey),
          findsNWidgets(2),
        );
        expect(find.text('Edit'), findsNothing);
        expect(find.text('Edit pipeline'), findsNothing);

        // Tap the first Run button; the docked panel shows the no-input
        // notice rather than auto-triggering (REQ-UI-102 AC-4: the docked
        // panel never launches a run merely because it opened), so the
        // explicit Launch run press below is what actually triggers it.
        await tester.tap(find.byKey(ProjectOverviewTab.runPipelineKey).first);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(PipelineLauncherScreen.submitButtonKey));
        await pumpUntil(
          tester,
          () => launcher.triggerCalls.isNotEmpty,
          description: 'trigger_pipeline forwarded',
        );
        expect(launcher.triggerCalls, hasLength(1));
        expect(launcher.triggerCalls.single.pipelineId, _alpha.id);

        // REQ-UI-082 DEV-006: an immediate trigger (empty scan) now closes
        // the launcher dialog rather than force-navigating to the monitor
        // -- `triggerPipeline` returns no run id for the client to seed a
        // runMonitor tab with, so the dialog just pops and the operator
        // reaches the new run through the shell's own Running section,
        // same as any other run. This is an accepted, already-recorded
        // scope reduction (see PipelineLauncherScreen._closeAfterLaunch),
        // not a regression this test should keep guarding against.
        await pumpUntil(
          tester,
          () => find.byType(PipelineLauncherScreen).evaluate().isEmpty,
          description: 'launcher dialog closes after the immediate trigger',
        );
      },
    );

    testWidgets(
      'TC-003: a run row in the sidebar renders no Edit and no Run '
      'affordance and routes to the monitor on tap (AC-003)',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        _installMonitorWsHandler(server);
        addTearDown(server.stop);

        final runningApi = FakeRunningPipelinesApiService(
          pipelinesByProject: const {'proj-1': [_alpha]},
          runsByPipeline: const {'pipe-alpha': [_runningRun]},
        );

        await tester.pumpWidget(
          _buildApp(
            server: server,
            launcher: _CountingLauncher(),
            runningPipelinesApi: runningApi,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(LoginScreen.loginButtonKey));
        await tester.pumpAndSettle();
        // REQ-UI-120: launch opens the project's workbench directly (the
        // cross-project running list is gone), and the run is reached from
        // the shell's own Running section.
        await waitForWorkbench(tester);
        final runRow = find.byKey(WorkbenchSidebar.runRowKey(_runningRun.id));
        await pumpUntil(
          tester,
          () => runRow.evaluate().isNotEmpty,
          description: 'sidebar Running row for the run',
        );

        // A run row surfaces no edit or run-button affordance of its own.
        expect(
          find.descendant(of: runRow, matching: find.text('Edit')),
          findsNothing,
        );
        expect(
          find.descendant(
            of: runRow,
            matching: find.byKey(ProjectOverviewTab.runPipelineKey),
          ),
          findsNothing,
        );

        // Opening the run from the sidebar reaches the monitor without going
        // through the launcher, which is what this AC actually protects. The
        // monitor's connecting state keeps frames scheduled, so wait via
        // pumpUntil rather than pumpAndSettle.
        await tester.tap(runRow);
        await pumpUntil(
          tester,
          () => find.byType(PipelineMonitorScreen).evaluate().isNotEmpty,
          description: 'monitor opened',
        );
        expect(find.byType(PipelineLauncherScreen), findsNothing);
      },
    );

    testWidgets(
      'TC-004: tapping the card does not invoke the HITL pre-launch flow; '
      'tapping the Run button does (AC-004)',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        _installMonitorWsHandler(server);
        addTearDown(server.stop);

        final launcher = _CountingLauncher(
          scan: const [
            InputDescriptor(
              inputId: 'topic',
              label: 'Topic',
              type: InputType.text,
            ),
          ],
        );
        await tester.pumpWidget(_buildApp(server: server, launcher: launcher));
        await tester.pumpAndSettle();
        await _loginAndOpenOverview(tester);

        // Tap the tile — opens editor, no scan_hitl issued.
        await tester.tap(find.byKey(ProjectOverviewTab.availableTileKey));
        await tester.pumpAndSettle();
        expect(launcher.scanCalls, 0,
            reason: 'card tap must NOT call pipeline.scan_inputs');

        // Return to the overview tab and tap Run — scan_inputs fires. The
        // editor is a still-open tab (REQ-UI-082), not a pushed route, so
        // "back" is re-focusing Pipelines through the rail rather than a
        // Navigator pop.
        await openRailDestination(tester, WorkbenchRail.overviewKey);

        await tester.tap(find.byKey(ProjectOverviewTab.runPipelineKey));
        await tester.pumpAndSettle();
        expect(launcher.scanCalls, 1,
            reason: 'the Run button must invoke pipeline.scan_inputs exactly once');
      },
    );
  });
}
