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

// Integration tests for the REQ-UI-058 second review round (bug-008, bug-009,
// bug-010, bug-011, arch-002). These drive a COMPLETED git-optimize-shaped run
// where the approval routing auto-resolved via the merge convergence, so the
// HITL branch was never taken:
//
//   - bug-009: the bypassed branch nodes (Approval Gate, Discard) have no
//     node_runs row (state idle). On a finished run they must render as a
//     distinct grayed "Skipped" state, not a permanent "pending".
//   - bug-008: selecting the bypassed Approval Gate must NOT mount a live
//     input box / "Loading prompt…" placeholder (it never ran); it shows a
//     read-only skipped card even though a stale `hitl.pending` was replayed.
//   - bug-010: a completed script node WITH output still shows the completion
//     header (status, Duration, Exit code, Resource) above its output.
//   - bug-011: a completed agent node's detail pane is a structured execution
//     summary (identity header + a framed "Final result" section), not a bare
//     result blob.
//   - arch-002: a converge-form merge surfaces its pass-through output; a pure
//     sync-barrier merge (no output) still shows "All branches synchronised."
//
// Driven at the WebSocket boundary via MockServer — the same surface the real
// WebSocketPipelineMonitorApiService feeds.

import 'dart:convert';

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
import 'helpers/monitor_navigation.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _testProject = Project(
  id: 'proj-1',
  name: 'REQ-UI-058 R2 Project',
  workspacePath: '/tmp/req-ui-058-r2',
  createdAt: '2026-04-27T00:00:00Z',
  updatedAt: '2026-04-27T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'pipe-1',
  pipelineConfig: '.artalized/pipelines/git-optimize.yaml',
  status: 'registered',
);

// Overview tile navigation needs an active-run summary; the monitor itself
// reads the run's terminal status from the WS `runs.list` below.
const _navRun = PipelineRun(
  id: 'run-1',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-04-27T00:00:00Z',
);

// The completed agent node's final result — a single-line JSON blob, as the
// real git-optimize contract returns it (bug-011 frames + bug-007 pretty-prints).
const _agentJson =
    '{"mode":"default","groups":[{"message":"feat(payments): add retry",'
    '"files":["a.py"]}]}';

// The converge merge's pass-through output (the resolving branch's result).
const _mergePassThrough =
    'Approval auto-resolved: the optimization plan was accepted without a '
    'human gate because the merge converged on the auto-approve branch.';

// The terminal summary script's stdout.
const _summaryOutput =
    'Optimization complete. Rebased 7 commits and squashed 3 fixups; tree '
    'integrity verified. The side branch is ready for review.';

PipelineOverviewApiServiceFactory _overviewFactory() {
  return () => FakePipelineOverviewApiService(
        initialPipelines: const [_testPipeline],
        initialRunning: const [
          RunningRunSummary(pipelineId: 'pipe-1', run: _navRun),
        ],
      );
}

// REQ-UI-086: the workbench sidebar's Runs section is driven by
// `RunningPipelinesController`, a separate data source from
// `PipelineOverviewApiService.initialRunning` above -- both need the same
// fixture seeded so `_navigateToMonitor`'s sidebar row actually appears.
RunningPipelinesApiServiceFactory _runningPipelinesFactory() {
  return () => FakeRunningPipelinesApiService(
        pipelinesByProject: const {
          'proj-1': [_testPipeline],
        },
        runsByPipeline: const {
          'pipe-1': [_navRun],
        },
      );
}

// A COMPLETED run whose approval routing auto-resolved: `gate` and `discard`
// were never executed (run_state idle → derived skipped), while the merge and
// summary on the taken branch completed.
final _dagResponse = {
  'type': 'run_dag',
  'dag': {
    'run_id': 'run-1',
    'pipeline_id': 'pipe-1',
    'dag_snapshot_id': 'snap-1',
    'nodes': [
      {
        'id': 'trigger',
        'type': 'start',
        'name': 'Trigger',
        'resource': 'main',
        'interactive': false,
        'run_state': 'completed',
        'elapsed_seconds': 0.1,
      },
      {
        // bug-011: a completed, non-interactive agent node with a JSON result.
        'id': 'analyze',
        'type': 'agent',
        'name': 'Analyze and Plan',
        'resource': null,
        'interactive': false,
        'run_state': 'completed',
        'elapsed_seconds': 1.2,
      },
      {
        'id': 'route_approval',
        'type': 'agent_router',
        'name': 'Route Approval',
        'resource': null,
        'interactive': false,
        'run_state': 'completed',
        'elapsed_seconds': 0.0,
      },
      {
        // bug-008/bug-009: the bypassed HITL gate — never executed (idle). The
        // stale hitl.pending replay below must NOT flip it to an input box.
        'id': 'approval_gate',
        'type': 'hitl',
        'name': 'Approval Gate',
        'resource': null,
        'interactive': true,
        'run_state': 'idle',
      },
      {
        // bug-009: a second bypassed node downstream of the un-taken branch.
        'id': 'discard',
        'type': 'script',
        'name': 'Discard on Rejection',
        'resource': 'scripts/discard.sh',
        'interactive': false,
        'run_state': 'idle',
      },
      {
        // arch-002: a converge-form merge that passed through a branch's output.
        'id': 'merge_approval',
        'type': 'merge',
        'name': 'Merge Approval',
        'resource': null,
        'interactive': false,
        'run_state': 'completed',
        'elapsed_seconds': 0.0,
      },
      {
        // bug-010: a completed script node WITH output and an exit code.
        'id': 'summarize',
        'type': 'script',
        'name': 'Summarize Optimization',
        'resource': 'scripts/summarize.py',
        'interactive': false,
        'run_state': 'completed',
        'exit_code': 0,
        'elapsed_seconds': 0.5,
      },
      {
        // arch-002: a pure sync-barrier merge (no pass-through output).
        'id': 'sync_barrier',
        'type': 'merge',
        'name': 'Sync Barrier',
        'resource': null,
        'interactive': false,
        'run_state': 'completed',
        'elapsed_seconds': 0.0,
      },
    ],
    'edges': [
      {'source': 'trigger', 'target': 'analyze'},
      {'source': 'analyze', 'target': 'route_approval'},
      {'source': 'route_approval', 'target': 'approval_gate'},
      {'source': 'route_approval', 'target': 'merge_approval'},
      {'source': 'approval_gate', 'target': 'discard'},
      {'source': 'merge_approval', 'target': 'summarize'},
      {'source': 'summarize', 'target': 'sync_barrier'},
    ],
  },
};

// The run is COMPLETED — this is what drives the client-side skipped derivation
// for the never-executed nodes (REQ-UI-058 bug-009).
final _runsListResponse = {
  'type': 'runs_list',
  'runs': [
    {
      'id': 'run-1',
      'pipeline_id': 'pipe-1',
      'branch_id': 'branch-1',
      'branch_name': 'main',
      'run_number': 1,
      'trigger_source': 'api',
      'trigger_metadata': null,
      'dag_snapshot_id': 'snap-1',
      'parent_run_id': null,
      'status': 'completed',
      'start_timestamp': '2026-04-27T00:00:00Z',
      'end_timestamp': '2026-04-27T00:05:00Z',
      'failure_reason': null,
    },
  ],
  'page': 0,
  'page_size': 20,
  'has_more': false,
};

// runs.get: only the EXECUTED nodes have node_runs rows. `approval_gate` and
// `discard` have none (never ran). `merge_approval` carries a converge
// pass-through (kind: merge); `sync_barrier` carries none.
final _capturedNodeOutputsResponse = {
  'type': 'run',
  'run': {
    'id': 'run-1',
    'pipeline_id': 'pipe-1',
    'status': 'completed',
    'start_timestamp': '2026-04-27T00:00:00Z',
    'node_runs': [
      {
        'id': 'nr-analyze',
        'run_id': 'run-1',
        'node_id': 'analyze',
        'short_id': 'analyze',
        'status': 'completed',
        'start_timestamp': '2026-04-27T00:00:01Z',
        'output': _agentJson,
        'output_detail': '{"kind": "agent"}',
      },
      {
        'id': 'nr-merge',
        'run_id': 'run-1',
        'node_id': 'merge_approval',
        'short_id': 'merge_approval',
        'status': 'completed',
        'start_timestamp': '2026-04-27T00:00:02Z',
        'output': _mergePassThrough,
        'output_detail': jsonEncode({
          'kind': 'merge',
          'source_label': 'auto_approve',
        }),
      },
      {
        'id': 'nr-summarize',
        'run_id': 'run-1',
        'node_id': 'summarize',
        'short_id': 'summarize',
        'status': 'completed',
        'start_timestamp': '2026-04-27T00:00:03Z',
        'output': _summaryOutput,
        'output_detail': '{"kind": "script"}',
      },
    ],
  },
};

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

Future<void> _installWsHandler(MockServer server) async {
  server.respondToWebSocket('/', (session) async {
    await session.receiveJson();
    session.sendJson({'type': 'auth_ok'});

    // REQ-UI-086: seeding the fixture's running run into
    // `FakeRunningPipelinesApiService` (so it appears in the sidebar) also
    // makes `WorkbenchShell`'s `RunningPipelinesThreadUnreadSource` open its
    // own real monitor connection for it (to seed the unread-thread badge),
    // entirely independent of the connection this test drives through to
    // the monitor tab (see req_ui_064_test.dart's own rationale for the same
    // pattern). That second connection only ever asks for a project
    // subscribe and a chat thread list, never a DAG, so it stalls partway
    // through this fixed sequence and closes at test teardown -- wrap the
    // sequence so that expected close never surfaces as an uncaught
    // exception on the wrong connection.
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
      session.sendJson(_capturedNodeOutputsResponse);

      final runSub = await session.receiveJson();
      session.sendJson({
        'type': 'runs_subscribed',
        'scope': runSub['scope'],
        'scope_id': runSub['scope_id'],
      });
    } on StateError {
      return;
    }

    // bug-008: the run-scope subscribe replay races a bypassed HITL node — the
    // server replays a `hitl.pending` for the Approval Gate whose branch was
    // never taken. A correct client must NOT adopt it into a live input box.
    session.sendJson({
      'type': 'hitl.pending',
      'run_id': 'run-1',
      'node_id': 'approval_gate',
      'short_id': 'approval_gate',
      'node_run_id': 'nr-approval-stale',
      'node_label': 'Approval Gate',
      'turn_index': 0,
      'created_at': '2026-04-27T00:00:01Z',
    });

    // Drain any further requests. A correctly-behaving client issues no
    // hitl.get for the bypassed node (it renders the read-only skipped card).
    while (true) {
      try {
        await session.receiveJson();
      } catch (_) {
        break;
      }
    }
  });
}

Future<void> _navigateToMonitor(WidgetTester tester) async {
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openProjectInShell(tester);
  // REQ-UI-086: the running pipeline's doorway to its monitor is now the
  // workbench sidebar's Runs section, not a `ProjectOverviewTab` tile.
  await openRunMonitorFromSidebar(tester, _navRun.id);
  await pumpUntil(
    tester,
    () =>
        find.byType(DropdownButtonFormField<PipelineRun>).evaluate().isNotEmpty ||
        find.byKey(PipelineMonitorScreen.errorKey).evaluate().isNotEmpty,
    description: 'monitor loaded',
    timeout: const Duration(seconds: 10),
  );
}

Future<void> _pumpMonitor(WidgetTester tester) async {
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  await _installWsHandler(server);
  addTearDown(server.stop);

  await tester.pumpWidget(
    ArtalizedApp(
      runningPipelinesApiServiceFactory: _runningPipelinesFactory(),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: [_testProject]),
      pipelineApiService: FakePipelineApiService(initialPipelines: [_testPipeline]),
      pipelineLauncherApiService: FakePipelineLauncherApiService(),
      pipelineOverviewApiServiceFactory: _overviewFactory(),
    ),
  );
  await tester.pumpAndSettle();
  await _navigateToMonitor(tester);
  // REQ-UI-131: skipped nodes fold into a count until they are asked for.
  await tester.tap(find.byKey(ShowSkippedControl.controlKey));
  await tester.pumpAndSettle();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // REQ-UI-082: WorkbenchShell persists per-project tab/geometry state
  // through real SharedPreferences by default -- unmocked, that store
  // is backed by an on-disk file that survives across separate
  // `flutter test` process invocations (and is shared by every test
  // file that happens to reuse a project id), so a tab left open by an
  // earlier run can silently restore into this one. Reset per test so
  // every project shell here starts from a clean slate.
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-UI-058 R2: bypassed branches, completion header, agent summary, '
      'merge output', () {
    testWidgets(
      'bug-009: un-taken branch nodes render a distinct "Skipped" state, not '
      'a permanent "pending"',
      (tester) async {
        await _pumpMonitor(tester);

        // Both bypassed nodes carry the skipped state badge (a distinct
        // do-not-disturb icon), not the empty idle circle.
        for (final nodeId in ['approval_gate', 'discard']) {
          expect(
            find.byKey(DagNodeWidget.stateBadgeKey(nodeId)),
            findsOneWidget,
            reason: 'skipped state badge for $nodeId',
          );
        }
        // The Line 3 status reads "skipped" for the bypassed nodes.
        expect(find.text('skipped'), findsNWidgets(2));
      },
    );

    testWidgets(
      'bug-008: selecting a bypassed HITL gate shows a read-only skipped card '
      '— no live input box, no stuck "Loading prompt…" — despite a stale '
      'hitl.pending replay',
      (tester) async {
        await _pumpMonitor(tester);

        await selectDagNode(tester, 'approval_gate');

        expect(
          find.byKey(PipelineMonitorScreen.nodeDetailViewKey),
          findsOneWidget,
        );
        // Read-only skipped card, not the unified thread view. REQ-UI-081
        // AC-005's shared `SectionHeader` renders every title uppercased
        // (a caption-label convention, not a bug -- see
        // `widgets/section_header.dart`), so the rendered text is
        // "NODE SKIPPED", not the sentence-case title this widget is
        // constructed with.
        expect(find.byKey(PipelineMonitorScreen.skippedKey), findsOneWidget);
        // Pre-existing defect fix (unrelated to REQ-UI-086): `SectionHeader`
        // renders its title uppercased (see widgets/section_header.dart) --
        // this assertion's mixed-case literal never matched the actual
        // render.
        expect(find.text('NODE SKIPPED'), findsOneWidget);
        // No live input controls and no stuck prompt placeholder.
        expect(find.byKey(NodeThreadView.inputAreaKey), findsNothing);
        expect(find.byKey(NodeThreadView.sendButtonKey), findsNothing);
        expect(find.text('Loading prompt…'), findsNothing);
      },
    );

    testWidgets(
      'bug-010: a completed script node with output shows the completion '
      'header (Duration, Exit code, Resource) ABOVE its output',
      (tester) async {
        await _pumpMonitor(tester);

        await selectDagNode(tester, 'summarize');

        expect(
          find.byKey(PipelineMonitorScreen.completionHeaderKey),
          findsOneWidget,
        );
        // The output body still renders below the header, on the same
        // (default) Output tab.
        expect(
          find.byKey(PipelineMonitorScreen.scriptStdoutSectionKey),
          findsOneWidget,
        );
        expect(find.textContaining('Optimization complete'), findsOneWidget);
        // The "produced no output" note must NOT appear for a node with output.
        expect(find.byKey(PipelineMonitorScreen.noOutputKey), findsNothing);

        // REQ-UI-083 DEV-002: the completion facts the header used to sit
        // beside -- Status Timeline's duration and exit code, Configuration's
        // kind-labelled resource -- are now the Overview tab's rows.
        await openInspectorTab(tester, 'Overview');
        expect(find.textContaining('Duration: 0.5s'), findsOneWidget);
        expect(find.textContaining('Exit code: 0'), findsOneWidget);
        expect(find.textContaining('Script: scripts/summarize.py'),
            findsOneWidget);
      },
    );

    testWidgets(
      'bug-011: a completed agent node shows a structured execution summary — '
      'identity header + a framed "Final result" section',
      (tester) async {
        await _pumpMonitor(tester);

        await selectDagNode(tester, 'analyze');

        // Identity/completion header (with the node label) is present.
        expect(
          find.byKey(PipelineMonitorScreen.completionHeaderKey),
          findsOneWidget,
        );
        // A clearly-labelled, framed final-result section — not a bare blob.
        expect(find.text('FINAL RESULT'), findsOneWidget);
        expect(
          find.byKey(PipelineMonitorScreen.agentResultSectionKey),
          findsOneWidget,
        );
        // The JSON result is pretty-printed (bug-007 preserved), not raw.
        expect(find.textContaining('{\n  "mode": "default"'), findsOneWidget);
        expect(find.text(_agentJson), findsNothing);
      },
    );

    testWidgets(
      'arch-002: a converge-form merge surfaces its pass-through output',
      (tester) async {
        await _pumpMonitor(tester);

        await selectDagNode(tester, 'merge_approval');

        expect(
          find.byKey(PipelineMonitorScreen.mergePassThroughKey),
          findsOneWidget,
        );
        expect(find.textContaining('Approval auto-resolved'), findsOneWidget);
        // The static synchronisation string must NOT be shown when there IS
        // pass-through output to surface.
        expect(find.text('All branches synchronised.'), findsNothing);
      },
    );

    testWidgets(
      'arch-002: a pure sync-barrier merge (no pass-through) still shows the '
      'synchronisation completion state',
      (tester) async {
        await _pumpMonitor(tester);

        await selectDagNode(tester, 'sync_barrier');

        expect(find.text('All branches synchronised.'), findsOneWidget);
        expect(
          find.byKey(PipelineMonitorScreen.mergePassThroughKey),
          findsNothing,
        );
      },
    );
  });
}
