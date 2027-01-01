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

// Integration tests for REQ-UI-058: the run monitor accurately renders node
// output, detail-pane state, status badges, and configured labels for a
// completed multi-node run.
//
// The fixture mirrors the shape observed live on a completed git-optimize run:
//   - a terminal SCRIPT node ("Summarize Optimization") whose runs.get node_run
//     carries a non-empty `output` (~550 chars) and `output_detail: null`, keyed
//     by `short_id` while `node_id` is a UUID (the `uuid:` sibling case);
//   - a completed AGENT node ("Agent Analyze and Plan") with a captured
//     transcript and no open HITL turn — it must render its completed output,
//     never a stuck "Loading prompt…" placeholder or a Send box;
//   - configured `label:` values on every node so the cards show the label, not
//     a generic "Script #N";
//   - the status badge must stay anchored to its own node card.
//
// Driven at the WebSocket boundary via MockServer — the same surface the real
// WebSocketPipelineMonitorApiService feeds.

import 'dart:convert';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

// The summarize node's DAG id is its `uuid:` storage id — the stale-snapshot
// case AC-001 must render output for.
const _summarizeNodeId = 'bac7c853-8200-49aa-b3a9-fc1d0ef0b279';

const _testProject = Project(
  id: 'proj-1',
  name: 'REQ-UI-058 Project',
  workspacePath: '/tmp/req-ui-058',
  createdAt: '2026-04-27T00:00:00Z',
  updatedAt: '2026-04-27T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'pipe-1',
  pipelineConfig: '.artalized/pipelines/git-optimize.yaml',
  status: 'registered',
);

const _testRunningRun = PipelineRun(
  id: 'run-1',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-04-27T00:00:00Z',
);

// The ~550-char terminal script output, as persisted in node_runs.output.
const _summaryOutput =
    'Optimization complete. Rebased 7 commits onto origin/main and squashed 3 '
    'fixup commits into their targets. All 7 resulting commit messages validated '
    'against the conventional-commit contract. Tree integrity verified: the '
    'optimized branch produces an identical working tree to the pre-optimization '
    'capture (git diff --stat reports no changes). No merge conflicts were '
    'encountered during the replay. The side branch git-optimize/run-1 is ready '
    'for review; open a PR against origin/main to promote it.';

// The completed agent node transcript.
const _agentTranscript =
    'Analyzed the branch history and produced an optimization plan: reorder the '
    'docs commit ahead of the refactor, squash the two fixups, and drop the empty '
    'merge commit. Plan approved for execution.';

// REQ-UI-058 bug-006: a routing script node's real stdout/stderr, carried in
// output_detail alongside the matched channel key.
const _buildStdout = 'Compiling sources...\nBuild succeeded.';
const _buildStderr = 'warning: deprecated flag --legacy-mode used\n';

// REQ-UI-058 bug-007: an agent's final result as the git-optimize contract
// actually returns it — a single-line JSON blob, unreadable unformatted.
const _jsonAgentOutput =
    '{"mode":"default","groups":[{"message":"feat(payments): add Stripe '
    'webhook retry logic","files":["a.py","b.py"]}]}';

PipelineOverviewApiServiceFactory _overviewFactory() {
  return () => FakePipelineOverviewApiService(
        initialPipelines: const [_testPipeline],
        initialRunning: const [
          RunningRunSummary(pipelineId: 'pipe-1', run: _testRunningRun),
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
          'pipe-1': [_testRunningRun],
        },
      );
}

// A completed git-optimize-shaped DAG, mirroring the EXACT wire shape the real
// server's `runs.dag` handler emits (captured live from ws://127.0.0.1:36737,
// run 019f1d1c). Fidelity requirements (REQ-UI-058 arch-001):
//   - the response uses `name` (NOT `label`), `type` (NOT `kind`), and
//     `run_state` (NOT `state`) — the real server has no `label` field and the
//     configured `label:` is resolved server-side into `name` by
//     `_merge_live_yaml_into_dag` before it reaches the client. The card title
//     must resolve from `name`; a fixture that sends `label` masks the live
//     failure where only `name` is present (bug-002).
//   - node ids are the YAML short ids, matching the `runs.get` node_runs'
//     `short_id` (the join key the detail pane resolves output by).
//   - the `name` values are the configured labels the server resolves — the
//     cards must render these, never a generic "Script #N"/"Agent #N".
final _dagResponse = {
  'type': 'run_dag',
  'dag': {
    'run_id': 'run-1',
    'pipeline_id': 'pipe-1',
    'dag_snapshot_id': 'snap-1',
    'nodes': [
      {
        // bug-005: a start node whose `resource` is the triggering git branch
        // (server-derived from the `branch:` YAML field, REQ-UI-035) — the
        // completion card must label it clearly, not as generic "Resource".
        'id': 'trigger',
        'type': 'start',
        'name': 'Trigger',
        'resource': 'main',
        'interactive': false,
        'run_state': 'completed',
        'failure_reason': null,
        'elapsed_seconds': 0.1,
      },
      {
        'id': 'analyze_and_plan',
        'type': 'agent',
        'name': 'Agent Analyze and Plan',
        'resource': null,
        // The observed defect was on an interactive agent node that had already
        // completed: the detail pane renders the unified thread, and a stale
        // pending replay must not flip it back to an awaiting-input state.
        'interactive': true,
        'run_state': 'completed',
        'failure_reason': null,
        'elapsed_seconds': 1.2,
      },
      {
        'id': 'approval_gate',
        'type': 'agent_router',
        'name': 'Approval Gate',
        'resource': null,
        'interactive': false,
        'run_state': 'completed',
        'failure_reason': null,
        'elapsed_seconds': 0.0,
      },
      {
        // Stale snapshot: this node is keyed by its UUID storage id (the
        // snapshot predates the short-id backfill), while its node_run row
        // carries the short id. The persisted output must still resolve.
        'id': _summarizeNodeId,
        'type': 'script',
        'name': 'Summarize Optimization',
        'resource': 'scripts/summarize.py',
        'interactive': false,
        'run_state': 'completed',
        'failure_reason': null,
        'elapsed_seconds': 0.5,
      },
      {
        // bug-006: a routing script node with real stdout AND stderr output,
        // so the detail pane must render both as distinct styled sections.
        'id': 'build',
        'type': 'script',
        'name': 'Build',
        'resource': 'scripts/build.sh',
        'interactive': false,
        'run_state': 'completed',
        'failure_reason': null,
        'elapsed_seconds': 2.3,
      },
      {
        // bug-007: an agent node whose final result is structured JSON, as
        // the real git-optimize contract returns it.
        'id': 'plan_summary',
        'type': 'agent',
        'name': 'Plan Summary',
        'resource': null,
        'interactive': false,
        'run_state': 'completed',
        'failure_reason': null,
        'elapsed_seconds': 3.5,
      },
    ],
    'edges': [
      {'source': 'trigger', 'target': 'analyze_and_plan'},
      {'source': 'analyze_and_plan', 'target': 'approval_gate'},
      {'source': 'approval_gate', 'target': _summarizeNodeId},
      {'source': 'approval_gate', 'target': 'build'},
      {'source': 'approval_gate', 'target': 'plan_summary'},
    ],
  },
};

// Mirrors the real server `runs_list` wire shape: `branch_name` (not `branch`),
// `start_timestamp`/`end_timestamp` (not `started_at`/`ended_at`), plus the
// pagination envelope the server sends.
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
      'status': 'running',
      'start_timestamp': '2026-04-27T00:00:00Z',
      'end_timestamp': null,
      'failure_reason': null,
    },
  ],
  'page': 0,
  'page_size': 20,
  'has_more': false,
};

// runs.get: node_runs carry captured output. The summarize node has a UUID
// `node_id` and its short id in `short_id` (the `uuid:` sibling case), with a
// non-empty `output` and NO `output_detail` — the exact shape that regressed to
// "This node produced no output." The agent node has a transcript.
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
        'node_id': 'analyze_and_plan',
        'short_id': 'analyze_and_plan',
        'status': 'completed',
        'start_timestamp': '2026-04-27T00:00:01Z',
        'output': _agentTranscript,
        'output_detail': '{"kind": "agent"}',
      },
      {
        'id': 'nr-summarize',
        'run_id': 'run-1',
        // Storage key is the node's `uuid:` sibling; `short_id` carries the YAML
        // key (REQ-PIPELINE-029). The stale DAG snapshot keys this node by the
        // UUID, so the output must be resolvable by the UUID too. The engine
        // records a `kind: script` detail blob with no stdout field — the
        // human-readable summary lives in `output`.
        'node_id': 'bac7c853-8200-49aa-b3a9-fc1d0ef0b279',
        'short_id': 'summarize',
        'status': 'completed',
        'start_timestamp': '2026-04-27T00:00:03Z',
        'output': _summaryOutput,
        'output_detail': '{"kind": "script"}',
      },
      {
        // bug-006: real stdout/stderr carried in output_detail alongside the
        // matched routing channel key (the `output` field, per bug-001).
        'id': 'nr-build',
        'run_id': 'run-1',
        'node_id': 'build',
        'short_id': 'build',
        'status': 'completed',
        'start_timestamp': '2026-04-27T00:00:04Z',
        'output': 'validated',
        'output_detail': jsonEncode({
          'kind': 'script',
          'routed_channel': 'validated',
          'stdout': _buildStdout,
          'stderr': _buildStderr,
        }),
      },
      {
        // bug-007: the agent's final result is a single-line JSON blob.
        'id': 'nr-plan-summary',
        'run_id': 'run-1',
        'node_id': 'plan_summary',
        'short_id': 'plan_summary',
        'status': 'completed',
        'start_timestamp': '2026-04-27T00:00:05Z',
        'output': _jsonAgentOutput,
        'output_detail': '{"kind": "agent"}',
      },
    ],
  },
};

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

// WS handler for a completed run: returns captured at-rest output via runs.get
// and pushes NO output chunks, so the detail pane must render from the persisted
// output alone.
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

    // Simulate the run-scope subscribe replay racing a completed interactive
    // node: the server replays a `hitl.pending` for a turn that has SINCE been
    // resolved (the node is now `completed`). A correct client must not flip the
    // already-completed node back to an awaiting-input state (AC-002).
    session.sendJson({
      'type': 'hitl.pending',
      'run_id': 'run-1',
      'node_id': 'analyze_and_plan',
      'short_id': 'analyze_and_plan',
      'node_run_id': 'nr-analyze',
      'node_label': 'Agent Analyze and Plan',
      'turn_index': 0,
      'created_at': '2026-04-27T00:00:01Z',
    });

    // Serve the resolved conversation for the interactive agent node so its
    // completed transcript renders in the unified thread (hitl.history).
    while (true) {
      final Map<String, dynamic> msg;
      try {
        msg = await session.receiveJson();
      } catch (_) {
        break;
      }
      final type = msg['type'] as String?;
      if (type == 'hitl.history') {
        session.sendJson({
          'type': 'hitl.history',
          'run_id': 'run-1',
          'node_id': msg['node_id'],
          'node_run_id': 'nr-analyze',
          'turns': [
            {
              'turn_index': 0,
              'prompt': _agentTranscript,
              'response': 'Looks good, proceed.',
            },
          ],
        });
      }
      // hitl.get / node_run.draft.get are answered with nothing — a completed
      // node must not be waiting on them.
    }
  });
}

Future<void> _navigateToMonitor(WidgetTester tester) async {
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openProjectInShell(tester);
  // REQ-UI-086: the running pipeline's doorway to its monitor is now the
  // workbench sidebar's Runs section, not a `ProjectOverviewTab` tile.
  await openRunMonitorFromSidebar(tester, _testRunningRun.id);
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

  group('REQ-UI-058: run monitor rendering fidelity', () {
    testWidgets(
      'TC-001: completed script node renders its persisted output, not '
      '"produced no output" (AC-001)',
      (tester) async {
        await _pumpMonitor(tester);

        // REQ-UI-083 AC-001: this node's card lands under the canvas
        // renderer's bottom-left minimap overlay at the fitted framing, so
        // it is not hit-testable there. The subject here is the inspector's
        // rendering of persisted output, not canvas geometry -- select it
        // from the list renderer, which the toolbar toggle still offers.
        await useListRenderer(tester);
        await selectDagNode(tester, _summarizeNodeId);

        expect(
          find.byKey(PipelineMonitorScreen.nodeDetailViewKey),
          findsOneWidget,
        );
        // The persisted ~550-char summary text renders.
        expect(
          find.textContaining('Optimization complete. Rebased 7 commits'),
          findsOneWidget,
        );
        expect(find.textContaining('ready\nfor review'), findsNothing);
        // The no-output placeholder must NOT appear for a node that has output.
        expect(
          find.byKey(PipelineMonitorScreen.noOutputKey),
          findsNothing,
        );
        expect(find.text('This node produced no output.'), findsNothing);
      },
    );

    testWidgets(
      'TC-002: completed agent node shows its completed output, not a stuck '
      '"Loading prompt…" placeholder or a Send box (AC-002)',
      (tester) async {
        await _pumpMonitor(tester);

        await selectDagNode(tester, 'analyze_and_plan');

        expect(
          find.byKey(PipelineMonitorScreen.nodeDetailViewKey),
          findsOneWidget,
        );
        // The completed transcript renders.
        expect(
          find.textContaining('produced an optimization plan'),
          findsOneWidget,
        );
        // No stuck loading placeholder ...
        expect(find.text('Loading prompt…'), findsNothing);
        // ... and no answer/Send box on a node that is not awaiting input.
        expect(find.byKey(NodeThreadView.inputAreaKey), findsNothing);
        expect(find.byKey(NodeThreadView.sendButtonKey), findsNothing);
      },
    );

    testWidgets(
      'TC-003: each node status badge is anchored to its own node card '
      'across zoom levels (AC-003)',
      (tester) async {
        await _pumpMonitor(tester);

        // The state badge must sit on the VISIBLE card body -- in its header,
        // top-right (REQ-UI-090 option I) -- never float in the taller layout
        // slot around it. The card's visible body is the NodeCardWidget.
        for (final nodeId in ['analyze_and_plan', 'approval_gate', _summarizeNodeId]) {
          final badge = find.byKey(DagNodeWidget.stateBadgeKey(nodeId));
          expect(badge, findsOneWidget, reason: 'badge for $nodeId');

          final cardBody = find.descendant(
            of: find.byKey(DagNodeWidget.nodeKey(nodeId)),
            matching: find.byType(NodeCardWidget),
          );
          final cardRect = tester.getRect(cardBody);
          final badgeCenter = tester.getCenter(badge);

          // Badge x sits in the right part of the card header.
          expect(
            badgeCenter.dx,
            inInclusiveRange(cardRect.left + 34, cardRect.right),
            reason: 'badge x anchored to card body for $nodeId',
          );
          // Badge y tracks the card's TOP edge (the header row).
          expect(
            badgeCenter.dy,
            inInclusiveRange(cardRect.top, cardRect.top + 24),
            reason: 'badge y anchored to card header for $nodeId',
          );
        }

        // Zoom in and re-check anchoring holds (badge scales with the card).
        // REQ-UI-097 AC-005: zoom keys act on the focused canvas, so press
        // the canvas padding first to give it focus.
        await tester.tapAt(
          tester.getTopLeft(find.byKey(CanvasDagRenderer.canvasKey)) +
              const Offset(4, 4),
        );
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.equal);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        final zoomedCardBody = find.descendant(
          of: find.byKey(DagNodeWidget.nodeKey(_summarizeNodeId)),
          matching: find.byType(NodeCardWidget),
        );
        final cardRect = tester.getRect(zoomedCardBody);
        final badgeCenter =
            tester.getCenter(find.byKey(DagNodeWidget.stateBadgeKey(_summarizeNodeId)));
        // After zoom the geometry scales, so allow a proportionally larger
        // margin, but the badge must still sit in the card body's header,
        // never detached in the slot around it.
        expect(
          badgeCenter.dx,
          inInclusiveRange(cardRect.left + 34, cardRect.right),
          reason: 'badge x anchored after zoom',
        );
        expect(
          badgeCenter.dy,
          inInclusiveRange(cardRect.top, cardRect.top + 32),
          reason: 'badge y anchored after zoom',
        );
      },
    );

    testWidgets(
      'TC-004: each node renders its configured label, not a generic '
      '"Script #N" or the raw script path as the title (AC-004)',
      (tester) async {
        await _pumpMonitor(tester);

        expect(find.text('Agent Analyze and Plan'), findsOneWidget);
        expect(find.text('Approval Gate'), findsOneWidget);
        expect(find.text('Summarize Optimization'), findsOneWidget);

        // No generic "<Type> #N" fallback label appears anywhere.
        expect(find.textContaining(RegExp(r'Script #\d')), findsNothing);
        expect(find.textContaining(RegExp(r'Agent #\d')), findsNothing);
        expect(find.textContaining(RegExp(r'Agent router #\d')), findsNothing);
      },
    );

    testWidgets(
      'bug-005: start node completion card labels its resource line by '
      'branch, not generic "Resource"',
      (tester) async {
        await _pumpMonitor(tester);

        await selectDagNode(tester, 'trigger');

        expect(
          find.byKey(PipelineMonitorScreen.nodeDetailViewKey),
          findsOneWidget,
        );
        // REQ-UI-083 DEV-002: the Configuration section (and with it the
        // kind-labelled resource row) moved onto the inspector's Overview
        // tab; a non-HITL node opens on Output.
        await openInspectorTab(tester, 'Overview');
        expect(find.textContaining('Branch: main'), findsOneWidget);
        expect(find.textContaining('Resource: main'), findsNothing);
      },
    );

    testWidgets(
      'bug-006: script node output pane renders STDOUT and STDERR as '
      'distinct styled sections, not one unstyled text dump',
      (tester) async {
        await _pumpMonitor(tester);

        await selectDagNode(tester, 'build');

        expect(
          find.byKey(PipelineMonitorScreen.scriptStdoutSectionKey),
          findsOneWidget,
        );
        expect(
          find.byKey(PipelineMonitorScreen.scriptStderrSectionKey),
          findsOneWidget,
        );
        // Section headers are distinct text nodes, not a prefix baked into
        // the output body.
        expect(find.text('STDOUT'), findsOneWidget);
        expect(find.text('STDERR'), findsOneWidget);
        expect(find.textContaining('Build succeeded'), findsOneWidget);
        expect(find.textContaining('deprecated flag'), findsOneWidget);
        // The old concatenated-blob format is gone.
        expect(find.textContaining('STDOUT:\n'), findsNothing);
        expect(find.textContaining('STDERR:\n'), findsNothing);
      },
    );

    testWidgets(
      'bug-007: completed agent node pretty-prints a structured JSON final '
      'result instead of rendering it as an unformatted single-line blob',
      (tester) async {
        await _pumpMonitor(tester);

        await selectDagNode(tester, 'plan_summary');

        // Pretty-printed with indentation, not the raw single-line blob.
        expect(find.textContaining('{\n  "mode": "default"'), findsOneWidget);
        expect(find.text(_jsonAgentOutput), findsNothing);
      },
    );
  });
}
