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

// REQ-UI-131: a run is watched as its named groups. Driven through the real
// WebSocket client: the MockServer's `runs.dag` reply is a completed run of the
// reference pipeline `example-group`, in which `Publish` is nested in `Release`
// and three connected nodes were skipped.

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
  pipelineConfig: '.artalized/pipelines/example-group.yaml',
  status: 'registered',
);

// The sidebar lists only runs in progress, so the run is opened from there as
// one; its graph is the finished run's.
const _sidebarRun = PipelineRun(
  id: 'run-groups-1',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-04-01T00:00:00Z',
);

Finder _card(String nodeId) => find.byKey(DagNodeWidget.nodeKey(nodeId));
Finder _group(String name) => find.byKey(DagGroupWidget.groupKey(name));
Finder _marker(String nodeId) =>
    find.byKey(DagSkippedMarkerWidget.markerKey(nodeId));
Finder _within(Finder parent, String text) =>
    find.descendant(of: parent, matching: find.textContaining(text));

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
                'id': 'run-groups-1',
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
              'id': 'run-groups-1',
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
            'run_id': 'run-groups-1',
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
  final fixtures = loadTokenWireFixture('run_groups_wire.json');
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
    () => _card('begin').evaluate().isNotEmpty,
    description: 'monitor DAG',
    timeout: const Duration(seconds: 15),
  );
}

// Frames the graph, so that [target] is inside the pane, and taps it.
Future<void> _tap(WidgetTester tester, Finder target) async {
  await fitDagToView(tester);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('groups open and close, skipped nodes fold into a marker, and a '
      'selected node that is folded selects its marker', (tester) async {
    await _openMonitor(tester);

    // Nothing in this finished run needs attention, so every group is closed.
    expect(find.byType(DagNodeWidget), findsNWidgets(2));
    expect(_within(_group('Build'), '2 succeeded'), findsOneWidget);
    expect(_within(_group('Release'), '1 succeeded'), findsOneWidget);
    expect(_within(_group('Release'), '3 skipped'), findsOneWidget);
    expect(_group('Publish'), findsNothing);

    await _tap(tester, _group('Build'));
    expect(_card('compile'), findsOneWidget);
    expect(_card('check'), findsOneWidget);
    await _tap(tester, _group('Build'));
    expect(_card('compile'), findsNothing);

    await _tap(tester, _group('Release'));
    expect(_card('package'), findsOneWidget);
    expect(_within(_group('Publish'), '2 skipped'), findsOneWidget);
    expect(_within(_marker('announce'), '1 node skipped'), findsOneWidget);
    await _tap(tester, _group('Publish'));
    expect(_within(_marker('sign'), '3 nodes skipped'), findsOneWidget);

    final showSkipped = find.byKey(ShowSkippedControl.controlKey);
    await _tap(tester, showSkipped);
    expect(_marker('sign'), findsNothing);
    for (final nodeId in ['sign', 'upload', 'announce']) {
      expect(_card(nodeId), findsOneWidget);
    }

    await _tap(tester, _card('sign'));
    await _tap(tester, showSkipped);
    expect(_card('sign'), findsNothing);
    expect(
      tester.widget<DagSkippedMarkerWidget>(_marker('sign')).isSelected,
      isTrue,
    );
    expect(
      _within(find.byKey(PipelineMonitorScreen.nodeDetailViewKey), 'sign'),
      findsWidgets,
    );
  });
}
