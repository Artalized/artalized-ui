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

// REQ-UI-100 task-04: the phone inspector as a pushed page (TC-005); canvas
// drags never swipe pages. Wire shapes mirror `req_server_037_test.dart`.

import 'dart:async';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/screens/monitor/monitor_cockpit_body.dart';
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
import 'helpers/monitor_navigation.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

const _project = Project(
  id: 'proj-100-phone',
  name: 'Inspector Project',
  workspacePath: '/tmp/phone-inspector-100',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'pipe-100-phone',
  pipelineConfig: '.artalized/pipelines/inspector.yaml',
  status: 'registered',
);

const _nodeCount = 14;
const _runId = 'run-100-phone';

const _listedRun = PipelineRun(
  id: _runId,
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

Future<void> _installWsHandler(MockServer server, String runStatus) async {
  server.respondToWebSocket('/', (session) async {
    await session.receiveJson();
    session.sendJson({'type': 'auth_ok'});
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
            session.sendJson({
              'type': 'runs_list',
              'runs': [
                {
                  'id': _runId,
                  'run_number': 1,
                  'branch': 'main',
                  'status': runStatus,
                  'started_at': '2026-01-01T00:00:00Z',
                  'ended_at': runStatus == 'completed'
                      ? '2026-01-01T00:05:00Z'
                      : null,
                },
              ],
            });
          case 'runs.dag':
            session.sendJson({
              'type': 'run_dag',
              'dag': {
                'run_id': _runId,
                'nodes': [
                  for (var i = 0; i < _nodeCount; i++)
                    {
                      'id': 'n$i',
                      'label': 'Step number $i',
                      'kind': 'script',
                      'state': 'running',
                    },
                ],
                'edges': [
                  for (var i = 0; i < _nodeCount - 1; i++)
                    {'source': 'n$i', 'target': 'n${i + 1}'},
                ],
              },
            });
          case 'runs.get':
            session.sendJson({
              'type': 'run',
              'run': {
                'id': _runId,
                'pipeline_id': _pipeline.id,
                'status': runStatus,
                'start_timestamp': '2026-01-01T00:00:00Z',
                'node_runs': <Map<String, dynamic>>[],
              },
            });
          case 'incidents.list':
            session.sendJson({
              'type': 'incidents_list',
              'incidents': <Map<String, dynamic>>[],
            });
          case 'runs.pause':
            session.sendJson({
              'type': 'runs.pause_ok',
              'run_id': msg['run_id'],
              'status': 'paused',
              'suspended_node_run_ids': <String>[],
            });
            session.sendJson({
              'type': 'run_state_changed',
              'pipeline_id': _pipeline.id,
              'run_id': msg['run_id'],
              'status': 'paused',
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
  runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(
    pipelinesByProject: {
      _project.id: [_pipeline],
    },
    runsByPipeline: {
      _pipeline.id: [_listedRun],
    },
  ),
  incidentsApiServiceFactory: () => FakeIncidentsApiService(),
  authClient: FakeAuthClient(),
  initialServerUrl: server.url,
  connectionPollInterval: const Duration(milliseconds: 200),
  connectionRequestTimeout: const Duration(seconds: 1),
  projectApiService: FakeProjectApiService(initialProjects: [_project]),
  pipelineApiService: FakePipelineApiService(initialPipelines: [_pipeline]),
  pipelineLauncherApiService: FakePipelineLauncherApiService(),
  pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
    initialPipelines: const [_pipeline],
    initialRunning: const [
      RunningRunSummary(pipelineId: 'pipe-100-phone', run: _listedRun),
    ],
  ),
);

Future<void> _openMonitorAt(
  WidgetTester tester, {
  required Size size,
  required String runStatus,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  await _installWsHandler(server, runStatus);
  addTearDown(server.stop);

  await tester.pumpWidget(_app(server));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  if (size.width < AppBreakpoints.compactMax) {
    await waitForWorkbench(tester);
    // REQ-UI-111: the phone shell lands on Overview; open Runs.
    await openCompactDestination(tester, 'runs');
    await pumpUntil(
      tester,
      () => find
          .byKey(CompactRunsView.activeRowKey(_runId))
          .evaluate()
          .isNotEmpty,
      description: 'compact active run row',
    );
    await tester.tap(find.byKey(CompactRunsView.openKey(_runId)));
  } else {
    await openProjectInShell(tester);
    await pumpUntil(
      tester,
      () => find
          .byKey(ProjectOverviewTab.lastRunCellKey(_pipeline.id))
          .evaluate()
          .isNotEmpty,
      description: 'last-run cell',
    );
    await tester.tap(
      find.byKey(ProjectOverviewTab.lastRunCellKey(_pipeline.id)),
    );
  }
  await tester.pumpAndSettle();
  await pumpUntil(
    tester,
    () => find.byKey(DagNodeWidget.nodeKey('n0')).evaluate().isNotEmpty,
    description: 'DAG nodes',
    timeout: const Duration(seconds: 10),
  );
}


TransformationController _canvasController(WidgetTester tester) {
  return tester
      .widget<InteractiveViewer>(
        find.ancestor(
          of: find.byKey(CanvasDagRenderer.canvasKey),
          matching: find.byType(InteractiveViewer),
        ),
      )
      .transformationController!;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-UI-100 AC-005: phone inspector page', () {
    testWidgets('a node tap pushes the inspector page; back clears selection', (
      tester,
    ) async {
      await _openMonitorAt(
        tester,
        size: const Size(360, 800),
        runStatus: 'running',
      );
      expect(find.byKey(MonitorCockpitBody.inspectorPageKey), findsNothing);

      await selectDagNode(tester, 'n0');
      await tester.pumpAndSettle();
      expect(find.byKey(MonitorCockpitBody.inspectorPageKey), findsOneWidget);
      expect(find.byKey(PipelineMonitorScreen.nodeDetailViewKey), findsOneWidget);
      expect(find.byKey(CompactShell.navBarKey), findsOneWidget);

      await tester.tap(find.byKey(MonitorCockpitBody.inspectorPageBackKey));
      await tester.pumpAndSettle();
      expect(find.byKey(MonitorCockpitBody.inspectorPageKey), findsNothing);
      expect(find.byKey(PipelineMonitorScreen.dagOverviewViewKey), findsOneWidget);
      expect(find.byKey(PipelineMonitorScreen.nodeDetailViewKey), findsNothing);

      // Selection was cleared, so the same node can be selected again.
      await selectDagNode(tester, 'n0');
      await tester.pumpAndSettle();
      expect(find.byKey(MonitorCockpitBody.inspectorPageKey), findsOneWidget);
    });

    testWidgets('a horizontal canvas drag pans and never shows the inspector', (
      tester,
    ) async {
      await _openMonitorAt(
        tester,
        size: const Size(360, 800),
        runStatus: 'running',
      );
      final controller = _canvasController(tester);
      final before = controller.value.getTranslation().x;
      await tester.drag(
        find.descendant(
          of: find.byKey(PipelineMonitorScreen.dagOverviewViewKey),
          matching: find.byType(InteractiveViewer),
        ),
        const Offset(-150, 0),
      );
      await tester.pumpAndSettle();
      expect(controller.value.getTranslation().x, isNot(closeTo(before, 1e-6)));
      expect(find.byKey(MonitorCockpitBody.inspectorPageKey), findsNothing);
      expect(find.byKey(PipelineMonitorScreen.nodeDetailViewKey), findsNothing);
    });
  });
}
