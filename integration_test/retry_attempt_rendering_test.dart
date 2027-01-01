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

// Integration coverage for REQ-EXTENSION-026 AC-001: a node declaring a
// bounded `retry:` block now produces multiple `node_runs` rows for one
// run (task-04) instead of the previously-unrolled separate nodes, so the
// monitor must render its current attempt out of the declared ceiling
// rather than silently collapsing to a single, attempt-less card. Drives
// the REAL WebSocket wire path (WebSocketPipelineMonitorApiService ->
// DagNodeStateChange -> DagSnapshot) against a MockServer whose payloads
// mirror what `server/artalized_server/api.py` actually broadcasts
// (`attempt` alongside the existing `failure_reason`/`elapsed_seconds`),
// mirroring `failure_reason_attempt_scoping_test.dart`'s fixture shape.
import 'dart:async';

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
  name: 'Test Project',
  workspacePath: '/tmp/test-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'pipe-1',
  pipelineConfig: '.artalized/pipelines/development.yaml',
  status: 'registered',
);

const _testRunningRun = PipelineRun(
  id: 'run-1',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

PipelineOverviewApiServiceFactory _overviewFactory() {
  return () => FakePipelineOverviewApiService(
        initialPipelines: const [_testPipeline],
        initialRunning: const [
          RunningRunSummary(pipelineId: 'pipe-1', run: _testRunningRun),
        ],
      );
}

// The initial `runs.dag` snapshot: `node-decide` is on its first attempt of
// a declared `retry: {max_attempts: 2, ...}` -- the shape
// `RunMonitorStore.get_dag_with_states` annotates (`attempt`, `max_attempts`
// alongside the existing per-attempt fields).
final _dagResponse = {
  'type': 'run_dag',
  'dag': {
    'run_id': 'run-1',
    'nodes': [
      {
        'id': 'node-decide',
        'label': 'Decide',
        'kind': 'agent',
        'state': 'running',
        'attempt': 1,
        'max_attempts': 2,
      },
    ],
    'edges': <Map<String, String>>[],
  },
};

final _runsListResponse = {
  'type': 'runs_list',
  'runs': [
    {
      'id': 'run-1',
      'run_number': 1,
      'branch': 'main',
      'status': 'running',
      'started_at': '2026-01-01T00:00:00Z',
      'ended_at': null,
    },
  ],
};

final _nodeOutputsResponse = {
  'type': 'run',
  'run_id': 'run-1',
  'node_runs': <Map<String, dynamic>>[],
};

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

Future<void> _navigateToMonitor(WidgetTester tester) async {
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();

  await waitForWorkbench(tester);
  await openRunMonitorFromSidebar(tester, _testRunningRun.id);

  await pumpUntil(
    tester,
    () => find.byType(DropdownButtonFormField<PipelineRun>).evaluate().isNotEmpty
        || find.byKey(PipelineMonitorScreen.errorKey).evaluate().isNotEmpty,
    description: 'monitor loaded',
    timeout: const Duration(seconds: 10),
  );
}

Future<MockWebSocketSession> _installWsHandlerAndCaptureSession(
  MockServer server,
) async {
  // The workbench shell fires several concurrent WebSocket connections over
  // this same mock server (chat indicator, incidents, etc.) alongside the
  // monitor's own connection, so responses are dispatched by message type
  // rather than assumed to arrive in a fixed order on a single connection --
  // and the session captured here is specifically the one that subscribes
  // to the *run* scope, since that is the connection a live
  // `node_run_state_changed` transition must be pushed on.
  final sessionCompleter = Completer<MockWebSocketSession>();
  server.respondToWebSocket('/', (session) async {
    await session.receiveJson();
    session.sendJson({'type': 'auth_ok'});

    while (true) {
      final Map<String, dynamic> msg;
      try {
        msg = await session.receiveJson();
      } catch (_) {
        return; // socket closed by the test tearing down.
      }
      switch (msg['type'] as String?) {
        case 'runs.subscribe':
          session.sendJson({
            'type': 'runs_subscribed',
            'scope': msg['scope'],
            'scope_id': msg['scope_id'],
          });
          if (msg['scope'] == 'run' && !sessionCompleter.isCompleted) {
            sessionCompleter.complete(session);
          }
        case 'runs.unsubscribe':
          session.sendJson({
            'type': 'runs_unsubscribed',
            'scope': msg['scope'],
            'scope_id': msg['scope_id'],
          });
        case 'runs.list':
          session.sendJson(_runsListResponse);
        case 'runs.dag':
          session.sendJson(_dagResponse);
        case 'runs.get':
          session.sendJson(_nodeOutputsResponse);
        case 'incidents.list':
          session.sendJson({
            'type': 'incidents_list',
            'incidents': <Map<String, dynamic>>[],
          });
        case 'chat.list_threads':
          session.sendJson({
            'type': 'chat.threads',
            'run_id': 'run-1',
            'threads': <Map<String, dynamic>>[],
          });
      }
    }
  });
  return sessionCompleter.future;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // REQ-UI-082: WorkbenchShell persists per-project tab/geometry state
  // through real SharedPreferences by default -- unmocked, that store is
  // backed by an on-disk file that survives across separate `flutter test`
  // process invocations (and is shared by every test file that happens to
  // reuse a project id), so a last-active-project record left by an earlier
  // run can silently resume a stale project on this one. Reset per test so
  // every project shell here starts from a clean slate.
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'a retried node shows "attempt N of M" and advances on a live '
    'transition (REQ-EXTENSION-026 AC-001)',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      final sessionFuture = _installWsHandlerAndCaptureSession(server);
      addTearDown(server.stop);

      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: () =>
              FakeRunningPipelinesApiService(
            pipelinesByProject: const {
              'proj-1': [_testPipeline],
            },
            runsByPipeline: const {
              'pipe-1': [_testRunningRun],
            },
          ),
          incidentsApiServiceFactory: () => FakeIncidentsApiService(),
          authClient: FakeAuthClient(),
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
          projectApiService:
              FakeProjectApiService(initialProjects: [_testProject]),
          pipelineApiService:
              FakePipelineApiService(initialPipelines: [_testPipeline]),
          pipelineLauncherApiService: FakePipelineLauncherApiService(),
          pipelineOverviewApiServiceFactory: _overviewFactory(),
        ),
      );
      await tester.pumpAndSettle();
      await _navigateToMonitor(tester);
      final session = await sessionFuture;

      // The initial `runs.dag` snapshot's attempt/ceiling render as
      // "attempt 1 of 3" (max_attempts: 2 retries + the first try).
      await pumpUntil(
        tester,
        () => find.textContaining('attempt 1 of 3').evaluate().isNotEmpty,
        description: 'first attempt suffix rendered',
      );

      // The node retries: a live transition carries the new attempt number.
      session.sendJson({
        'type': 'node_run_state_changed',
        'run_id': 'run-1',
        'node_id': 'node-decide',
        'state': 'running',
        'node_run_id': 'nr-attempt-2',
        'attempt': 2,
      });
      await pumpUntil(
        tester,
        () => find.textContaining('attempt 2 of 3').evaluate().isNotEmpty,
        description: 'second attempt suffix rendered',
      );
      expect(find.textContaining('attempt 1 of 3'), findsNothing);
    },
  );
}
