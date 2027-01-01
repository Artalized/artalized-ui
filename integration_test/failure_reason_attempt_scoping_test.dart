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

// Integration coverage for REQ-PIPELINE-066: failure reasons (and the
// process fields riding alongside them) are attempt-scoped, not carried
// forward from a previous attempt. Drives the REAL WebSocket wire path
// (WebSocketPipelineMonitorApiService -> DagNodeStateChange -> DagSnapshot)
// against a MockServer whose `node_run_state_changed` payload shape mirrors
// what `server/artalized_server/api.py`'s poll loop actually broadcasts
// (`failure_reason`, `elapsed_seconds`, `node_run_id`) -- the project's
// integration-first Flutter policy requires fixtures matching the real wire
// shape, not one invented from assumptions.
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
import 'helpers/monitor_navigation.dart';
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

// REQ-UI-086: the workbench sidebar's Runs section is driven by
// `RunningPipelinesController`, a separate data source from
// `PipelineOverviewApiService.initialRunning` above -- both need the same
// fixture seeded so `_navigateToMonitor`'s sidebar row actually appears.
RunningPipelinesApiServiceFactory _runningPipelinesFactory() {
  return () => FakeRunningPipelinesApiService(
        pipelinesByProject: const {
          'proj-1': [_testPipeline],
        },
        runsByPipeline: const {
          'pipe-1': [_testRunningRun],
        },
      );
}

// The initial `runs.dag` snapshot: `node-build` already failed on its first
// attempt, with a captured reason and elapsed time -- the shape
// `RunMonitorStore.get_dag_with_states` annotates (`failure_reason`,
// `elapsed_seconds` per node), matching the real server. No `node_run_id`
// rides this snapshot: the server never includes one here (only a live
// transition does), which is exactly the "producer supplies no attempt
// identity" case the state-polarity fallback exists for.
final _dagResponse = {
  'type': 'run_dag',
  'dag': {
    'run_id': 'run-1',
    'nodes': [
      {
        'id': 'node-build',
        'label': 'Build',
        'kind': 'script',
        'state': 'failed',
        'failure_reason': 'exit 1: old attempt error',
        'elapsed_seconds': 4.2,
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

  await openProjectInShell(tester);

  // REQ-UI-086: the running pipeline's doorway to its monitor is now the
  // workbench sidebar's Runs section, not a `ProjectOverviewTab` tile.
  await openRunMonitorFromSidebar(tester, _testRunningRun.id);

  await pumpUntil(
    tester,
    () => find.byType(DropdownButtonFormField<PipelineRun>).evaluate().isNotEmpty
        || find.byKey(PipelineMonitorScreen.errorKey).evaluate().isNotEmpty,
    description: 'monitor loaded',
    timeout: const Duration(seconds: 10),
  );
}

// Drives the handshake, then holds the socket open so the test body can push
// live `node_run_state_changed` frames on demand via [session].
Future<MockWebSocketSession> _installWsHandlerAndCaptureSession(
  MockServer server,
) async {
  final sessionCompleter = Completer<MockWebSocketSession>();
  server.respondToWebSocket('/', (session) async {
    await session.receiveJson();
    session.sendJson({'type': 'auth_ok'});

    // REQ-UI-086: seeding the fixture's running run into
    // `FakeRunningPipelinesApiService` (so it appears in the sidebar) also
    // makes `WorkbenchShell`'s `RunningPipelinesThreadUnreadSource` open its
    // own real monitor connection for it (to seed the unread-thread badge),
    // entirely independent of the connection this test drives through to
    // the monitor tab (see req_ui_064_test.dart's own rationale for the same
    // pattern). That second connection only ever asks for a project
    // subscribe and a chat thread list, never a DAG, so [sessionCompleter]
    // -- which the test body pushes live frames through -- must resolve to
    // whichever connection actually reaches the DAG request, not whichever
    // connects first.
    try {
      final projectSub = await session.receiveJson();
      session.sendJson({
        'type': 'runs_subscribed',
        'scope': projectSub['scope'],
        'scope_id': projectSub['scope_id'],
      });

      await session.receiveJson();
      session.sendJson(_runsListResponse);

      await session.receiveJson();
      session.sendJson(_dagResponse);
      if (!sessionCompleter.isCompleted) sessionCompleter.complete(session);

      await session.receiveJson();
      session.sendJson(_nodeOutputsResponse);

      final runSub = await session.receiveJson();
      session.sendJson({
        'type': 'runs_subscribed',
        'scope': runSub['scope'],
        'scope_id': runSub['scope_id'],
      });
    } on StateError {
      // Socket closed — test teardown, or the thread-unread source's own
      // connection closing once it has what it needs.
      return;
    }

    await session.done.catchError((_) {});
  });
  return sessionCompleter.future;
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

  testWidgets(
    'a re-run node shows the NEW attempt\'s failure reason and elapsed '
    'time, never the previous attempt\'s (REQ-PIPELINE-066 AC-001/002/003)',
    (tester) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      final sessionFuture = _installWsHandlerAndCaptureSession(server);
      addTearDown(server.stop);

      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: _runningPipelinesFactory(),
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

      // Select the failed node: the FIRST attempt's reason and duration
      // (from the runs.dag snapshot, which carries no node_run_id) render.
      await tester.tap(find.byKey(DagNodeWidget.nodeKey('node-build')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(PipelineMonitorScreen.failureDetailSectionKey),
        findsOneWidget,
      );
      expect(find.textContaining('exit 1: old attempt error'), findsOneWidget);

      // REQ-UI-083 DEV-002: the duration row moved off the flat detail pane
      // and onto the tabbed inspector's Overview tab (Status Timeline);
      // Failure Detail above stays on Output, the tab a non-HITL node opens
      // on. Each attempt-scoped field is therefore asserted on its own tab.
      await openInspectorTab(tester, 'Overview');
      expect(find.textContaining('Duration: 4.2s'), findsOneWidget);
      await openInspectorTab(tester, 'Output');

      // The node is re-run: a live transition to `running` starts a NEW
      // attempt (`node_run_id` supplied for the first time -- the snapshot
      // never carried one, so this is the state-polarity fallback: leaving
      // the terminal `failed` state alone is enough to mark it a new
      // attempt). No failure_reason rides a `running` transition.
      session.sendJson({
        'type': 'node_run_state_changed',
        'run_id': 'run-1',
        'node_id': 'node-build',
        'state': 'running',
        'node_run_id': 'nr-attempt-2',
        'failure_reason': null,
        'elapsed_seconds': 0.0,
      });
      await pumpUntil(
        tester,
        () => find
            .byKey(PipelineMonitorScreen.failureDetailSectionKey)
            .evaluate()
            .isEmpty,
        description: 'failure section hidden while node is running',
      );

      // The re-run attempt itself fails, with its OWN reason and duration --
      // same node_run_id as the running transition above (one attempt, two
      // status updates).
      session.sendJson({
        'type': 'node_run_state_changed',
        'run_id': 'run-1',
        'node_id': 'node-build',
        'state': 'failed',
        'node_run_id': 'nr-attempt-2',
        'failure_reason': 'exit 2: new attempt error',
        'elapsed_seconds': 6.8,
      });
      await pumpUntil(
        tester,
        () => find.textContaining('exit 2: new attempt error').evaluate().isNotEmpty,
        description: 'new attempt failure reason rendered',
      );

      // The regression this guards: before the attempt-scoping fix,
      // DagSnapshot.withNodeState discarded every field the transition
      // carried (`node.copyWith(state: newState)` with nothing else), so
      // the node would still show the FIRST attempt's reason and duration
      // forever, no matter what a live transition supplied.
      expect(find.textContaining('exit 1: old attempt error'), findsNothing);

      await openInspectorTab(tester, 'Overview');
      expect(find.textContaining('Duration: 4.2s'), findsNothing);
      expect(find.textContaining('Duration: 6.8s'), findsOneWidget);
    },
  );
}
