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

// REQ-SERVER-037 task-05: end-to-end coverage of the run monitor's
// Pause/Resume control, driven against a real `MockServer` WebSocket
// boundary the same way `req_ui_083_test.dart` / `req_ui_093_test.dart` do
// -- fixtures mirror the server's own emit shapes (`runs.pause_ok`,
// `runs.resume_ok`, `run_state_changed{status: paused}`) rather than
// whatever the widget layer happens to accept.

import 'dart:async';

import 'package:artalized_ui/artalized_ui.dart';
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

const _testProject = Project(
  id: 'proj-server-037',
  name: 'Pause Project',
  workspacePath: '/tmp/pause-037',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'pipe-server-037',
  pipelineConfig: '.artalized/pipelines/pause.yaml',
  status: 'registered',
);

const _runId = 'run-server-037';
const _liveNodeId = 'work';

const _runningRun = PipelineRun(
  id: _runId,
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

Map<String, dynamic> _runsListResponse(String status) => {
      'type': 'runs_list',
      'runs': [
        {
          'id': _runId,
          'run_number': 1,
          'branch': 'main',
          'status': status,
          'started_at': '2026-01-01T00:00:00Z',
          'ended_at': null,
        },
      ],
    };

final _dagResponse = {
  'type': 'run_dag',
  'dag': {
    'run_id': _runId,
    'nodes': [
      {'id': _liveNodeId, 'label': 'Work', 'kind': 'script', 'state': 'running'},
    ],
    'edges': <Map<String, dynamic>>[],
  },
};

final _runResponse = {
  'type': 'run',
  'run': {
    'id': _runId,
    'pipeline_id': 'pipe-server-037',
    'status': 'running',
    'start_timestamp': '2026-01-01T00:00:00Z',
    'node_runs': <Map<String, dynamic>>[],
  },
};

PipelineOverviewApiServiceFactory _overviewFactory() => () =>
    FakePipelineOverviewApiService(
      initialPipelines: const [_testPipeline],
      initialRunning: const [
        RunningRunSummary(pipelineId: 'pipe-server-037', run: _runningRun),
      ],
    );

/// Installs a router-style WS handler. [pauseReply] lets a test send an
/// `error` frame instead of `runs.pause_ok`, to exercise the surfaced
/// `runControlError` path.
Future<void> _installWsHandler(
  MockServer server, {
  List<String> pausedRunIds = const [],
  List<String> resumedRunIds = const [],
  Map<String, dynamic> Function(Map<String, dynamic> msg)? pauseReply,
}) async {
  server.respondToWebSocket('/', (session) async {
    await session.receiveJson();
    session.sendJson({'type': 'auth_ok'});
    var runStatus = 'running';

    unawaited(() async {
      while (true) {
        final Map<String, dynamic> msg;
        try {
          msg = await session.receiveJson();
        } catch (_) {
          return;
        }
        switch (msg['type'] as String?) {
          case 'runs.subscribe':
            session.sendJson({
              'type': 'runs_subscribed',
              'scope': msg['scope'],
              'scope_id': msg['scope_id'],
            });
          case 'runs.unsubscribe':
            session.sendJson({
              'type': 'runs_unsubscribed',
              'scope': msg['scope'],
              'scope_id': msg['scope_id'],
            });
          case 'runs.list':
            session.sendJson(_runsListResponse(runStatus));
          case 'runs.dag':
            session.sendJson(_dagResponse);
          case 'runs.get':
            session.sendJson(_runResponse);
          case 'incidents.list':
            session.sendJson({'type': 'incidents_list', 'incidents': <Map<String, dynamic>>[]});
          case 'runs.pause':
            pausedRunIds.add(msg['run_id'] as String);
            if (pauseReply != null) {
              session.sendJson(pauseReply(msg));
              continue;
            }
            runStatus = 'paused';
            session.sendJson({
              'type': 'runs.pause_ok',
              'run_id': msg['run_id'],
              'status': 'paused',
              'suspended_node_run_ids': <String>[],
            });
            // The real server's dispatch-gate/suspension write is followed
            // by the same `run_state_changed` push every run-status
            // transition broadcasts (`_check_run_state_changes`); the
            // monitor's Pause->Resume flip depends on this push, not on the
            // `runs.pause_ok` reply.
            session.sendJson({
              'type': 'run_state_changed',
              'pipeline_id': _testPipeline.id,
              'run_id': msg['run_id'],
              'status': 'paused',
              'failure_reason': null,
              'failure_kind': null,
            });
          case 'runs.resume':
            resumedRunIds.add(msg['run_id'] as String);
            runStatus = 'running';
            session.sendJson({
              'type': 'runs.resume_ok',
              'run_id': msg['run_id'],
              'status': 'running',
              'resumed_node_run_ids': <String>[],
              'respawned': false,
            });
            session.sendJson({
              'type': 'run_state_changed',
              'pipeline_id': _testPipeline.id,
              'run_id': msg['run_id'],
              'status': 'running',
              'failure_reason': null,
              'failure_kind': null,
            });
          case 'hitl.history':
            session.sendJson({
              'type': 'hitl.history',
              'run_id': _runId,
              'node_id': msg['node_id'],
              'node_run_id': null,
              'turns': <Map<String, dynamic>>[],
              'output_chunks': <Map<String, dynamic>>[],
            });
          case 'chat.list_threads':
            session.sendJson({
              'type': 'chat.threads',
              'run_id': _runId,
              'threads': <Map<String, dynamic>>[],
            });
        }
      }
    }());

    await session.done.catchError((_) {});
  });
}

Widget _app(MockServer server) => ArtalizedApp(
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: [_testProject]),
      pipelineApiService: FakePipelineApiService(initialPipelines: [_testPipeline]),
      pipelineLauncherApiService: FakePipelineLauncherApiService(),
      pipelineOverviewApiServiceFactory: _overviewFactory(),
    );

Future<void> _openMonitor(WidgetTester tester) async {
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openProjectInShell(tester);
  await pumpUntil(
    tester,
    () => find
        .byKey(ProjectOverviewTab.lastRunCellKey('pipe-server-037'))
        .evaluate()
        .isNotEmpty,
    description: 'last-run cell for the running pipeline',
  );
  await tester.tap(find.byKey(ProjectOverviewTab.lastRunCellKey('pipe-server-037')));
  await tester.pumpAndSettle();
  await pumpUntil(
    tester,
    () =>
        find.byType(DropdownButtonFormField<PipelineRun>).evaluate().isNotEmpty ||
        find.byKey(PipelineMonitorScreen.errorKey).evaluate().isNotEmpty,
    description: 'monitor loaded',
    timeout: const Duration(seconds: 10),
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'Pause is enabled on the running run; tapping it sends runs.pause and '
    'the run_state_changed push flips the button to Resume; tapping Resume '
    'sends runs.resume and flips it back',
    (tester) async {
      final paused = <String>[];
      final resumed = <String>[];
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      await _installWsHandler(server, pausedRunIds: paused, resumedRunIds: resumed);
      addTearDown(server.stop);

      await tester.pumpWidget(_app(server));
      await tester.pumpAndSettle();
      await _openMonitor(tester);

      final pauseButton = tester.widget<TextButton>(
        find.descendant(
          of: find.byKey(MonitorRunControls.pauseKey),
          matching: find.byType(TextButton),
        ),
      );
      expect(pauseButton.onPressed, isNotNull);

      await tester.tap(find.byKey(MonitorRunControls.pauseKey));
      await tester.pumpAndSettle();

      expect(paused, [_runId]);
      expect(find.byKey(MonitorRunControls.resumeKey), findsOneWidget);
      expect(find.byKey(MonitorRunControls.pauseKey), findsNothing);

      await tester.tap(find.byKey(MonitorRunControls.resumeKey));
      await tester.pumpAndSettle();

      expect(resumed, [_runId]);
      expect(find.byKey(MonitorRunControls.pauseKey), findsOneWidget);
      expect(find.byKey(MonitorRunControls.resumeKey), findsNothing);
    },
  );

  testWidgets(
    'a runs.pause error reply surfaces through runControlError without '
    'flipping the button',
    (tester) async {
      final paused = <String>[];
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      await _installWsHandler(
        server,
        pausedRunIds: paused,
        pauseReply: (msg) => {
          'type': 'error',
          'code': 'invalid_status',
          'message': "Run status is 'completed', not 'running'",
          'run_id': msg['run_id'],
          'status': 'completed',
        },
      );
      addTearDown(server.stop);

      await tester.pumpWidget(_app(server));
      await tester.pumpAndSettle();
      await _openMonitor(tester);

      await tester.tap(find.byKey(MonitorRunControls.pauseKey));
      await tester.pumpAndSettle();

      expect(paused, [_runId]);
      // The run never transitioned -- Pause is still the rendered control.
      expect(find.byKey(MonitorRunControls.pauseKey), findsOneWidget);
      expect(find.byKey(MonitorRunControls.resumeKey), findsNothing);
      // The error icon (see MonitorRunControls.build) renders when
      // runControlError is non-null.
      expect(find.byIcon(Icons.error_outline), findsOneWidget);
    },
  );
}
