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

// Widget tests for RunThreadsPane, the All threads pane's list/detail body
// (REQ-UI-129: the monitor's former docked thread panel, MonitorThreadDock,
// folded into it).

const _runId = 'run-1';
const _userId = 'user-alice';

final _globalThread = ChatThread(
  threadKey: 'global',
  kind: 'global',
  label: 'Pipeline run notes',
  unreadCount: 0,
);

final _nodeThread = ChatThread(
  threadKey: 'node:node-build',
  kind: 'node',
  nodeId: 'node-build',
  nodeRunId: 'nr-build-1',
  label: 'Build',
  unreadCount: 0,
);

class _FakeMonitorService implements PipelineMonitorApiService {
  _FakeMonitorService({List<ChatThread>? threads}) : _threads = threads ?? [];

  final List<ChatThread> _threads;

  final _chatPosted = StreamController<ChatMessagePosted>.broadcast();
  final _stateChanges = StreamController<DagNodeStateChange>.broadcast();
  final _outputChunks = StreamController<NodeOutputChunk>.broadcast();
  final _hitlPending = StreamController<HitlPendingItem>.broadcast();
  final _hitlPromptChunks = StreamController<HitlPromptChunk>.broadcast();
  final _draftUpdates = StreamController<HitlDraft>.broadcast();
  final _runStateChanges = StreamController<RunStatusChange>.broadcast();

  @override
  Stream<ChatMessagePosted> get chatMessagePosted => _chatPosted.stream;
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
  Future<List<ChatThread>> listChatThreads(String runId) async =>
      List<ChatThread>.from(_threads);
  @override
  Future<void> markChatRead(String runId, String threadKey, int lastSeenMessageId) async {}
  @override
  Future<List<ChatMessage>> getGlobalThread(String runId, {int cursor = 0}) async => const [];
  @override
  Future<({int id, String createdAt})> postChatMessage(String runId, String body) =>
      throw UnimplementedError();
  @override
  Future<void> initialize(String projectId, String pipelineId) async {}
  @override
  Future<List<PipelineRun>> listRuns() async => const [];
  @override
  Future<DagSnapshot> getDag(String runId) => throw UnimplementedError();
  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) => throw UnimplementedError();
  @override
  Future<void> triggerRun() => throw UnimplementedError();
  @override
  Future<void> fetchPrompt(String runId, String nodeRunId) async {}
  @override
  Future<NodeThreadHistory> fetchThreadHistory(String runId, String nodeId) async =>
      const NodeThreadHistory(nodeRunId: null, turns: []);
  @override
  Future<void> respondToHitlMessage(
    String runId,
    String nodeRunId,
    String response, {
    int turnIndex = 0,
  }) =>
      throw UnimplementedError();
  @override
  Future<void> respondToHitlAccept(String runId, String nodeRunId, {int turnIndex = 0}) =>
      throw UnimplementedError();
  @override
  Future<void> respondToHitlReviewDecide(
    String runId,
    String nodeRunId, {
    required String decision,
    String? feedback,
    Object? editedOutput,
  }) =>
      throw UnimplementedError();
  @override
  Future<void> fetchDraft(String runId, String nodeRunId) async {}
  @override
  Future<void> subscribeRun(String runId) async {}
  @override
  Future<void> unsubscribeRun(String runId) async {}
  @override
  void dispose() {
    _chatPosted.close();
    _stateChanges.close();
    _outputChunks.close();
    _hitlPending.close();
    _hitlPromptChunks.close();
    _draftUpdates.close();
    _runStateChanges.close();
  }
}

const _project = Project(
  id: 'proj-1',
  name: 'Test Project',
  workspacePath: '/tmp/proj-1',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _run = PipelineRun(
  id: _runId,
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

class _Harness extends StatelessWidget {
  const _Harness({required this.service, required this.controller});

  final _FakeMonitorService service;
  final ChatIndicatorController controller;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: RunThreadsPane(
          run: _run,
          project: _project,
          monitorService: service,
          indicatorController: controller,
          currentUserId: _userId,
        ),
      ),
    );
  }
}

void main() {
  testWidgets('the pane shows the thread list and no dock chrome', (tester) async {
    final service = _FakeMonitorService(threads: [_globalThread, _nodeThread]);
    final controller = ChatIndicatorController(service: service, currentUserId: _userId);
    await controller.loadForRun(_runId);
    addTearDown(controller.dispose);
    addTearDown(service.dispose);

    await tester.pumpWidget(_Harness(service: service, controller: controller));
    await tester.pumpAndSettle();

    expect(find.byType(RunThreadsPane), findsOneWidget);
    expect(find.byKey(const Key('monitor-thread-dock-splitter')), findsNothing);
    expect(find.byKey(const Key('monitor-thread-dock-collapse')), findsNothing);
    expect(find.byKey(ThreadListDrawer.globalRowKey), findsOneWidget);
    expect(find.byKey(ThreadListDrawer.nodeRowKey('node-build')), findsOneWidget);
  });

  testWidgets('selecting a node thread shows NodeThreadView inline with a back arrow',
      (tester) async {
    final service = _FakeMonitorService(threads: [_globalThread, _nodeThread]);
    final controller = ChatIndicatorController(service: service, currentUserId: _userId);
    await controller.loadForRun(_runId);
    addTearDown(controller.dispose);
    addTearDown(service.dispose);

    await tester.pumpWidget(_Harness(service: service, controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(ThreadListDrawer.nodeRowKey('node-build')));
    await tester.pumpAndSettle();

    expect(find.byType(NodeThreadView), findsOneWidget);
    expect(find.byKey(RunThreadsPane.backToListKey), findsOneWidget);
    expect(find.text('Build'), findsWidgets);

    await tester.tap(find.byKey(RunThreadsPane.backToListKey));
    await tester.pumpAndSettle();

    expect(find.byType(NodeThreadView), findsNothing);
    expect(find.byKey(ThreadListDrawer.nodeRowKey('node-build')), findsOneWidget);
  });

  testWidgets('the global thread still opens through the full-screen dialog',
      (tester) async {
    final service = _FakeMonitorService(threads: [_globalThread]);
    final controller = ChatIndicatorController(service: service, currentUserId: _userId);
    await controller.loadForRun(_runId);
    addTearDown(controller.dispose);
    addTearDown(service.dispose);

    await tester.pumpWidget(_Harness(service: service, controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(ThreadListDrawer.globalRowKey));
    await tester.pumpAndSettle();

    expect(find.byType(GlobalChatScreen), findsOneWidget);
    // The pane itself is unaffected -- the global thread never becomes the
    // pane's inline "selected thread" state.
    expect(find.byKey(RunThreadsPane.backToListKey), findsNothing);
  });
}
