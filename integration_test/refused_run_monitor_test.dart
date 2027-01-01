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

// REQ-PLATFORM-075 AC 4 (TC-004): the run monitor opened on a run refused at
// startup shows every validation error with its remedy, and the pipeline's
// DAG with no node started -- never an empty canvas. The tests drive the real
// `ArtalizedApp` shell and the real WebSocket monitor client; the MockServer
// replies are the server's own, captured by
// `server/tests/test_refused_run_listing.py::
// test_refused_run_ui_fixture_matches_real_wire`.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/screens/monitor/monitor_cockpit_body.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';
import 'helpers/token_wire_fixtures.dart';

const _project = Project(
  id: 'project-refused-1',
  name: 'Test Project',
  workspacePath: '/tmp/test-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'pipeline-refused-1',
  pipelineConfig: '.artalized/pipelines/breakdown.yaml',
  status: 'registered',
);

const _runId = 'run-refused-1';

const _listedRun = PipelineRun(
  id: _runId,
  runNumber: 1,
  branch: 'main',
  status: 'failed',
  startedAt: '2026-01-01T00:00:00Z',
  endedAt: '2026-01-01T00:00:00Z',
);

/// The server side of one test: the captured replies, with `runs.list` and
/// `runs.get` optionally rewritten (a legacy row carries no structured errors).
class _Wire {
  _Wire({this.stripValidationErrors = false})
    : fixtures = loadTokenWireFixture('refused_run_wire.json');

  final Map<String, dynamic> fixtures;
  final bool stripValidationErrors;

  Map<String, dynamic> _runRow(Map<String, dynamic> row) =>
      stripValidationErrors
      ? {...row, 'validation_errors': const <Map<String, dynamic>>[]}
      : row;

  Map<String, dynamic> get runsList {
    final reply = fixtures['runs_list'] as Map<String, dynamic>;
    return {
      ...reply,
      'runs': [
        for (final row in reply['runs'] as List<dynamic>)
          _runRow(row as Map<String, dynamic>),
      ],
    };
  }

  Map<String, dynamic> get runsGet {
    final reply = fixtures['runs_get'] as Map<String, dynamic>;
    return {...reply, 'run': _runRow(reply['run'] as Map<String, dynamic>)};
  }

  List<Map<String, dynamic>> get validationErrors => [
    for (final error
        in (fixtures['runs_get']
                as Map<String, dynamic>)['run']['validation_errors']
            as List<dynamic>)
      error as Map<String, dynamic>,
  ];

  List<String> get nodeIds => [
    for (final node
        in (fixtures['runs_dag'] as Map<String, dynamic>)['dag']['nodes']
            as List<dynamic>)
      (node as Map<String, dynamic>)['id'] as String,
  ];

  Future<void> serve(MockWebSocketSession session) async {
    await session.receiveJson(); // resume
    session.sendJson({'type': 'auth_ok'});
    try {
      while (true) {
        final msg = await session.receiveJson();
        switch (msg['type']) {
          case 'runs.subscribe':
            session.sendJson({
              'type': 'runs_subscribed',
              'scope': msg['scope'],
              'scope_id': msg['scope_id'],
            });
          case 'runs.list':
            session.sendJson(runsList);
          case 'runs.dag':
            session.sendJson(fixtures['runs_dag'] as Map<String, dynamic>);
          case 'runs.get':
            session.sendJson(runsGet);
          default:
            break;
        }
      }
    } on StateError {
      // The socket closed: test teardown.
    }
  }
}

Future<_Wire> _openRefusedRunMonitor(
  WidgetTester tester, {
  bool stripValidationErrors = false,
}) async {
  final wire = _Wire(stripValidationErrors: stripValidationErrors);
  final server = await MockServer.start();
  server.respondTo(
    '/health',
    (_) => const MockResponse(body: '{"status":"ok"}'),
  );
  server.respondToWebSocket('/', wire.serve);
  addTearDown(server.stop);

  await tester.pumpWidget(
    ArtalizedApp(
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(
        pipelinesByProject: const {
          'project-refused-1': [_pipeline],
        },
      ),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: [_project]),
      pipelineApiService: FakePipelineApiService(initialPipelines: [_pipeline]),
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
        initialPipelines: const [_pipeline],
        initialTerminal: const [
          RunningRunSummary(pipelineId: 'pipeline-refused-1', run: _listedRun),
        ],
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openProjectInShell(tester);
  await openRunFromRunsPage(tester, _runId);
  return wire;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'AC 4: the monitor of a refused run shows the DAG with no node started '
    'and every validation error with its remedy',
    (tester) async {
      final wire = await _openRefusedRunMonitor(tester);

      await pumpUntil(
        tester,
        () => find
            .byKey(DagNodeWidget.nodeKey(wire.nodeIds.first))
            .evaluate()
            .isNotEmpty,
        description: 'the refused run DAG',
        timeout: const Duration(seconds: 15),
      );

      expect(find.text('No pipeline data available.'), findsNothing);
      for (final nodeId in wire.nodeIds) {
        expect(
          find.byKey(DagNodeWidget.nodeKey(nodeId)),
          findsOneWidget,
          reason: 'node $nodeId is rendered',
        );
        expect(
          find.byKey(DagNodeWidget.stateBadgeKey(nodeId)),
          findsNothing,
          reason: 'node $nodeId has not started',
        );
      }

      expect(
        find.byKey(MonitorCockpitBody.validationErrorsPanelKey),
        findsOneWidget,
      );
      final errors = wire.validationErrors;
      for (var i = 0; i < errors.length; i++) {
        final row = find.byKey(MonitorCockpitBody.validationErrorRowKey(i));
        expect(row, findsOneWidget);
        expect(
          find.descendant(
            of: row,
            matching: find.text(errors[i]['reason'] as String),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: row,
            matching: find.text(errors[i]['remedy'] as String),
          ),
          findsOneWidget,
        );
      }
    },
  );

  testWidgets(
    'AC 4: a legacy refused run with no structured errors falls back to its '
    'failure reason, still beside the DAG',
    (tester) async {
      final wire = await _openRefusedRunMonitor(
        tester,
        stripValidationErrors: true,
      );

      await pumpUntil(
        tester,
        () => find
            .byKey(DagNodeWidget.nodeKey(wire.nodeIds.first))
            .evaluate()
            .isNotEmpty,
        description: 'the refused run DAG',
        timeout: const Duration(seconds: 15),
      );

      final reason =
          (wire.fixtures['runs_get']
                  as Map<String, dynamic>)['run']['failure_reason']
              as String;
      expect(find.text('No pipeline data available.'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(MonitorCockpitBody.validationErrorsPanelKey),
          matching: find.text(reason),
        ),
        findsOneWidget,
      );
    },
  );
}
