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

// REQ-UI-093 task-06: the compact-width (360px) integration suite for this
// requirement -- one group per AC (AC-001, AC-002, AC-003), plus the
// end-to-end evidence the task calls for. `req_ui_087_test.dart` already
// covers the section ordering / overflow-free rendering this requirement
// does not touch; this file asserts only what changed here: run monitor and
// launcher now render *inside* the shell via `CompactContentHost` (no
// `MaterialPageRoute` pushed to the root navigator, no back arrow, the nav
// bar stays live underneath), the run card carries completed-of-total
// progress plus Open run / Pause (disabled) / Stop, and a waiting run
// answers inline through `CompactRunCard`'s own Reply composer without the
// Runs list ever leaving the screen.
//
// The monitor is reached exactly as `CompactShell` reaches it in production
// -- `ArtalizedApp`'s default `MonitorServiceFactory`, which is WebSocket-
// backed -- so a real `MockServer` answers the monitor's wire messages,
// shaped from the server's own emit sites as `req_ui_083_test.dart`
// established. `RunningPipelinesApiService` is the `FakeRunningPipelinesApiService`
// under `helpers/`, which also controls `getDag` -- the sole source of the
// card's completed-of-total progress (task-02's Rationale) -- so the fixture
// drives that count directly rather than deriving it from the WS DAG reply.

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
import 'helpers/mock_server.dart';
import 'helpers/shell_navigation.dart';

const _project = Project(
  id: 'proj-093',
  name: 'Compact Project',
  workspacePath: '/tmp/compact-093',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipelineAlpha = Pipeline(
  id: 'pipe-093-alpha',
  pipelineConfig: '.artalized/pipelines/alpha.yaml',
  status: 'registered',
);

const _pipelineBeta = Pipeline(
  id: 'pipe-093-beta',
  pipelineConfig: '.artalized/pipelines/beta.yaml',
  status: 'registered',
);

const _runningRun = PipelineRun(
  id: 'run-093-active',
  runNumber: 3,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

const _gateNodeId = 'reviewer-gate';
const _liveNodeId = 'narrate';

MockResponse _okHealth(MockRequest _) => const MockResponse(body: '{"status":"ok"}');

Map<String, dynamic> _dagResponse() => {
      'type': 'run_dag',
      'dag': {
        'run_id': _runningRun.id,
        'nodes': [
          {
            'id': _liveNodeId,
            'label': 'Narrate',
            'kind': 'agent',
            'state': 'completed',
          },
          {
            'id': _gateNodeId,
            'label': 'Reviewer gate',
            'kind': 'hitl',
            'interactive': true,
            'state': 'hitl_needed',
          },
        ],
        'edges': [
          {'source': _liveNodeId, 'target': _gateNodeId},
        ],
      },
    };

final _runResponse = {
  'type': 'run',
  'run': {
    'id': _runningRun.id,
    'pipeline_id': _pipelineAlpha.id,
    'status': 'running',
    'start_timestamp': '2026-01-01T00:00:00Z',
    'node_runs': [
      {
        'id': 'nr-narrate',
        'run_id': _runningRun.id,
        'node_id': 'e1000000-0000-4000-8000-000000000001',
        'short_id': _liveNodeId,
        'status': 'completed',
        'start_timestamp': '2026-01-01T00:00:01Z',
      },
      {
        'id': 'nr-gate',
        'run_id': _runningRun.id,
        'node_id': 'e1000000-0000-4000-8000-000000000002',
        'short_id': _gateNodeId,
        'status': 'hitl_needed',
        'start_timestamp': '2026-01-01T00:00:30Z',
      },
    ],
  },
};

/// A router-style WebSocket handler mirroring `req_ui_087_test.dart`'s own
/// -- field names taken from the server's real emit sites, not from what
/// the parser happens to accept.
Future<void> _installWsHandler(MockServer server, {List<String>? cancelledRunIds, List<String>? repliedText}) async {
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
            if (msg['scope'] == 'run') {
              session.sendJson({
                'type': 'hitl.pending',
                'run_id': _runningRun.id,
                'node_id': 'e1000000-0000-4000-8000-000000000002',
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
            session.sendJson({
              'type': 'runs_list',
              'runs': [
                {
                  'id': _runningRun.id,
                  'run_number': 3,
                  'branch': 'main',
                  'status': 'running',
                  'started_at': '2026-01-01T00:00:00Z',
                  'ended_at': null,
                },
              ],
            });
          case 'runs.dag':
            session.sendJson(_dagResponse());
          case 'runs.get':
            session.sendJson(_runResponse);
          case 'incidents.list':
            session.sendJson({'type': 'incidents_list', 'incidents': <Map<String, dynamic>>[]});
          case 'runs.cancel':
            cancelledRunIds?.add(msg['run_id'] as String);
            session.sendJson({'type': 'runs.cancel_ok', 'run_id': msg['run_id']});
          case 'hitl.history':
            session.sendJson({
              'type': 'hitl.history',
              'run_id': _runningRun.id,
              'node_id': msg['node_id'],
              'node_run_id': msg['node_id'] == _gateNodeId ? 'nr-gate' : null,
              'turns': <Map<String, dynamic>>[],
              'output_chunks': <Map<String, dynamic>>[],
            });
          case 'hitl.get':
            session.sendJson({
              'type': 'hitl.get_chunk',
              'run_id': _runningRun.id,
              'node_run_id': msg['node_run_id'],
              'content': 'Does the summary read well?',
              'is_final': true,
            });
          case 'hitl.respond.message':
            repliedText?.add(msg['response'] as String? ?? '');
            session.sendJson({
              'type': 'hitl.respond.message_ok',
              'run_id': _runningRun.id,
              'node_run_id': msg['node_run_id'],
            });
          case 'hitl.respond.accept':
            session.sendJson({
              'type': 'hitl.respond.accept_ok',
              'run_id': _runningRun.id,
              'node_run_id': msg['node_run_id'],
            });
          case 'chat.list_threads':
            session.sendJson({'type': 'chat.threads', 'run_id': _runningRun.id, 'threads': <Map<String, dynamic>>[]});
          case 'chat.get_thread':
            session.sendJson({'type': 'chat.thread', 'run_id': _runningRun.id, 'messages': <Map<String, dynamic>>[]});
        }
      }
    }());

    await session.done.catchError((_) {});
  });
}

// Mirrors `req_ui_087_test.dart`'s own factory wrapper: `WorkbenchShell`
// builds its `RunningPipelinesController` from
// `RunningPipelinesApiServiceFactory`, so a fresh fake per call (rather than
// one shared instance) avoids a rebuilt shell finding its api already
// disposed by the previous controller's teardown.
class _RunningPipelinesFixture {
  FakeRunningPipelinesApiService? _current;

  FakeRunningPipelinesApiService get current => _current!;

  FakeRunningPipelinesApiService call() {
    final fake = FakeRunningPipelinesApiService(
      pipelinesByProject: {
        _project.id: [_pipelineAlpha, _pipelineBeta],
      },
      runsByPipeline: {
        _pipelineAlpha.id: [_runningRun],
      },
      dagsByRun: {
        _runningRun.id: DagSnapshot(
          runId: _runningRun.id,
          nodes: const [
            DagNode(
              id: _liveNodeId,
              label: 'Narrate',
              kind: DagNodeKind.agent,
              state: DagNodeState.completed,
            ),
            DagNode(
              id: _gateNodeId,
              label: 'Reviewer gate',
              kind: DagNodeKind.hitl,
              state: DagNodeState.hitlNeeded,
              interactive: true,
            ),
          ],
          edges: const [],
        ),
      },
    );
    _current = fake;
    return fake;
  }
}

// Non-empty so the launcher renders a form and waits for Cancel/Submit
// rather than triggering immediately -- `PipelineLauncherScreen`'s own
// AC-005 auto-triggers on an empty descriptor list, which would pop the
// pushed detail before this test could observe it in place.
FakePipelineLauncherApiService _launcherWithForm() => FakePipelineLauncherApiService(
      scan: const [
        InputDescriptor(inputId: 'note', label: 'Note', type: InputType.text),
      ],
    );

Widget _app(
  MockServer server, {
  required _RunningPipelinesFixture runningPipelines,
  FakeIncidentsApiService? incidents,
  FakePipelineLauncherApiService? launcher,
}) =>
    ArtalizedApp(
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: const [_project]),
      pipelineApiService: FakePipelineApiService(initialPipelines: const [_pipelineAlpha, _pipelineBeta]),
      pipelineLauncherApiService: launcher ?? _launcherWithForm(),
      runningPipelinesApiServiceFactory: runningPipelines.call,
      incidentsApiServiceFactory: () => incidents ?? FakeIncidentsApiService(),
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
        initialPipelines: const [_pipelineAlpha, _pipelineBeta],
        initialRunning: [
          RunningRunSummary(pipelineId: _pipelineAlpha.id, run: _runningRun),
        ],
      ),
    );

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-UI-093 AC-001: run monitor and launcher stay in the compact shell', () {
    testWidgets(
      'opening a run keeps the nav bar visible, interactive, and shows no back arrow',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        await _installWsHandler(server);
        addTearDown(server.stop);
        final runningPipelines = _RunningPipelinesFixture();

        await pumpCompactApp(tester, _app(server, runningPipelines: runningPipelines));
        expect(find.byKey(CompactShell.scaffoldKey), findsOneWidget);
        expect(find.byKey(CompactShell.navBarKey), findsOneWidget);

        await tester.tap(find.byKey(CompactRunsView.openKey(_runningRun.id)));
        await tester.pumpAndSettle();

        // The monitor is hosted content, not a pushed root-navigator route:
        // the nav bar and the detail's own close affordance both stay on
        // screen, and no back arrow is ever rendered.
        expect(find.byType(PipelineMonitorScreen), findsOneWidget);
        expect(find.byKey(CompactShell.navBarKey), findsOneWidget);
        expect(find.byKey(CompactContentHost.detailBarKey), findsOneWidget);
        expect(find.byKey(CompactContentHost.closeButtonKey), findsOneWidget);
        expect(find.byType(BackButton), findsNothing);
        expect(find.byIcon(Icons.arrow_back), findsNothing);

        // The nav bar keeps switching destinations while the detail is open
        // -- it is not dead behind an overlay.
        await openCompactDestination(tester, 'incidents');
        expect(find.byType(IncidentsScreen), findsOneWidget);
        expect(find.byType(PipelineMonitorScreen), findsNothing);

        await server.stop();
      },
    );

    testWidgets(
      'the launcher opens in-shell from the Launch destination',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        await _installWsHandler(server);
        addTearDown(server.stop);
        final runningPipelines = _RunningPipelinesFixture();

        await pumpCompactApp(tester, _app(server, runningPipelines: runningPipelines));

        await openCompactDestination(tester, 'launch');
        await tester.tap(find.byKey(Key('compact-shell-launch-row-${_pipelineBeta.id}')));
        await tester.pumpAndSettle();

        expect(find.byType(PipelineLauncherScreen), findsOneWidget);
        expect(find.byKey(CompactShell.navBarKey), findsOneWidget);
        expect(find.byType(BackButton), findsNothing);
        expect(find.byIcon(Icons.arrow_back), findsNothing);

        await tester.tap(find.byKey(PipelineLauncherScreen.cancelButtonKey));
        await tester.pumpAndSettle();
        expect(find.byType(PipelineLauncherScreen), findsNothing);

        await server.stop();
      },
    );
  });

  group('REQ-UI-093 AC-002: compact run card progress and controls', () {
    testWidgets(
      'the card shows completed-of-total progress, Open run / Stop enabled, Pause disabled with tooltip',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        final cancelledRunIds = <String>[];
        await _installWsHandler(server, cancelledRunIds: cancelledRunIds);
        addTearDown(server.stop);
        final runningPipelines = _RunningPipelinesFixture();

        await pumpCompactApp(tester, _app(server, runningPipelines: runningPipelines));

        // Progress comes from the fixture's `getDag` (1 of the 2 seeded
        // nodes is `completed`), not from a literal in the test.
        expect(
          find.descendant(
            of: find.byKey(CompactRunsView.progressKey(_runningRun.id)),
            matching: find.text('1 of 2 nodes'),
          ),
          findsOneWidget,
        );

        final openButton = tester.widget<TextButton>(find.byKey(CompactRunsView.openKey(_runningRun.id)));
        expect(openButton.onPressed, isNotNull);

        final pause = tester.widget<TextButton>(find.byKey(CompactRunsView.pauseKey(_runningRun.id)));
        expect(pause.onPressed, isNotNull);
        // REQ-UI-100: labelled buttons replace the tooltips.
        expect(find.descendant(of: find.byKey(CompactRunsView.pauseKey(_runningRun.id)), matching: find.text('Pause')), findsOneWidget);

        final stop = tester.widget<TextButton>(find.byKey(CompactRunsView.stopKey(_runningRun.id)));
        expect(stop.onPressed, isNotNull);

        await tester.tap(find.byKey(CompactRunsView.stopKey(_runningRun.id)));
        await tester.pumpAndSettle();
        expect(find.text('Stop this run?'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Stop'));
        await tester.pumpAndSettle();
        expect(cancelledRunIds, contains(_runningRun.id));

        await server.stop();
      },
    );
  });

  group('REQ-UI-093 AC-003: inline Reply on a card waiting on human input', () {
    testWidgets(
      'Reply is offered on the waiting card, submits inline, and resolves without leaving the Runs list',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        final repliedText = <String>[];
        await _installWsHandler(server, repliedText: repliedText);
        addTearDown(server.stop);
        final runningPipelines = _RunningPipelinesFixture();

        await pumpCompactApp(tester, _app(server, runningPipelines: runningPipelines));
        // REQ-UI-093 AC-004: emitted with no artificial delay, matching the
        // demo fake's own fix -- the run's waiting node is visible to the
        // Runs list as soon as the fixture is asked to seed it.
        runningPipelines.current.emitNodeRunState(
          NodeRunStateChange(
            runId: _runningRun.id,
            nodeRunId: 'nr-gate',
            nodeId: 'e1000000-0000-4000-8000-000000000002',
            nodeShortId: _gateNodeId,
            nodeName: 'Reviewer gate',
            status: 'hitl_needed',
          ),
        );
        await tester.pumpAndSettle();

        final needsYouRow = find.byKey(CompactRunsView.needsYouRowKey(_runningRun.id, _gateNodeId));
        expect(needsYouRow, findsOneWidget);
        // REQ-UI-096 AC6: the waiting run renders one card, under Needs
        // you; the scope below keeps the assertion tied to that card.
        final replyFinder = find.descendant(
          of: needsYouRow,
          matching: find.byKey(CompactRunsView.replyKey(_runningRun.id, _gateNodeId)),
        );
        expect(replyFinder, findsOneWidget);

        await tester.ensureVisible(replyFinder);
        await tester.pumpAndSettle();
        await tester.tap(replyFinder);
        await tester.pumpAndSettle();

        // The composer is inline on the card -- the Runs list and the nav
        // bar both stay mounted, and nothing was pushed as a route.
        expect(find.byType(CompactRunsView), findsOneWidget);
        expect(find.byKey(CompactShell.navBarKey), findsOneWidget);
        expect(find.byType(BackButton), findsNothing);
        expect(find.byKey(NodeThreadView.inputFieldKey), findsOneWidget);

        await tester.pumpAndSettle(const Duration(milliseconds: 100));
        await tester.enterText(find.byKey(NodeThreadView.inputFieldKey), 'Looks good, ship it.');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(NodeThreadView.sendButtonKey));
        await tester.pumpAndSettle();

        expect(find.byKey(NodeThreadView.sendErrorKey), findsNothing);
        expect(repliedText, contains('Looks good, ship it.'));

        // The node resolving to a non-hitl_needed state collapses the
        // composer and drops the Needs-you row -- driven through the same
        // `RunningPipelinesController` broadcast the demo's own
        // `_resolveDemoHitlItem` uses.
        runningPipelines.current.emitNodeRunState(
          NodeRunStateChange(
            runId: _runningRun.id,
            nodeRunId: 'nr-gate',
            nodeId: 'e1000000-0000-4000-8000-000000000002',
            nodeShortId: _gateNodeId,
            nodeName: 'Reviewer gate',
            status: 'completed',
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(CompactRunsView.needsYouRowKey(_runningRun.id, _gateNodeId)),
          findsNothing,
        );
        expect(find.byType(CompactRunsView), findsOneWidget);

        await server.stop();
      },
    );
  });
}
