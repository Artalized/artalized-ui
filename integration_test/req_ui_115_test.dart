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

// REQ-UI-115: the run monitor tells a failure the Agent Watchdog did not
// attempt apart from one it tried to recover. Driven end to end through the
// real WebSocket service against a MockServer whose `incidents.list` fixtures
// carry the wire shape of the server's `_incident_to_wire` (`attempts` and
// `watchdog_not_attempted`), with the note texts the engine writes:
//   - AC-001: a zero-attempt incident (budget cap reached before the first
//     attempt) never shows the attempted badge or note.
//   - AC-002/AC-003: each not-attempted reason shows a marker on the card and
//     states the reason in the incident detail.
//   - AC-004: a failed node whose pipeline has no enabled watchdog
//     (`attempts: null`) shows neither the attempted badge nor the marker.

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

const _firstIncidentId = 10;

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
// fixture seeded so the sidebar run row actually appears.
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

final _dagResponse = {
  'type': 'run_dag',
  'dag': {
    'run_id': 'run-1',
    'nodes': [
      {
        'id': 'budget_skipped',
        'label': 'Budget skipped',
        'kind': 'script',
        'state': 'failed',
        'resource': 'scripts/budget_skipped.py',
        'elapsed_seconds': 0.4,
        'failure_reason': 'Budget skipped failed',
        'config': {'script': 'scripts/budget_skipped.py'},
      },
      {
        'id': 'environmental',
        'label': 'Environmental',
        'kind': 'script',
        'state': 'failed',
        'resource': 'scripts/environmental.py',
        'elapsed_seconds': 0.4,
        'failure_reason': 'Environmental failed',
        'config': {'script': 'scripts/environmental.py'},
      },
      {
        'id': 'configuration',
        'label': 'Configuration',
        'kind': 'script',
        'state': 'failed',
        'resource': 'scripts/configuration.py',
        'elapsed_seconds': 0.4,
        'failure_reason': 'Configuration failed',
        'config': {'script': 'scripts/configuration.py'},
      },
      {
        'id': 'unwatched',
        'label': 'Unwatched',
        'kind': 'script',
        'state': 'failed',
        'resource': 'scripts/unwatched.py',
        'elapsed_seconds': 0.4,
        'failure_reason': 'Unwatched failed',
        'config': {'script': 'scripts/unwatched.py'},
      },
      {
        'id': 'attempted',
        'label': 'Attempted',
        'kind': 'script',
        'state': 'failed',
        'resource': 'scripts/attempted.py',
        'elapsed_seconds': 0.4,
        'failure_reason': 'Attempted failed',
        'config': {'script': 'scripts/attempted.py'},
      },
    ],
    'edges': [
      {'source': 'budget_skipped', 'target': 'environmental'},
      {'source': 'environmental', 'target': 'configuration'},
      {'source': 'configuration', 'target': 'unwatched'},
      {'source': 'unwatched', 'target': 'attempted'},
    ],
  },
};

final _runResponse = {
  'type': 'run',
  'run': {
    'id': 'run-1',
    'pipeline_id': 'pipe-1',
    'status': 'running',
    'start_timestamp': '2026-01-01T00:00:00Z',
    'node_runs': [
      {
        'id': 'nr-budget_skipped',
        'run_id': 'run-1',
        'node_id': 'budget_skipped',
        'status': 'failed',
        'start_timestamp': '2026-01-01T10:00:01Z',
        'end_timestamp': '2026-01-01T10:00:01Z',
        'output': '',
        'output_detail': '{"kind": "script", "stdout": "", "stderr": "boom"}',
        'resolved_inputs': const {},
      },
      {
        'id': 'nr-environmental',
        'run_id': 'run-1',
        'node_id': 'environmental',
        'status': 'failed',
        'start_timestamp': '2026-01-01T10:00:02Z',
        'end_timestamp': '2026-01-01T10:00:02Z',
        'output': '',
        'output_detail': '{"kind": "script", "stdout": "", "stderr": "boom"}',
        'resolved_inputs': const {},
      },
      {
        'id': 'nr-configuration',
        'run_id': 'run-1',
        'node_id': 'configuration',
        'status': 'failed',
        'start_timestamp': '2026-01-01T10:00:03Z',
        'end_timestamp': '2026-01-01T10:00:03Z',
        'output': '',
        'output_detail': '{"kind": "script", "stdout": "", "stderr": "boom"}',
        'resolved_inputs': const {},
      },
      {
        'id': 'nr-unwatched',
        'run_id': 'run-1',
        'node_id': 'unwatched',
        'status': 'failed',
        'start_timestamp': '2026-01-01T10:00:04Z',
        'end_timestamp': '2026-01-01T10:00:04Z',
        'output': '',
        'output_detail': '{"kind": "script", "stdout": "", "stderr": "boom"}',
        'resolved_inputs': const {},
      },
      {
        'id': 'nr-attempted',
        'run_id': 'run-1',
        'node_id': 'attempted',
        'status': 'failed',
        'start_timestamp': '2026-01-01T10:00:05Z',
        'end_timestamp': '2026-01-01T10:00:05Z',
        'output': '',
        'output_detail': '{"kind": "script", "stdout": "", "stderr": "boom"}',
        'resolved_inputs': const {},
      },
    ],
  },
};

const _budgetSummary =
    'Agent Watchdog recovery not attempted: run budget cap reached before '
    'the first attempt (5000/5000 tokens).';
const _environmentalSummary =
    'Agent Watchdog recovery not attempted: environmental failure class '
    'git_remote_unavailable: the remote refused the push';
const _configurationSummary =
    'Agent Watchdog recovery not attempted: configuration finding (failure '
    'class code_or_definition): node was never granted network';

const _environmentalNote =
    'configuration finding: failure class git_remote_unavailable: the remote '
    'refused the push; not attempted by Agent Watchdog recovery';

Map<String, dynamic> _incident(
  int offset,
  String nodeId, {
  required String suggestedFix,
  required int? attempts,
  Map<String, dynamic>? notAttempted,
}) => {
  'id': _firstIncidentId + offset,
  'incident_key': 'key-$nodeId',
  'run_id': 'run-1',
  'pipeline_id': 'pipe-1',
  'node_id': nodeId,
  'node_type': 'script',
  'failure_signature': 'sig-$nodeId',
  'failure_reason': '$nodeId failed',
  'output_detail': '{"kind": "script", "stdout": "", "stderr": "boom"}',
  'severity': 'error',
  'resolved': false,
  'suggested_fix': suggestedFix,
  'attempts': attempts,
  'watchdog_not_attempted': notAttempted,
  'occurrence_count': 1,
  'created_at': '2026-01-01T10:00:05Z',
  'last_occurred_at': '2026-01-01T10:00:05Z',
};

// The budget-cap note is the engine's own text for `attempts: 0`; before
// REQ-UI-115 it parsed as a genuine recovery attempt.
final _incidents = [
  _incident(
    0,
    'budget_skipped',
    suggestedFix:
        'agent watchdog diagnosis: agent watchdog run budget cap reached '
        '(5000/5000 tokens) before this attempt started; action attempted: '
        'skip recovery attempt (budget cap); outcome: failed; attempts: 0; '
        'budget_consumed: unmeasured',
    attempts: 0,
    notAttempted: {
      'reason': 'budget_cap',
      'failure_class': null,
      'detail': '5000/5000 tokens',
      'summary': _budgetSummary,
    },
  ),
  _incident(
    1,
    'environmental',
    suggestedFix: _environmentalNote,
    attempts: 0,
    notAttempted: {
      'reason': 'environmental_class',
      'failure_class': 'git_remote_unavailable',
      'detail': 'the remote refused the push',
      'summary': _environmentalSummary,
    },
  ),
  _incident(
    2,
    'configuration',
    suggestedFix:
        'configuration finding: failure class code_or_definition: node was '
        'never granted network; not attempted by Agent Watchdog recovery',
    attempts: 0,
    notAttempted: {
      'reason': 'configuration_finding',
      'failure_class': 'code_or_definition',
      'detail': 'node was never granted network',
      'summary': _configurationSummary,
    },
  ),
  // No enabled watchdog: the same configuration-finding note, `attempts` null.
  _incident(3, 'unwatched', suggestedFix: _environmentalNote, attempts: null),
  _incident(
    4,
    'attempted',
    suggestedFix:
        'agent watchdog diagnosis: confidence gate did not pass (score=0.42); '
        'action attempted: repair or synthesize output; outcome: failed; '
        'attempts: 1; budget_consumed: unmeasured',
    attempts: 1,
  ),
];

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

Future<void> _installWsHandler(MockServer server) async {
  server.respondToWebSocket('/', (session) async {
    await session.receiveJson();
    session.sendJson({'type': 'auth_ok'});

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

    try {
      while (true) {
        final msg = await session.receiveJson();
        switch (msg['type']) {
          case 'incidents.list':
            session.sendJson({
              'type': 'incidents_list',
              'incidents': _incidents,
            });
          default:
            break;
        }
      }
    } on StateError {
      // Socket closed -- test teardown.
    }
  });
}

Future<void> _pumpMonitor(WidgetTester tester) async {
  // Five failed nodes stack vertically; a taller surface keeps them all on
  // screen so each can be tapped.
  tester.view.physicalSize = const Size(1440, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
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
      pipelineApiService: FakePipelineApiService(
        initialPipelines: [_testPipeline],
      ),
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
    () =>
        find.byType(DropdownButtonFormField<PipelineRun>).evaluate().isNotEmpty,
    description: 'monitor loaded',
    timeout: const Duration(seconds: 10),
  );
}

// Selects a failed node and waits for its incident row on the Incidents tab.
Future<void> _openIncident(
  WidgetTester tester,
  String nodeId,
  int offset,
) async {
  final node = find.byKey(DagNodeWidget.nodeKey(nodeId));
  await tester.ensureVisible(node);
  await tester.pumpAndSettle();
  await tester.tap(node);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(MonitorInspector.tabKey('Incidents')));
  await tester.pumpAndSettle();
  await pumpUntil(
    tester,
    () => find
        .byKey(
          PipelineMonitorScreen.incidentOccurrenceKey(
            _firstIncidentId + offset,
          ),
        )
        .evaluate()
        .isNotEmpty,
    description: 'incident row for $nodeId',
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group(
    'REQ-UI-115: not-attempted Agent Watchdog recovery in the run view',
    () {
      testWidgets(
        'AC-001: a zero-attempt incident shows neither the attempted badge nor '
        'the attempted-recovery note',
        (tester) async {
          await _pumpMonitor(tester);
          await _openIncident(tester, 'budget_skipped', 0);

          expect(
            find.byKey(
              DagNodeWidget.watchdogAttemptedBadgeKey('budget_skipped'),
            ),
            findsNothing,
          );
          expect(
            find.byKey(
              PipelineMonitorScreen.incidentWatchdogNoteKey(_firstIncidentId),
            ),
            findsNothing,
          );
          expect(find.text('Agent Watchdog attempted recovery'), findsNothing);
        },
      );

      testWidgets(
        'AC-002/AC-003: each not-attempted reason shows a card marker and '
        'states the reason in the incident detail',
        (tester) async {
          await _pumpMonitor(tester);
          await _openIncident(tester, 'budget_skipped', 0);

          for (final (nodeId, offset, label, summary) in [
            ('budget_skipped', 0, 'Budget cap', _budgetSummary),
            ('environmental', 1, 'Environmental', _environmentalSummary),
            ('configuration', 2, 'Config finding', _configurationSummary),
          ]) {
            final marker = find.byKey(
              DagNodeWidget.watchdogNotAttemptedMarkerKey(nodeId),
            );
            expect(marker, findsOneWidget, reason: nodeId);
            expect(
              find.descendant(
                of: marker,
                matching: find.text('Recovery not attempted: $label'),
              ),
              findsOneWidget,
              reason: nodeId,
            );
            await _openIncident(tester, nodeId, offset);
            expect(
              find.descendant(
                of: find.byKey(
                  PipelineMonitorScreen.incidentWatchdogNotAttemptedKey(
                    _firstIncidentId + offset,
                  ),
                ),
                matching: find.text(summary),
              ),
              findsOneWidget,
              reason: nodeId,
            );
          }
        },
      );

      testWidgets(
        'AC-004: a failed node in a pipeline with no enabled watchdog shows '
        'neither the attempted badge nor the not-attempted marker',
        (tester) async {
          await _pumpMonitor(tester);
          await _openIncident(tester, 'unwatched', 3);

          expect(
            find.byKey(DagNodeWidget.watchdogAttemptedBadgeKey('unwatched')),
            findsNothing,
          );
          expect(
            find.byKey(
              DagNodeWidget.watchdogNotAttemptedMarkerKey('unwatched'),
            ),
            findsNothing,
          );
          expect(
            find.byKey(
              PipelineMonitorScreen.incidentWatchdogNotAttemptedKey(
                _firstIncidentId + 3,
              ),
            ),
            findsNothing,
          );
        },
      );

      testWidgets(
        'a node with a genuine recovery attempt keeps the attempted badge and '
        'shows no not-attempted marker',
        (tester) async {
          await _pumpMonitor(tester);
          await _openIncident(tester, 'attempted', 4);

          expect(
            find.byKey(DagNodeWidget.watchdogAttemptedBadgeKey('attempted')),
            findsOneWidget,
          );
          expect(
            find.byKey(
              DagNodeWidget.watchdogNotAttemptedMarkerKey('attempted'),
            ),
            findsNothing,
          );
          expect(
            find.byKey(
              PipelineMonitorScreen.incidentWatchdogNoteKey(
                _firstIncidentId + 4,
              ),
            ),
            findsOneWidget,
          );
        },
      );
    },
  );
}
