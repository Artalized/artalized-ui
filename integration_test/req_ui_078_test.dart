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

// REQ-UI-078: visualize Agent Watchdog recovery in the run view. Driven end
// to end through the real WebSocket service against a MockServer whose
// `runs.get` / `incidents.list` fixtures mirror the real wire shape produced
// by the (already-merged) REQ-PIPELINE-060 engine changes:
//   - AC-001/AC-002: a completed node whose `output_detail` carries
//     `recovered_by_watchdog: true` / `watchdog_confidence` shows a distinct
//     DAG-card badge and, in its detail panel, a "Recovered by Agent
//     Watchdog" label with the confidence score.
//   - AC-003: a failed node whose correlated incident's `suggested_fix`
//     carries a genuine Agent Watchdog recovery-attempt note shows a distinct
//     DAG-card badge and its diagnosis/action in the Incidents block.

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

const _incidentId = 42;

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
// fixture seeded so the sidebar run row actually appears.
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

// runs.dag: prepare (ordinary completed) -> deploy_recovered (completed,
// recovered) -> deploy_failed (failed, watchdog attempted but did not clear
// the confidence gate).
final _dagResponse = {
  'type': 'run_dag',
  'dag': {
    'run_id': 'run-1',
    'nodes': [
      {
        'id': 'prepare',
        'label': 'Prepare',
        'kind': 'script',
        'state': 'completed',
        'resource': 'scripts/prepare.py',
        'elapsed_seconds': 0.2,
        'config': {'script': 'scripts/prepare.py'},
      },
      {
        'id': 'deploy_recovered',
        'label': 'Deploy',
        'kind': 'script',
        'state': 'completed',
        'resource': 'scripts/deploy_needs_recovery.py',
        'elapsed_seconds': 1.1,
        'config': {'script': 'scripts/deploy_needs_recovery.py'},
      },
      {
        'id': 'deploy_failed',
        'label': 'Announce',
        'kind': 'script',
        'state': 'failed',
        'resource': 'scripts/announce.py',
        'elapsed_seconds': 0.4,
        'failure_reason': 'Announce failed: exited non-zero',
        'config': {'script': 'scripts/announce.py'},
      },
    ],
    'edges': [
      {'source': 'prepare', 'target': 'deploy_recovered'},
      {'source': 'deploy_recovered', 'target': 'deploy_failed'},
    ],
  },
};

// runs.get: node_runs for all three nodes. `deploy_recovered`'s output_detail
// carries the recovered marker + confidence exactly as
// `_build_node_output_detail` (engine.py) writes it.
final _runResponse = {
  'type': 'run',
  'run': {
    'id': 'run-1',
    'pipeline_id': 'pipe-1',
    'status': 'running',
    'start_timestamp': '2026-01-01T00:00:00Z',
    'node_runs': [
      {
        'id': 'nr-prepare',
        'run_id': 'run-1',
        'node_id': 'prepare',
        'status': 'completed',
        'start_timestamp': '2026-01-01T10:00:00Z',
        'end_timestamp': '2026-01-01T10:00:01Z',
        'output': 'prepared',
        'output_detail': '{"kind": "script"}',
        'resolved_inputs': const {},
      },
      {
        'id': 'nr-deploy-recovered',
        'run_id': 'run-1',
        'node_id': 'deploy_recovered',
        'status': 'completed',
        'start_timestamp': '2026-01-01T10:00:02Z',
        'end_timestamp': '2026-01-01T10:00:03Z',
        'output': 'repaired output',
        'output_detail':
            '{"kind": "script", "stdout": "repaired output", '
            '"stderr": "", "recovered_by_watchdog": true, '
            '"watchdog_confidence": 0.87}',
        'resolved_inputs': const {},
      },
      {
        'id': 'nr-deploy-failed',
        'run_id': 'run-1',
        'node_id': 'deploy_failed',
        'status': 'failed',
        'start_timestamp': '2026-01-01T10:00:04Z',
        'end_timestamp': '2026-01-01T10:00:05Z',
        'output': 'announcing...',
        'output_detail':
            '{"kind": "script", "stdout": "announcing...", '
            '"stderr": "connection refused"}',
        'resolved_inputs': const {},
      },
    ],
  },
};

// The incident wire object: a genuine Agent Watchdog recovery attempt that
// did not clear the confidence gate, attributed to `deploy_failed`.
Map<String, dynamic> _incidentJson() => {
  'id': _incidentId,
  'incident_key':
      'aa11bb22cc33dd44ee55ff6677889900aa11bb22cc33dd44ee55ff6677889900',
  'run_id': 'run-1',
  'pipeline_id': 'pipe-1',
  'node_id': 'deploy_failed',
  'node_type': 'script',
  'failure_signature':
      'ffeeddccbbaa99887766554433221100ffeeddccbbaa99887766554433221100',
  'failure_reason': 'Announce failed: exited non-zero',
  'output_detail':
      '{"kind": "script", "stdout": "announcing...", '
      '"stderr": "connection refused"}',
  'severity': 'error',
  'resolved': false,
  // REQ-PIPELINE-063 AC-003 (bug-001): the real wire format now carries a
  // trailing "; attempts: <n>; budget_consumed: <label>" suffix after
  // "outcome: failed" -- this fixture must mirror it, or the integration
  // test cannot catch a regression in parseWatchdogIncidentNote's handling
  // of the current engine.py output.
  'suggested_fix':
      'agent watchdog diagnosis: agent watchdog produced a '
      'candidate output but the confidence gate did not pass '
      '(score=0.42); action attempted: repair or synthesize output; '
      'outcome: failed; attempts: 1; budget_consumed: unmeasured',
  'occurrence_count': 1,
  'created_at': '2026-01-01T10:00:05Z',
  'last_occurred_at': '2026-01-01T10:00:05Z',
};

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

// Mirrors req_ui_036 / req_server_028's sequential handshake (resume ->
// auth_ok, project subscribe echo, runs.list, runs.dag, runs.get, run
// subscribe echo), then answers `incidents.list` once a failed node is
// selected — REQ-SERVER-028's existing lazy-loading contract, deliberately
// left unchanged by this requirement (see task-02's Rationale).
Future<void> _installWsHandler(MockServer server) async {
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
    // subscribe and a chat thread list, never a DAG, so it stalls partway
    // through this fixed sequence and closes at test teardown -- wrap the
    // sequence so that expected close never surfaces as an uncaught
    // exception on the wrong connection.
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

      await session.receiveJson();
      session.sendJson(_runResponse);

      final runSub = await session.receiveJson();
      session.sendJson({
        'type': 'runs_subscribed',
        'scope': runSub['scope'],
        'scope_id': runSub['scope_id'],
      });
    } on StateError {
      return;
    }

    try {
      while (true) {
        final msg = await session.receiveJson();
        switch (msg['type']) {
          case 'incidents.list':
            session.sendJson({
              'type': 'incidents_list',
              'incidents': [_incidentJson()],
            });
          default:
            break;
        }
      }
    } on StateError {
      // Socket closed — test teardown.
    }
  });
}

Future<void> _pumpMonitor(WidgetTester tester) async {
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  await _installWsHandler(server);
  addTearDown(server.stop);

  await tester.pumpWidget(
    ArtalizedApp(
      runningPipelinesApiServiceFactory: _runningPipelinesFactory(),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: [_testProject]),
      pipelineApiService: FakePipelineApiService(
        initialPipelines: [_testPipeline],
      ),
      pipelineLauncherApiService: FakePipelineLauncherApiService(),
      pipelineOverviewApiServiceFactory: _overviewFactory(),
    ),
  );
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openProjectInShell(tester);
  // REQ-UI-086: the running pipeline's doorway to its monitor is now the
  // workbench sidebar's Runs section, not a `ProjectOverviewTab` tile.
  await openRunMonitorFromSidebar(tester, _testRunningRun.id);
  await pumpUntil(
    tester,
    () =>
        find.byType(DropdownButtonFormField<PipelineRun>).evaluate().isNotEmpty,
    description: 'monitor loaded',
    timeout: const Duration(seconds: 10),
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

  group('REQ-UI-078: visualize Agent Watchdog recovery in the run view', () {
    testWidgets('AC-001: the recovered node shows a distinct DAG-card badge, '
        'distinguishing it from an ordinary completed node', (tester) async {
      await _pumpMonitor(tester);

      // node_outputs are fetched eagerly on run selection (unlike incidents),
      // so the badge is visible without selecting any node first.
      expect(
        find.byKey(DagNodeWidget.recoveredBadgeKey('deploy_recovered')),
        findsOneWidget,
      );
      // An ordinary completed node carries no such badge.
      expect(
        find.byKey(DagNodeWidget.recoveredBadgeKey('prepare')),
        findsNothing,
      );
    });

    testWidgets(
      'AC-002: selecting the recovered node shows the confidence score '
      'and the "recovered by Agent Watchdog" label alongside its output',
      (tester) async {
        await _pumpMonitor(tester);

        await tester.tap(find.byKey(DagNodeWidget.nodeKey('deploy_recovered')));
        await tester.pumpAndSettle();

        final badgeFinder = find.byKey(
          PipelineMonitorScreen.recoveredByWatchdogBadgeKey,
        );
        expect(badgeFinder, findsOneWidget);
        expect(
          find.descendant(
            of: badgeFinder,
            matching: find.textContaining('Recovered by Agent Watchdog'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: badgeFinder,
            matching: find.textContaining('87%'),
          ),
          findsOneWidget,
        );
        // The node's regular output still renders alongside the label.
        expect(find.textContaining('repaired output'), findsWidgets);
      },
    );

    testWidgets(
      'AC-003: the watchdog-attempted failed node is visually distinct '
      'and its incident surfaces the diagnosis and attempted action',
      (tester) async {
        await _pumpMonitor(tester);

        // Before the incident is loaded (lazy per REQ-SERVER-028), no
        // watchdog-attempted badge is shown yet.
        expect(
          find.byKey(DagNodeWidget.watchdogAttemptedBadgeKey('deploy_failed')),
          findsNothing,
        );

        await tester.tap(find.byKey(DagNodeWidget.nodeKey('deploy_failed')));
        await tester.pumpAndSettle();
        // REQ-UI-083 DEV-002: the incident block (and its watchdog note)
        // moved off the Failure Detail sub-section and onto its own
        // Incidents tab (task-05) -- the inspector opens on Output by
        // default for this non-HITL node, so an explicit switch is needed
        // before this content (or this wait) can be found.
        await tester.tap(find.byKey(MonitorInspector.tabKey('Incidents')));
        await tester.pumpAndSettle();
        await pumpUntil(
          tester,
          () => find
              .byKey(PipelineMonitorScreen.incidentWatchdogNoteKey(_incidentId))
              .evaluate()
              .isNotEmpty,
          description: 'incident watchdog note',
        );

        // The DAG card now carries the distinct watchdog-attempted badge.
        expect(
          find.byKey(DagNodeWidget.watchdogAttemptedBadgeKey('deploy_failed')),
          findsOneWidget,
        );
        // The incident block surfaces the diagnosis and the attempted action.
        expect(
          find.textContaining('confidence gate did not pass (score=0.42)'),
          findsOneWidget,
        );
        expect(
          find.textContaining('repair or synthesize output'),
          findsOneWidget,
        );
      },
    );
  });
}
