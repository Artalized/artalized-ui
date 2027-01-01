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

// REQ-UI-083 task-11 (AC-008): integration coverage for the run monitor
// cockpit, one group per acceptance criterion.
//
// The fixture is deliberately shaped like the real wire rather than like the
// widgets it feeds: `node_run_state_changed` carries both `node_id` and
// `short_id`, `hitl.pending` carries `short_id`, `runs.get` nests its rows
// under `run.node_runs`, and `hitl.history` replays `output_chunks` with
// `seq`. A fixture invented from what the parser happens to accept is the
// documented false-green failure mode for exactly these payload-shape ACs
// (see doc/test.md, "Real-Server Verification"), so every field name here is
// taken from server/artalized_server/api.py's own emit sites.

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
import 'helpers/minimap_robot.dart';
import 'helpers/mock_server.dart';
import 'helpers/monitor_navigation.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

const _testProject = Project(
  id: 'proj-083',
  name: 'Cockpit Project',
  workspacePath: '/tmp/cockpit',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'pipe-083',
  pipelineConfig: '.artalized/pipelines/cockpit.yaml',
  status: 'registered',
);

const _runningRun = PipelineRun(
  id: 'run-083',
  runNumber: 7,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

// Node ids are DAG short ids throughout -- the id `DagSnapshot.nodes`,
// `hitl.pending` and `PipelineMonitorController.selectNode` are all keyed by.
const _liveNodeId = 'narrate';
const _doneNodeId = 'research';
const _gateNodeId = 'reviewer-gate';
const _failedNodeId = 'deploy';
const _idleNodeId = 'announce';

PipelineOverviewApiServiceFactory _overviewFactory() {
  return () => FakePipelineOverviewApiService(
        initialPipelines: const [_testPipeline],
        initialRunning: const [
          RunningRunSummary(pipelineId: 'pipe-083', run: _runningRun),
        ],
      );
}

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

final _runsListResponse = {
  'type': 'runs_list',
  'runs': [
    {
      'id': 'run-083',
      'run_number': 7,
      'branch': 'main',
      'status': 'running',
      'started_at': '2026-01-01T00:00:00Z',
      'ended_at': null,
    },
  ],
};

final _cancelledRunsListResponse = {
  'type': 'runs_list',
  'runs': [
    {
      'id': 'run-083',
      'run_number': 7,
      'branch': 'main',
      'status': 'cancelled',
      'started_at': '2026-01-01T00:00:00Z',
      'ended_at': '2026-01-01T00:05:00Z',
    },
  ],
};

Map<String, dynamic> _dagResponse({String gateState = 'hitl_needed'}) => {
      'type': 'run_dag',
      'dag': {
        'run_id': 'run-083',
        'nodes': [
          {
            'id': _doneNodeId,
            'label': 'Research',
            'kind': 'agent',
            'state': 'completed',
          },
          {
            'id': _liveNodeId,
            'label': 'Streaming narration',
            'kind': 'agent',
            'state': 'running',
          },
          {
            'id': _gateNodeId,
            'label': 'Reviewer gate',
            'kind': 'hitl',
            'interactive': true,
            'state': gateState,
          },
          {
            'id': _failedNodeId,
            'label': 'Deploy',
            'kind': 'script',
            'state': 'failed',
          },
          {
            'id': _idleNodeId,
            'label': 'Announce',
            'kind': 'script',
            'state': 'idle',
          },
        ],
        'edges': [
          {'source': _doneNodeId, 'target': _liveNodeId},
          {'source': _liveNodeId, 'target': _gateNodeId},
          {'source': _liveNodeId, 'target': _failedNodeId},
          {'source': _failedNodeId, 'target': _idleNodeId},
        ],
      },
    };

// `runs.get`: rows nested under `run.node_runs`, keyed by `short_id` with a
// distinct storage `node_id`, exactly as the server emits them. `announce`
// is deliberately absent -- a node that never ran has no row at all, which
// is what drives Overview's "not resolved (node did not run)".
final _runResponse = {
  'type': 'run',
  'run': {
    'id': 'run-083',
    'pipeline_id': 'pipe-083',
    'status': 'running',
    'start_timestamp': '2026-01-01T00:00:00Z',
    'node_runs': [
      {
        'id': 'nr-research',
        'run_id': 'run-083',
        'node_id': 'e1000000-0000-4000-8000-000000000001',
        'short_id': _doneNodeId,
        'status': 'completed',
        'start_timestamp': '2026-01-01T00:00:01Z',
        'end_timestamp': '2026-01-01T00:00:20Z',
        'resolved_inputs': {'topic': 'release notes'},
        'output': 'Research complete.',
        'output_detail': '{"kind": "agent"}',
      },
      {
        'id': 'nr-narrate',
        'run_id': 'run-083',
        'node_id': 'e1000000-0000-4000-8000-000000000002',
        'short_id': _liveNodeId,
        'status': 'running',
        'start_timestamp': '2026-01-01T00:00:21Z',
      },
      {
        'id': 'nr-gate',
        'run_id': 'run-083',
        'node_id': 'e1000000-0000-4000-8000-000000000003',
        'short_id': _gateNodeId,
        'status': 'hitl_needed',
        'start_timestamp': '2026-01-01T00:00:30Z',
      },
      {
        'id': 'nr-deploy',
        'run_id': 'run-083',
        'node_id': 'e1000000-0000-4000-8000-000000000004',
        'short_id': _failedNodeId,
        'status': 'failed',
        'start_timestamp': '2026-01-01T00:00:40Z',
        'end_timestamp': '2026-01-01T00:00:45Z',
        'failure_reason': 'Deploy failed: exited non-zero',
      },
    ],
  },
};

// Two incidents: one for the selected failed node, one for a different node
// in the same run. AC-002 requires the tab to show only the former.
//
// Field names are the `engine_incidents` columns `_incident_row_to_dict`
// renders (server/artalized_server/run_monitor.py), not the shorter set the
// widgets happen to read: `Incident.fromJson` casts `pipeline_id`,
// `failure_reason` and `severity` non-null, so an approximated row throws
// during decode and the list silently arrives empty -- a failure that looks
// exactly like "the filter dropped everything".
final _incidentsListResponse = {
  'type': 'incidents_list',
  'incidents': [
    {
      'id': 1,
      'incident_key': 'inc-deploy',
      'run_id': 'run-083',
      'pipeline_id': 'pipe-083',
      'node_id': _failedNodeId,
      'node_type': 'script',
      'failure_signature': 'exit-1',
      'failure_reason': 'Deploy step exited non-zero',
      'output_detail': null,
      'severity': 'error',
      'resolved': false,
      'suggested_fix': null,
      'occurrence_count': 2,
      'created_at': '2026-01-01T00:00:46Z',
      'last_occurred_at': '2026-01-01T00:00:46Z',
    },
    {
      'id': 2,
      'incident_key': 'inc-other',
      'run_id': 'run-083',
      'pipeline_id': 'pipe-083',
      'node_id': _doneNodeId,
      'node_type': 'agent',
      'failure_signature': 'timeout',
      'failure_reason': 'Unrelated node incident',
      'output_detail': null,
      'severity': 'error',
      'resolved': false,
      'suggested_fix': null,
      'occurrence_count': 1,
      'created_at': '2026-01-01T00:00:47Z',
      'last_occurred_at': '2026-01-01T00:00:47Z',
    },
  ],
};

// The replay transcript for the already-completed node: `hitl.history`'s
// `output_chunks`, which is what NodeOutputStreamController seeds from.
final _researchHistoryChunks = [
  {'seq': 1, 'content': 'Reading the changelog.', 'stream': 'stdout'},
  {'seq': 2, 'content': '[thinking] Weighing two framings.', 'stream': 'stdout'},
  {'seq': 3, 'content': 'Research complete.', 'stream': 'stdout'},
];

/// A router-style WebSocket handler.
///
/// Deliberately dispatches on the request's `type` rather than reading a
/// fixed positional sequence: this suite selects nodes in different orders
/// per group, and a positional handler silently answers the wrong request
/// the moment a group deviates from the order it was written against.
Future<void> _installWsHandler(
  MockServer server, {
  Map<String, dynamic>? dag,
  List<Map<String, dynamic>>? runsListSequence,
  List<String> cancelledRunIds = const [],
  List<String> pausedRunIds = const [],
  List<String> resumedRunIds = const [],
  bool seedPendingHitl = true,
  bool streamLiveChunks = true,
}) async {
  final effectiveDag = dag ?? _dagResponse();
  server.respondToWebSocket('/', (session) async {
    var runsListCalls = 0;
    // Auth first -- every other request type is dispatched by name below.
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
            if (msg['scope'] == 'run' && seedPendingHitl) {
              // `hitl.pending` keys by `short_id`, and the timestamp is well
              // in the past so the header's wait duration is non-trivial
              // rather than rounding to "just now".
              session.sendJson({
                'type': 'hitl.pending',
                'run_id': 'run-083',
                'node_id': 'e1000000-0000-4000-8000-000000000003',
                'short_id': _gateNodeId,
                'node_run_id': 'nr-gate',
                'node_label': 'Reviewer gate',
                'timestamp': '2026-01-01T00:00:30Z',
                'turn_index': 0,
              });
            }
          case 'runs.unsubscribe':
            session.sendJson({
              'type': 'runs_unsubscribed',
              'scope': msg['scope'],
              'scope_id': msg['scope_id'],
            });
          case 'runs.list':
            final sequence = runsListSequence ?? [_runsListResponse];
            final index =
                runsListCalls < sequence.length ? runsListCalls : sequence.length - 1;
            runsListCalls++;
            session.sendJson(sequence[index]);
          case 'runs.dag':
            session.sendJson(effectiveDag);
          case 'runs.get':
            session.sendJson(_runResponse);
          case 'incidents.list':
            session.sendJson(_incidentsListResponse);
          case 'runs.cancel':
            cancelledRunIds.add(msg['run_id'] as String);
            session.sendJson({
              'type': 'runs.cancel_ok',
              'run_id': msg['run_id'],
            });
          case 'runs.pause':
            pausedRunIds.add(msg['run_id'] as String);
            session.sendJson({
              'type': 'runs.pause_ok',
              'run_id': msg['run_id'],
              'status': 'paused',
              'suspended_node_run_ids': <String>[],
            });
          case 'runs.resume':
            resumedRunIds.add(msg['run_id'] as String);
            session.sendJson({
              'type': 'runs.resume_ok',
              'run_id': msg['run_id'],
              'status': 'running',
              'resumed_node_run_ids': <String>[],
              'respawned': false,
            });
          case 'hitl.history':
            session.sendJson({
              'type': 'hitl.history',
              'run_id': 'run-083',
              'node_id': msg['node_id'],
              'node_run_id': msg['node_id'] == _doneNodeId ? 'nr-research' : null,
              'turns': <Map<String, dynamic>>[],
              'output_chunks': msg['node_id'] == _doneNodeId
                  ? _researchHistoryChunks
                  : <Map<String, dynamic>>[],
            });
            // The live chunks follow the replay request rather than the
            // subscribe, because that is the only ordering the real wire
            // also guarantees: `outputChunks` is a BROADCAST stream with no
            // replay, so a chunk emitted before the panel mounts is gone.
            // The panel requests `hitl.history` from `initState`, so
            // answering it and then streaming is the faithful "the agent is
            // still talking while you open the node" sequence -- and it
            // deliberately lands mid-replay, exercising the controller's
            // deferred-chunk queue instead of stepping around it.
            if (msg['node_id'] == _liveNodeId && streamLiveChunks) {
              // One chunk per step kind, in the engine's own marker shape.
              session.sendJson({
                'type': 'node.output_chunk',
                'run_id': 'run-083',
                'node_id': _liveNodeId,
                'seq': 1,
                'stream': 'headline',
                'content': 'Narrating',
              });
              session.sendJson({
                'type': 'node.output_chunk',
                'run_id': 'run-083',
                'node_id': _liveNodeId,
                'seq': 2,
                'stream': 'stdout',
                'content': 'Drafting the summary.',
              });
              session.sendJson({
                'type': 'node.output_chunk',
                'run_id': 'run-083',
                'node_id': _liveNodeId,
                'seq': 3,
                'stream': 'stdout',
                'content': '[thinking] The tone should stay factual.',
              });
              session.sendJson({
                'type': 'node.output_chunk',
                'run_id': 'run-083',
                'node_id': _liveNodeId,
                'seq': 4,
                'stream': 'stdout',
                'content': '[tool] write_output summary.md',
              });
            }
          case 'hitl.get':
            session.sendJson({
              'type': 'hitl.get_chunk',
              'run_id': 'run-083',
              'node_run_id': msg['node_run_id'],
              'content': 'Does the summary read well?',
              'is_final': true,
            });
          case 'hitl.respond.message':
            session.sendJson({
              'type': 'hitl.respond.message_ok',
              'run_id': 'run-083',
              'node_run_id': msg['node_run_id'],
            });
          case 'hitl.respond.accept':
            session.sendJson({
              'type': 'hitl.respond.accept_ok',
              'run_id': 'run-083',
              'node_run_id': msg['node_run_id'],
            });
          case 'chat.list_threads':
            session.sendJson({
              'type': 'chat.threads',
              'run_id': 'run-083',
              'threads': <Map<String, dynamic>>[],
            });
          case 'chat.get_thread':
            session.sendJson({
              'type': 'chat.thread',
              'run_id': 'run-083',
              'messages': <Map<String, dynamic>>[],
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
      pipelineApiService:
          FakePipelineApiService(initialPipelines: [_testPipeline]),
      pipelineLauncherApiService: FakePipelineLauncherApiService(),
      pipelineOverviewApiServiceFactory: _overviewFactory(),
    );

Future<void> _openMonitor(WidgetTester tester) async {
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openProjectInShell(tester);
  // The running/recent stacked lists were replaced by the single pipelines
  // table, so a run's monitor is reached through its row's last-run cell.
  await pumpUntil(
    tester,
    () => find
        .byKey(ProjectOverviewTab.lastRunCellKey('pipe-083'))
        .evaluate()
        .isNotEmpty,
    description: 'last-run cell for the running pipeline',
  );
  await tester.tap(find.byKey(ProjectOverviewTab.lastRunCellKey('pipe-083')));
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

/// Selects a DAG node by tapping its rendered node widget.
///
/// Fits the canvas first: the renderer lays this fixture's five-node chain out
/// taller than the cockpit's canvas viewport, so the deepest nodes sit outside
/// it and a tap on one lands on whatever is actually painted there. Fitting is
/// idempotent, and it is the same affordance a user reaches for.
Future<void> _selectNode(WidgetTester tester, String nodeId) async {
  // REQ-UI-100: at medium width the inspector is an end sheet over the
  // canvas; close it so the canvas controls and nodes are reachable again.
  final sheetClose = find.byKey(const Key('monitor-inspector-sheet-close'));
  if (sheetClose.evaluate().isNotEmpty) {
    await tester.tap(sheetClose);
    await tester.pumpAndSettle();
  }
  final fit = find.byKey(CanvasDagRenderer.fitToViewKey);
  if (fit.evaluate().isNotEmpty) {
    await tester.tap(fit);
    await tester.pumpAndSettle();
  }
  await tester.tap(find.byKey(DagNodeWidget.nodeKey(nodeId)));
  await tester.pumpAndSettle();
}

/// A row in the inspector's Overview summary.
///
/// `MonitorDetailSections.kvRow` renders each field as ONE `Text` reading
/// `'<label>: <value>'`, so a label-only `find.text` matches nothing; the
/// assertion has to be a substring one, scoped to the summary block so an
/// identically-worded string in a sibling section cannot satisfy it.
Finder _overviewRow(String text) => find.descendant(
      of: find.byKey(InspectorOverviewTab.summaryKey),
      matching: find.textContaining(text),
    );

/// Switches the inspector to [tabName] and settles.
Future<void> _openInspectorTab(WidgetTester tester, String tabName) async {
  await tester.tap(find.byKey(MonitorInspector.tabKey(tabName)));
  await tester.pumpAndSettle();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // REQ-UI-082: WorkbenchShell persists tab/geometry state through real
  // SharedPreferences, whose on-disk file outlives a `flutter test` process
  // and is shared by every file reusing a project id. Reset per test.
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-UI-083 AC-001: canvas is the default DAG view', () {
    testWidgets(
      'the monitor opens on canvas with fit-to-view and a minimap, and the '
      'toolbar toggle round-trips to the list renderer and back',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        await _installWsHandler(server);
        addTearDown(server.stop);

        await tester.pumpWidget(_app(server));
        await tester.pumpAndSettle();
        await _openMonitor(tester);

        // No flag flip anywhere in this test: canvas is what a default
        // FeatureFlags reports, which is the AC.
        expect(find.byKey(CanvasDagRenderer.canvasKey), findsOneWidget);
        expect(find.byKey(CanvasDagRenderer.fitToViewKey), findsOneWidget);
        expect(find.byKey(CanvasDagRenderer.minimapKey), findsOneWidget);
        expect(find.byKey(CanvasDagRenderer.minimapViewportKey), findsOneWidget);

        // Fit-to-view reframes without disturbing the rendered node set.
        await tester.tap(find.byKey(CanvasDagRenderer.fitToViewKey));
        await tester.pumpAndSettle();
        expect(find.byKey(DagNodeWidget.nodeKey(_liveNodeId)), findsOneWidget);

        await tester.tap(find.byKey(PipelineMonitorScreen.rendererToggleKey));
        await tester.pumpAndSettle();
        expect(find.byKey(CanvasDagRenderer.canvasKey), findsNothing);
        expect(find.byKey(DagNodeWidget.nodeKey(_liveNodeId)), findsOneWidget);

        await tester.tap(find.byKey(PipelineMonitorScreen.rendererToggleKey));
        await tester.pumpAndSettle();
        expect(find.byKey(CanvasDagRenderer.canvasKey), findsOneWidget);
        expect(find.byKey(CanvasDagRenderer.minimapKey), findsOneWidget);
      },
    );
  });

  group('REQ-UI-084 Amendment: the run monitor navigates from its minimap', () {
    // One node above a row of them: zoomed in, the canvas's top corners hold
    // no card at all.
    const wideRowIds = ['row-1', 'row-2', 'row-3', 'row-4', 'row-5'];
    final wideDag = {
      'type': 'run_dag',
      'dag': {
        'run_id': 'run-083',
        'nodes': [
          for (final id in [_doneNodeId, ...wideRowIds])
            {'id': id, 'label': id, 'kind': 'script', 'state': 'idle'},
        ],
        'edges': [
          for (final id in wideRowIds) {'source': _doneNodeId, 'target': id},
        ],
      },
    };

    Future<MinimapRobot> openZoomedIn(
      WidgetTester tester, {
      Map<String, dynamic>? dag,
      List<String> nodeIds = const [
        _doneNodeId,
        _liveNodeId,
        _gateNodeId,
        _failedNodeId,
        _idleNodeId,
      ],
    }) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      await _installWsHandler(server, dag: dag);
      addTearDown(server.stop);
      await tester.pumpWidget(_app(server));
      await tester.pumpAndSettle();
      await _openMonitor(tester);

      final canvas = find.byKey(CanvasDagRenderer.canvasKey);
      final robot = MinimapRobot(
        tester,
        pane: find.ancestor(
          of: canvas,
          matching: find.byType(InteractiveViewer),
        ),
        canvas: canvas,
        cards: [
          for (final id in nodeIds) find.byKey(DagNodeWidget.nodeKey(id)),
        ],
        minimap: find.byKey(CanvasDagRenderer.minimapKey),
        minimapViewport: find.byKey(CanvasDagRenderer.minimapViewportKey),
      );
      await robot.scrollCanvas(-60);
      expect(robot.zoom, greaterThan(1.2));
      return robot;
    }

    testWidgets('a click centres the canvas on the clicked point', (tester) async {
      final robot = await openZoomedIn(tester);
      await robot.expectClickCentresEachCard();
    });

    testWidgets('a drag pans the canvas live under the pointer', (tester) async {
      final robot = await openZoomedIn(tester);
      await robot.expectDragPansLive();
    });

    testWidgets('hovering shows a pointer cursor and says how to navigate',
        (tester) async {
      final robot = await openZoomedIn(tester);
      await robot.expectHoverOffersNavigation();
    });

    testWidgets('the graph stays in view at the deepest zoom', (tester) async {
      final robot = await openZoomedIn(
        tester,
        dag: wideDag,
        nodeIds: [_doneNodeId, ...wideRowIds],
      );
      await robot.scrollCanvas(-1000);
      expect(robot.zoom, moreOrLessEquals(2, epsilon: 0.01));
      await robot.expectGraphStaysInView();
    });
  });

  group('REQ-UI-083 AC-002: tabbed inspector', () {
    testWidgets(
      'the inspector switches tabs, Overview renders labelled rows including '
      'the explicit not-resolved placeholder, and Incidents filters to the '
      'selected node',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        await _installWsHandler(server);
        addTearDown(server.stop);

        await tester.pumpWidget(_app(server));
        await tester.pumpAndSettle();
        await _openMonitor(tester);

        // REQ-UI-100: fit-to-view now keeps titles legible, so at this
        // test's medium width a node can sit beyond the canvas viewport
        // (pannable); the inspector is the subject here, so select from the
        // list renderer where every row is reachable.
        await useListRenderer(tester);

        // A node that ran: Overview lists its resolved input key rather than
        // the placeholder.
        await _selectNode(tester, _doneNodeId);
        for (final tabName in MonitorInspector.tabNames) {
          expect(
            find.byKey(MonitorInspector.tabKey(tabName)),
            findsOneWidget,
            reason: 'inspector tab "$tabName" must be present',
          );
        }
        await _openInspectorTab(tester, 'Overview');
        expect(find.byKey(InspectorOverviewTab.summaryKey), findsOneWidget);
        expect(_overviewRow('Type: '), findsOneWidget);
        expect(_overviewRow('Contract: '), findsOneWidget);
        expect(_overviewRow('Resolved inputs: topic'), findsOneWidget);
        // An omitted field renders its explicit placeholder, not a blank.
        expect(_overviewRow('not declared'), findsWidgets);

        // A node that never started: the placeholder the AC names verbatim.
        await _selectNode(tester, _idleNodeId);
        await _openInspectorTab(tester, 'Overview');
        expect(
          _overviewRow('Resolved inputs: not resolved (node did not run)'),
          findsOneWidget,
        );

        // Incidents are scoped to the selected node, not merely to the run:
        // both fixture incidents belong to run-083, only one to this node.
        // Asserted by per-incident key rather than by text, because the row
        // renders severity/count/state chrome -- the failure reason itself is
        // not one of its `Text`s, so a text assertion would only ever pass by
        // matching some other surface.
        await _selectNode(tester, _failedNodeId);
        await _openInspectorTab(tester, 'Incidents');
        await pumpUntil(
          tester,
          () => find
              .byKey(PipelineMonitorScreen.incidentOccurrenceKey(1))
              .evaluate()
              .isNotEmpty,
          description: 'this node\'s incident row',
        );
        expect(
          find.byKey(PipelineMonitorScreen.incidentOccurrenceKey(2)),
          findsNothing,
          reason: 'the other node\'s incident belongs to the same run and must '
              'still be filtered out',
        );
      },
    );
  });

  // REQ-UI-096 AC1/AC2 supersede REQ-UI-083 AC-003/AC-004's bottom-panel
  // Output stream and its inline reply: the inspector Thread tab is the one
  // reply composer, reached from the banner's Answer action.
  group('REQ-UI-083 AC-004 / REQ-UI-096 AC2: waiting-for-you and Answer', () {
    testWidgets(
      'the run header shows the waiting banner with a wait duration, Answer '
      'lands on the inspector composer, and a reply round-trips with the '
      'bottom panel collapsed',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        await _installWsHandler(server, streamLiveChunks: false);
        addTearDown(server.stop);

        await tester.pumpWidget(_app(server));
        await tester.pumpAndSettle();
        await _openMonitor(tester);

        await pumpUntil(
          tester,
          () => find.byKey(MonitorRunHeader.waitingForYouKey).evaluate().isNotEmpty,
          description: 'waiting-for-you banner',
          timeout: const Duration(seconds: 10),
        );
        expect(find.byKey(MonitorRunHeader.waitDurationKey), findsOneWidget);

        // The bottom panel stays collapsed throughout: answering must never
        // require opening it.
        expect(find.byKey(WorkbenchBottomPanel.headerKey), findsNothing);

        await tester.tap(find.byKey(MonitorRunHeader.answerButtonKey));
        await tester.pumpAndSettle();
        await pumpUntil(
          tester,
          () => find.byKey(NodeThreadView.inputFieldKey).evaluate().isNotEmpty,
          description: 'inspector reply composer',
          timeout: const Duration(seconds: 10),
        );
        expect(find.byKey(NodeThreadView.inputFieldKey), findsOneWidget);
        final editable = tester.widget<EditableText>(
          find.descendant(
            of: find.byKey(NodeThreadView.inputFieldKey),
            matching: find.byType(EditableText),
          ),
        );
        expect(editable.focusNode.hasFocus, isTrue);

        await tester.enterText(
          find.byKey(NodeThreadView.inputFieldKey),
          'Yes, ship it.',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(NodeThreadView.sendButtonKey));
        await tester.pumpAndSettle();

        // A completed round trip surfaces no error -- the inline error line
        // is what a failed send renders instead.
        expect(find.byKey(NodeThreadView.sendErrorKey), findsNothing);
        expect(find.byKey(WorkbenchBottomPanel.headerKey), findsNothing);
      },
    );
  });

  group('REQ-UI-083 AC-005: run controls', () {
    testWidgets(
      'Stop is enabled for an active run and records a cancel; Pause is '
      'enabled and named (REQ-SERVER-037)',
      (tester) async {
        final cancelled = <String>[];
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        await _installWsHandler(
          server,
          cancelledRunIds: cancelled,
          streamLiveChunks: false,
        );
        addTearDown(server.stop);

        await tester.pumpWidget(_app(server));
        await tester.pumpAndSettle();
        await _openMonitor(tester);

        // REQ-UI-100 AC-003: while the run is active only its valid actions
        // (Pause, Stop) render -- no Run/Restart.
        expect(find.byKey(MonitorRunControls.restartKey), findsNothing);
        expect(find.byKey(MonitorRunControls.runKey), findsNothing);

        final pauseButton = tester.widget<TextButton>(
          find.descendant(
            of: find.byKey(MonitorRunControls.pauseKey),
            matching: find.byType(TextButton),
          ),
        );
        expect(pauseButton.onPressed, isNotNull);

        await tester.tap(find.byKey(MonitorRunControls.stopKey));
        await tester.pumpAndSettle();
        // Stop is destructive, so it confirms first.
        expect(find.text('Stop this run?'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Stop'));
        await tester.pumpAndSettle();

        expect(cancelled, ['run-083']);
      },
    );

    testWidgets(
      'Pause sends runs.pause for the selected run (REQ-SERVER-037)',
      (tester) async {
        final paused = <String>[];
        final resumed = <String>[];
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        await _installWsHandler(
          server,
          pausedRunIds: paused,
          resumedRunIds: resumed,
          streamLiveChunks: false,
        );
        addTearDown(server.stop);

        await tester.pumpWidget(_app(server));
        await tester.pumpAndSettle();
        await _openMonitor(tester);

        await tester.tap(find.byKey(MonitorRunControls.pauseKey));
        await tester.pumpAndSettle();

        expect(paused, ['run-083']);
      },
    );

    testWidgets(
      'with no active run, Stop is not offered and Restart is enabled',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        await _installWsHandler(
          server,
          runsListSequence: [_cancelledRunsListResponse],
          seedPendingHitl: false,
          streamLiveChunks: false,
        );
        addTearDown(server.stop);

        await tester.pumpWidget(_app(server));
        await tester.pumpAndSettle();
        await _openMonitor(tester);

        expect(find.byKey(MonitorRunControls.stopKey), findsNothing);

        final restart = tester.widget<TextButton>(
          find.descendant(
            of: find.byKey(MonitorRunControls.restartKey),
            matching: find.byType(TextButton),
          ),
        );
        expect(restart.onPressed, isNotNull);
      },
    );
  });

  // REQ-UI-129 supersedes REQ-UI-083 AC-006's docked thread panel: the run's
  // thread list is the bottom panel's All threads pane, covered by
  // `req_ui_129_test.dart`.
}
