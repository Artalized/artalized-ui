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
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_launcher_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';
import 'package:shared_preferences/shared_preferences.dart';

// REQ-UI-070: the cross-run/cross-pipeline incidents backlog view. Driven end
// to end through the real WebSocket `IncidentsApiService` against a
// MockServer whose `incidents.list` / `incidents.resolve_many` fixtures mirror the
// server's REQ-SERVER-028 wire contract exactly -- the overview's own
// pipelines/runs surface stays on the lightweight widget-level fake (as
// req_server_028_test.dart does for the monitor's own suite), so only the
// incidents surface exercises the real wire.

const _testProject = Project(
  id: 'proj-1',
  name: 'Test Project',
  workspacePath: '/tmp/test-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipelineOne = Pipeline(
  id: 'pipe-1',
  pipelineConfig: '.artalized/pipelines/one.yaml',
  status: 'registered',
);
const _pipelineTwo = Pipeline(
  id: 'pipe-2',
  pipelineConfig: '.artalized/pipelines/two.yaml',
  status: 'registered',
);

Map<String, dynamic> _incidentJson({
  required int id,
  required String pipelineId,
  required String runId,
  String? nodeId,
  required bool resolved,
  required String severity,
  required int occurrenceCount,
  required String lastOccurredAt,
}) =>
    {
      'id': id,
      'incident_key': 'key-$id' * 8,
      'run_id': runId,
      'pipeline_id': pipelineId,
      'node_id': nodeId,
      'node_type': nodeId == null ? null : 'script',
      'failure_signature': 'sig-$id' * 8,
      'failure_reason': 'Failure for incident $id',
      'output_detail': null,
      'severity': severity,
      'resolved': resolved,
      'suggested_fix': null,
      'occurrence_count': occurrenceCount,
      'created_at': lastOccurredAt,
      'last_occurred_at': lastOccurredAt,
    };

// id 1: open, pipe-1, run-1, node=deploy -- most recent.
final _incident1 = _incidentJson(
  id: 1,
  pipelineId: 'pipe-1',
  runId: 'run-1',
  nodeId: 'deploy',
  resolved: false,
  severity: 'error',
  occurrenceCount: 3,
  lastOccurredAt: '2026-01-01T10:30:00Z',
);
// id 2: resolved, pipe-2, run-2, run-level (no node) -- least recent.
final _incident2 = _incidentJson(
  id: 2,
  pipelineId: 'pipe-2',
  runId: 'run-2',
  resolved: true,
  severity: 'warning',
  occurrenceCount: 1,
  lastOccurredAt: '2026-01-01T09:00:00Z',
);
// id 3: open, pipe-2, run-2, run-level -- middle.
final _incident3 = _incidentJson(
  id: 3,
  pipelineId: 'pipe-2',
  runId: 'run-2',
  resolved: false,
  severity: 'info',
  occurrenceCount: 1,
  lastOccurredAt: '2026-01-01T10:00:00Z',
);
// id 4: a brand-new incident pushed live via `incident_created`, more recent
// than every seeded fixture above.
final _incident4Pushed = _incidentJson(
  id: 4,
  pipelineId: 'pipe-1',
  runId: 'run-1',
  nodeId: 'deploy',
  resolved: false,
  severity: 'error',
  occurrenceCount: 1,
  lastOccurredAt: '2026-01-01T11:00:00Z',
);

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

// The incidents-view WebSocket handler: resume -> auth_ok, then answers
// `incidents.list` with the full fixture set (unfiltered -- the controller
// filters client-side, matching REQ-UI-070's resolved "no pagination"
// decision) and `incidents.resolve_many` by flipping the matching
// fixtures' `resolved` flag in place. `runs.list` answers with the two runs the fixtures
// name, which is how the client tells whose incidents they are (REQ-BUG-016).
// Every received frame is appended to
// [receivedFrames] so tests can assert the outbound wire shape.
Future<void> _installIncidentsWsHandler(
  MockServer server,
  List<Map<String, dynamic>> receivedFrames, {
  void Function(void Function(Map<String, dynamic> frame) pushFrame)?
      onSessionReady,
}) async {
  final fixtures = [_incident1, _incident2, _incident3];
  // As on the server, an incident is listed before it is announced.
  void pushIncident(
    MockWebSocketSession session,
    Map<String, dynamic> frame,
  ) {
    final incident = frame['incident'];
    if (incident is Map<String, dynamic>) fixtures.add(incident);
    session.sendJson(frame);
  }
  server.respondToWebSocket('/', (session) async {
    await session.receiveJson();
    session.sendJson({'type': 'auth_ok'});

    onSessionReady?.call((frame) => pushIncident(session, frame));

    try {
      while (true) {
        final msg = await session.receiveJson();
        receivedFrames.add(msg);
        switch (msg['type']) {
          case 'incidents.list':
            session.sendJson({
              'type': 'incidents_list',
              'incidents': fixtures,
            });
          case 'runs.list':
            session.sendJson({
              'type': 'runs_list',
              'request_id': msg['request_id'],
              'runs': const [
                {'id': 'run-1', 'pipeline_id': 'pipe-1'},
                {'id': 'run-2', 'pipeline_id': 'pipe-2'},
              ],
              'has_more': false,
            });
          case 'incidents.resolve_many':
            final ids = (msg['incident_ids'] as List<dynamic>).cast<int>();
            for (final (index, fixture) in fixtures.indexed) {
              if (ids.contains(fixture['id'])) {
                fixtures[index] = {...fixture, 'resolved': true};
              }
            }
            session.sendJson({
              'type': 'incidents_resolved',
              'incident_ids': ids,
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

// Minimal stub so tapping a row into PipelineMonitorScreen does not attempt a
// real WebSocket connection; assertions inspect the pushed widget's
// constructor arguments directly, mirroring pipeline_overview_test.dart's
// `_NoopMonitorService` pattern.
class _NoopMonitorService implements PipelineMonitorApiService {
  @override
  Future<void> initialize(String projectId, String pipelineId) async {}

  @override
  Future<List<PipelineRun>> listRuns() async => const [];

  @override
  Future<DagSnapshot> getDag(String runId) async =>
      const DagSnapshot(runId: '', nodes: [], edges: []);

  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async =>
      const {};

  @override
  Future<void> triggerRun() async {}

  @override
  Stream<DagNodeStateChange> get stateChanges => const Stream.empty();

  @override
  Stream<NodeOutputChunk> get outputChunks => const Stream.empty();

  @override
  Stream<RunStatusChange> get runStateChanges => const Stream.empty();

  @override
  Stream<HitlPendingItem> get hitlPending => const Stream.empty();

  @override
  Stream<HitlPromptChunk> get hitlPromptChunks => const Stream.empty();

  @override
  Future<void> fetchPrompt(String runId, String nodeRunId) async {}

  @override
  Future<NodeThreadHistory> fetchThreadHistory(
    String runId,
    String nodeId,
  ) async =>
      const NodeThreadHistory(nodeRunId: null, turns: []);

  @override
  Future<void> respondToHitlMessage(
    String runId,
    String nodeRunId,
    String response, {
    int turnIndex = 0,
  }) async {}

  @override
  Future<void> respondToHitlAccept(
    String runId,
    String nodeRunId, {
    int turnIndex = 0,
  }) async {}

  @override
  Future<void> respondToHitlReviewDecide(
    String runId,
    String nodeRunId, {
    required String decision,
    String? feedback,
    Object? editedOutput,
  }) async {}

  @override
  Stream<HitlDraft> get draftUpdates => const Stream.empty();

  @override
  Future<void> fetchDraft(String runId, String nodeRunId) async {}

  @override
  Future<List<ChatThread>> listChatThreads(String runId) async => const [];

  @override
  Future<List<ChatMessage>> getGlobalThread(String runId, {int cursor = 0}) async =>
      const [];

  @override
  Future<({int id, String createdAt})> postChatMessage(
    String runId,
    String body,
  ) async =>
      (id: 0, createdAt: '');

  @override
  Future<void> markChatRead(
    String runId,
    String threadKey,
    int lastSeenMessageId,
  ) async {}

  @override
  Stream<ChatMessagePosted> get chatMessagePosted => const Stream.empty();

  @override
  Future<void> subscribeRun(String runId) async {}

  @override
  Future<void> unsubscribeRun(String runId) async {}

  @override
  void dispose() {}
}

Future<void> _pumpToOverview(
  WidgetTester tester,
  MockServer server, {
  void Function(void Function(Map<String, dynamic> frame) pushFrame)?
      onSessionReady,
  required List<Map<String, dynamic>> receivedFrames,
}) async {
  server.respondTo('/health', _okHealth);
  await _installIncidentsWsHandler(
    server,
    receivedFrames,
    onSessionReady: onSessionReady,
  );
  addTearDown(server.stop);

  await tester.pumpWidget(
    ArtalizedApp(
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: [_testProject]),
      pipelineApiService: FakePipelineApiService(
        initialPipelines: [_pipelineOne, _pipelineTwo],
      ),
      pipelineLauncherApiService: FakePipelineLauncherApiService(),
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
        initialPipelines: const [_pipelineOne, _pipelineTwo],
      ),
      monitorServiceFactory: (_, _) => _NoopMonitorService(),
      // incidentsApiServiceFactory intentionally left unset -- defaults to
      // the real WebSocketIncidentsApiService, which connects to [server].
    ),
  );
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openProjectInShell(tester);

  // AC-002: the badge is visible on the nav entry without opening the view.
  await pumpUntil(
    tester,
    () => find
        .descendant(
          of: find.byKey(WorkbenchRail.incidentsBadgeKey),
          matching: find.text('2'),
        )
        .evaluate()
        .isNotEmpty,
    description: 'open-incident badge showing 2',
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

  group('REQ-UI-070: cross-run incidents backlog view', () {
    testWidgets(
        'AC-001/AC-002: nav badge shows the open count; the view defaults to '
        'open-only, ordered last-occurred descending', (tester) async {
      final server = await MockServer.start();
      final receivedFrames = <Map<String, dynamic>>[];
      await _pumpToOverview(tester, server, receivedFrames: receivedFrames);

      await tester.tap(find.byKey(WorkbenchRail.incidentsKey));
      await tester.pumpAndSettle();

      expect(find.byKey(IncidentsScreen.listKey), findsOneWidget);
      // Default open-only filter: id1 (pipe-1) and id3 (pipe-2) are open;
      // id2 (resolved) is hidden.
      expect(find.byKey(IncidentsScreen.rowKey(1)), findsOneWidget);
      expect(find.byKey(IncidentsScreen.rowKey(3)), findsOneWidget);
      expect(find.byKey(IncidentsScreen.rowKey(2)), findsNothing);

      // AC-001: ordered last-occurred descending -- id1 (10:30) above id3
      // (10:00) in list (row) order.
      final row1Top = tester.getTopLeft(find.byKey(IncidentsScreen.rowKey(1))).dy;
      final row3Top = tester.getTopLeft(find.byKey(IncidentsScreen.rowKey(3))).dy;
      expect(row1Top, lessThan(row3Top));

      // The request names the project and no other filter -- the controller
      // fetches the project's full set and filters it client-side.
      expect(
        receivedFrames.firstWhere((m) => m['type'] == 'incidents.list'),
        {'type': 'incidents.list', 'project_id': _testProject.id},
      );
    });

    testWidgets(
        'AC-002: toggling "show resolved" reveals the resolved incident; the '
        'pipeline filter narrows to one pipeline', (tester) async {
      final server = await MockServer.start();
      final receivedFrames = <Map<String, dynamic>>[];
      await _pumpToOverview(tester, server, receivedFrames: receivedFrames);
      await tester.tap(find.byKey(WorkbenchRail.incidentsKey));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(IncidentsScreen.includeResolvedToggleKey));
      await tester.pumpAndSettle();
      expect(find.byKey(IncidentsScreen.rowKey(2)), findsOneWidget);

      // Pipeline filter: pipe-2 only -- id1 (pipe-1) drops out.
      await tester.tap(find.byKey(IncidentsScreen.pipelineFilterKey));
      await tester.pumpAndSettle();
      await tester.tap(find.text('two').last);
      await tester.pumpAndSettle();

      expect(find.byKey(IncidentsScreen.rowKey(1)), findsNothing);
      expect(find.byKey(IncidentsScreen.rowKey(2)), findsOneWidget);
      expect(find.byKey(IncidentsScreen.rowKey(3)), findsOneWidget);
    });

    testWidgets(
        'AC-003: a row navigates to the failing node in that run\'s monitor',
        (tester) async {
      final server = await MockServer.start();
      final receivedFrames = <Map<String, dynamic>>[];
      await _pumpToOverview(tester, server, receivedFrames: receivedFrames);
      await tester.tap(find.byKey(WorkbenchRail.incidentsKey));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(IncidentsScreen.rowKey(1)));
      await tester.pumpAndSettle();

      expect(find.byType(PipelineMonitorScreen), findsOneWidget);
      final monitor = tester.widget<PipelineMonitorScreen>(
        find.byType(PipelineMonitorScreen),
      );
      expect(monitor.pipeline.id, 'pipe-1');
      expect(monitor.initialRunId, 'run-1');
      expect(monitor.initialNodeId, 'deploy');
    });

    testWidgets(
        'Clear all closes the open incidents of the filtered pipeline only, '
        'after a confirmation', (tester) async {
      final server = await MockServer.start();
      final receivedFrames = <Map<String, dynamic>>[];
      await _pumpToOverview(tester, server, receivedFrames: receivedFrames);
      await tester.tap(find.byKey(WorkbenchRail.incidentsKey));
      await tester.pumpAndSettle();
      expect(find.text('Resolve'), findsNothing);

      await tester.tap(find.byKey(IncidentsScreen.pipelineFilterKey));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(DropdownMenuItem<String?>),
          matching: find.text('two'),
        ).last,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(IncidentsScreen.clearAllKey));
      await tester.pumpAndSettle();
      expect(find.text('Clear 1 open incident?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byKey(IncidentsScreen.rowKey(3)), findsOneWidget);

      await tester.tap(find.byKey(IncidentsScreen.clearAllKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(IncidentsScreen.confirmClearAllKey));
      await pumpUntil(
        tester,
        () => find.byKey(IncidentsScreen.rowKey(3)).evaluate().isEmpty,
        description: 'the cleared row to leave the list',
      );

      final request = receivedFrames.singleWhere(
        (frame) => frame['type'] == 'incidents.resolve_many',
      );
      expect(request['incident_ids'], [3]);
      expect(request['project_id'], _testProject.id);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<OutlinedButton>(find.byKey(IncidentsScreen.clearAllKey))
            .onPressed,
        isNull,
      );
    });

    testWidgets('an incidents_closed push takes the row off the open list', (
      tester,
    ) async {
      final server = await MockServer.start();
      void Function(Map<String, dynamic> frame)? pushFrame;
      await _pumpToOverview(
        tester,
        server,
        receivedFrames: [],
        onSessionReady: (push) => pushFrame = push,
      );
      await tester.tap(find.byKey(WorkbenchRail.incidentsKey));
      await tester.pumpAndSettle();
      expect(find.byKey(IncidentsScreen.rowKey(1)), findsOneWidget);

      pushFrame!({
        'type': 'incidents_closed',
        'pipeline_id': 'pipe-1',
        'incident_ids': [1],
      });
      await pumpUntil(
        tester,
        () => find.byKey(IncidentsScreen.rowKey(1)).evaluate().isEmpty,
        description: 'the closed row to leave the list',
      );
      expect(find.byKey(IncidentsScreen.rowKey(3)), findsOneWidget);
    });

    testWidgets(
        'AC-004: an unsolicited incident_created push surfaces the new '
        'incident live, without a manual refresh', (tester) async {
      final server = await MockServer.start();
      final receivedFrames = <Map<String, dynamic>>[];
      void Function(Map<String, dynamic> frame)? pushFrame;
      await _pumpToOverview(
        tester,
        server,
        receivedFrames: receivedFrames,
        onSessionReady: (push) => pushFrame = push,
      );
      await tester.tap(find.byKey(WorkbenchRail.incidentsKey));
      await tester.pumpAndSettle();

      expect(find.byKey(IncidentsScreen.rowKey(4)), findsNothing);
      pushFrame!({'type': 'incident_created', 'incident': _incident4Pushed});
      await pumpUntil(
        tester,
        () => find.byKey(IncidentsScreen.rowKey(4)).evaluate().isNotEmpty,
        description: 'pushed incident row',
      );

      // The pushed incident is the newest -- it renders above id1.
      final row4Top = tester.getTopLeft(find.byKey(IncidentsScreen.rowKey(4))).dy;
      final row1Top = tester.getTopLeft(find.byKey(IncidentsScreen.rowKey(1))).dy;
      expect(row4Top, lessThan(row1Top));
    });
  });
}
