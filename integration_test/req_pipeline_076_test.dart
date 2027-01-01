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

// REQ-PIPELINE-076: per-node token usage, reported cost and served model are
// exposed on `runs.get` node_run entries and on the attempt-scoped
// `node_run_state_changed` broadcast (server changes from task-03). This
// drives the real WebSocket monitor service against a MockServer fixture that
// mirrors that exact wire shape (see server/tests/test_run_monitor.py) and
// asserts the monitor renders per-node usage, the served model, the
// server-computed run-level total, live accumulation on a running node
// (AC-004), and the absent-vs-zero distinction (AC-005) — a node with no
// reported figure never renders "0".

import 'dart:async';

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

PipelineOverviewApiServiceFactory _overviewFactory() {
  return () => FakePipelineOverviewApiService(
        initialPipelines: const [_testPipeline],
        initialRunning: const [
          RunningRunSummary(pipelineId: 'pipe-1', run: _testRunningRun),
        ],
      );
}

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

// runs.dag: a still-running agent node ('narrate'), a completed one that
// reported usage ('summarise'), and a completed one that reported NONE
// ('deploy' — a script tool with no usage to report), demonstrating
// absent-vs-zero (AC-005) alongside a real reporting node.
final _dagResponse = {
  'type': 'run_dag',
  'dag': {
    'run_id': 'run-1',
    'nodes': [
      {
        'id': 'narrate',
        'label': 'Narrate',
        'kind': 'agent',
        'state': 'running',
        'resource': 'narrator',
        'elapsed_seconds': 1.0,
        'interactive': false,
      },
      {
        'id': 'summarise',
        'label': 'Summarise',
        'kind': 'agent',
        'state': 'completed',
        'resource': 'summariser',
        'elapsed_seconds': 2.0,
        'interactive': false,
      },
      {
        'id': 'deploy',
        'label': 'Deploy',
        'kind': 'script',
        'state': 'completed',
        'resource': 'scripts/deploy.py',
        'elapsed_seconds': 0.4,
        'interactive': false,
      },
    ],
    'edges': [
      {'source': 'narrate', 'target': 'summarise'},
      {'source': 'summarise', 'target': 'deploy'},
    ],
  },
};

// runs.get: mirrors the server's `usage` shape verbatim (full object, every
// member explicit) per server/tests/test_run_monitor.py
// test_get_run_with_node_runs_includes_usage_object_and_served_model, plus
// the run-level `usage_total` per
// test_get_run_with_node_runs_usage_total_sums_non_null_figures.
final _runResponse = {
  'type': 'run',
  'run': {
    'id': 'run-1',
    'pipeline_id': 'pipe-1',
    'status': 'running',
    'start_timestamp': '2026-01-01T00:00:00Z',
    'usage_total': {
      'input_tokens': 300,
      'output_tokens': 150,
      'cache_creation_tokens': null,
      'cache_read_tokens': null,
      'thinking_tokens': null,
      'reported_cost': 0.07,
    },
    'node_runs': [
      {
        'id': 'nr-narrate',
        'run_id': 'run-1',
        'node_id': 'narrate',
        'status': 'running',
        'start_timestamp': '2026-01-01T10:00:00Z',
        'output': null,
        'output_detail': null,
        'resolved_inputs': const {},
        'usage': {
          'input_tokens': 100,
          'output_tokens': 40,
          'cache_creation_tokens': null,
          'cache_read_tokens': null,
          'thinking_tokens': null,
          'reported_cost': 0.02,
        },
        'served_model': 'claude-sonnet-5',
      },
      {
        'id': 'nr-summarise',
        'run_id': 'run-1',
        'node_id': 'summarise',
        'status': 'completed',
        'start_timestamp': '2026-01-01T10:00:02Z',
        'end_timestamp': '2026-01-01T10:00:03Z',
        'output': 'a summary',
        'output_detail': null,
        'resolved_inputs': const {},
        'usage': {
          'input_tokens': 200,
          'output_tokens': 110,
          'cache_creation_tokens': 5,
          'cache_read_tokens': 2,
          'thinking_tokens': 1,
          'reported_cost': 0.05,
          // REQ-PIPELINE-089: shape copied from the server payload asserted in
          // test_usage_payload_carries_cache_lapse_when_set.
          'cache_lapse': {
            'predecessor': 'planner',
            'elapsed_seconds': 412.5,
            'effective_ttl_seconds': 300,
          },
        },
        'served_model': 'claude-haiku-5',
      },
      {
        // A script node: no usage/served_model at all -- the "not reported"
        // half of AC-005, distinct from a node that has not started.
        'id': 'nr-deploy',
        'run_id': 'run-1',
        'node_id': 'deploy',
        'status': 'completed',
        'start_timestamp': '2026-01-01T10:00:04Z',
        'end_timestamp': '2026-01-01T10:00:05Z',
        'output': 'deployed',
        'output_detail': null,
        'resolved_inputs': const {},
        'usage': {
          'input_tokens': null,
          'output_tokens': null,
          'cache_creation_tokens': null,
          'cache_read_tokens': null,
          'thinking_tokens': null,
          'reported_cost': null,
        },
        'served_model': null,
      },
    ],
  },
};

// AC-004: a live transition for the still-running 'narrate' node whose usage
// ticked up since the initial `runs.get` fetch -- the poll loop's dedup cache
// re-broadcasts a usage-only change on a still-running node (task-03).
final _narrateUsageTickFrame = {
  'type': 'node_run_state_changed',
  'run_id': 'run-1',
  'node_id': 'narrate',
  'short_id': 'narrate',
  'state': 'running',
  'usage': {
    'input_tokens': 250,
    'output_tokens': 120,
    'cache_creation_tokens': null,
    'cache_read_tokens': null,
    'thinking_tokens': null,
    'reported_cost': 0.06,
  },
  'served_model': 'claude-sonnet-5',
};

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

Future<void> _installWsHandler(MockServer server) async {
  server.respondToWebSocket('/', (session) async {
    // Auth first -- every other request type is dispatched by name below.
    // The workbench shell fires several concurrent requests over this same
    // connection (chat indicator, incidents, etc.) alongside the monitor's
    // own runs.list/runs.dag/runs.get sequence, so responses are dispatched
    // by message type rather than assumed to arrive in a fixed order.
    await session.receiveJson();
    session.sendJson({'type': 'auth_ok'});

    unawaited(() async {
      while (true) {
        final Map<String, dynamic> msg;
        try {
          msg = await session.receiveJson();
        } catch (_) {
          return; // socket closed by the test tearing down.
        }
        switch (msg['type'] as String?) {
          case 'runs.subscribe':
            session.sendJson({
              'type': 'runs_subscribed',
              'scope': msg['scope'],
              'scope_id': msg['scope_id'],
            });
            // AC-004: push the live usage tick once the run subscription is
            // active, simulating the server's poll-loop broadcast for a
            // still-running node.
            if (msg['scope'] == 'run') {
              session.sendJson(_narrateUsageTickFrame);
            }
          case 'runs.unsubscribe':
            session.sendJson({
              'type': 'runs_unsubscribed',
              'scope': msg['scope'],
              'scope_id': msg['scope_id'],
            });
          case 'runs.list':
            session.sendJson(_runsListResponse);
          case 'runs.dag':
            session.sendJson(_dagResponse);
          case 'runs.get':
            session.sendJson(_runResponse);
          case 'incidents.list':
            session.sendJson({
              'type': 'incidents_list',
              'incidents': <Map<String, dynamic>>[],
            });
          case 'chat.list_threads':
            session.sendJson({
              'type': 'chat.threads',
              'run_id': 'run-1',
              'threads': <Map<String, dynamic>>[],
            });
        }
      }
    }());

    await session.done.catchError((_) {});
  });
}

Future<void> _pumpMonitor(WidgetTester tester) async {
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  await _installWsHandler(server);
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
      pipelineApiService:
          FakePipelineApiService(initialPipelines: [_testPipeline]),
      pipelineLauncherApiService: FakePipelineLauncherApiService(),
      pipelineOverviewApiServiceFactory: _overviewFactory(),
    ),
  );
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await waitForWorkbench(tester);
  await openRunMonitorFromSidebar(tester, _testRunningRun.id);
  await pumpUntil(
    tester,
    () => find.byType(DropdownButtonFormField<PipelineRun>).evaluate().isNotEmpty,
    description: 'monitor loaded',
    timeout: const Duration(seconds: 10),
  );
  // Let the post-subscribe usage-tick frame above land before assertions.
  await pumpUntil(
    tester,
    () => find.byKey(PipelineMonitorScreen.runUsageTotalKey).evaluate().isNotEmpty,
    description: 'run usage total badge',
    timeout: const Duration(seconds: 10),
  );
}

Future<void> _select(WidgetTester tester, String nodeId) async {
  // The canvas renderer may not have fit the DAG into the visible viewport
  // yet, so the node's rendered position can sit outside it -- fit first,
  // matching the same affordance a user reaches for (see req_ui_083_test's
  // `_selectNode`).
  final fit = find.byKey(CanvasDagRenderer.fitToViewKey);
  if (fit.evaluate().isNotEmpty) {
    await tester.tap(fit);
    await tester.pumpAndSettle();
  }
  await tester.tap(find.byKey(DagNodeWidget.nodeKey(nodeId)));
  await tester.pumpAndSettle();
  // The inspector opens on Output (or Thread for a HITL-capable node) by
  // default, mirroring the pre-tab behaviour -- the Usage section lives
  // under Overview, so switch there explicitly.
  await tester.tap(find.byKey(MonitorInspector.tabKey('Overview')));
  await tester.pumpAndSettle();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // REQ-UI-082: WorkbenchShell persists per-project tab/geometry state
  // through real SharedPreferences by default -- unmocked, that store is
  // backed by an on-disk file that survives across separate `flutter test`
  // process invocations (and is shared by every test file that happens to
  // reuse a project id), so a last-active-project record left by an earlier
  // run can silently resume a stale project on this one. Reset per test so
  // every project shell here starts from a clean slate.
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-PIPELINE-076: per-node usage, served model and run total', () {
    testWidgets('AC-003: run header shows the server-computed usage total',
        (tester) async {
      await _pumpMonitor(tester);

      expect(find.byKey(PipelineMonitorScreen.runUsageTotalKey), findsOneWidget);
      // 300 + 150 = 450, from usage_total verbatim -- never re-summed here.
      expect(find.textContaining('450 tok'), findsOneWidget);
      expect(find.textContaining('0.0700'), findsOneWidget);
    });

    testWidgets(
        'AC-003/AC-006: node detail Usage section shows per-figure tokens, '
        'cost and served model', (tester) async {
      await _pumpMonitor(tester);

      await _select(tester, 'summarise');
      expect(find.byKey(InspectorOverviewTab.usageSectionKey), findsOneWidget);
      expect(find.textContaining('Input tokens: 200'), findsOneWidget);
      expect(find.textContaining('Output tokens: 110'), findsOneWidget);
      expect(find.textContaining('Cache creation tokens: 5'), findsOneWidget);
      expect(find.textContaining('Cache read tokens: 2'), findsOneWidget);
      expect(find.textContaining('Thinking tokens: 1'), findsOneWidget);
      expect(find.textContaining('0.0500'), findsOneWidget);
      // The card's compact caption also carries the served model, so more
      // than one match is expected here — assert presence, not uniqueness.
      expect(find.textContaining('claude-haiku-5'), findsWidgets);
    });

    testWidgets(
        'REQ-PIPELINE-089: a lapsed node names its predecessor, idle time and '
        'TTL; a normal node shows no lapse line', (tester) async {
      await _pumpMonitor(tester);

      await _select(tester, 'summarise');
      expect(find.byKey(InspectorOverviewTab.cacheLapseKey), findsOneWidget);
      expect(
        find.textContaining(
            'Cache lapsed: predecessor planner idle 413s > TTL 300s'),
        findsOneWidget,
      );

      await _select(tester, 'deploy');
      expect(find.byKey(InspectorOverviewTab.cacheLapseKey), findsNothing);
    });

    testWidgets(
        'AC-005: a node with no reported usage renders "not reported", never '
        '"0"', (tester) async {
      await _pumpMonitor(tester);

      await _select(tester, 'deploy');
      expect(find.byKey(InspectorOverviewTab.usageSectionKey), findsOneWidget);
      expect(find.textContaining('Input tokens: not reported'), findsOneWidget);
      expect(
          find.textContaining('Reported cost: not reported'), findsOneWidget);
      expect(find.textContaining('Served model: not reported'), findsOneWidget);
      // Never a false zero for an unreported figure.
      expect(find.textContaining('Input tokens: 0'), findsNothing);
    });

    testWidgets(
        'AC-004: a running node accumulates usage live, without waiting for '
        'completion', (tester) async {
      await _pumpMonitor(tester);

      // The initial runs.get fetch reported 100/40; the live tick frame
      // (sent right after the run subscription) raised it to 250/120 while
      // the node is still running.
      await _select(tester, 'narrate');
      expect(find.byKey(InspectorOverviewTab.usageSectionKey), findsOneWidget);
      expect(find.textContaining('Input tokens: 250'), findsOneWidget);
      expect(find.textContaining('Output tokens: 120'), findsOneWidget);
      expect(find.textContaining('claude-sonnet-5'), findsWidgets);

      // The compact per-node card caption also reflects the live figure.
      expect(
        find.byKey(DagNodeWidget.usageCaptionKey('narrate')),
        findsOneWidget,
      );
      expect(find.textContaining('370 tok'), findsOneWidget);
    });
  });
}
