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

// REQ-UI-089 task-09: integration coverage for the presentation/suppression
// half of AC-002 -- `running_pipelines_controller_run_events_test.dart`
// (a plain unit test) already covers the classification half
// (started/finished/failed/waitingForYou, de-duplication, no-emit-during-
// catch-up). This file drives the real `WorkbenchShell` to assert what the
// unit test cannot: on-screen-run suppression (only the shell knows which
// tab is focused), tap-to-navigate, and auto-dismiss.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_packs_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_monitor_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/fake_secure_session_store.dart';
import 'helpers/mock_server.dart';
import 'helpers/shell_navigation.dart';

const _projectAlpha = Project(
  id: 'proj-alpha',
  name: 'Alpha Project',
  workspacePath: '/tmp/alpha',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipelineAlpha = Pipeline(
  id: 'pipe-alpha',
  pipelineConfig: '.artalized/pipelines/alpha.yaml',
  status: 'registered',
);

const _runAlpha = PipelineRun(
  id: 'run-alpha-1',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

/// Same construction pattern as `req_ui_082_shell_test.dart`'s
/// `_RunningApiBox`/`_pumpShell`: `WorkbenchShell` builds its own
/// `RunningPipelinesController`/api instance once it mounts, so tests must
/// read the box AFTER [openProjectInShell] to drive the live one.
class _RunningApiBox {
  FakeRunningPipelinesApiService? value;
}

Future<void> _pumpApp(
  WidgetTester tester, {
  Map<String, List<Pipeline>> runningPipelinesByPipeline = const {},
  Map<String, List<PipelineRun>> runsByPipeline = const {},
  required _RunningApiBox runningApiBox,
}) async {
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  addTearDown(server.stop);

  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(),
      sessionStore: FakeSecureSessionStore(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(
        initialProjects: const [_projectAlpha],
      ),
      pipelineApiService: FakePipelineApiService(
        initialPipelines: const [_pipelineAlpha],
      ),
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
        initialPipelines: const [_pipelineAlpha],
      ),
      runningPipelinesApiServiceFactory: () {
        final api = FakeRunningPipelinesApiService(
          pipelinesByProject: runningPipelinesByPipeline,
          runsByPipeline: runsByPipeline,
        );
        runningApiBox.value = api;
        return api;
      },
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      packsApiServiceFactory: () => FakePacksApiService(),
      monitorServiceFactory: (_, _) => FakePipelineMonitorApiService(),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'a run event with no run-monitor tab focused raises a toast bottom-'
    'right; tapping it opens the run and removes the toast',
    (tester) async {
      final runningApiBox = _RunningApiBox();
      await _pumpApp(
        tester,
        runningPipelinesByPipeline: const {
          'proj-alpha': [_pipelineAlpha],
        },
        runningApiBox: runningApiBox,
      );
      await openProjectInShell(tester);

      final runningApi = runningApiBox.value!;
      // REQ-BUG-013 AC-007: `started` no longer toasts at all, so seed the
      // run running first (no toast expected)...
      runningApi.emitRunState(
        const RunStateChange(
          runId: 'run-fresh',
          pipelineId: 'pipe-alpha',
          status: 'running',
          projectId: 'proj-alpha',
        ),
      );
      await tester.pumpAndSettle();
      // ...then fail it: `failed` always toasts, regardless of who launched
      // the run, and the Pipelines tab is focused (not a runMonitor tab), so
      // this toasts bottom-right.
      runningApi.emitRunState(
        const RunStateChange(
          runId: 'run-fresh',
          pipelineId: 'pipe-alpha',
          status: 'failed',
          projectId: 'proj-alpha',
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(RunEventToast.toastKeyFor('run-fresh')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(RunEventToast.openKey));
      await tester.pumpAndSettle();

      // Tapping opened/focused the run's monitor tab...
      final pageId = WorkbenchPage.idFor(
        kind: WorkbenchPageKind.runMonitor,
        runId: 'run-fresh',
      );
      expect(pagesOf(tester).activePage?.id, pageId);
      // ...and removed the toast.
      expect(find.byKey(RunEventToast.toastKeyFor('run-fresh')), findsNothing);
    },
  );

  testWidgets(
    'no toast is raised for the run on screen; '
    'switching away re-arms toasts for that same run',
    (tester) async {
      final runningApiBox = _RunningApiBox();
      await _pumpApp(
        tester,
        runningPipelinesByPipeline: const {
          'proj-alpha': [_pipelineAlpha],
        },
        runsByPipeline: const {
          'pipe-alpha': [_runAlpha],
        },
        runningApiBox: runningApiBox,
      );
      await openProjectInShell(tester);
      final runningApi = runningApiBox.value!;

      // Open run-alpha-1's monitor tab from the sidebar and focus it.
      await tester.tap(find.byKey(WorkbenchSidebar.runRowKey('run-alpha-1')));
      await tester.pumpAndSettle();
      final pageId = WorkbenchPage.idFor(
        kind: WorkbenchPageKind.runMonitor,
        runId: 'run-alpha-1',
      );
      expect(pagesOf(tester).activePage?.id, pageId);

      // A waiting-for-you event for the ON-SCREEN run raises no toast.
      runningApi.emitNodeRunState(
        const NodeRunStateChange(
          runId: 'run-alpha-1',
          nodeRunId: 'nr-1',
          nodeId: 'approve-1',
          nodeName: 'Approve step one',
          status: 'hitl_needed',
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(RunEventToast.toastKeyFor('run-alpha-1')),
        findsNothing,
      );

      // Switch away -- the SAME run now toasts for a later event.
      await openRailDestination(tester, WorkbenchRail.packsKey);
      runningApi.emitNodeRunState(
        const NodeRunStateChange(
          runId: 'run-alpha-1',
          nodeRunId: 'nr-2',
          nodeId: 'approve-2',
          nodeName: 'Approve step two',
          status: 'hitl_needed',
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(RunEventToast.toastKeyFor('run-alpha-1')),
        findsOneWidget,
      );
    },
  );

  testWidgets('a toast auto-dismisses after its duration', (tester) async {
    final runningApiBox = _RunningApiBox();
    await _pumpApp(
      tester,
      runningPipelinesByPipeline: const {
        'proj-alpha': [_pipelineAlpha],
      },
      runningApiBox: runningApiBox,
    );
    await openProjectInShell(tester);
    final runningApi = runningApiBox.value!;

    // REQ-BUG-013 AC-007: `started` no longer toasts; seed running, then
    // fail it -- `failed` always toasts regardless of launch origin.
    runningApi.emitRunState(
      const RunStateChange(
        runId: 'run-fresh',
        pipelineId: 'pipe-alpha',
        status: 'running',
        projectId: 'proj-alpha',
      ),
    );
    await tester.pumpAndSettle();
    runningApi.emitRunState(
      const RunStateChange(
        runId: 'run-fresh',
        pipelineId: 'pipe-alpha',
        status: 'failed',
        projectId: 'proj-alpha',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(RunEventToast.toastKeyFor('run-fresh')), findsOneWidget);

    // RunEventToastHost's default autoDismissAfter is 6 seconds.
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(find.byKey(RunEventToast.toastKeyFor('run-fresh')), findsNothing);
  });
}
