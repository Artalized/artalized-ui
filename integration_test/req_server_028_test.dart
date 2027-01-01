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

// REQ-SERVER-028 AC-005: the run monitor's failure detail surfaces the
// server's native incident store — the incident's occurrence count and
// resolved state are visible, and a Resolve action calls `incidents.resolve`
// and updates the displayed state in place. Driven end to end through the
// real WebSocket service against a MockServer whose `incidents.list` /
// `incidents.resolve` fixtures mirror the server's wire contract exactly.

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

const _incidentId = 7;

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
// fixture seeded so `_pumpMonitor`'s sidebar row actually appears.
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

// runs.dag: a completed agent node feeding a failed script node — the failed
// node is the one the incident is attributed to.
final _dagResponse = {
  'type': 'run_dag',
  'dag': {
    'run_id': 'run-1',
    'nodes': [
      {
        'id': 'agent',
        'label': 'Plan',
        'kind': 'agent',
        'state': 'completed',
        'resource': 'planner',
        'elapsed_seconds': 1.2,
        'interactive': false,
        'config': {
          'model': 'sonnet',
          'contract': '.artalized/contracts/plan.md',
        },
      },
      {
        'id': 'deploy',
        'label': 'Deploy',
        'kind': 'script',
        'state': 'failed',
        'resource': 'scripts/deploy.py',
        'elapsed_seconds': 0.3,
        'failure_reason': 'Deploy failed: exited non-zero',
        'config': {'script': 'scripts/deploy.py'},
      },
    ],
    'edges': [
      {'source': 'agent', 'target': 'deploy'},
    ],
  },
};

// runs.get: node_runs for both nodes; the failed deploy run carries the
// script error envelope rendered by the Failure Detail sub-section.
final _runResponse = {
  'type': 'run',
  'run': {
    'id': 'run-1',
    'pipeline_id': 'pipe-1',
    'status': 'running',
    'start_timestamp': '2026-01-01T00:00:00Z',
    'node_runs': [
      {
        'id': 'nr-agent',
        'run_id': 'run-1',
        'node_id': 'agent',
        'status': 'completed',
        'start_timestamp': '2026-01-01T10:00:00Z',
        'end_timestamp': '2026-01-01T10:00:01Z',
        'output': 'A concise implementation plan.',
        'output_detail': '{"kind": "agent"}',
        'resolved_inputs': const {},
      },
      {
        'id': 'nr-deploy',
        'run_id': 'run-1',
        'node_id': 'deploy',
        'status': 'failed',
        'start_timestamp': '2026-01-01T10:00:04Z',
        'end_timestamp': '2026-01-01T10:00:05Z',
        'output': 'deploying...',
        'output_detail': '{"kind": "script", "stdout": "deploying...", '
            '"stderr": "connection refused on port 8080"}',
        'resolved_inputs': const {},
      },
    ],
  },
};

// The incident wire object exactly as `incidents.list` / `incidents.resolve`
// return it (REQ-SERVER-028 wire contract — snake_case keys, boolean
// `resolved`; `incident_key` / `failure_signature` per the escalation contract).
Map<String, dynamic> _incidentJson({required bool resolved}) => {
      'id': _incidentId,
      'incident_key':
          'aa11bb22cc33dd44ee55ff6677889900aa11bb22cc33dd44ee55ff6677889900',
      'run_id': 'run-1',
      'pipeline_id': 'pipe-1',
      'node_id': 'deploy',
      'node_type': 'script',
      'failure_signature':
          'ffeeddccbbaa99887766554433221100ffeeddccbbaa99887766554433221100',
      'failure_reason': 'Deploy failed: exited non-zero',
      'output_detail': '{"kind": "script", "stdout": "deploying...", '
          '"stderr": "connection refused on port 8080"}',
      'severity': 'error',
      'resolved': resolved,
      'suggested_fix': 'Check that the deploy target is reachable.',
      'occurrence_count': 3,
      'created_at': '2026-01-01T10:00:05Z',
      'last_occurred_at': '2026-01-01T10:30:00Z',
    };

// A second, later incident the server pushes unsolicited via the
// `incident_created` broadcast (bug-004): different id, first occurrence,
// unresolved, attributed to the same failed node of the same run.
const _pushedIncidentId = 8;

// The escalation contract's stable identity and the normalized signature it
// hashes. The UI does not read either, but the fixture
// mirrors the real wire object field for field -- a fixture that drifts from
// the server's actual frame is what turns this suite green while the real app
// fails.
const String _pushedIncidentKey =
    'b7c1f0d2e3a45566778899aabbccddeeff00112233445566778899aabbccddee';
const String _pushedFailureSignature =
    '00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff';

Map<String, dynamic> _pushedIncidentJson() => {
      'id': _pushedIncidentId,
      'incident_key': _pushedIncidentKey,
      'run_id': 'run-1',
      'pipeline_id': 'pipe-1',
      'node_id': 'deploy',
      'node_type': 'script',
      'failure_signature': _pushedFailureSignature,
      'failure_reason': 'Deploy failed: timeout waiting for health check',
      'output_detail': null,
      'severity': 'error',
      'resolved': false,
      'suggested_fix': null,
      'occurrence_count': 1,
      'created_at': '2026-01-01T10:45:00Z',
      'last_occurred_at': '2026-01-01T10:45:00Z',
    };

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

// Mirrors req_ui_036's sequential handshake (resume -> auth_ok, project
// subscribe echo, runs.list, runs.dag, runs.get, run subscribe echo), then
// extends it with an incident phase: the monitor requests `incidents.list`
// only after a failed node is selected (well after the fixed sequence), and
// `incidents.resolve` only when the Resolve button is tapped. Every received
// incident-phase frame is appended to [receivedIncidentFrames] so tests can
// assert the outbound wire shape.
Future<void> _installWsHandler(
  MockServer server,
  List<Map<String, dynamic>> receivedIncidentFrames, {
  void Function(void Function(Map<String, dynamic> frame) pushFrame)?
      onSessionReady,
}) async {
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
      session.sendJson(_runResponse);

      final runSub = await session.receiveJson();
      session.sendJson({
        'type': 'runs_subscribed',
        'scope': runSub['scope'],
        'scope_id': runSub['scope_id'],
      });
    } on StateError {
      return;
    }

    // Handshake complete — hand the test a hook to push unsolicited frames
    // (e.g. the `incident_created` broadcast) at a moment it controls.
    onSessionReady?.call(session.sendJson);

    // Incident phase: answer incidents.list / incidents.resolve in whatever
    // order the UI issues them; the loop ends when the socket closes at test
    // teardown.
    try {
      while (true) {
        final msg = await session.receiveJson();
        receivedIncidentFrames.add(msg);
        switch (msg['type']) {
          case 'incidents.list':
            session.sendJson({
              'type': 'incidents_list',
              'incidents': [_incidentJson(resolved: false)],
            });
          case 'incidents.resolve':
            session.sendJson({
              'type': 'incident_resolved',
              'incident': _incidentJson(resolved: true),
            });
          default:
            // Ignore anything else (best-effort refreshes); nothing in this
            // fixture flow should reach here.
            break;
        }
      }
    } on StateError {
      // Socket closed — test teardown.
    }
  });
}

Future<void> _pumpMonitor(
  WidgetTester tester,
  List<Map<String, dynamic>> receivedIncidentFrames, {
  void Function(void Function(Map<String, dynamic> frame) pushFrame)?
      onSessionReady,
}) async {
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  await _installWsHandler(server, receivedIncidentFrames,
      onSessionReady: onSessionReady);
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
      pipelineApiService:
          FakePipelineApiService(initialPipelines: [_testPipeline]),
      pipelineLauncherApiService: FakePipelineLauncherApiService(),
      pipelineOverviewApiServiceFactory: _overviewFactory(),
    ),
  );
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openProjectInShell(tester);
  // REQ-UI-086: the running pipeline's doorway to its monitor is now the
  // workbench sidebar's Runs section, not a `ProjectOverviewTab` tile.
  await openRunMonitorFromSidebar(tester, _testRunningRun.id);
  await pumpUntil(
    tester,
    () => find.byType(DropdownButtonFormField<PipelineRun>).evaluate().isNotEmpty,
    description: 'monitor loaded',
    timeout: const Duration(seconds: 10),
  );
}

Future<void> _selectFailedNode(WidgetTester tester) async {
  await tester.tap(find.byKey(DagNodeWidget.nodeKey('deploy')));
  await tester.pumpAndSettle();
}

// REQ-UI-083 DEV-002: incidents moved off the Failure Detail sub-section and
// onto their own Incidents tab (task-05) -- the inspector opens on Output by
// default for this non-HITL node, so reaching the incident content (and this
// wait, which used to fire on selection alone) now needs an explicit switch.
Future<void> _openIncidentsTab(WidgetTester tester) async {
  await tester.tap(find.byKey(MonitorInspector.tabKey('Incidents')));
  await tester.pumpAndSettle();
  // The incident fetch is fired on failed-node selection and resolves
  // asynchronously against the mock server.
  await pumpUntil(
    tester,
    () => find
        .byKey(PipelineMonitorScreen.incidentSectionKey)
        .evaluate()
        .isNotEmpty,
    description: 'incident section',
  );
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

  group('REQ-SERVER-028: incident surfacing in the run monitor', () {
    testWidgets(
        'AC-005: failure detail shows the incident occurrence count and open '
        'state for the failed node', (tester) async {
      final receivedIncidentFrames = <Map<String, dynamic>>[];
      await _pumpMonitor(tester, receivedIncidentFrames);
      await _selectFailedNode(tester);

      // Failure Detail is the inspector's default (Output) tab for this
      // non-HITL node; it no longer nests the incident block (DEV-002 --
      // that is now its own Incidents tab, checked separately below).
      expect(find.byKey(PipelineMonitorScreen.failureDetailSectionKey),
          findsOneWidget);

      await _openIncidentsTab(tester);
      expect(find.byKey(PipelineMonitorScreen.incidentSectionKey),
          findsOneWidget);

      // Occurrence count (deduplicated recurrence) is visible.
      final occurrenceFinder =
          find.byKey(PipelineMonitorScreen.incidentOccurrenceKey(_incidentId));
      expect(occurrenceFinder, findsOneWidget);
      expect(tester.widget<Text>(occurrenceFinder).data, 'x3');

      // The unresolved incident reads as Open and offers a Resolve action.
      expect(
        find.descendant(
          of: find.byKey(
              PipelineMonitorScreen.incidentStateChipKey(_incidentId)),
          matching: find.text('Open'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
            PipelineMonitorScreen.incidentResolveButtonKey(_incidentId)),
        findsOneWidget,
      );

      // The list request was scoped to the selected run.
      expect(
        receivedIncidentFrames,
        contains(
          isA<Map<String, dynamic>>()
              .having((m) => m['type'], 'type', 'incidents.list')
              .having((m) => m['run_id'], 'run_id', 'run-1'),
        ),
      );
    });

    testWidgets(
        'AC-005: tapping Resolve sends incidents.resolve and the UI shows the '
        'resolved state', (tester) async {
      final receivedIncidentFrames = <Map<String, dynamic>>[];
      await _pumpMonitor(tester, receivedIncidentFrames);
      await _selectFailedNode(tester);
      await _openIncidentsTab(tester);

      await tester.tap(find.byKey(
          PipelineMonitorScreen.incidentResolveButtonKey(_incidentId)));
      await pumpUntil(
        tester,
        () => find
            .descendant(
              of: find.byKey(
                  PipelineMonitorScreen.incidentStateChipKey(_incidentId)),
              matching: find.text('Resolved'),
            )
            .evaluate()
            .isNotEmpty,
        description: 'resolved state chip',
      );

      // The resolve request carried the incident id per the wire contract.
      expect(
        receivedIncidentFrames,
        contains(
          isA<Map<String, dynamic>>()
              .having((m) => m['type'], 'type', 'incidents.resolve')
              .having((m) => m['incident_id'], 'incident_id', _incidentId),
        ),
      );

      // Once resolved, the Resolve action disappears; the occurrence count
      // stays visible.
      expect(
        find.byKey(
            PipelineMonitorScreen.incidentResolveButtonKey(_incidentId)),
        findsNothing,
      );
      expect(
        find.byKey(PipelineMonitorScreen.incidentOccurrenceKey(_incidentId)),
        findsOneWidget,
      );
    });

    testWidgets(
        'bug-004: an unsolicited incident_created push surfaces the new '
        'incident without a re-selection or another incidents.list',
        (tester) async {
      final receivedIncidentFrames = <Map<String, dynamic>>[];
      void Function(Map<String, dynamic> frame)? pushFrame;
      await _pumpMonitor(
        tester,
        receivedIncidentFrames,
        onSessionReady: (push) => pushFrame = push,
      );
      await _selectFailedNode(tester);
      await _openIncidentsTab(tester);

      // Baseline: the initial fetch rendered only the pre-existing incident.
      expect(
        find.byKey(
            PipelineMonitorScreen.incidentOccurrenceKey(_pushedIncidentId)),
        findsNothing,
      );
      final listRequestsBeforePush = receivedIncidentFrames
          .where((m) => m['type'] == 'incidents.list')
          .length;

      // The server broadcasts a brand-new incident row for the same run and
      // failed node — no client request precedes this frame.
      pushFrame!({
        'type': 'incident_created',
        // The server repeats the run id at the top level so the frame resolves
        // to its own workspace for add-on egress filtering; the client reads
        // the nested object.
        'run_id': 'run-1',
        'incident': _pushedIncidentJson(),
      });
      await pumpUntil(
        tester,
        () => find
            .byKey(PipelineMonitorScreen
                .incidentOccurrenceKey(_pushedIncidentId))
            .evaluate()
            .isNotEmpty,
        description: 'pushed incident row',
      );

      // The pushed row reads as a first-occurrence open incident.
      expect(
        tester
            .widget<Text>(find.byKey(PipelineMonitorScreen
                .incidentOccurrenceKey(_pushedIncidentId)))
            .data,
        'x1',
      );
      expect(
        find.descendant(
          of: find.byKey(
              PipelineMonitorScreen.incidentStateChipKey(_pushedIncidentId)),
          matching: find.text('Open'),
        ),
        findsOneWidget,
      );

      // The pre-existing incident row is untouched.
      expect(
        find.byKey(PipelineMonitorScreen.incidentOccurrenceKey(_incidentId)),
        findsOneWidget,
      );

      // No additional incidents.list was needed to surface the push.
      expect(
        receivedIncidentFrames
            .where((m) => m['type'] == 'incidents.list')
            .length,
        listRequestsBeforePush,
      );
    });
  });
}
