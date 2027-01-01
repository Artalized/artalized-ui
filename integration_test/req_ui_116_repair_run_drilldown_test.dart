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

// REQ-UI-116 AC-008: the run monitor opens the Agent Watchdog repair run from a
// failed node -- the repair pipeline's own nodes and the scope label "Agent
// Watchdog repair, attempt N". Driven through the rendered affordances against
// the real WebSocket client. The MockServer's `runs.get` / `runs.dag` replies
// are the real server's own, captured by
// `server/tests/test_repair_run_drilldown.py`; the `runs.dag` field names and
// id keying are diffed against a live server by
// `server/tests/test_repair_run_real_server_e2e.py`.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/demo/demo_watchdog_repair_run.dart';
import 'package:artalized_ui/src/screens/monitor/monitor_scope_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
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
  pipelineConfig: '.artalized/pipelines/watched-deploy.yaml',
  status: 'registered',
);

const _sidebarRun = PipelineRun(
  id: 'run-repair-1',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-04-01T00:00:00Z',
);

const _attemptTwoScope = 'run-repair-1/flaky__agent_watchdog_recovery_2';

// The scoped `runs.dag` request names the repair run's `variable_scope`; the
// reply is the captured DAG of that scope, as the real server answers it.
Map<String, dynamic>? _dagFor(Map<String, dynamic> fixtures, Object? scope) {
  return switch (scope) {
    null => fixtures['runs_dag_top'] as Map<String, dynamic>,
    'run-repair-1/flaky__agent_watchdog_recovery' =>
      fixtures['runs_dag_repair_attempt_1'] as Map<String, dynamic>,
    _attemptTwoScope =>
      fixtures['runs_dag_repair_attempt_2'] as Map<String, dynamic>,
    _ => null,
  };
}

Future<void> _serve(
  Map<String, dynamic> fixtures,
  List<Map<String, dynamic>> dagRequests,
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
                'id': 'run-repair-1',
                'run_number': 1,
                'branch': 'main',
                'status': 'running',
                'started_at': '2026-04-01T00:00:00Z',
                'ended_at': null,
              },
            ],
          });
        case 'runs.dag':
          dagRequests.add(msg);
          final dag = _dagFor(fixtures, msg['variable_scope']);
          session.sendJson(
            dag ??
                {
                  'type': 'error',
                  'code': 'scope_not_found',
                  'message': 'scope_not_found',
                },
          );
        case 'runs.get':
          session.sendJson(fixtures['runs_get'] as Map<String, dynamic>);
        case 'runs.usage':
          session.sendJson(runUsageWireFixture);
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

Future<void> _openMonitor(
  WidgetTester tester,
  List<Map<String, dynamic>> dagRequests,
) async {
  final fixtures = loadTokenWireFixture('run_repair_wire.json');
  final server = await MockServer.start();
  server.respondTo(
    '/health',
    (_) => const MockResponse(body: '{"status":"ok"}'),
  );
  server.respondToWebSocket(
    '/',
    (session) => _serve(fixtures, dagRequests, session),
  );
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
    () => find.byKey(DagNodeWidget.nodeKey('flaky')).evaluate().isNotEmpty,
    description: 'monitor DAG',
    timeout: const Duration(seconds: 15),
  );
}

// The offline demo serves the same drill-down (AC-007) and a skill-bound
// watchdog's recovery output (AC-004).
Widget _demoHarness(
  DemoPipelineMonitorApiService service,
  String pipelineId,
  String runId,
) => MaterialApp(
  theme: buildAppTheme(brightness: Brightness.light),
  home: MultiProvider(
    providers: [
      ChangeNotifierProvider<FeatureFlags>(create: (_) => FeatureFlags()),
      ChangeNotifierProvider<AuthController>(
        create: (_) => AuthController(FakeAuthClient()),
      ),
    ],
    child: PipelineMonitorScreen(
      project: _project,
      pipeline: Pipeline(
        id: pipelineId,
        pipelineConfig: 'reference:pipelines/$pipelineId.yaml',
        status: 'registered',
      ),
      initialRunId: runId,
      monitorService: service,
    ),
  ),
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-UI-116: a repair run opens from the failed node', () {
    testWidgets(
      'AC-008: the failed node opens its repair run -- the repair pipeline\'s '
      'nodes and the "Agent Watchdog repair, attempt N" scope label',
      (tester) async {
        final dagRequests = <Map<String, dynamic>>[];
        await _openMonitor(tester, dagRequests);
        expect(find.byKey(DagNodeWidget.nodeKey('begin')), findsNothing);

        // The card is selected; the scope bar then offers the repair runs --
        // two attempts, so an attempt picker.
        await selectDagNode(tester, 'flaky');
        await pumpUntil(
          tester,
          () => find
              .byKey(MonitorScopeBar.openRepairButtonKey)
              .evaluate()
              .isNotEmpty,
          description: 'Open Agent Watchdog repair run action',
        );
        await tester.tap(find.byKey(MonitorScopeBar.openRepairButtonKey));
        await tester.pumpAndSettle();
        expect(find.byKey(MonitorScopeBar.repairItemKey(0)), findsOneWidget);
        expect(find.byKey(MonitorScopeBar.repairItemKey(1)), findsOneWidget);
        await tester.tap(find.byKey(MonitorScopeBar.repairItemKey(1)));

        // The repair pipeline's nodes replace the parent canvas.
        await pumpUntil(
          tester,
          () =>
              find.byKey(DagNodeWidget.nodeKey('begin')).evaluate().isNotEmpty,
          description: 'repair pipeline DAG',
        );
        expect(find.byKey(DagNodeWidget.nodeKey('begin')), findsOneWidget);
        expect(find.byKey(DagNodeWidget.nodeKey('publish')), findsOneWidget);
        expect(find.byKey(DagNodeWidget.nodeKey('flaky')), findsNothing);

        // The scope bar labels the level, and the request carried the repair
        // run's own scope.
        expect(
          find.descendant(
            of: find.byKey(MonitorScopeBar.barKey),
            matching: find.text('Agent Watchdog repair, attempt 2'),
          ),
          findsOneWidget,
        );
        expect(
          dagRequests.map((request) => request['variable_scope']),
          contains(_attemptTwoScope),
        );
      },
    );

    testWidgets(
      'AC-002: the detail panel lists the repair runs and opens one',
      (tester) async {
        await _openMonitor(tester, <Map<String, dynamic>>[]);

        await useListRenderer(tester);
        await selectDagNode(tester, 'flaky');
        await openInspectorTab(tester, 'Overview');

        expect(
          find.byKey(InspectorOverviewTab.repairRunsSectionKey),
          findsOneWidget,
        );
        await tester.ensureVisible(
          find.byKey(InspectorOverviewTab.repairRunOpenKey(1)),
        );
        await tester.tap(find.byKey(InspectorOverviewTab.repairRunOpenKey(1)));
        await pumpUntil(
          tester,
          () => find
              .byKey(DagNodeWidget.nodeKey('publish'))
              .evaluate()
              .isNotEmpty,
          description: 'repair pipeline DAG opened from the detail panel',
        );
        expect(
          find.descendant(
            of: find.byKey(MonitorScopeBar.barKey),
            matching: find.text('Agent Watchdog repair, attempt 1'),
          ),
          findsOneWidget,
        );
      },
    );
  });

  group('REQ-UI-116: the offline demo fakes', () {
    testWidgets('AC-007: the failed demo node opens its repair run', (
      tester,
    ) async {
      final service = DemoPipelineMonitorApiService();
      await service.initialize('demo-project', demoWatchdogRepairPipelineId);
      addTearDown(service.dispose);
      await tester.pumpWidget(
        _demoHarness(
          service,
          demoWatchdogRepairPipelineId,
          demoWatchdogRepairRunId,
        ),
      );

      await selectDagNode(tester, 'deploy');
      await pumpUntil(
        tester,
        () => find
            .byKey(MonitorScopeBar.openRepairButtonKey)
            .evaluate()
            .isNotEmpty,
        description: 'Open Agent Watchdog repair run action',
      );
      await tester.tap(find.byKey(MonitorScopeBar.openRepairButtonKey));
      await pumpUntil(
        tester,
        () => find.byKey(DagNodeWidget.nodeKey('patch')).evaluate().isNotEmpty,
        description: 'repair pipeline DAG',
      );

      expect(find.byKey(DagNodeWidget.nodeKey('begin')), findsOneWidget);
      expect(find.byKey(DagNodeWidget.nodeKey('deploy')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(MonitorScopeBar.barKey),
          matching: find.text('Agent Watchdog repair, attempt 1'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('AC-004: a skill-bound recovery shows its output beside the '
        'watchdog_recovery usage row', (tester) async {
      final service = DemoPipelineMonitorApiService();
      await service.initialize('demo-project', 'demo-example-agent-watchdog');
      addTearDown(service.dispose);
      await tester.pumpWidget(
        _demoHarness(
          service,
          'demo-example-agent-watchdog',
          'demo-run-wdrec001',
        ),
      );

      await useListRenderer(tester);
      await selectDagNode(tester, 'deploy');
      await openInspectorTab(tester, 'Overview');

      await pumpUntil(
        tester,
        () => find
            .byKey(InspectorOverviewTab.recoveryOutputsSectionKey)
            .evaluate()
            .isNotEmpty,
        description: 'Recovery output section',
      );
      expect(
        find.byKey(InspectorOverviewTab.invocationsSectionKey),
        findsOneWidget,
      );
      expect(find.textContaining('watchdog_recovery'), findsOneWidget);
      expect(
        find.byKey(InspectorOverviewTab.recoveryOutputKey(1)),
        findsOneWidget,
      );
      expect(
        find.textContaining('Re-pointed deploy at the standby host'),
        findsOneWidget,
      );
    });
  });
}
