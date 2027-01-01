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
import 'package:artalized_ui/src/screens/monitor/monitor_detail_sections.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

// REQ-UI-114: the run monitor shows a node as recovering while the Agent
// Watchdog works on it. Driven end to end through the real WebSocket service
// against a MockServer.
//
// Wire shape: every fixture below mirrors what the server emits for a
// `recovering` node run -- `status`/`run_state: "recovering"`, the original
// `failure_reason`, and the nested `recovery: {attempt, max_attempts, binding}`
// object built by `recovery_object` in server/artalized_server/run_monitor.py.
// The shape is pinned on the server side by
// `test_runs_get_and_runs_dag_report_a_recovering_node_with_its_counter` and
// `test_node_run_state_changed_broadcasts_each_recovery_attempt`
// (server/tests/test_api.py), which seed the row the engine's
// `IdentityStore.record_node_run_recovery` writes and assert these exact keys.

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
  pipelineConfig: '.artalized/pipelines/agent-watchdog.yaml',
  status: 'registered',
);

const _testRunningRun = PipelineRun(
  id: 'run-1',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

const _failureReason = 'Deploy failed: exited non-zero (exit 1)';
const _incidentId = 7;

Map<String, dynamic> _recovery(int attempt) => {
  'attempt': attempt,
  'max_attempts': 2,
  'binding': 'skill',
};

PipelineOverviewApiServiceFactory _overviewFactory() {
  return () => FakePipelineOverviewApiService(
    initialPipelines: const [_testPipeline],
    initialRunning: const [
      RunningRunSummary(pipelineId: 'pipe-1', run: _testRunningRun),
    ],
  );
}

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

// runs.dag: prepare (completed) -> deploy (recovering, attempt 1 of 2).
final _dagResponse = {
  'type': 'run_dag',
  'dag': {
    'run_id': 'run-1',
    'variable_scope': 'run-1',
    'nodes': [
      {
        'id': 'prepare',
        'label': 'Prepare',
        'type': 'script',
        'run_state': 'completed',
        'failure_reason': null,
        'elapsed_seconds': 0.2,
        'attempt': 1,
        'max_attempts': null,
        'recovery': null,
      },
      {
        'id': 'deploy',
        'label': 'Deploy',
        'type': 'script',
        'run_state': 'recovering',
        'failure_reason': _failureReason,
        'elapsed_seconds': 1.4,
        'attempt': 1,
        'max_attempts': null,
        'recovery': _recovery(1),
      },
    ],
    'edges': [
      {'source': 'prepare', 'target': 'deploy'},
    ],
  },
};

Map<String, dynamic> _nodeRun({
  required String id,
  required String nodeId,
  required String status,
  String? failureReason,
  String? output,
  String? outputDetail,
  Map<String, dynamic>? recovery,
}) => {
  'id': id,
  'run_id': 'run-1',
  'node_id': nodeId,
  'short_id': nodeId,
  'status': status,
  'start_timestamp': '2026-01-01T10:00:00Z',
  'end_timestamp': status == 'recovering' ? null : '2026-01-01T10:00:02Z',
  'failure_reason': failureReason,
  'recovery': recovery,
  'output': output,
  'output_detail': outputDetail,
  'variable_scope': 'run-1',
  'resolved_inputs': const {},
};

// runs.get for the run while `deploy` recovers.
Map<String, dynamic> _runResponse({required Map<String, dynamic> deploy}) => {
  'type': 'run',
  'run': {
    'id': 'run-1',
    'pipeline_id': 'pipe-1',
    'status': 'running',
    'start_timestamp': '2026-01-01T00:00:00Z',
    'node_runs': [
      _nodeRun(
        id: 'nr-prepare',
        nodeId: 'prepare',
        status: 'completed',
        output: 'prepared',
        outputDetail: '{"kind": "script"}',
      ),
      deploy,
    ],
  },
};

final _recoveringDeploy = _nodeRun(
  id: 'nr-deploy',
  nodeId: 'deploy',
  status: 'recovering',
  failureReason: _failureReason,
  recovery: _recovery(1),
);

// The engine clears the failure reason on `recovering -> completed` and
// persists the recovered marker in output_detail (`_build_node_output_detail`).
final _recoveredDeploy = _nodeRun(
  id: 'nr-deploy',
  nodeId: 'deploy',
  status: 'completed',
  output: 'repaired output',
  outputDetail:
      '{"kind": "script", "stdout": "repaired output", "stderr": "", '
      '"recovered_by_watchdog": true, "watchdog_confidence": 0.9}',
  recovery: _recovery(1),
);

Map<String, dynamic> _stateChanged(
  String status, {
  String? failureReason,
  Map<String, dynamic>? recovery,
}) => {
  'type': 'node_run_state_changed',
  'run_id': 'run-1',
  'node_run_id': 'nr-deploy',
  'node_id': 'deploy',
  'short_id': 'deploy',
  'node_name': 'Deploy',
  'status': status,
  'variable_scope': 'run-1',
  'failure_reason': failureReason,
  'elapsed_seconds': 2.0,
  'attempt': 1,
  'recovery': recovery,
  'usage': const {
    'input_tokens': null,
    'output_tokens': null,
    'cache_creation_tokens': null,
    'cache_read_tokens': null,
    'thinking_tokens': null,
    'reported_cost': null,
    'cache_lapse': null,
  },
  'invocation_count': 0,
  'invocations': const [],
  'served_model': null,
};

// The incident the engine records when recovery is exhausted, carrying the
// Agent Watchdog note REQ-UI-078's attempted-recovery badge parses.
Map<String, dynamic> _incidentJson() => {
  'id': _incidentId,
  'incident_key':
      '0011223344556677889900aabbccddeeff0011223344556677889900aabbccdd',
  'run_id': 'run-1',
  'pipeline_id': 'pipe-1',
  'node_id': 'deploy',
  'node_type': 'script',
  'failure_signature':
      'ffeeddccbbaa99887766554433221100ffeeddccbbaa99887766554433221100',
  'failure_reason': _failureReason,
  'output_detail': '{"kind": "script", "stdout": "", "stderr": "exit 1"}',
  'severity': 'error',
  'resolved': false,
  'suggested_fix':
      'agent watchdog diagnosis: agent watchdog produced a candidate output '
      'but the confidence gate did not pass (score=0.30); action attempted: '
      'repair or synthesize output; outcome: failed; attempts: 2; '
      'budget_consumed: unmeasured',
  'occurrence_count': 1,
  'created_at': '2026-01-01T10:00:05Z',
  'last_occurred_at': '2026-01-01T10:00:05Z',
};

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

// The monitor's connection, once its handshake completed, plus the node run
// `runs.get` currently answers for `deploy` (swapped when recovery ends).
class _Wire {
  MockWebSocketSession? monitor;
  Map<String, dynamic> deploy = _recoveringDeploy;
}

Future<void> _installWsHandler(MockServer server, _Wire wire) async {
  server.respondToWebSocket('/', (session) async {
    await session.receiveJson();
    session.sendJson({'type': 'auth_ok'});
    // A second connection (the sidebar's unread-thread source) stalls partway
    // through this sequence and closes at teardown; see req_ui_078_test.dart.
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
      session.sendJson(_runResponse(deploy: wire.deploy));
      final runSub = await session.receiveJson();
      session.sendJson({
        'type': 'runs_subscribed',
        'scope': runSub['scope'],
        'scope_id': runSub['scope_id'],
      });
      wire.monitor = session;
    } on StateError {
      return;
    }

    try {
      while (true) {
        final msg = await session.receiveJson();
        switch (msg['type']) {
          case 'runs.get':
            session.sendJson(_runResponse(deploy: wire.deploy));
          case 'incidents.list':
            session.sendJson({'type': 'incidents_list', 'incidents': const []});
          default:
            break;
        }
      }
    } on StateError {
      // Socket closed: test teardown.
    }
  });
}

Future<_Wire> _pumpMonitor(WidgetTester tester) async {
  final wire = _Wire();
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  await _installWsHandler(server, wire);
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
  await openRunMonitorFromSidebar(tester, _testRunningRun.id);
  await pumpUntil(
    tester,
    () => find.byKey(DagNodeWidget.nodeKey('deploy')).evaluate().isNotEmpty &&
        wire.monitor != null,
    description: 'monitor loaded',
    timeout: const Duration(seconds: 10),
  );
  return wire;
}

Finder _inDeployCard(Finder matching) => find.descendant(
  of: find.byKey(DagNodeWidget.nodeKey('deploy')),
  matching: matching,
);

Finder _marker() =>
    find.byKey(DagNodeWidget.watchdogRecoveringMarkerKey('deploy'));

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-UI-114: the run monitor shows a node as recovering', () {
    testWidgets(
      'AC-002/AC-003/AC-005: a recovering node has its own card state, an '
      'attempt marker that advances live, a detail panel with the original '
      'failure, and a run-level recovery line',
      (tester) async {
        final wire = await _pumpMonitor(tester);

        // AC-002: its own card state and the watchdog marker -- never Running.
        expect(_inDeployCard(find.text('Recovering')), findsOneWidget);
        expect(_inDeployCard(find.text('Running')), findsNothing);
        expect(_marker(), findsOneWidget);
        expect(
          find.descendant(of: _marker(), matching: find.text('attempt 1 of 2')),
          findsOneWidget,
        );
        // AC-005: the run header announces the recovery.
        final banner = find.byKey(MonitorRunHeader.watchdogRecoveringKey);
        expect(banner, findsOneWidget);
        expect(
          find.descendant(
            of: banner,
            matching: find.textContaining('Agent Watchdog recovery in progress'),
          ),
          findsOneWidget,
        );

        // AC-002: the next attempt advances the marker without a reload.
        wire.monitor!.sendJson(
          _stateChanged(
            'recovering',
            failureReason: _failureReason,
            recovery: _recovery(2),
          ),
        );
        await pumpUntil(
          tester,
          () => find
              .descendant(of: _marker(), matching: find.text('attempt 2 of 2'))
              .evaluate()
              .isNotEmpty,
          description: 'attempt 2 marker',
        );
        expect(_inDeployCard(find.text('Running')), findsNothing);

        // AC-003: the detail panel shows the original failure and the counter.
        await tester.tap(find.byKey(DagNodeWidget.nodeKey('deploy')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(MonitorDetailSections.recoveringSectionKey),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(MonitorDetailSections.recoveringFailureReasonKey),
            matching: find.textContaining('Deploy failed: exited non-zero'),
          ),
          findsOneWidget,
        );
        final attemptLine = tester.widget<Text>(
          find.byKey(MonitorDetailSections.recoveringAttemptKey),
        );
        expect(attemptLine.data, contains('attempt 2 of 2'));
      },
    );

    testWidgets(
      'AC-004/AC-005: a recovered node switches live to the '
      'recovered-by-watchdog badge and the recovery line disappears',
      (tester) async {
        final wire = await _pumpMonitor(tester);
        expect(_marker(), findsOneWidget);

        // The node streamed output before it failed, so the monitor holds a
        // live buffer it promotes on completion. The recovered marker lives
        // only in the persisted output, which must still be re-fetched.
        wire.monitor!.sendJson({
          'type': 'node.output_chunk',
          'run_id': 'run-1',
          'node_run_id': 'nr-deploy',
          'node_id': 'deploy',
          'variable_scope': 'run-1',
          'content': 'deploying...',
        });
        await tester.pump(const Duration(milliseconds: 300));
        wire.deploy = _recoveredDeploy;
        wire.monitor!.sendJson(
          _stateChanged('completed', recovery: _recovery(1)),
        );
        await pumpUntil(
          tester,
          () => find
              .byKey(DagNodeWidget.recoveredBadgeKey('deploy'))
              .evaluate()
              .isNotEmpty,
          description: 'recovered-by-watchdog badge',
        );

        expect(_inDeployCard(find.text('Succeeded')), findsOneWidget);
        expect(_marker(), findsNothing);
        expect(find.byKey(MonitorRunHeader.watchdogRecoveringKey), findsNothing);
      },
    );

    testWidgets(
      'AC-004: an unrecovered node switches live to failed with the '
      'watchdog-attempted-recovery badge',
      (tester) async {
        final wire = await _pumpMonitor(tester);
        expect(_marker(), findsOneWidget);

        wire.monitor!
          ..sendJson(
            _stateChanged(
              'failed',
              failureReason: _failureReason,
              recovery: _recovery(2),
            ),
          )
          ..sendJson({'type': 'incident_created', 'incident': _incidentJson()});
        await pumpUntil(
          tester,
          () => find
              .byKey(DagNodeWidget.watchdogAttemptedBadgeKey('deploy'))
              .evaluate()
              .isNotEmpty,
          description: 'watchdog-attempted badge',
        );

        expect(_inDeployCard(find.text('Failed')), findsOneWidget);
        expect(_marker(), findsNothing);
        expect(find.byKey(MonitorRunHeader.watchdogRecoveringKey), findsNothing);
      },
    );
  });
}
