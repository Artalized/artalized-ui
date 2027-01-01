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

// REQ-PIPELINE-107 AC-005 / AC-006 (monitor side): the audit progress in the
// run header, the verdict badge per node (inside a sub-run too), the findings
// list with its scope / node / verdict filters, the link from a finding to its
// node-history execution, the node-history verdicts with the audit's token
// cost, and the fit finding's pipeline-generator hand-off. Everything is driven
// through the rendered affordances against the real WebSocket client; the
// MockServer replies are the server's own, captured by
// `server/tests/test_api.py::test_run_audit_ui_fixture_matches_real_wire`.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/screens/monitor/audit_findings_pane.dart';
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

const _audited = Pipeline(
  id: 'pipe-1',
  pipelineConfig: '.artalized/pipelines/audited.yaml',
  status: 'registered',
);

const _generator = Pipeline(
  id: 'pipe-gen',
  pipelineConfig: '.artalized/pipelines/artalized-pipeline-generator.yaml',
  status: 'registered',
  pack: 'artalized/artalized',
);

const _sidebarRun = PipelineRun(
  id: 'run-audit-1',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-04-01T00:00:00Z',
);

// The server side of one test: the captured replies, which `runs.get` shape to
// serve (the audit moves from running to completed), every frame received, and
// the live monitor sessions a `run_audit_changed` push is written to.
class _Wire {
  _Wire() : fixtures = loadTokenWireFixture('run_audit_wire.json');

  final Map<String, dynamic> fixtures;
  final List<Map<String, dynamic>> received = [];
  final List<MockWebSocketSession> monitorSessions = [];
  bool auditCompleted = false;

  Map<String, dynamic> get runsGet => auditCompleted
      ? fixtures['runs_get_completed'] as Map<String, dynamic>
      : fixtures['runs_get_running'] as Map<String, dynamic>;

  List<Map<String, dynamic>> get triggers => [
    for (final frame in received)
      if (frame['type'] == 'trigger_pipeline') frame,
  ];

  // The audit finishes: the next `runs.get` carries the completed audit and the
  // server pushes the captured change for it.
  void completeAudit() {
    auditCompleted = true;
    final change = Map<String, dynamic>.from(
      fixtures['run_audit_changed'] as Map<String, dynamic>,
    );
    change['audit'] = {
      'status': 'completed',
      'progress': {'done': 5, 'total': 5},
    };
    for (final session in monitorSessions) {
      session.sendJson(change);
    }
  }

  Map<String, dynamic> _historyPage() {
    final execution =
        fixtures['node_history_get_check'] as Map<String, dynamic>;
    const summaryKeys = [
      'node_run_id',
      'run_id',
      'status',
      'start_timestamp',
      'end_timestamp',
      'attempt',
      'definition_hash',
      'node_identity',
      'sub_run_depth',
    ];
    return {
      'type': 'node_history',
      'node_identity': execution['node_identity'],
      'executions': [
        {
          for (final key in summaryKeys)
            if (execution.containsKey(key)) key: execution[key],
        },
      ],
      'next_cursor': null,
    };
  }

  Future<void> serve(MockWebSocketSession session) async {
    await session.receiveJson(); // resume
    session.sendJson({'type': 'auth_ok'});
    try {
      while (true) {
        final msg = await session.receiveJson();
        received.add(msg);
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
                  'id': 'run-audit-1',
                  'run_number': 1,
                  'branch': 'main',
                  'status': 'completed',
                  'started_at': '2026-04-01T00:00:00Z',
                  'ended_at': '2026-04-01T00:00:09Z',
                },
              ],
            });
          case 'runs.dag':
            session.sendJson(
              msg['variable_scope'] == null
                  ? fixtures['runs_dag_top'] as Map<String, dynamic>
                  : fixtures['runs_dag_invoke'] as Map<String, dynamic>,
            );
          case 'runs.get':
            if (!monitorSessions.contains(session))
              monitorSessions.add(session);
            session.sendJson(runsGet);
          case 'node_history.list':
            session.sendJson(_historyPage());
          case 'node_history.get':
            session.sendJson(
              fixtures['node_history_get_check'] as Map<String, dynamic>,
            );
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
          case 'trigger_pipeline':
            session.sendJson({
              'type': 'pipeline_triggered',
              'pipeline_id': msg['pipeline_id'],
              'run_id': 'run-gen-1',
            });
          default:
            break;
        }
      }
    } on StateError {
      // The socket closed: test teardown.
    }
  }
}

// REQ-PIPELINE-107 bug-012: a pipeline lookup that fails on demand, the
// way a slow `list_pipelines` times out under load.
class _FlakyPipelineApiService extends FakePipelineApiService {
  _FlakyPipelineApiService() : super(initialPipelines: [_audited, _generator]);

  bool failLookups = false;

  @override
  Future<List<Pipeline>> listPipelines(String projectId) {
    if (failLookups) {
      throw PipelineApiException('Server did not respond in time');
    }
    return super.listPipelines(projectId);
  }
}

Future<_Wire> _openMonitor(
  WidgetTester tester, {
  PipelineApiService? pipelineApiService,
}) async {
  final wire = _Wire();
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
          'proj-1': [_audited, _generator],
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
      pipelineApiService:
          pipelineApiService ??
          FakePipelineApiService(initialPipelines: [_audited, _generator]),
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
        initialPipelines: const [_audited, _generator],
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openProjectInShell(tester);
  await openRunMonitorFromSidebar(tester, _sidebarRun.id);
  await pumpUntil(
    tester,
    () => find.byKey(DagNodeWidget.nodeKey('plan')).evaluate().isNotEmpty,
    description: 'monitor DAG',
    timeout: const Duration(seconds: 15),
  );
  return wire;
}

Text _headerText(WidgetTester tester) => tester.widget<Text>(
  find.descendant(
    of: find.byKey(PipelineMonitorScreen.runAuditBadgeKey),
    matching: find.byType(Text),
  ),
);

Future<void> _openFindingsPane(WidgetTester tester) async {
  final expand = find.byKey(WorkbenchBottomPanel.expandToggleKey);
  if (expand.evaluate().isNotEmpty) {
    await tester.tap(expand);
    await tester.pumpAndSettle();
  }
  await tester.tap(
    find.byKey(WorkbenchBottomPanel.paneTabKey('audit-findings')),
  );
  await pumpUntil(
    tester,
    () =>
        find.byKey(AuditFindingsPane.listKey).evaluate().isNotEmpty ||
        find.byKey(AuditFindingsPane.emptyKey).evaluate().isNotEmpty,
    description: 'findings pane',
  );
}

Future<void> _chooseFilter(
  WidgetTester tester,
  Key filter,
  String label,
) async {
  await tester.tap(find.byKey(filter));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-PIPELINE-107: audited run in the monitor', () {
    testWidgets('the header follows the audit from running to complete', (
      tester,
    ) async {
      final wire = await _openMonitor(tester);

      expect(_headerText(tester).data, contains('Auditing 2/5'));

      wire.completeAudit();
      await pumpUntil(
        tester,
        () => _headerText(tester).data?.contains('Audit complete') ?? false,
        description: 'audit complete in the header',
      );
      // Four findings (fit, correctness and robustness judged on this run, plus
      // plan's correctness finding reused from the cache) and the auditor's own
      // measured cost, kept out of the run's usage total.
      expect(
        _headerText(tester).data,
        'Audit complete: 4 findings (1 cached) · 150 tok',
      );
    });

    // REQ-UI-138: the graph's badge belongs to the deep audit.
    testWidgets('recorded per-run verdicts do not badge the graph', (
      tester,
    ) async {
      final wire = await _openMonitor(tester);
      wire.completeAudit();
      await pumpUntil(
        tester,
        () => _headerText(tester).data?.contains('Audit complete') ?? false,
        description: 'audit complete',
      );
      expect(find.byType(AuditVerdictBadge), findsNothing);
    });

    testWidgets('the findings list narrows by scope, node and verdict', (
      tester,
    ) async {
      final wire = await _openMonitor(tester);
      wire.completeAudit();
      await pumpUntil(
        tester,
        () => _headerText(tester).data?.contains('Audit complete') ?? false,
        description: 'audit complete',
      );
      await _openFindingsPane(tester);

      Finder row(String nodeRunId, String scope) =>
          find.byKey(Key('audit-finding-$nodeRunId-$scope'));

      // Default view: the findings only, a finding reused from the cache
      // included.
      expect(row('nr-plan', 'fit'), findsOneWidget);
      expect(row('nr-plan', 'correctness'), findsOneWidget);
      expect(find.textContaining('Finding (cached)'), findsOneWidget);
      expect(row('nr-check', 'correctness'), findsOneWidget);
      expect(row('nr-check', 'robustness'), findsOneWidget);
      expect(row('nr-plan', 'intent'), findsNothing);
      expect(row('nr-plan', 'efficiency'), findsNothing);

      await _chooseFilter(
        tester,
        AuditFindingsPane.scopeFilterKey,
        'Correctness',
      );
      expect(row('nr-check', 'correctness'), findsOneWidget);
      expect(row('nr-plan', 'fit'), findsNothing);
      expect(row('nr-check', 'robustness'), findsNothing);

      await _chooseFilter(
        tester,
        AuditFindingsPane.scopeFilterKey,
        'All scopes',
      );
      await _chooseFilter(tester, AuditFindingsPane.nodeFilterKey, 'plan');
      expect(row('nr-plan', 'fit'), findsOneWidget);
      expect(row('nr-check', 'correctness'), findsNothing);

      await _chooseFilter(
        tester,
        AuditFindingsPane.verdictFilterKey,
        'All verdicts',
      );
      expect(row('nr-plan', 'intent'), findsOneWidget);
      expect(row('nr-plan', 'efficiency'), findsOneWidget);

      await _chooseFilter(
        tester,
        AuditFindingsPane.verdictFilterKey,
        'Unauditable',
      );
      expect(row('nr-plan', 'efficiency'), findsOneWidget);
      expect(row('nr-plan', 'intent'), findsNothing);
      expect(row('nr-plan', 'fit'), findsNothing);
    });

    testWidgets('tapping a finding opens that execution in the node history', (
      tester,
    ) async {
      final wire = await _openMonitor(tester);
      wire.completeAudit();
      await pumpUntil(
        tester,
        () => _headerText(tester).data?.contains('Audit complete') ?? false,
        description: 'audit complete',
      );
      await _openFindingsPane(tester);

      final finding = find.byKey(Key('audit-finding-nr-check-correctness'));
      await tester.ensureVisible(finding);
      await tester.pumpAndSettle();
      await tester.tap(finding);
      await pumpUntil(
        tester,
        () => find.byKey(NodeHistoryScreen.detailKey).evaluate().isNotEmpty,
        description: 'node history execution detail',
      );

      expect(find.textContaining('artalized:inner/check'), findsWidgets);
      // The execution's verdicts and the audit's own cost of the execution,
      // shown once: one auditor session judged both scopes, so the cost is
      // never split across them.
      expect(
        find.byKey(NodeHistoryScreen.auditVerdictKey('correctness')),
        findsOneWidget,
      );
      expect(
        tester.widget<Text>(find.byKey(NodeHistoryScreen.auditCostKey)).data,
        'Audit cost: 62 tokens',
      );
      expect(find.textContaining('Audit cost:'), findsOneWidget);
      expect(
        find.byKey(NodeHistoryScreen.auditVerdictKey('robustness')),
        findsOneWidget,
      );
    });

    testWidgets(
      'a fit proposal opens the generator launcher and starts nothing',
      (tester) async {
        final wire = await _openMonitor(tester);
        wire.completeAudit();
        await pumpUntil(
          tester,
          () => _headerText(tester).data?.contains('Audit complete') ?? false,
          description: 'audit complete',
        );
        await _openFindingsPane(tester);

        final fit =
            wire.fixtures['runs_get_completed']['run']['audit']['verdicts']
                    .firstWhere((v) => v['scope'] == 'fit')
                as Map<String, dynamic>;
        expect(find.byKey(Key('audit-proposal-nr-plan')), findsOneWidget);
        expect(find.text(fit['proposal'] as String), findsOneWidget);

        final handoff = find.byKey(Key('audit-open-generator-nr-plan'));
        await tester.ensureVisible(handoff);
        await tester.pumpAndSettle();
        await tester.tap(handoff);
        await pumpUntil(
          tester,
          () => find
              .byKey(PipelineLauncherScreen.submitButtonKey)
              .evaluate()
              .isNotEmpty,
          description: 'generator launcher',
        );

        expect(find.text('artalized-pipeline-generator'), findsWidgets);
        // The launcher is open and waiting for the user: nothing was triggered.
        await tester.pump(const Duration(milliseconds: 500));
        expect(wire.triggers, isEmpty);
      },
    );
    testWidgets(
      'a failed generator lookup says so and retries, never claiming the '
      'pack is missing',
      (tester) async {
        final pipelineApi = _FlakyPipelineApiService();
        final wire = await _openMonitor(
          tester,
          pipelineApiService: pipelineApi,
        );
        wire.completeAudit();
        await pumpUntil(
          tester,
          () => _headerText(tester).data?.contains('Audit complete') ?? false,
          description: 'audit complete',
        );
        await _openFindingsPane(tester);

        pipelineApi.failLookups = true;
        final handoff = find.byKey(Key('audit-open-generator-nr-plan'));
        await tester.ensureVisible(handoff);
        await tester.pumpAndSettle();
        await tester.tap(handoff);
        await pumpUntil(
          tester,
          () => find
              .byKey(AuditFindingsPane.handoffNoteKey)
              .evaluate()
              .isNotEmpty,
          description: 'handoff note',
        );

        final note = tester
            .widget<Text>(find.byKey(AuditFindingsPane.handoffNoteKey))
            .data!;
        expect(note, isNot(contains('not installed')));
        expect(note, contains('Server did not respond in time'));
        expect(find.byKey(AuditFindingsPane.handoffRetryKey), findsOneWidget);

        pipelineApi.failLookups = false;
        final retry = find.byKey(AuditFindingsPane.handoffRetryKey);
        await tester.ensureVisible(retry);
        await tester.pumpAndSettle();
        await tester.tap(retry);
        await pumpUntil(
          tester,
          () => find
              .byKey(PipelineLauncherScreen.submitButtonKey)
              .evaluate()
              .isNotEmpty,
          description: 'generator launcher after retry',
        );
        expect(wire.triggers, isEmpty);
      },
    );
  });
}
