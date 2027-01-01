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

// Integration test for REQ-UI-138 AC-1: the launcher offers no per-run audit
// and `trigger_pipeline` never carries an `audit` field, driven through the
// rendered launcher and the real WebSocket launcher service against a
// MockServer. The server refuses a trigger that carries the field.

import 'package:artalized_ui/artalized_ui.dart';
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
  pipelineConfig: '.artalized/pipelines/agent-dialogue.yaml',
  status: 'registered',
);

const _descriptors = <Map<String, dynamic>>[
  {
    'input_id': 'note',
    'label': 'Note',
    'type': 'text',
    'required': false,
    'dynamic': false,
  },
];

const _runsListResponse = {
  'type': 'runs_list',
  'runs': [
    {
      'id': 'run-1',
      'run_number': 1,
      'branch': 'main',
      'status': 'running',
      'started_at': '2026-01-01T00:00:00Z',
      'ended_at': null,
      'binding_profile': 'default',
    },
  ],
};

const _dagResponse = {
  'type': 'run_dag',
  'dag': {
    'run_id': 'run-1',
    'nodes': [
      {
        'id': 'begin',
        'label': 'Begin',
        'kind': 'start',
        'state': 'completed',
        'resource': null,
        'elapsed_seconds': 0.1,
        'config': {},
      },
    ],
    'edges': [],
  },
};

const _runResponse = {
  'type': 'run',
  'run': {
    'id': 'run-1',
    'pipeline_id': 'pipe-1',
    'status': 'running',
    'start_timestamp': '2026-01-01T00:00:00Z',
    'binding_profile': 'default',
    'node_runs': [],
  },
};

// Opens the launcher against a MockServer that records every
// `trigger_pipeline` payload it receives.
Future<List<Map<String, dynamic>>> _openLauncher(WidgetTester tester) async {
  final server = await MockServer.start();
  server.respondTo(
    '/health',
    (_) => const MockResponse(body: '{"status":"ok"}'),
  );
  final triggers = <Map<String, dynamic>>[];
  server.respondToWebSocket('/', (session) async {
    await session.receiveJson(); // resume
    session.sendJson({'type': 'auth_ok'});
    final Map<String, dynamic> msg;
    try {
      msg = await session.receiveJson();
    } on StateError {
      // A connection that closes right after auth (the shell's own probes, or
      // test teardown) has nothing more to answer.
      return;
    }
    switch (msg['type']) {
      case 'pipeline.scan_inputs':
        session.sendJson({
          'type': 'pipeline.scan_inputs',
          'descriptors': _descriptors,
        });
      case 'pipeline.bindings.list':
        session.sendJson({
          'type': 'pipeline.bindings.list',
          'pipeline_id': msg['pipeline_id'],
          'profiles': ['default'],
        });
      case 'trigger_pipeline':
        triggers.add(msg);
        session.sendJson({
          'type': 'pipeline_triggered',
          'pipeline_id': msg['pipeline_id'],
          'run_id': 'run-1',
        });
      case 'runs.subscribe':
        // The monitor tab the launcher opens after a successful launch: answer
        // its handshake so it stays quiet for the rest of the test.
        try {
          session.sendJson({
            'type': 'runs_subscribed',
            'scope': msg['scope'],
            'scope_id': msg['scope_id'],
          });
          await session.receiveJson(); // runs.list
          session.sendJson(_runsListResponse);
          await session.receiveJson(); // runs.dag
          session.sendJson(_dagResponse);
          await session.receiveJson(); // runs.get
          session.sendJson(_runResponse);
          final runSub = await session.receiveJson(); // run-scope subscribe
          session.sendJson({
            'type': 'runs_subscribed',
            'scope': runSub['scope'],
            'scope_id': runSub['scope_id'],
          });
          while (true) {
            await session.receiveJson();
          }
        } on StateError {
          // Socket closed: test teardown.
        }
      default:
        break;
    }
  });
  addTearDown(server.stop);

  await tester.pumpWidget(
    ArtalizedApp(
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(
        pipelinesByProject: const {
          'proj-1': [_testPipeline],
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
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
        initialPipelines: const [_testPipeline],
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openProjectInShell(tester);
  await pumpUntil(
    tester,
    () => find.byKey(ProjectOverviewTab.runPipelineKey).evaluate().isNotEmpty,
    description: 'pipeline tile',
  );
  await tester.tap(find.byKey(ProjectOverviewTab.runPipelineKey));
  await tester.pumpAndSettle();
  await pumpUntil(
    tester,
    () => find
        .byKey(PipelineLauncherScreen.submitButtonKey)
        .evaluate()
        .isNotEmpty,
    description: 'launcher form loaded',
  );
  return triggers;
}

// Taps Launch run and waits for the trigger to reach the server. The monitor
// tab opened afterwards keeps polling a server this fixture does not script,
// so the frame loop never settles; pump a bounded time instead.
Future<void> _launch(
  WidgetTester tester,
  List<Map<String, dynamic>> triggers,
) async {
  await tester.ensureVisible(
    find.byKey(PipelineLauncherScreen.submitButtonKey),
  );
  await tester.tap(find.byKey(PipelineLauncherScreen.submitButtonKey));
  await pumpUntil(
    tester,
    () => triggers.isNotEmpty,
    description: 'trigger_pipeline to reach the server',
  );
  // Let the monitor tab the launch opens finish its handshake before the
  // MockServer goes away at teardown.
  await pumpUntil(
    tester,
    () => find.byType(PipelineLauncherScreen).evaluate().isEmpty,
    description: 'launcher to close after the launch',
  );
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('the launcher offers no audit and sends no audit field', (
    tester,
  ) async {
    final triggers = await _openLauncher(tester);

    expect(
      find.descendant(
        of: find.byType(PipelineLauncherScreen),
        matching: find.textContaining(RegExp('audit', caseSensitive: false)),
      ),
      findsNothing,
    );

    await _launch(tester, triggers);

    expect(triggers, hasLength(1));
    expect(triggers.single.containsKey('audit'), isFalse);
  });
}
