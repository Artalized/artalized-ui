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

// REQ-BUG-021 AC-002: the run view of a fan-out run shows each interior node
// with its real status across the items (not pending or skipped after it ran)
// and opens one item's execution -- status, timing, output. Driven through the
// rendered affordances against the real WebSocket client; the MockServer's
// `runs.get` / `runs.dag` replies are the server's own, captured by
// `server/tests/test_fan_out_item_runs.py::test_ui_fan_out_fixture_matches_real_wire`.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/copy/status_labels.dart';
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
  pipelineConfig: '.artalized/pipelines/fan.yaml',
  status: 'registered',
);

const _sidebarRun = PipelineRun(
  id: 'run-fan-1',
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
                'id': 'run-fan-1',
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
          session.sendJson(fixtures['runs_get'] as Map<String, dynamic>);
        case 'runs.usage':
          session.sendJson(fixtures['runs_usage'] as Map<String, dynamic>);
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
  final fixtures = loadTokenWireFixture('run_fan_out_wire.json');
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
    () => find.byKey(DagNodeWidget.nodeKey('rewrite')).evaluate().isNotEmpty,
    description: 'monitor DAG',
    timeout: const Duration(seconds: 15),
  );
}

Finder _stateLabelOn(String nodeId, DagNodeState state) => find.descendant(
  of: find.byKey(DagNodeWidget.nodeKey(nodeId)),
  matching: find.text(nodeStateLabel(state)),
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-BUG-021: a fan-out run in the monitor', () {
    testWidgets(
      'interior nodes show their real status, not pending or skipped',
      (tester) async {
        await _openMonitor(tester);

        // `check` and `write` ran for all three items; `rewrite` ran for one and
        // was skipped for two, so it ran: completed, never pending or skipped.
        expect(_stateLabelOn('check', DagNodeState.completed), findsOneWidget);
        expect(_stateLabelOn('write', DagNodeState.completed), findsOneWidget);
        expect(
          _stateLabelOn('rewrite', DagNodeState.completed),
          findsOneWidget,
        );
        expect(_stateLabelOn('rewrite', DagNodeState.skipped), findsNothing);
      },
    );

    testWidgets('the reviewer opens one item\'s execution', (tester) async {
      await _openMonitor(tester);

      // The subject is the inspector, not canvas geometry: select from the
      // list renderer, whose rows are always reachable.
      await useListRenderer(tester);
      await selectDagNode(tester, 'rewrite');
      await openInspectorTab(tester, 'Overview');

      expect(find.byKey(InspectorItemRunsSection.sectionKey), findsOneWidget);
      for (final item in ['regions/0', 'regions/1', 'regions/2']) {
        expect(
          find.byKey(InspectorItemRunsSection.rowKey(item)),
          findsOneWidget,
        );
      }
      expect(find.byKey(InspectorItemRunsSection.detailKey), findsNothing);

      // Item 1 is the one execution of `rewrite` that actually ran.
      await tester.ensureVisible(
        find.byKey(InspectorItemRunsSection.rowKey('regions/1')),
      );
      await tester.tap(
        find.byKey(InspectorItemRunsSection.rowKey('regions/1')),
      );
      await tester.pumpAndSettle();

      final detail = find.byKey(InspectorItemRunsSection.detailKey);
      expect(detail, findsOneWidget);
      expect(
        find.descendant(of: detail, matching: find.text('Item: regions/1')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: detail, matching: find.text('Status: completed')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: detail, matching: find.textContaining('Started:')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: detail, matching: find.text('rewritten')),
        findsOneWidget,
      );

      // A skipped item says why it has no output.
      await tester.ensureVisible(
        find.byKey(InspectorItemRunsSection.rowKey('regions/0')),
      );
      await tester.tap(
        find.byKey(InspectorItemRunsSection.rowKey('regions/0')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(InspectorItemRunsSection.detailKey),
          matching: find.text('Status: skipped'),
        ),
        findsOneWidget,
      );
    });
  });
}
