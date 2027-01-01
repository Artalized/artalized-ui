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

import 'dart:async';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

// FB-009 widget tests for the run-failure banner.
//
// Verifies that PipelineMonitorScreen surfaces a non-dismissible banner
// with the engine's failure_reason text when the selected run reaches the
// terminal `failed` status. Without this surface, a failed run renders
// identically to a not-yet-started one (every node status circle empty),
// which is the exact UX gap the user reported as FB-009.

class _FakeMonitorService implements PipelineMonitorApiService {
  _FakeMonitorService();

  static const List<PipelineRun> runs = [
    PipelineRun(
      id: 'run-1',
      runNumber: 1,
      branch: 'main',
      status: 'running',
      startedAt: '2026-05-16T10:00:00Z',
    ),
  ];

  final _stateChanges = StreamController<DagNodeStateChange>.broadcast();
  final _outputChunks = StreamController<NodeOutputChunk>.broadcast();
  final _hitlPending = StreamController<HitlPendingItem>.broadcast();
  final _hitlPromptChunks = StreamController<HitlPromptChunk>.broadcast();
  final runStateController = StreamController<RunStatusChange>.broadcast();
  final _draftUpdates = StreamController<HitlDraft>.broadcast();

  @override
  Stream<DagNodeStateChange> get stateChanges => _stateChanges.stream;
  @override
  Stream<NodeOutputChunk> get outputChunks => _outputChunks.stream;
  @override
  Stream<HitlPendingItem> get hitlPending => _hitlPending.stream;
  @override
  Stream<HitlPromptChunk> get hitlPromptChunks => _hitlPromptChunks.stream;
  @override
  Stream<RunStatusChange> get runStateChanges => runStateController.stream;
  @override
  Stream<HitlDraft> get draftUpdates => _draftUpdates.stream;

  @override
  Future<void> initialize(String projectId, String pipelineId) async {}

  @override
  Future<List<PipelineRun>> listRuns() async => runs;

  @override
  Future<DagSnapshot> getDag(String runId) async => DagSnapshot.fromJson({
        'run_id': 'run-1',
        'nodes': const [
          {'id': 'a', 'type': 'start', 'name': 'A', 'run_state': null},
        ],
        'edges': const [],
      });

  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async =>
      const {};

  @override
  Future<void> triggerRun() async {}

  @override
  Future<void> fetchPrompt(String runId, String nodeRunId) async {}

  @override
  Future<NodeThreadHistory> fetchThreadHistory(
          String runId, String nodeId) async =>
      const NodeThreadHistory(nodeRunId: null, turns: []);

  @override
  Future<void> respondToHitlMessage(
    String runId,
    String nodeRunId,
    String response, {
    int turnIndex = 0,
  }) async {}

  @override
  Future<void> respondToHitlAccept(String runId, String nodeRunId, {int turnIndex = 0}) async {}

  @override
  Future<void> respondToHitlReviewDecide(String runId, String nodeRunId,
      {required String decision,
          String? feedback,
          Object? editedOutput}) async {}


  @override
  Future<void> fetchDraft(String runId, String nodeRunId) async {}

  @override
  Future<void> subscribeRun(String runId) async {}

  @override
  Future<void> unsubscribeRun(String runId) async {}

  final _chatPosted = StreamController<ChatMessagePosted>.broadcast();

  @override
  Stream<ChatMessagePosted> get chatMessagePosted => _chatPosted.stream;

  @override
  Future<List<ChatMessage>> getGlobalThread(String runId,
          {int cursor = 0}) async =>
      const [];

  @override
  Future<({int id, String createdAt})> postChatMessage(
          String runId, String body) =>
      throw UnimplementedError();

  @override
  Future<void> markChatRead(
          String runId, String threadKey, int lastSeenMessageId) async {}

  @override
  Future<List<ChatThread>> listChatThreads(String runId) async => const [];

  @override
  void dispose() {
    _stateChanges.close();
    _outputChunks.close();
    _hitlPending.close();
    _hitlPromptChunks.close();
    runStateController.close();
    _draftUpdates.close();
    _chatPosted.close();
  }
}

const _testProject = Project(
  id: 'proj-1',
  name: 'Test Project',
  workspacePath: '/tmp/test',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'pipe-1',
  pipelineConfig: 'pipeline.yaml',
  status: 'registered',
);

class _FakeAuthClient implements AuthClient {
  @override
  Future<AuthResult> login() async => const AuthResult(token: 't', userId: 'u');

  @override
  Future<void> logout() async {}
}

Widget _wrapScreen(PipelineMonitorApiService service) {
  return MaterialApp(
    home: MultiProvider(
      providers: [
        ChangeNotifierProvider<FeatureFlags>(create: (_) => FeatureFlags()),
        ChangeNotifierProvider<AuthController>(
          create: (_) => AuthController(_FakeAuthClient()),
        ),
      ],
      child: PipelineMonitorScreen(
        project: _testProject,
        pipeline: _testPipeline,
        monitorService: service,
      ),
    ),
  );
}

void main() {
  group('PipelineMonitorScreen FB-009 failure banner', () {
    testWidgets(
        'banner is absent while the run is in a non-terminal state',
        (tester) async {
      final service = _FakeMonitorService();
      await tester.pumpWidget(_wrapScreen(service));
      await tester.pumpAndSettle();

      expect(find.byKey(PipelineMonitorScreen.runFailureBannerKey),
          findsNothing);
    });

    testWidgets(
        'banner renders failure_reason text after run_state_changed → failed',
        (tester) async {
      final service = _FakeMonitorService();
      await tester.pumpWidget(_wrapScreen(service));
      await tester.pumpAndSettle();

      // Sanity: not present before the failure event.
      expect(find.byKey(PipelineMonitorScreen.runFailureBannerKey),
          findsNothing);

      const failureReason =
          "config_error: node key '0555bbc4' looks like a UUID; "
          "expected REQ-PIPELINE-029 short ID";
      service.runStateController.add(const RunStatusChange(
        runId: 'run-1',
        status: 'failed',
        failureReason: failureReason,
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(PipelineMonitorScreen.runFailureBannerKey),
          findsOneWidget);
      expect(find.text(failureReason), findsOneWidget);
    });

    testWidgets(
        'banner labels a configuration failure distinctly from a node failure',
        (tester) async {
      final service = _FakeMonitorService();
      await tester.pumpWidget(_wrapScreen(service));
      await tester.pumpAndSettle();

      service.runStateController.add(const RunStatusChange(
        runId: 'run-1',
        status: 'failed',
        failureReason:
            "node 'build': undeclared reference \${pipeline.missing}",
        failureKind: 'configuration_error',
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(PipelineMonitorScreen.runFailureBannerKey),
          findsOneWidget);
      expect(find.text('Configuration error'), findsOneWidget);
    });

    testWidgets('banner labels a runtime node failure', (tester) async {
      final service = _FakeMonitorService();
      await tester.pumpWidget(_wrapScreen(service));
      await tester.pumpAndSettle();

      service.runStateController.add(const RunStatusChange(
        runId: 'run-1',
        status: 'failed',
        failureReason: "node 'check': PRECONDITION FAILED: Nothing to optimize.",
        failureKind: 'node_failure',
      ));
      await tester.pumpAndSettle();

      expect(find.text('Node failure'), findsOneWidget);
      expect(
        find.text("node 'check': PRECONDITION FAILED: Nothing to optimize."),
        findsOneWidget,
      );
    });

    testWidgets('banner labels an execution timeout', (tester) async {
      final service = _FakeMonitorService();
      await tester.pumpWidget(_wrapScreen(service));
      await tester.pumpAndSettle();

      service.runStateController.add(const RunStatusChange(
        runId: 'run-1',
        status: 'failed',
        failureReason: 'Execution timed out',
        failureKind: 'timeout',
      ));
      await tester.pumpAndSettle();

      expect(find.text('Execution timed out'), findsWidgets);
      expect(find.text('Node failure'), findsNothing);
    });

    testWidgets(
        'banner surfaces an unrecognised classification verbatim',
        (tester) async {
      // The server contract declares the kind set open, so a value this build
      // predates must still reach the operator rather than be swallowed.
      final service = _FakeMonitorService();
      await tester.pumpWidget(_wrapScreen(service));
      await tester.pumpAndSettle();

      service.runStateController.add(const RunStatusChange(
        runId: 'run-1',
        status: 'failed',
        failureReason: 'something new happened',
        failureKind: 'quota_exhausted',
      ));
      await tester.pumpAndSettle();

      expect(find.text('quota_exhausted'), findsOneWidget);
    });

    testWidgets(
        'banner omits the classification line when the run is unclassified',
        (tester) async {
      final service = _FakeMonitorService();
      await tester.pumpWidget(_wrapScreen(service));
      await tester.pumpAndSettle();

      // A run recorded before the classification existed reports a reason with
      // no kind; the banner must still render, minus the label line.
      service.runStateController.add(const RunStatusChange(
        runId: 'run-1',
        status: 'failed',
        failureReason: 'legacy failure text',
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(PipelineMonitorScreen.runFailureBannerKey),
          findsOneWidget);
      expect(find.text('legacy failure text'), findsOneWidget);
      expect(find.text('Node failure'), findsNothing);
      expect(find.text('Configuration error'), findsNothing);
    });

    testWidgets(
        'banner renders without secondary text when failure_reason is null',
        (tester) async {
      final service = _FakeMonitorService();
      await tester.pumpWidget(_wrapScreen(service));
      await tester.pumpAndSettle();

      service.runStateController.add(const RunStatusChange(
        runId: 'run-1',
        status: 'failed',
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(PipelineMonitorScreen.runFailureBannerKey),
          findsOneWidget);
      // The banner's headline is always shown; with no failure_reason it is
      // the only line in the banner.
      expect(find.text('Run #1 · main failed to complete'), findsOneWidget);
    });
  });

  // REQ-PIPELINE-112: a run whose declared deciding node reported a failing
  // verdict ends `incomplete`, a terminal state distinct from `failed`.
  group('PipelineMonitorScreen REQ-PIPELINE-112 incomplete banner', () {
    const incompleteReason =
        'phase_7_definition_of_done: open-feedback: 2 open findings remain';

    testWidgets(
        'an incomplete run shows its node and reason, not the failure banner',
        (tester) async {
      final service = _FakeMonitorService();
      await tester.pumpWidget(_wrapScreen(service));
      await tester.pumpAndSettle();

      expect(find.byKey(PipelineMonitorScreen.runIncompleteBannerKey),
          findsNothing);

      service.runStateController.add(const RunStatusChange(
        runId: 'run-1',
        status: 'incomplete',
        failureReason: incompleteReason,
        failureKind: 'verdict_failed',
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(PipelineMonitorScreen.runIncompleteBannerKey),
          findsOneWidget);
      expect(find.text(incompleteReason), findsOneWidget);
      expect(find.text('Run #1 · main did not deliver'), findsOneWidget);
      expect(find.byKey(PipelineMonitorScreen.runFailureBannerKey),
          findsNothing);
    });

    testWidgets('a failed run does not show the incomplete banner',
        (tester) async {
      final service = _FakeMonitorService();
      await tester.pumpWidget(_wrapScreen(service));
      await tester.pumpAndSettle();

      service.runStateController.add(const RunStatusChange(
        runId: 'run-1',
        status: 'failed',
        failureReason: 'node errored',
        failureKind: 'node_failure',
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(PipelineMonitorScreen.runIncompleteBannerKey),
          findsNothing);
      expect(find.byKey(PipelineMonitorScreen.runFailureBannerKey),
          findsOneWidget);
    });

    test('incomplete is terminal, labelled Incomplete and not the failure colour',
        () {
      expect(isTerminalRunStatus('incomplete'), isTrue);
      expect(runStatusLabel('incomplete'), 'Incomplete');
      final status = AppTokens.dark.status;
      expect(status.forRunStatus('incomplete'),
          isNot(equals(status.forRunStatus('failed'))));
      expect(status.forRunStatus('incomplete'),
          isNot(equals(status.forRunStatus('completed'))));
    });

    test('the offline demo seeds a recorded incomplete run with its reason',
        () async {
      final monitor = DemoPipelineMonitorApiService();
      final runs = await monitor.listRuns();
      monitor.dispose();

      final incomplete = runs.where((run) => run.status == 'incomplete');
      expect(incomplete, hasLength(1));
      expect(incomplete.single.failureReason, incompleteReason);
      expect(incomplete.single.failureKind, 'verdict_failed');
    });
  });
}
