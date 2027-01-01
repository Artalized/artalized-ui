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

// bug-011 widget tests for monitor-screen lifecycle stability.
//
// The live regression showed the node detail pane blinking continuously while
// the console spammed "Multiple widgets used the same GlobalKey" interleaved
// with "A NodeThreadController was used after being disposed": two
// PipelineMonitorScreen routes alive at once (monitor -> editor -> active-run
// indicator pushes a second monitor) collided on the screen's formerly-static
// GlobalObjectKey, so the framework stole the Scaffold element back and forth
// every frame, remounting the embedded NodeThreadView and disposing its
// controller mid-initialize on each churn.
//
// These tests pin the two fixed invariants:
//   1. two monitor routes can be alive simultaneously without any GlobalKey
//      collision;
//   2. a monitor-controller notification that does not change the selected
//      node (a poll tick) must NOT recreate the embedded thread view's state
//      (and therefore not its NodeThreadController).

class _FakeMonitorService implements PipelineMonitorApiService {
  static const List<PipelineRun> runs = [
    PipelineRun(
      id: 'run-1',
      runNumber: 1,
      branch: 'main',
      status: 'running',
      startedAt: '2026-05-16T10:00:00Z',
    ),
  ];

  final stateChangesController =
      StreamController<DagNodeStateChange>.broadcast();
  final _outputChunks = StreamController<NodeOutputChunk>.broadcast();
  final _hitlPending = StreamController<HitlPendingItem>.broadcast();
  final _hitlPromptChunks = StreamController<HitlPromptChunk>.broadcast();
  final _runStateChanges = StreamController<RunStatusChange>.broadcast();
  final _draftUpdates = StreamController<HitlDraft>.broadcast();
  final _chatPosted = StreamController<ChatMessagePosted>.broadcast();

  @override
  Stream<DagNodeStateChange> get stateChanges => stateChangesController.stream;
  @override
  Stream<NodeOutputChunk> get outputChunks => _outputChunks.stream;
  @override
  Stream<HitlPendingItem> get hitlPending => _hitlPending.stream;
  @override
  Stream<HitlPromptChunk> get hitlPromptChunks => _hitlPromptChunks.stream;
  @override
  Stream<RunStatusChange> get runStateChanges => _runStateChanges.stream;
  @override
  Stream<HitlDraft> get draftUpdates => _draftUpdates.stream;
  @override
  Stream<ChatMessagePosted> get chatMessagePosted => _chatPosted.stream;

  @override
  Future<void> initialize(String projectId, String pipelineId) async {}

  @override
  Future<List<PipelineRun>> listRuns() async => runs;

  @override
  Future<DagSnapshot> getDag(String runId) async => DagSnapshot.fromJson({
        'run_id': 'run-1',
        'nodes': const [
          {
            'id': 'chat',
            'type': 'agent',
            'name': 'Chat',
            'run_state': 'running',
            'interactive': true,
          },
          {'id': 'other', 'type': 'script', 'name': 'Other', 'run_state': null},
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
  Future<void> respondToHitlAccept(String runId, String nodeRunId,
      {int turnIndex = 0}) async {}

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
    stateChangesController.close();
    _outputChunks.close();
    _hitlPending.close();
    _hitlPromptChunks.close();
    _runStateChanges.close();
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

// Providers wrap the MaterialApp (not the home widget) so a second monitor
// route pushed onto the navigator resolves them too.
Widget _wrapApp(PipelineMonitorApiService service) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<FeatureFlags>(create: (_) => FeatureFlags()),
      ChangeNotifierProvider<AuthController>(
        create: (_) => AuthController(_FakeAuthClient()),
      ),
    ],
    child: MaterialApp(
      home: PipelineMonitorScreen(
        project: _testProject,
        pipeline: _testPipeline,
        monitorService: service,
      ),
    ),
  );
}

void main() {
  group('PipelineMonitorScreen bug-011 lifecycle stability', () {
    testWidgets(
        'two monitor routes alive simultaneously do not collide on a '
        'GlobalKey', (tester) async {
      final firstService = _FakeMonitorService();
      final secondService = _FakeMonitorService();
      await tester.pumpWidget(_wrapApp(firstService));
      await tester.pumpAndSettle();

      // Push a second monitor on top of the live first one — the
      // monitor -> editor -> active-run-indicator path from the live report.
      final context = tester.element(find.byType(PipelineMonitorScreen));
      unawaited(Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PipelineMonitorScreen(
            project: _testProject,
            pipeline: _testPipeline,
            monitorService: secondService,
          ),
        ),
      ));
      await tester.pumpAndSettle();

      // With the formerly-static GlobalObjectKey this threw "Multiple widgets
      // used the same GlobalKey" and ping-ponged the Scaffold element between
      // the two routes every frame.
      expect(tester.takeException(), isNull);
      expect(find.byType(PipelineMonitorScreen), findsOneWidget);
    });

    testWidgets(
        'a poll tick that does not change the selected node keeps the '
        'embedded thread view state (and its controller) alive',
        (tester) async {
      final service = _FakeMonitorService();
      await tester.pumpWidget(_wrapApp(service));
      await tester.pumpAndSettle();

      // Select the interactive agent node: the detail pane mounts the
      // embedded NodeThreadView.
      await tester.tap(find.text('Chat'));
      await tester.pumpAndSettle();
      expect(find.byType(NodeThreadView), findsOneWidget);
      final stateBefore = tester.state(find.byType(NodeThreadView));

      // A monitor-controller notification unrelated to the selected node —
      // the poll-tick shape: another node's state changes and the whole
      // screen rebuilds.
      service.stateChangesController.add(const DagNodeStateChange(
        runId: 'run-1',
        nodeId: 'other',
        state: DagNodeState.running,
      ));
      await tester.pumpAndSettle();

      final stateAfter = tester.state(find.byType(NodeThreadView));
      expect(
        identical(stateBefore, stateAfter),
        isTrue,
        reason: 'the rebuild must reuse the keyed NodeThreadView state — '
            'recreating it would dispose its NodeThreadController mid-flight '
            'and blink the pane (bug-011)',
      );
    });
  });
}
