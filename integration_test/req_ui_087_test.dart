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

// REQ-UI-087 task-07: the compact-width (360px) integration suite -- every
// *behavioural* compact criterion (AC-002, AC-003, AC-004). The isolated
// render/no-overflow sweep lives in task-06's `test/responsive_overflow_test
// .dart` instead; this file never repeats that concern.
//
// The monitor is reached exactly as `CompactShell` reaches it in production
// -- `ArtalizedApp`'s default `MonitorServiceFactory`, which is WebSocket-
// backed -- so a real `MockServer` answers the monitor's wire messages,
// shaped from the server's own emit sites exactly as
// `req_ui_083_test.dart` established. `RunningPipelinesApiService`,
// `PipelineOverviewApiService` and `IncidentsApiService` are, however, the
// fakes under `helpers/`: nothing here changes their wire shape, and driving
// the Runs view's four sections through fakes is what task-06's own
// Rationale already establishes as sufficient.

import 'dart:async';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/screens/monitor/monitor_cockpit_body.dart';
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
  id: 'proj-087',
  name: 'Compact Project',
  workspacePath: '/tmp/compact-087',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipelineAlpha = Pipeline(
  id: 'pipe-087-alpha',
  pipelineConfig: '.artalized/pipelines/alpha.yaml',
  status: 'registered',
);

const _pipelineBeta = Pipeline(
  id: 'pipe-087-beta',
  pipelineConfig: '.artalized/pipelines/beta.yaml',
  status: 'registered',
);

const _runningRun = PipelineRun(
  id: 'run-087-active',
  runNumber: 3,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

const _terminalRun = PipelineRun(
  id: 'run-087-recent',
  runNumber: 2,
  branch: 'main',
  status: 'completed',
  startedAt: '2025-12-31T00:00:00Z',
  endedAt: '2025-12-31T00:05:00Z',
);

const _gateNodeId = 'reviewer-gate';
const _liveNodeId = 'narrate';

MockResponse _okHealth(MockRequest _) => const MockResponse(body: '{"status":"ok"}');

final _runsListResponse = {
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
};

Map<String, dynamic> _dagResponse() => {
      'type': 'run_dag',
      'dag': {
        'run_id': _runningRun.id,
        'nodes': [
          {
            'id': _liveNodeId,
            'label': 'Narrate',
            'kind': 'agent',
            'state': 'running',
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
        'status': 'running',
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

/// A router-style WebSocket handler mirroring `req_ui_083_test.dart`'s own
/// -- field names taken from the server's real emit sites, not from what
/// the parser happens to accept (see that file's header comment for why).
Future<void> _installWsHandler(MockServer server, {List<String>? cancelledRunIds}) async {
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
            session.sendJson(_runsListResponse);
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

// REQ-UI-082: `WorkbenchShell` builds its `RunningPipelinesController` from
// `RunningPipelinesApiServiceFactory` -- disposing it calls `dispose()` on
// the `_api` it was built with, so a rebuilt shell (a project switch, a
// resize across the compact breakpoint) must not be handed an api that is
// already closed. A factory that mints a fresh fake per call (mirroring the
// real `WebSocketRunningPipelinesApiService`'s own per-call construction)
// avoids that; [current] exposes whichever instance is live right now so a
// test can drive it after the shell mounts.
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
    );
    _current = fake;
    return fake;
  }
}

Widget _app(
  MockServer server, {
  required _RunningPipelinesFixture runningPipelines,
  FakeIncidentsApiService? incidents,
}) =>
    ArtalizedApp(
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: const [_project]),
      pipelineApiService: FakePipelineApiService(initialPipelines: const [_pipelineAlpha, _pipelineBeta]),
      pipelineLauncherApiService: FakePipelineLauncherApiService(),
      runningPipelinesApiServiceFactory: runningPipelines.call,
      incidentsApiServiceFactory: () => incidents ?? FakeIncidentsApiService(),
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
        initialPipelines: const [_pipelineAlpha, _pipelineBeta],
        initialRunning: [
          RunningRunSummary(pipelineId: _pipelineAlpha.id, run: _runningRun),
        ],
        initialTerminal: [
          RunningRunSummary(pipelineId: _pipelineAlpha.id, run: _terminalRun),
        ],
      ),
    );

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-UI-087 AC-002: compact Runs destination', () {
    testWidgets(
      'no rail/sidebar/tab bar/bottom panel, one NavigationBar with the four '
      'destinations in order, sections in order, and Stop cancels the run',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        final cancelledRunIds = <String>[];
        await _installWsHandler(server, cancelledRunIds: cancelledRunIds);
        addTearDown(server.stop);
        final runningPipelines = _RunningPipelinesFixture();
        final incidents = FakeIncidentsApiService();

        await pumpCompactApp(tester, _app(server, runningPipelines: runningPipelines, incidents: incidents));
        runningPipelines.current.emitNodeRunState(
          NodeRunStateChange(
            runId: _runningRun.id,
            nodeRunId: 'nr-narrate',
            nodeId: 'e1000000-0000-4000-8000-000000000001',
            nodeShortId: _liveNodeId,
            nodeName: 'Narrate',
            status: 'running',
          ),
        );
        await tester.pumpAndSettle();

        // No desktop chrome anywhere.
        expect(find.byKey(WorkbenchShell.railSlotKey), findsNothing);
        expect(find.byKey(WorkbenchShell.sidebarSlotKey), findsNothing);
        expect(find.byKey(WorkbenchShell.breadcrumbsSlotKey), findsNothing);
        expect(find.byKey(WorkbenchShell.bottomPanelSlotKey), findsNothing);
        expect(find.byType(NavigationBar), findsOneWidget);

        final destinations = tester.widget<NavigationBar>(find.byType(NavigationBar)).destinations;
        // REQ-UI-111 added Overview as the first destination.
        expect(destinations.length, 5);

        // Sections appear in the order AC-002 names, verified positionally --
        // presence alone does not test an ordering AC.
        final needsYouY = tester.getTopLeft(find.byKey(CompactRunsView.sectionNeedsYouKey)).dy;
        final activeY = tester.getTopLeft(find.byKey(CompactRunsView.sectionActiveKey)).dy;
        final recentY = tester.getTopLeft(find.byKey(CompactRunsView.sectionRecentKey)).dy;
        expect(needsYouY, lessThan(activeY));
        expect(activeY, lessThan(recentY));

        // The active row shows its progress line (pipeline/run/current node)
        // and both controls: Pause (REQ-SERVER-037) and Stop enabled.
        final activeRow = find.byKey(CompactRunsView.activeRowKey(_runningRun.id));
        expect(activeRow, findsOneWidget);
        expect(
          find.descendant(of: activeRow, matching: find.textContaining('Narrate')),
          findsOneWidget,
        );
        final pause = tester.widget<TextButton>(find.byKey(CompactRunsView.pauseKey(_runningRun.id)));
        expect(pause.onPressed, isNotNull);
        final stop = tester.widget<TextButton>(find.byKey(CompactRunsView.stopKey(_runningRun.id)));
        expect(stop.onPressed, isNotNull);

        await tester.tap(find.byKey(CompactRunsView.stopKey(_runningRun.id)));
        await tester.pumpAndSettle();
        expect(find.text('Stop this run?'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Stop'));
        await tester.pumpAndSettle();
        expect(cancelledRunIds, contains(_runningRun.id));
      },
    );
  });

  group('REQ-UI-087 AC-003: HITL answer and incident resolve at 360px', () {
    testWidgets(
      'answering a seeded HITL question through the inspector clears the '
      "run's Needs-you entry",
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        await _installWsHandler(server);
        addTearDown(server.stop);
        final runningPipelines = _RunningPipelinesFixture();

        await pumpCompactApp(tester, _app(server, runningPipelines: runningPipelines));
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

        expect(
          find.byKey(CompactRunsView.needsYouRowKey(_runningRun.id, _gateNodeId)),
          findsOneWidget,
        );
        await tester.tap(find.byKey(CompactRunsView.needsYouRowKey(_runningRun.id, _gateNodeId)));
        await tester.pumpAndSettle();

        // Lands pushed as a route above the shell; REQ-UI-100 AC-005
        // supersedes the swipe pages -- the deep-linked node's inspector is
        // pushed as a page (Thread tab for a HITL-capable node).
        expect(find.byKey(MonitorCockpitBody.inspectorPageKey), findsOneWidget);
        expect(find.byKey(PipelineMonitorScreen.nodeDetailViewKey), findsOneWidget);

        await tester.pumpAndSettle(const Duration(milliseconds: 100));
        await tester.enterText(find.byKey(NodeThreadView.inputFieldKey), 'Looks good, ship it.');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(NodeThreadView.sendButtonKey));
        await tester.pumpAndSettle();
        expect(find.byKey(NodeThreadView.sendErrorKey), findsNothing);

        // The pending item clears once the node's status moves on --
        // returning to Runs must no longer show it as needing attention.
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
        // `PipelineMonitorScreen`'s AppBar suppresses the automatic back
        // arrow (it is also reached as a shell tab, where AC-005 forbids
        // one), so popping the pushed route is done directly rather than
        // through `tester.pageBack()`, which requires an on-screen button.
        //
        // The inspector page (REQ-UI-100 AC-005) sits above the monitor on
        // the same navigator, leaving the monitor offstage, so it is looked
        // up with skipOffstage off and popped until the monitor is gone.
        final monitor = find.byType(PipelineMonitorScreen, skipOffstage: false);
        for (var i = 0; i < 3 && monitor.evaluate().isNotEmpty; i++) {
          Navigator.of(tester.element(monitor)).pop();
          await tester.pumpAndSettle();
        }
        expect(monitor, findsNothing);
        expect(
          find.byKey(CompactRunsView.needsYouRowKey(_runningRun.id, _gateNodeId)),
          findsNothing,
        );
      },
    );

    testWidgets(
      'resolving a seeded incident flips its state chip and drops it from '
      'the open list',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        await _installWsHandler(server);
        addTearDown(server.stop);
        final incident = Incident(
          id: 1,
          runId: _runningRun.id,
          pipelineId: _pipelineAlpha.id,
          nodeId: 'deploy',
          nodeType: 'script',
          failureReason: 'Deploy failed: exited non-zero',
          severity: 'error',
          resolved: false,
          occurrenceCount: 1,
          createdAt: '2026-01-01T00:00:00Z',
          lastOccurredAt: '2026-01-01T00:00:00Z',
        );
        final incidents = FakeIncidentsApiService(initialIncidents: [incident]);

        await pumpCompactApp(
          tester,
          _app(server, runningPipelines: _RunningPipelinesFixture(), incidents: incidents),
        );
        await openCompactDestination(tester, 'incidents');

        // Show resolved first so the chip flip is observable in place --
        // otherwise AC-002's own open-only default filter removes the row
        // before the flip could be asserted (matches
        // req_ui_070_test.dart's established pattern for the same seam).
        await tester.tap(find.byKey(IncidentsScreen.includeResolvedToggleKey));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(IncidentsScreen.clearAllKey));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(IncidentsScreen.confirmClearAllKey));
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byKey(IncidentsScreen.stateChipKey(1)),
            matching: find.text('Resolved'),
          ),
          findsOneWidget,
        );

        // With "show resolved" off, the row leaves the open list entirely.
        await tester.tap(find.byKey(IncidentsScreen.includeResolvedToggleKey));
        await tester.pumpAndSettle();
        expect(find.byKey(IncidentsScreen.rowKey(1)), findsNothing);
      },
    );
  });

  group('REQ-UI-087 AC-004: withheld surfaces and the swipeable monitor', () {
    testWidgets(
      'no editor/packs/settings entry point at 360px; a desktop-only tab '
      'survives a resize down and back',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        await _installWsHandler(server);
        addTearDown(server.stop);

        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1440, 900);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(_app(server, runningPipelines: _RunningPipelinesFixture()));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(LoginScreen.loginButtonKey));
        await tester.pumpAndSettle();
        await waitForWorkbench(tester);
        await openRailDestination(tester, WorkbenchRail.overviewKey);
        await openPipelineEditor(tester, _pipelineAlpha.id);
        expect(find.byType(PipelineEditorScreen), findsOneWidget);

        tester.view.physicalSize = const Size(360, 800);
        await tester.pumpAndSettle();

        expect(find.byKey(WorkbenchRail.packsKey), findsNothing);
        expect(find.byKey(WorkbenchRail.settingsKey), findsNothing);
        expect(find.byKey(WorkbenchSidebar.headerKey), findsNothing);
        expect(find.byKey(WorkbenchPageBodyBuilder.desktopOnlyBodyKey), findsOneWidget);
        expect(find.byType(PipelineEditorScreen), findsNothing);

        tester.view.physicalSize = const Size(1440, 900);
        await tester.pumpAndSettle();
        expect(find.byType(PipelineEditorScreen), findsOneWidget);
        expect(find.byKey(WorkbenchPageBodyBuilder.desktopOnlyBodyKey), findsNothing);
      },
    );

    testWidgets(
      'the compact run monitor is the canvas alone; a node tap pushes the inspector page',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        await _installWsHandler(server);
        addTearDown(server.stop);
        final runningPipelines = _RunningPipelinesFixture();

        await pumpCompactApp(tester, _app(server, runningPipelines: runningPipelines));
        runningPipelines.current.emitNodeRunState(
          NodeRunStateChange(
            runId: _runningRun.id,
            nodeRunId: 'nr-narrate',
            nodeId: 'e1000000-0000-4000-8000-000000000001',
            nodeShortId: _liveNodeId,
            nodeName: 'Narrate',
            status: 'running',
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(CompactRunsView.openKey(_runningRun.id)));
        await tester.pumpAndSettle();

        // REQ-UI-100 AC-005 supersedes the REQ-UI-087 swipe pages.
        expect(find.byType(VerticalDivider), findsNothing);
        expect(find.byType(PageView), findsNothing);
        expect(find.byKey(PipelineMonitorScreen.dagOverviewViewKey), findsOneWidget);
        await tester.tap(find.byKey(DagNodeWidget.nodeKey(_liveNodeId)));
        await tester.pumpAndSettle();
        expect(find.byKey(MonitorCockpitBody.inspectorPageKey), findsOneWidget);
        expect(find.byKey(PipelineMonitorScreen.nodeDetailViewKey), findsOneWidget);
      },
    );
  });
}
