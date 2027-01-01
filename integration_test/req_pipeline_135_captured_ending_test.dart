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

// REQ-PIPELINE-135 AC-004/AC-007: a `pipeline` node that captured the ending of
// the pipeline it called shows it in the run monitor as the callee's ending, and
// a call node whose callee completed shows none. Driven through the real
// WebSocket service against a MockServer.
//
// Fixture origin: the node run dicts mirror the wire shape the server serializes
// for `runs.get` (`doc/server-websocket-api.md`, "Pipeline node run
// `output_detail`"): `output_detail` is the JSON text the engine writes in
// `_build_node_output_detail` (`pipeline/artalized_pipeline/engine.py`), and the
// same text is asserted from a real engine run by
// `pipeline/tests/test_capture_ending.py`. Not captured from a live `runs.get`
// (no demo stack was launched for this task).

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

final _dagResponse = {
  'type': 'run_dag',
  'dag': {
    'run_id': 'run-1',
    'nodes': [
      {
        'id': 'call',
        'label': 'Call the callee',
        'kind': 'pipeline',
        'state': 'completed',
        'resource': 'reference:example-pipeline-capture-ending-callee',
        'elapsed_seconds': 1.1,
        'config': {
          'pipeline': 'reference:example-pipeline-capture-ending-callee',
          'capture_ending': ['halted'],
        },
      },
    ],
    'edges': <Map<String, String>>[],
  },
};

Map<String, dynamic> _runResponse(Map<String, dynamic> nodeRun) => {
  'type': 'run',
  'run': {
    'id': 'run-1',
    'pipeline_id': 'pipe-1',
    'status': 'running',
    'start_timestamp': '2026-01-01T00:00:00Z',
    'node_runs': [
      {
        'id': 'nr-call',
        'run_id': 'run-1',
        'node_id': 'call',
        'status': 'completed',
        'start_timestamp': '2026-01-01T10:00:02Z',
        'end_timestamp': '2026-01-01T10:00:03Z',
        'resolved_inputs': const {},
        ...nodeRun,
      },
    ],
  },
};

Map<String, dynamic> _capturedNodeRun() => {
  'output': 'callee halted: nothing to deliver',
  'output_detail':
      '{"kind": "pipeline", "captured_ending": '
      '{"end_status": "halted", "end_message": "callee halted: nothing to deliver"}}',
};

Map<String, dynamic> _completedNodeRun() => {
  'output': 'callee finished',
  'output_detail': '{"kind": "pipeline", "captured_ending": null}',
};

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

Future<void> _installWsHandler(
  MockServer server,
  Map<String, dynamic> nodeRun,
) async {
  server.respondToWebSocket('/', (session) async {
    await session.receiveJson();
    session.sendJson({'type': 'auth_ok'});
    // The sidebar's unread-thread source opens its own connection that stalls
    // partway through this fixed sequence and closes at teardown.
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
      session.sendJson(_runResponse(nodeRun));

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
        await session.receiveJson();
      }
    } on StateError {
      // Socket closed: test teardown.
    }
  });
}

Future<void> _pumpMonitor(
  WidgetTester tester,
  Map<String, dynamic> nodeRun,
) async {
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  await _installWsHandler(server, nodeRun);
  addTearDown(server.stop);

  await tester.pumpWidget(
    ArtalizedApp(
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(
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
      projectApiService: FakeProjectApiService(initialProjects: [_testProject]),
      pipelineApiService: FakePipelineApiService(
        initialPipelines: [_testPipeline],
      ),
      pipelineLauncherApiService: FakePipelineLauncherApiService(),
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
        initialPipelines: const [_testPipeline],
        initialRunning: const [
          RunningRunSummary(pipelineId: 'pipe-1', run: _testRunningRun),
        ],
      ),
    ),
  );
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openProjectInShell(tester);
  await openRunMonitorFromSidebar(tester, _testRunningRun.id);
  await pumpUntil(
    tester,
    () =>
        find.byType(DropdownButtonFormField<PipelineRun>).evaluate().isNotEmpty,
    description: 'monitor loaded',
    timeout: const Duration(seconds: 10),
  );
  await tester.tap(find.byKey(DagNodeWidget.nodeKey('call')));
  await tester.pumpAndSettle();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-PIPELINE-135: the monitor shows a captured callee ending', () {
    testWidgets('AC-004/AC-007: a captured ending is shown as the callee\'s '
        'ending with its status and message', (tester) async {
      await _pumpMonitor(tester, _capturedNodeRun());

      final ending = find.byKey(PipelineMonitorScreen.capturedEndingKey);
      expect(ending, findsOneWidget);
      expect(
        find.descendant(
          of: ending,
          matching: find.text('Callee ended: halted'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: ending,
          matching: find.text('callee halted: nothing to deliver'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('AC-004/AC-007: a callee that completed shows no captured '
        'ending', (tester) async {
      await _pumpMonitor(tester, _completedNodeRun());

      expect(find.byKey(PipelineMonitorScreen.capturedEndingKey), findsNothing);
      expect(find.text('callee finished'), findsWidgets);
    });
  });
}
