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

// REQ-BUG-041: the run view of a lifecycle shows the condition
// call_implement runs under and the retry loop back to it. Driven through the
// real WebSocket client. The pinned platform does not send edge kinds yet, so
// the MockServer's `runs.dag` reply is the client's own fixture: its edges are
// what artalized REQ-BUG-038's `parse_pipeline_dag` returns for the lifecycle
// pipeline, its run states are made up.

import 'dart:ui' show PointerDeviceKind;

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/widgets/canvas_dag_edges.dart';
import 'package:flutter/material.dart';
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
import 'helpers/monitor_navigation.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';
import 'helpers/token_wire_fixtures.dart';

const _project = Project(
  id: 'proj-1',
  name: 'Test Project',
  workspacePath: '/tmp/test-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'pipe-1',
  pipelineConfig: '.artalized/pipelines/acme-lifecycle.yaml',
  status: 'registered',
);

const _sidebarRun = PipelineRun(
  id: 'run-lifecycle-1',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-04-01T00:00:00Z',
);

// The server side of one test: the captured replies, answered per request type.
Future<void> _serve(
  Map<String, dynamic> fixtures,
  MockWebSocketSession session,
) async {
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
          session.sendJson({
            'type': 'runs_list',
            'runs': [
              {
                'id': 'run-lifecycle-1',
                'run_number': 1,
                'branch': 'main',
                'status': 'completed',
                'started_at': '2026-04-01T00:00:00Z',
                'ended_at': '2026-04-01T00:00:09Z',
              },
            ],
          });
        case 'runs.dag':
          session.sendJson(fixtures['runs_dag'] as Map<String, dynamic>);
        case 'runs.get':
          session.sendJson({
            'type': 'run',
            'run': {
              'id': 'run-lifecycle-1',
              'run_number': 1,
              'branch_name': 'main',
              'status': 'completed',
              'start_timestamp': '2026-04-01T00:00:00Z',
              'end_timestamp': '2026-04-01T00:00:09Z',
              'node_runs': const <Map<String, dynamic>>[],
            },
          });
        case 'runs.usage':
          session.sendJson({
            'type': 'run_usage',
            'run_id': 'run-lifecycle-1',
            'invocations': const <Map<String, dynamic>>[],
          });
        case 'pipeline.scan_inputs':
          session.sendJson({
            'type': 'pipeline.scan_inputs',
            'descriptors': const <Map<String, dynamic>>[],
          });
        case 'pipeline.bindings.list':
          session.sendJson({
            'type': 'pipeline.bindings.list',
            'pipeline_id': msg['pipeline_id'],
            'profiles': ['default'],
          });
        default:
          break;
      }
    }
  } on StateError {
    // The socket closed: test teardown.
  }
}

Future<void> _openMonitor(WidgetTester tester) async {
  final fixtures = loadTokenWireFixture('run_edge_kinds_wire.json');
  final server = await MockServer.start();
  server.respondTo(
    '/health',
    (_) => const MockResponse(body: '{"status":"ok"}'),
  );
  server.respondToWebSocket('/', (session) => _serve(fixtures, session));
  addTearDown(server.stop);

  await tester.pumpWidget(
    ArtalizedApp(
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(
        pipelinesByProject: const {
          'proj-1': [_pipeline],
        },
        runsByPipeline: const {
          'pipe-1': [_sidebarRun],
        },
      ),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: [_project]),
      pipelineApiService: FakePipelineApiService(initialPipelines: [_pipeline]),
      pipelineOverviewApiServiceFactory: () =>
          FakePipelineOverviewApiService(initialPipelines: const [_pipeline]),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openProjectInShell(tester);
  await openRunMonitorFromSidebar(tester, _sidebarRun.id);
  await pumpUntil(
    tester,
    () => find
        .byKey(DagNodeWidget.nodeKey('call_implement'))
        .evaluate()
        .isNotEmpty,
    description: 'monitor DAG',
    timeout: const Duration(seconds: 15),
  );
}

DagEdgePath _drawnEdge(WidgetTester tester, String source, String target) =>
    tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((paint) => paint.painter)
        .whereType<DagEdgePainter>()
        .single
        .edges
        .singleWhere(
          (path) => path.edge.source == source && path.edge.target == target,
        );

// The part of the DAG pane the canvas is visible through.
Rect _viewport(WidgetTester tester) =>
    tester.getRect(find.byType(InteractiveViewer).first);

// Hovers [path] at the first point of its line that answers there, and waits
// for the tooltip.
Future<void> _hoverEdge(
  WidgetTester tester,
  TestGesture mouse,
  DagEdgePath path,
) async {
  final canvas = tester.renderObject<RenderBox>(
    find.byKey(CanvasDagRenderer.canvasKey),
  );
  final tooltip = tester.renderObject(
    find.byWidgetPredicate((w) => w is DagEdgeTooltip && w.path == path),
  );
  final metric = path.route.computeMetrics().single;
  for (var at = 0.0; at < metric.length; at += 4) {
    final point = canvas.localToGlobal(
      metric.getTangentForOffset(at)!.position,
    );
    if (!_viewport(tester).contains(point)) continue;
    final hit = tester.hitTestOnBinding(point);
    if (!hit.path.any((entry) => entry.target == tooltip)) continue;
    await mouse.moveTo(point);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    return;
  }
  fail('no point of ${path.edge.source} -> ${path.edge.target} can be hovered');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('the lifecycle run view shows the gate into call_implement and '
      'the retry loop back to it', (tester) async {
    await _openMonitor(tester);
    await fitDagToView(tester);

    final gate = _drawnEdge(tester, 'resolve_open_questions', 'call_implement');
    final loop = _drawnEdge(tester, 'review_outcome', 'call_implement');
    expect(gate.edge.kind, DagEdgeKind.conditional);
    expect(loop.edge.kind, DagEdgeKind.retry);
    expect(
      tester.getTopLeft(find.byKey(DagNodeWidget.nodeKey('call_implement'))).dy,
      lessThan(
        tester
            .getTopLeft(find.byKey(DagNodeWidget.nodeKey('review_outcome')))
            .dy,
      ),
    );

    // Bring call_implement, where both edges end, into the pane.
    final target = tester.getCenter(
      find.byKey(DagNodeWidget.nodeKey('call_implement')),
    );
    await tester.dragFrom(
      _viewport(tester).centerLeft + const Offset(12, 0),
      Offset(0, _viewport(tester).center.dy - target.dy),
    );
    await tester.pumpAndSettle();

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await _hoverEdge(tester, mouse, gate);
    expect(
      find.textContaining('nodes.resolve_open_questions.proceed == true'),
      findsOneWidget,
    );
    await _hoverEdge(tester, mouse, loop);
    expect(
      find.textContaining('Retries up to 2 times, re-entering at'),
      findsOneWidget,
    );
  });
}
