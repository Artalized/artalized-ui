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

// REQ-BUG-016: the Incidents destination, the rail badge and the status bar
// count hold the selected project's incidents only, and a row opens its run.
// Driven through the workbench with the real incidents service against a server
// that, like the platform before it reads `project_id`, lists every project's
// incidents.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_monitor_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

Project _project(String id, String name) => Project(
  id: id,
  name: name,
  workspacePath: '/tmp/test-req-bug-016-$id',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

final _projects = [
  _project('alpha', 'Alpha Project'),
  _project('beta', 'Beta Project'),
];

const _pipelines = [
  Pipeline(
    id: 'reg-alpha',
    pipelineConfig: '.artalized/pipelines/deploy.yaml',
    status: 'registered',
  ),
  Pipeline(
    id: 'reg-beta',
    pipelineConfig: '.artalized/pipelines/nightly.yaml',
    status: 'registered',
  ),
];

// Newest first, as the server lists them.
const _runsByProject = {
  'alpha': ['run-alpha-new', 'run-alpha'],
  'beta': ['run-beta'],
};

PipelineRun _run(String id) => PipelineRun(
  id: id,
  runNumber: 1,
  branch: 'main',
  status: 'failed',
  startedAt: '2026-01-01T00:00:00Z',
);

Map<String, dynamic> _incident(int id, String runId) => {
  'id': id,
  'run_id': runId,
  'pipeline_id': 'engine-config',
  'node_id': 'deploy',
  'node_type': 'script',
  'failure_reason': 'Failure in $runId',
  'severity': 'error',
  'resolved': false,
  'occurrence_count': 1,
  'created_at': '2026-01-01T10:00:00Z',
  'last_occurred_at': '2026-01-01T10:00:00Z',
};

/// The incidents half of a server, over the wire.
class _IncidentsServer {
  final incidents = [_incident(1, 'run-alpha'), _incident(2, 'run-beta')];
  final _sessions = <MockWebSocketSession>[];

  /// Stores an incident, then announces it to every connection.
  void record(Map<String, dynamic> incident) {
    incidents.add(incident);
    for (final session in _sessions) {
      session.sendJson({
        'type': 'incident_created',
        'run_id': incident['run_id'],
        'incident': incident,
      });
    }
  }

  Future<void> serve(MockWebSocketSession session) async {
    await session.receiveJson();
    session.sendJson({'type': 'auth_ok'});
    _sessions.add(session);
    try {
      while (true) {
        final request = await session.receiveJson();
        final projectId = request['project_id'];
        switch (request['type']) {
          case 'incidents.list':
            session.sendJson({'type': 'incidents_list', 'incidents': incidents});
          case 'runs.list':
            session.sendJson({
              'type': 'runs_list',
              'request_id': request['request_id'],
              'runs': [
                for (final run in _runsByProject[projectId] ?? const <String>[])
                  {'id': run, 'pipeline_id': 'reg-$projectId'},
              ],
              'has_more': false,
            });
        }
      }
    } on StateError {
      _sessions.remove(session);
    }
  }
}

/// Lists only the newest run of its pipeline, as the server's first page does
/// for a pipeline with many runs, and looks an older one up in its project.
class _MonitorService extends FakePipelineMonitorApiService
    with MonitorRunLookupSource {
  _MonitorService(this._projectId, this._pipelineId)
    : super(
        dagNodes: const [
          DagNode(
            id: 'deploy',
            label: 'Deploy',
            kind: DagNodeKind.script,
            state: DagNodeState.failed,
          ),
        ],
      );

  final String _projectId;
  final String _pipelineId;

  @override
  Future<List<PipelineRun>> listRuns() async => [
    if (_pipelineId == 'reg-$_projectId') _run(_runsByProject[_projectId]!.first),
  ];

  @override
  Future<PipelineRun?> findRun(String runId) async =>
      _runsByProject[_projectId]!.contains(runId) ? _run(runId) : null;
}

Future<_IncidentsServer> _pumpWorkbench(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(const <String, Object>{});
  final server = await MockServer.start();
  final incidentsServer = _IncidentsServer();
  server
    ..respondTo('/health', (_) => const MockResponse(body: '{"status":"ok"}'))
    ..respondToWebSocket('/', incidentsServer.serve);
  addTearDown(server.stop);
  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: _projects),
      pipelineApiService: FakePipelineApiService(initialPipelines: _pipelines),
      pipelineOverviewApiServiceFactory: () =>
          FakePipelineOverviewApiService(initialPipelines: _pipelines),
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
      monitorServiceFactory: _MonitorService.new,
      // incidentsApiServiceFactory is left unset: the real service connects to
      // [server].
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await waitForWorkbench(tester);
  return incidentsServer;
}

/// Waits until every incident surface agrees on exactly the rows [ids].
Future<void> _expectIncidents(WidgetTester tester, Set<int> ids) async {
  await openRailDestination(tester, WorkbenchRail.incidentsKey);
  Set<int> listed() => {
    for (var id = 1; id <= 9; id++)
      if (find.byKey(IncidentsScreen.rowKey(id)).evaluate().isNotEmpty) id,
  };
  await pumpUntil(
    tester,
    () => listed().length == ids.length,
    description: 'incidents $ids, listed ${listed()}',
  );
  await tester.pumpAndSettle();
  expect(listed(), ids);
  final badge = tester.widget<Badge>(
    find.byKey(WorkbenchRail.incidentsBadgeKey),
  );
  expect((badge.label! as Text).data, '${ids.length}');
  expect(
    tester
        .widget<Text>(find.byKey(WorkbenchStatusBar.openIncidentCountKey))
        .data,
    '${ids.length}',
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('AC-003: the list, the rail badge and the status bar hold the '
      'selected project\'s incidents only', (tester) async {
    await _pumpWorkbench(tester);
    await switchProjectFromSidebar(tester, 'alpha');
    await _expectIncidents(tester, {1});

    await switchProjectFromSidebar(tester, 'beta');
    await _expectIncidents(tester, {2});
  });

  testWidgets('AC-003: a live incident reaches only the project it belongs '
      'to', (tester) async {
    final server = await _pumpWorkbench(tester);
    await switchProjectFromSidebar(tester, 'alpha');
    await _expectIncidents(tester, {1});

    server
      ..record(_incident(3, 'run-beta'))
      ..record(_incident(4, 'run-alpha-new'));
    await _expectIncidents(tester, {1, 4});
  });

  testWidgets('AC-004: an incident opens its own run, older than the '
      'pipeline\'s first page of runs', (tester) async {
    await _pumpWorkbench(tester);
    await switchProjectFromSidebar(tester, 'alpha');
    await _expectIncidents(tester, {1});

    await tester.tap(find.byKey(IncidentsScreen.rowKey(1)));
    await tester.pumpAndSettle();

    final monitor = tester.widget<PipelineMonitorScreen>(
      find.byType(PipelineMonitorScreen),
    );
    expect(monitor.pipeline.id, 'reg-alpha');
    expect(find.byKey(PipelineMonitorScreen.errorKey), findsNothing);
    final header = tester.widget<MonitorRunHeader>(
      find.byType(MonitorRunHeader),
    );
    expect(header.selectedRun?.id, 'run-alpha');
    expect(find.byKey(PipelineMonitorScreen.nodeDetailViewKey), findsOneWidget);
  });

  testWidgets('AC-004: a run the project does not own says so and names the '
      'project', (tester) async {
    await _pumpWorkbench(tester);
    await switchProjectFromSidebar(tester, 'alpha');
    tester
        .element(find.byType(WorkbenchRail))
        .read<WorkbenchPageController>()
        .open(
          const WorkbenchPage(
            id: 'runMonitor:run-beta',
            kind: WorkbenchPageKind.runMonitor,
            title: 'nightly',
            pipelineId: 'reg-beta',
            runId: 'run-beta',
          ),
        );
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byKey(PipelineMonitorScreen.errorKey),
        matching: find.textContaining('not part of project "Alpha Project"'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Run not found'), findsNothing);
  });
}
