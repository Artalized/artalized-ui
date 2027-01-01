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

// REQ-SERVER-013: several people follow one run, and only some may answer.

const _pending = HitlPendingItem(
  runId: 'run-1',
  nodeId: 'ask',
  nodeRunId: 'nr-1',
  nodeLabel: 'Ask',
  timestamp: '2026-05-16T10:00:00Z',
);

const _run = PipelineRun(
  id: 'run-1',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-05-16T10:00:00Z',
);

class _FakeService
    with RunAnswerPermission
    implements PipelineMonitorApiService {
  _FakeService({this.mayAnswer = true});

  final bool mayAnswer;
  AnswerAuthor? author;
  String? answer;
  Object? refusal;
  int draftRequests = 0;
  int historyRequests = 0;

  final _pendingItems = StreamController<HitlPendingItem>.broadcast();
  final _states = StreamController<DagNodeStateChange>.broadcast();

  void pushPending() => _pendingItems.add(_pending);

  void pushState(String state) => _states.add(DagNodeStateChange.fromJson({
        'run_id': 'run-1',
        'short_id': 'ask',
        'node_run_id': 'nr-1',
        'state': state,
      }));

  @override
  bool mayAnswerRun(String runId) => mayAnswer;

  @override
  Stream<HitlPendingItem> get hitlPending => _pendingItems.stream;
  @override
  Stream<DagNodeStateChange> get stateChanges => _states.stream;
  @override
  Stream<HitlPromptChunk> get hitlPromptChunks => const Stream.empty();
  @override
  Stream<NodeOutputChunk> get outputChunks => const Stream.empty();
  @override
  Stream<HitlDraft> get draftUpdates => const Stream.empty();
  @override
  Stream<RunStatusChange> get runStateChanges => const Stream.empty();
  @override
  Stream<ChatMessagePosted> get chatMessagePosted => const Stream.empty();

  @override
  Future<NodeThreadHistory> fetchThreadHistory(
      String runId, String nodeId) async {
    historyRequests++;
    return NodeThreadHistory(nodeRunId: 'nr-1', turns: [
      NodeThreadTurn(
        turnIndex: 0,
        prompt: 'What next?',
        response: answer,
        answeredBy: author,
      ),
    ]);
  }

  @override
  Future<void> fetchPrompt(String runId, String nodeRunId) async {}
  @override
  Future<void> fetchDraft(String runId, String nodeRunId) async =>
      draftRequests++;
  @override
  Future<void> respondToHitlMessage(
      String runId, String nodeRunId, String response,
      {int turnIndex = 0}) async {
    final error = refusal;
    if (error != null) throw error;
  }

  @override
  Future<void> respondToHitlAccept(String runId, String nodeRunId,
      {int turnIndex = 0}) async {}
  @override
  Future<List<PipelineRun>> listRuns() async => const [_run];
  @override
  Future<DagSnapshot> getDag(String runId) async => DagSnapshot.fromJson(
      const {'run_id': 'run-1', 'nodes': [], 'edges': []});
  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async =>
      const {};
  @override
  Future<List<ChatThread>> listChatThreads(String runId) async => const [];
  @override
  Future<List<ChatMessage>> getGlobalThread(String runId,
          {int cursor = 0}) async =>
      const [];
  @override
  Future<({int id, String createdAt})> postChatMessage(
          String runId, String body) async =>
      (id: 7, createdAt: '2026-05-16T10:00:00Z');
  @override
  Future<void> initialize(String projectId, String pipelineId) async {}
  @override
  Future<void> subscribeRun(String runId) async {}
  @override
  Future<void> unsubscribeRun(String runId) async {}
  @override
  void dispose() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _thread(_FakeService service) => MaterialApp(
      home: Scaffold(
        body: NodeThreadView(
          monitorService: service,
          runId: 'run-1',
          nodeId: 'ask',
          initialStatus: NodeRunStatus.hitlNeeded,
          manageSubscription: false,
        ),
      ),
    );

Future<void> _pumpHeader(WidgetTester tester, _FakeService service) async {
  final controller = PipelineMonitorController(
    service: service,
    projectId: 'p1',
    pipelineId: 'pl1',
  );
  addTearDown(controller.dispose);
  await controller.initialize();
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => MonitorRunHeader(
          runs: controller.runs,
          selectedRun: controller.selectedRun,
          onChanged: (_) {},
          controller: controller,
          service: service,
        ),
      ),
    ),
  ));
  service.pushPending();
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets('a colleague is told they cannot answer, without reply controls',
      (tester) async {
    final service = _FakeService(mayAnswer: false);
    await tester.pumpWidget(_thread(service));
    await tester.pumpAndSettle();

    expect(find.byKey(NodeThreadView.cannotAnswerKey), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(service.draftRequests, 0);
  });

  testWidgets('someone who may answer keeps the reply field', (tester) async {
    await tester.pumpWidget(_thread(_FakeService()));
    await tester.pumpAndSettle();

    expect(find.byKey(NodeThreadView.cannotAnswerKey), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('a refusal stays visible while the server repeats the question',
      (tester) async {
    final service = _FakeService()
      ..refusal = PipelineMonitorApiException('not allowed to answer');
    await tester.pumpWidget(_thread(service));
    await tester.pumpAndSettle();
    service.pushPending();
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Go on');
    await tester.pump();
    await tester.tap(find.byKey(NodeThreadView.sendButtonKey));
    await tester.pump();
    service.pushPending();
    await tester.pump();
    await tester.pump();

    expect(find.text('not allowed to answer'), findsOneWidget);
  });

  testWidgets("the owner's answer appears under their name without reopening",
      (tester) async {
    final service = _FakeService(mayAnswer: false);
    await tester.pumpWidget(_thread(service));
    await tester.pumpAndSettle();
    expect(find.byKey(NodeThreadView.replyBlockKey), findsNothing);

    service
      ..answer = 'Ship it'
      ..author = const AnswerAuthor(
          displayName: 'dana@example.com', isOwner: true)
      ..pushState('running');
    await tester.pump();
    await tester.pump();

    expect(find.byKey(NodeThreadView.replyBlockKey), findsOneWidget);
    expect(find.text('Ship it'), findsOneWidget);
    expect(find.text('dana@example.com'), findsOneWidget);
    expect(find.text('You'), findsNothing);
  });

  testWidgets('an own answer is shown once and not looked up again',
      (tester) async {
    final service = _FakeService();
    await tester.pumpWidget(_thread(service));
    await tester.pumpAndSettle();
    final requestsOnOpen = service.historyRequests;

    await tester.enterText(find.byType(TextField), 'Ship it');
    await tester.pump();
    await tester.tap(find.byKey(NodeThreadView.sendButtonKey));
    service.pushState('running');
    await tester.pump();
    await tester.pump();

    expect(find.byKey(NodeThreadView.replyBlockKey), findsOneWidget);
    expect(find.text('You'), findsOneWidget);
    expect(service.historyRequests, requestsOnOpen);
  });

  for (final (author, mayAnswer, name) in [
    (const AnswerAuthor(isYou: true, displayName: 'me@example.com'), true, 'You'),
    (const AnswerAuthor(isOwner: true), false, 'Server owner'),
    (null, true, 'You'),
    (null, false, 'Someone else'),
  ]) {
    testWidgets('an earlier answer is headed "$name"', (tester) async {
      final service = _FakeService(mayAnswer: mayAnswer)
        ..answer = 'Ship it'
        ..author = author;
      await tester.pumpWidget(_thread(service));
      await tester.pumpAndSettle();
      expect(find.text(name), findsOneWidget);
    });
  }

  testWidgets('the run header offers Answer only to who may answer',
      (tester) async {
    await _pumpHeader(tester, _FakeService());
    expect(find.text('Waiting for you — Ask'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await _pumpHeader(tester, _FakeService(mayAnswer: false));
    expect(find.text('Waiting for an answer — Ask'), findsOneWidget);
    expect(find.byKey(MonitorRunHeader.answerButtonKey), findsNothing);
  });

  testWidgets('an own Run Notes message is headed "You", never the account id',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: GlobalChatScreen(
        runId: 'run-1',
        monitorService: _FakeService(),
        currentUserId: '100000000000000000001',
      ),
    ));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Hello all');
    await tester.pump();
    await tester.tap(find.byKey(GlobalChatScreen.sendKey));
    await tester.pumpAndSettle();

    expect(find.text('You'), findsOneWidget);
    expect(find.textContaining('100000000000000000001'), findsNothing);
  });

  test('the answer author is read from the history', () {
    final turn = NodeThreadTurn.fromJson(const {
      'turn_index': 0,
      'prompt': 'What next?',
      'response': 'Ship it',
      'answered_by': {
        'display_name': 'dana@example.com',
        'is_owner': true,
        'is_you': false,
      },
    });
    expect(turn.answeredBy?.displayName, 'dana@example.com');
    expect(turn.answeredBy?.isOwner, isTrue);
    expect(turn.answeredBy?.isYou, isFalse);
  });
}
