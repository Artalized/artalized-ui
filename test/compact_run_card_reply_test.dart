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

// REQ-UI-093 task-04 (AC-003): widget coverage for the inline Reply composer
// on `CompactRunCard` -- Reply appears only for a run waiting on human input,
// tapping it expands `NodeThreadView` inside the card (no route push, bottom
// navigation and the Runs list both stay visible), submitting reaches
// `respondToHitlMessage` with the resolved node-run id, and the composer
// collapses once the node leaves `hitl_needed`.

import 'dart:async';
import 'dart:convert';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/shell/compact/compact_run_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

const _runId = 'run-093-reply';
const _nodeId = 'reviewer-gate';
const _nodeRunId = 'nr-093-reviewer-gate';

const _run = PipelineRun(
  id: _runId,
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

RunningPipelineRow _waitingRow() => const RunningPipelineRow(
  runId: _runId,
  projectId: 'proj-093',
  projectName: 'Project 093',
  pipelineId: 'pipe-093',
  pipelineName: 'Reply Pipeline',
  pipelineKnown: true,
  run: _run,
  currentNodeName: 'reviewer-gate',
  hitlNeededNodes: [HitlNeededNode(shortId: _nodeId, name: 'Reviewer gate')],
);

RunningPipelineRow _idleRow() => const RunningPipelineRow(
  runId: 'run-093-idle',
  projectId: 'proj-093',
  projectName: 'Project 093',
  pipelineId: 'pipe-093',
  pipelineName: 'Idle Pipeline',
  pipelineKnown: true,
  run: _run,
  currentNodeName: 'narrate',
);

// Minimal controllable fake, mirroring the shape `run_threads_pane_test.dart`
// and `node_thread_controller_test.dart` already use for the same surface.
class _FakeMonitorService implements PipelineMonitorApiService {
  _FakeMonitorService({this.review});

  /// Makes the open turn a review decision instead of a question.
  final ReviewPromptContent? review;
  final List<String> decisions = [];

  int initializeCalls = 0;
  int disposeCalls = 0;

  final List<({String runId, String nodeRunId, String response})> sentMessages =
      [];

  final _stateChanges = StreamController<DagNodeStateChange>.broadcast();
  final _outputChunks = StreamController<NodeOutputChunk>.broadcast();
  final _hitlPending = StreamController<HitlPendingItem>.broadcast();
  final _hitlPromptChunks = StreamController<HitlPromptChunk>.broadcast();
  final _draftUpdates = StreamController<HitlDraft>.broadcast();
  final _runStateChanges = StreamController<RunStatusChange>.broadcast();
  final _chatPosted = StreamController<ChatMessagePosted>.broadcast();

  void pushStateChange(DagNodeStateChange change) => _stateChanges.add(change);

  @override
  Future<void> initialize(String projectId, String pipelineId) async {
    initializeCalls++;
  }

  @override
  Future<NodeThreadHistory> fetchThreadHistory(
    String runId,
    String nodeId,
  ) async {
    if (nodeId != _nodeId) {
      return const NodeThreadHistory(nodeRunId: null, turns: []);
    }
    return NodeThreadHistory(
      nodeRunId: _nodeRunId,
      turns: [
        NodeThreadTurn(
          turnIndex: 0,
          prompt: 'Please confirm the release notes.',
          reviewContent: review,
        ),
      ],
    );
  }

  @override
  Future<void> respondToHitlMessage(
    String runId,
    String nodeRunId,
    String response, {
    int turnIndex = 0,
  }) async {
    sentMessages.add((runId: runId, nodeRunId: nodeRunId, response: response));
  }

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
  }) async {
    decisions.add(decision);
  }

  @override
  Future<void> fetchPrompt(String runId, String nodeRunId) async {}

  @override
  Future<void> fetchDraft(String runId, String nodeRunId) async {}

  @override
  Future<void> subscribeRun(String runId) async {}

  @override
  Future<void> unsubscribeRun(String runId) async {}

  @override
  Stream<DagNodeStateChange> get stateChanges => _stateChanges.stream;
  @override
  Stream<NodeOutputChunk> get outputChunks => _outputChunks.stream;
  @override
  Stream<HitlPendingItem> get hitlPending => _hitlPending.stream;
  @override
  Stream<HitlPromptChunk> get hitlPromptChunks => _hitlPromptChunks.stream;
  @override
  Stream<HitlDraft> get draftUpdates => _draftUpdates.stream;
  @override
  Stream<RunStatusChange> get runStateChanges => _runStateChanges.stream;
  @override
  Stream<ChatMessagePosted> get chatMessagePosted => _chatPosted.stream;

  @override
  Future<List<PipelineRun>> listRuns() async => const [];
  @override
  Future<DagSnapshot> getDag(String runId) => throw UnimplementedError();
  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async =>
      const {};
  @override
  Future<void> triggerRun() async {}
  @override
  Future<List<ChatThread>> listChatThreads(String runId) async => const [];
  @override
  Future<List<ChatMessage>> getGlobalThread(
    String runId, {
    int cursor = 0,
  }) async => const [];
  @override
  Future<({int id, String createdAt})> postChatMessage(
    String runId,
    String body,
  ) => throw UnimplementedError();
  @override
  Future<void> markChatRead(
    String runId,
    String threadKey,
    int lastSeenMessageId,
  ) async {}

  @override
  void dispose() {
    disposeCalls++;
    _stateChanges.close();
    _outputChunks.close();
    _hitlPending.close();
    _hitlPromptChunks.close();
    _draftUpdates.close();
    _runStateChanges.close();
    _chatPosted.close();
  }
}

// A stand-in for the phone shell's bottom navigation bar: present before and
// after tapping Reply, in the same tree, iff no route was pushed over it and
// no full-screen dialog was raised above it.
const _navBarKey = Key('compact-run-card-reply-test-nav-bar');

Widget _harness(Widget child, {required MonitorServiceFactory factory}) {
  return MaterialApp(
    home: Provider<MonitorServiceFactory>.value(
      value: factory,
      child: Scaffold(
        body: Column(
          children: [
            Expanded(child: child),
            const SizedBox(key: _navBarKey, height: 56),
          ],
        ),
      ),
    ),
  );
}

ReviewPromptContent _longReview() => ReviewPromptContent.fromContentBlocks([
  {
    'type': 'review',
    'producer_node_id': 'producer',
    'in_band_output': jsonEncode({
      'rows': [
        for (var index = 0; index < 8; index++)
          {'item': 'row $index', 'note': '', 'decision': 'keep', 'comment': ''},
      ],
    }),
    'out_of_band_paths': <String>[],
    'decision_form': {
      'rows': 'rows',
      'label': 'item',
      'context': 'note',
      'choice': {
        'key': 'decision',
        'choices': ['keep', 'drop'],
      },
      'text_fields': ['comment'],
    },
  },
])!;

void main() {
  for (final size in const [Size(411, 731), Size(360, 640)]) {
    testWidgets('a long review form keeps Approve in the card at $size', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final service = _FakeMonitorService(review: _longReview());
      const nextCard = Key('next-card');
      await tester.pumpWidget(
        _harness(
          ListView(
            children: [
              CompactRunCard(
                row: _waitingRow(),
                waitingNodeId: _nodeId,
                onOpen: () {},
              ),
              const SizedBox(key: nextCard, height: 120),
            ],
          ),
          factory: (projectId, pipelineId) => service,
        ),
      );
      await tester.tap(find.byKey(CompactRunsView.replyKey(_runId, _nodeId)));
      await tester.pumpAndSettle();

      final approve = find.byKey(ReviewDecisionPanel.approveButtonKey);
      final cardBottom = tester.getRect(find.byType(CompactRunCard)).bottom;
      expect(tester.getRect(approve).bottom, lessThanOrEqualTo(cardBottom));
      final lastRow = find.byKey(
        ReviewDecisionPanel.decisionFormTextKey(7, 'comment'),
      );
      await tester.ensureVisible(lastRow);
      await tester.pumpAndSettle();
      expect(lastRow.hitTestable(), findsOneWidget);

      await tester.ensureVisible(approve);
      await tester.pumpAndSettle();
      expect(approve.hitTestable(), findsOneWidget);
      await tester.tap(approve);
      await tester.pump();
      expect(service.decisions, ['approved']);
    });
  }

  testWidgets('Reply is hidden when nothing is waiting on the run', (
    tester,
  ) async {
    final service = _FakeMonitorService();
    await tester.pumpWidget(
      _harness(
        CompactRunCard(row: _idleRow(), onOpen: () {}),
        factory: (projectId, pipelineId) => service,
      ),
    );

    expect(find.byIcon(Icons.reply_outlined), findsNothing);
  });

  testWidgets(
    'tapping Reply expands the composer inline, without a route push',
    (tester) async {
      final service = _FakeMonitorService();
      await tester.pumpWidget(
        _harness(
          CompactRunCard(
            row: _waitingRow(),
            waitingNodeId: _nodeId,
            onOpen: () {},
          ),
          factory: (projectId, pipelineId) => service,
        ),
      );

      expect(
        find.byKey(CompactRunsView.replyKey(_runId, _nodeId)),
        findsOneWidget,
      );

      await tester.tap(find.byKey(CompactRunsView.replyKey(_runId, _nodeId)));
      await tester.pumpAndSettle();

      expect(service.initializeCalls, 1);
      expect(find.byType(NodeThreadView), findsOneWidget);
      expect(find.byKey(NodeThreadView.inputFieldKey), findsOneWidget);
      // No route was pushed and no full-screen dialog was raised: the
      // harness's bottom-nav stand-in and its single Scaffold are still
      // present and interactive alongside the expanded composer.
      expect(find.byKey(_navBarKey), findsOneWidget);
      expect(find.byType(Scaffold), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
    },
  );

  testWidgets(
    'submitting the reply calls respondToHitlMessage with the resolved node-run id',
    (tester) async {
      final service = _FakeMonitorService();
      await tester.pumpWidget(
        _harness(
          CompactRunCard(
            row: _waitingRow(),
            waitingNodeId: _nodeId,
            onOpen: () {},
          ),
          factory: (projectId, pipelineId) => service,
        ),
      );

      await tester.tap(find.byKey(CompactRunsView.replyKey(_runId, _nodeId)));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(NodeThreadView.inputFieldKey),
        'Looks good.',
      );
      await tester.tap(find.byKey(NodeThreadView.sendButtonKey));
      await tester.pumpAndSettle();

      expect(service.sentMessages, hasLength(1));
      expect(service.sentMessages.single.runId, _runId);
      expect(service.sentMessages.single.nodeRunId, _nodeRunId);
      expect(service.sentMessages.single.response, 'Looks good.');
    },
  );

  testWidgets(
    'the composer collapses and disposes its service once the node leaves hitl_needed',
    (tester) async {
      final service = _FakeMonitorService();
      await tester.pumpWidget(
        _harness(
          CompactRunCard(
            row: _waitingRow(),
            waitingNodeId: _nodeId,
            onOpen: () {},
          ),
          factory: (projectId, pipelineId) => service,
        ),
      );

      await tester.tap(find.byKey(CompactRunsView.replyKey(_runId, _nodeId)));
      await tester.pumpAndSettle();
      expect(find.byType(NodeThreadView), findsOneWidget);

      service.pushStateChange(
        const DagNodeStateChange(
          runId: _runId,
          nodeId: _nodeId,
          state: DagNodeState.running,
          nodeRunId: _nodeRunId,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(NodeThreadView), findsNothing);
      expect(service.disposeCalls, 1);
    },
  );
}
