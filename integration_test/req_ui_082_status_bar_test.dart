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

// REQ-UI-082 task-11: TC-004 -- the workbench status bar's six live values.
// Every value is backed by a controller that already polls or pushes on its
// own, so this suite asserts the zero baseline for each item and then
// drives a live push through the same fakes the shell's own controllers
// listen to -- never a manual refresh -- to prove each item updates without
// user interaction.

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

const _testProject = Project(
  id: 'proj-1',
  name: 'Status Bar Project',
  workspacePath: '/tmp/status-bar-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'pipe-1',
  pipelineConfig: '.artalized/pipelines/dev.yaml',
  status: 'registered',
);

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

String _textOf(WidgetTester tester, Key key) =>
    tester.widget<Text>(find.byKey(key)).data ?? '';

Future<
    ({
      FakeRunningPipelinesApiService runningApi,
      FakeIncidentsApiService incidentsApi,
      FakePipelineMonitorApiService monitorApi,
    })> _pumpShell(WidgetTester tester) async {
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  addTearDown(server.stop);

  // REQ-UI-082: a controller's disposal disposes the api instance it was
  // built from (closing that instance's stream controllers), so a single
  // shared instance would be dead after any rebuild. The factory instead
  // builds a fresh instance per call (matching production's own factory,
  // which is never a cached singleton either) and this test keeps only the
  // LAST one built, which is the live instance WorkbenchShell's own
  // controller ends up holding.
  FakeRunningPipelinesApiService? liveRunningApi;
  final incidentsApi = FakeIncidentsApiService();
  final monitorApi = FakePipelineMonitorApiService(
    initialThreads: const [
      ChatThread(
        threadKey: 'global',
        kind: 'global',
        label: 'Run notes',
        unreadCount: 0,
      ),
    ],
  );

  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(
        initialProjects: [_testProject],
      ),
      pipelineApiService: FakePipelineApiService(
        initialPipelines: [_testPipeline],
      ),
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
        initialPipelines: [_testPipeline],
      ),
      runningPipelinesApiServiceFactory: () {
        final api = FakeRunningPipelinesApiService(
          pipelinesByProject: const {
            'proj-1': [_testPipeline],
          },
        );
        liveRunningApi = api;
        return api;
      },
      incidentsApiServiceFactory: () => incidentsApi,
      monitorServiceFactory: (_, _) => monitorApi,
    ),
  );
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openProjectInShell(tester);

  return (
    runningApi: liveRunningApi!,
    incidentsApi: incidentsApi,
    monitorApi: monitorApi,
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // REQ-UI-082: WorkbenchShell persists per-project tab/geometry state
  // through real SharedPreferences by default; reset per test so a tab
  // left open by an earlier run never restores into this one.
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'TC-004: six status bar items render, start at a zero baseline, and '
    'each moves on its own live push with no user interaction',
    (tester) async {
      final fakes = await _pumpShell(tester);

      // All six items are present.
      expect(find.byKey(WorkbenchStatusBar.connectionKey), findsOneWidget);
      expect(find.byKey(WorkbenchStatusBar.serverAddressKey), findsOneWidget);
      expect(find.byKey(WorkbenchStatusBar.activeRunCountKey), findsOneWidget);
      expect(
        find.byKey(WorkbenchStatusBar.openIncidentCountKey),
        findsOneWidget,
      );
      expect(
        find.byKey(WorkbenchStatusBar.unreadThreadCountKey),
        findsOneWidget,
      );
      expect(
        find.byKey(WorkbenchStatusBar.waitingForYouCountKey),
        findsOneWidget,
      );

      // Zero baseline for every count (AC-004).
      expect(_textOf(tester, WorkbenchStatusBar.activeRunCountKey), '0');
      expect(_textOf(tester, WorkbenchStatusBar.openIncidentCountKey), '0');
      expect(_textOf(tester, WorkbenchStatusBar.unreadThreadCountKey), '0');
      expect(_textOf(tester, WorkbenchStatusBar.waitingForYouCountKey), '0');

      // A run_state_changed broadcast moves the active-run count.
      fakes.runningApi.emitRunState(
        const RunStateChange(
          runId: 'run-1',
          pipelineId: 'pipe-1',
          status: 'running',
          projectId: 'proj-1',
        ),
      );
      await tester.pumpAndSettle();
      expect(_textOf(tester, WorkbenchStatusBar.activeRunCountKey), '1');

      // An incident_created broadcast moves the open-incident count.
      fakes.incidentsApi.emitIncidentCreated(
        const Incident(
          id: 1,
          runId: 'run-1',
          pipelineId: 'pipe-1',
          nodeId: 'deploy',
          nodeType: 'script',
          failureReason: 'Deploy failed: exited non-zero',
          severity: 'error',
          resolved: false,
          occurrenceCount: 1,
          createdAt: '2026-01-01T00:00:00Z',
          lastOccurredAt: '2026-01-01T00:00:00Z',
        ),
      );
      await tester.pumpAndSettle();
      expect(_textOf(tester, WorkbenchStatusBar.openIncidentCountKey), '1');

      // A chat message broadcast moves the unread-thread count. The
      // thread-unread source only tracks a run once it is running (seeded
      // above), so its own monitor connection is already open by now.
      fakes.monitorApi.emitChatMessagePosted(
        const ChatMessagePosted(
          runId: 'run-1',
          threadKind: 'global',
          messageId: 1,
          authorUserId: 'agent',
          createdAt: '2026-01-01T00:01:00Z',
        ),
      );
      await tester.pumpAndSettle();
      expect(_textOf(tester, WorkbenchStatusBar.unreadThreadCountKey), '1');

      // A hitl_needed node-run-state broadcast moves the waiting-for-you
      // count.
      fakes.runningApi.emitNodeRunState(
        const NodeRunStateChange(
          runId: 'run-1',
          nodeRunId: 'nr-1',
          nodeId: 'approve',
          nodeName: 'Approve deploy',
          status: 'hitl_needed',
        ),
      );
      await tester.pumpAndSettle();
      expect(_textOf(tester, WorkbenchStatusBar.waitingForYouCountKey), '1');
    },
  );
}
