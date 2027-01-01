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

// Integration tests for REQ-UI-040: Aggregated chat indicators across canvas
// and run-detail header.
//
// Tests mount ThreadListDrawer and ChatIndicatorController directly against a
// controlled FakeIndicatorService, following the integration-first strategy
// from the TRD: every test exercises the real controller + widget pair without
// a running server.

import 'dart:async';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

// ── Fixtures ─────────────────────────────────────────────────────────────────

const _runId = 'run-040-1';
const _userId = 'user-alice';

final _globalThread = ChatThread(
  threadKey: 'global',
  kind: 'global',
  label: 'Pipeline run notes',
  lastMessagePreview: 'Handoff: dataset validation passed.',
  lastActivityAt: '2026-01-01T10:00:00Z',
  unreadCount: 2,
);

final _nodeThread = ChatThread(
  threadKey: 'node:node-build',
  kind: 'node',
  nodeId: 'node-build',
  nodeRunId: 'nr-build-1',
  label: 'Build',
  lastMessagePreview: 'Build logs attached.',
  lastActivityAt: '2026-01-01T09:00:00Z',
  unreadCount: 1,
);

// ── Fake service ──────────────────────────────────────────────────────────────

class _FakeIndicatorService implements PipelineMonitorApiService {
  _FakeIndicatorService({List<ChatThread>? threads, this.failListThreads = false})
      : _threads = threads ?? [];

  final List<ChatThread> _threads;
  final bool failListThreads;

  final _chatPosted = StreamController<ChatMessagePosted>.broadcast();
  final _stateChanges = StreamController<DagNodeStateChange>.broadcast();
  final _outputChunks = StreamController<NodeOutputChunk>.broadcast();
  final _hitlPending = StreamController<HitlPendingItem>.broadcast();
  final _hitlPromptChunks = StreamController<HitlPromptChunk>.broadcast();
  final _draftUpdates = StreamController<HitlDraft>.broadcast();
  final _runStateChanges = StreamController<RunStatusChange>.broadcast();

  void pushBroadcast(ChatMessagePosted event) => _chatPosted.add(event);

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
  Future<List<ChatThread>> listChatThreads(String runId) async {
    await Future<void>.microtask(() {});
    if (failListThreads) throw PipelineMonitorApiException('list error');
    return List<ChatThread>.from(_threads);
  }

  @override
  Future<void> markChatRead(
      String runId, String threadKey, int lastSeenMessageId) async {}

  @override
  Future<List<ChatMessage>> getGlobalThread(String runId,
          {int cursor = 0}) async =>
      const [];

  @override
  Future<({int id, String createdAt})> postChatMessage(
          String runId, String body) =>
      throw UnimplementedError();

  @override
  Future<void> initialize(String projectId, String pipelineId) async {}
  @override
  Future<List<PipelineRun>> listRuns() async => const [];
  @override
  Future<DagSnapshot> getDag(String runId) => throw UnimplementedError();
  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) =>
      throw UnimplementedError();
  @override
  Future<void> triggerRun() => throw UnimplementedError();
  @override
  Future<void> fetchPrompt(String runId, String nodeRunId) =>
      throw UnimplementedError();
  @override
  Future<NodeThreadHistory> fetchThreadHistory(
          String runId, String nodeId) async =>
      const NodeThreadHistory(nodeRunId: null, turns: []);
  @override
  Future<void> respondToHitlMessage(String runId, String nodeRunId,
          String response, {int turnIndex = 0}) =>
      throw UnimplementedError();
  @override
  Future<void> respondToHitlAccept(String runId, String nodeRunId,
          {int turnIndex = 0}) =>
      throw UnimplementedError();
  @override
  Future<void> respondToHitlReviewDecide(String runId, String nodeRunId,
          {required String decision,
          String? feedback,
          Object? editedOutput}) =>
      throw UnimplementedError();
  @override
  Future<void> fetchDraft(String runId, String nodeRunId) =>
      throw UnimplementedError();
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

// ── Helpers ───────────────────────────────────────────────────────────────────

const _project = Project(
  id: 'proj-1',
  name: 'Test Project',
  workspacePath: '/tmp/proj-1',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

/// Mounts [ThreadListDrawer] as the direct home so its content is immediately
/// visible without needing a gesture to open it.
Widget _buildDrawerHarness({
  required PipelineRun run,
  required _FakeIndicatorService service,
  required ChatIndicatorController controller,
}) {
  return MaterialApp(
    home: Scaffold(
      body: ThreadListDrawer(
        run: run,
        project: _project,
        monitorService: service,
        indicatorController: controller,
        currentUserId: _userId,
        // REQ-UI-091 AC 6: `onSelectNode` is now required -- the legacy
        // full-screen `NodeDetailScreen` fallback is gone, so this harness
        // (standing in for the All threads pane) supplies a no-op the same
        // shape `RunThreadsPane` uses.
        onSelectNode: (_, _) {},
      ),
    ),
  );
}

// ── Tests ──────────────────────────────────────────────────────────────────────

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('REQ-UI-040 thread list drawer', () {
    // TC-001: Thread list renders global row pinned first with unread badge.
    testWidgets(
      'TC-001: global thread row is pinned first with unread badge',
      (tester) async {
        final service = _FakeIndicatorService(
          threads: [_globalThread, _nodeThread],
        );
        final controller = ChatIndicatorController(
          service: service,
          currentUserId: _userId,
        );
        await controller.loadForRun(_runId);
        addTearDown(controller.dispose);
        addTearDown(service.dispose);

        final run =
            PipelineRun(id: _runId, runNumber: 1, branch: 'main', status: 'running', startedAt: '2026-01-01T00:00:00Z');

        await tester.pumpWidget(
            _buildDrawerHarness(run: run, service: service, controller: controller));
        await tester.pumpAndSettle();

        expect(find.byKey(ThreadListDrawer.globalRowKey), findsOneWidget);
        expect(
          find.byKey(
              ThreadListDrawer.unreadBadgeKey(_globalThread.threadKey)),
          findsOneWidget,
        );
      },
    );

    // TC-002: Per-node row rendered with unread badge.
    testWidgets(
      'TC-002: node thread row renders with unread badge',
      (tester) async {
        final service = _FakeIndicatorService(
          threads: [_globalThread, _nodeThread],
        );
        final controller = ChatIndicatorController(
          service: service,
          currentUserId: _userId,
        );
        await controller.loadForRun(_runId);
        addTearDown(controller.dispose);
        addTearDown(service.dispose);

        final run =
            PipelineRun(id: _runId, runNumber: 1, branch: 'main', status: 'running', startedAt: '2026-01-01T00:00:00Z');

        await tester.pumpWidget(
            _buildDrawerHarness(run: run, service: service, controller: controller));
        await tester.pumpAndSettle();

        await tester.dragFrom(
          tester.getCenter(find.byType(Scaffold)),
          const Offset(-300, 0),
        );
        await tester.pumpAndSettle();

        expect(
            find.byKey(ThreadListDrawer.nodeRowKey('node-build')),
            findsOneWidget);
        expect(
          find.byKey(
              ThreadListDrawer.unreadBadgeKey(_nodeThread.threadKey)),
          findsOneWidget,
        );
      },
    );

    // TC-003: unreadThreadCount drives the header badge count.
    testWidgets(
      'TC-003: unreadThreadCount equals number of threads with unread > 0',
      (tester) async {
        final service = _FakeIndicatorService(
          threads: [_globalThread, _nodeThread],
        );
        final controller = ChatIndicatorController(
          service: service,
          currentUserId: _userId,
        );
        await controller.loadForRun(_runId);
        addTearDown(controller.dispose);
        addTearDown(service.dispose);

        // Both threads have unreadCount > 0 → unreadThreadCount == 2.
        expect(controller.unreadThreadCount, 2);
      },
    );

    // TC-004: broadcast from another user increments unread on the global thread.
    testWidgets(
      'TC-004: broadcast from other user increments unread on global thread',
      (tester) async {
        final service = _FakeIndicatorService(
          threads: [
            const ChatThread(
              threadKey: 'global',
              kind: 'global',
              label: 'Pipeline run notes',
              unreadCount: 0,
            ),
          ],
        );
        final controller = ChatIndicatorController(
          service: service,
          currentUserId: _userId,
        );
        await controller.loadForRun(_runId);
        addTearDown(controller.dispose);
        addTearDown(service.dispose);

        expect(controller.unreadThreadCount, 0);

        service.pushBroadcast(ChatMessagePosted(
          runId: _runId,
          threadKind: 'global',
          messageId: 10,
          authorUserId: 'user-bob', // different user
          createdAt: '2026-01-01T11:00:00Z',
        ));
        await tester.pump(); // process stream event

        expect(controller.unreadThreadCount, 1);
        expect(controller.globalUnreadCount, 1);
      },
    );

    // TC-005: broadcast from own user does NOT increment unread (AC-006).
    testWidgets(
      'TC-005: own broadcast does not increment unread count (AC-006)',
      (tester) async {
        final service = _FakeIndicatorService(
          threads: [
            const ChatThread(
              threadKey: 'global',
              kind: 'global',
              label: 'Pipeline run notes',
              unreadCount: 0,
            ),
          ],
        );
        final controller = ChatIndicatorController(
          service: service,
          currentUserId: _userId, // _userId == 'user-alice'
        );
        await controller.loadForRun(_runId);
        addTearDown(controller.dispose);
        addTearDown(service.dispose);

        service.pushBroadcast(ChatMessagePosted(
          runId: _runId,
          threadKind: 'global',
          messageId: 11,
          authorUserId: _userId, // own message
          createdAt: '2026-01-01T11:01:00Z',
        ));
        await tester.pump();

        // Own broadcast does NOT increment unread.
        expect(controller.unreadThreadCount, 0);
        expect(controller.globalUnreadCount, 0);
      },
    );

    // TC-006: markThreadRead clears unread for the thread.
    testWidgets(
      'TC-006: markThreadRead clears unread count for the thread',
      (tester) async {
        final service = _FakeIndicatorService(
          threads: [_globalThread],
        );
        final controller = ChatIndicatorController(
          service: service,
          currentUserId: _userId,
        );
        await controller.loadForRun(_runId);
        addTearDown(controller.dispose);
        addTearDown(service.dispose);

        expect(controller.unreadThreadCount, 1);

        controller.markThreadRead('global');

        expect(controller.unreadThreadCount, 0);
        expect(controller.globalUnreadCount, 0);
      },
    );

    // TC-007: per-node unread count reported by unreadCountForNode.
    testWidgets(
      'TC-007: unreadCountForNode returns correct count for a node thread',
      (tester) async {
        final service = _FakeIndicatorService(
          threads: [_globalThread, _nodeThread],
        );
        final controller = ChatIndicatorController(
          service: service,
          currentUserId: _userId,
        );
        await controller.loadForRun(_runId);
        addTearDown(controller.dispose);
        addTearDown(service.dispose);

        expect(controller.unreadCountForNode('node-build'), 1);
        expect(controller.unreadCountForNode('node-other'), 0);
      },
    );

    // TC-008: listChatThreads failure degrades gracefully (no crash, 0 unread).
    testWidgets(
      'TC-008: listChatThreads failure shows 0 unread (graceful degradation)',
      (tester) async {
        final service = _FakeIndicatorService(failListThreads: true);
        final controller = ChatIndicatorController(
          service: service,
          currentUserId: _userId,
        );
        await controller.loadForRun(_runId);
        addTearDown(controller.dispose);
        addTearDown(service.dispose);

        expect(controller.unreadThreadCount, 0);
        expect(controller.threads, isEmpty);
      },
    );

    // TC-009: empty thread list shows empty state in drawer.
    testWidgets(
      'TC-009: empty thread list renders empty-state placeholder',
      (tester) async {
        final service = _FakeIndicatorService(threads: const []);
        final controller = ChatIndicatorController(
          service: service,
          currentUserId: _userId,
        );
        await controller.loadForRun(_runId);
        addTearDown(controller.dispose);
        addTearDown(service.dispose);

        final run =
            PipelineRun(id: _runId, runNumber: 1, branch: 'main', status: 'running', startedAt: '2026-01-01T00:00:00Z');

        await tester.pumpWidget(
            _buildDrawerHarness(run: run, service: service, controller: controller));
        await tester.pumpAndSettle();

        await tester.dragFrom(
          tester.getCenter(find.byType(Scaffold)),
          const Offset(-300, 0),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(ThreadListDrawer.emptyStateKey), findsOneWidget);
      },
    );

    // TC-010: loadForRun is idempotent for the same runId.
    testWidgets(
      'TC-010: calling loadForRun twice for the same run is idempotent',
      (tester) async {
        final service = _FakeIndicatorService(threads: [_globalThread]);
        final controller = ChatIndicatorController(
          service: service,
          currentUserId: _userId,
        );
        await controller.loadForRun(_runId);
        final countBefore = controller.threads.length;

        // Second call for the same run should short-circuit.
        await controller.loadForRun(_runId);
        expect(controller.threads.length, countBefore);

        controller.dispose();
        service.dispose();
      },
    );

    // TC-011 (bug-013): a node thread row is titled by the DAG node label, not
    // by the server-provided `label` (which is the latest hitl turn's prompt).
    // A multi-turn chat run would otherwise show a message as the thread title.
    testWidgets(
      'TC-011: node row title uses the DAG node label, not the turn prompt',
      (tester) async {
        // Real server shape for a chat node thread: `label` is a per-turn
        // prompt, `nodeId` is the DAG short id.
        const promptAsLabel = 'Ha! Convinced of what exactly?';
        const nodeThread = ChatThread(
          threadKey: 'nr-chat',
          kind: 'node',
          nodeId: 'chat',
          nodeRunId: 'nr-chat',
          label: promptAsLabel,
          unreadCount: 0,
        );
        final service = _FakeIndicatorService(threads: [nodeThread]);
        final controller = ChatIndicatorController(
          service: service,
          currentUserId: _userId,
        );
        await controller.loadForRun(_runId);
        addTearDown(controller.dispose);
        addTearDown(service.dispose);

        final run = PipelineRun(
          id: _runId,
          runNumber: 1,
          branch: 'main',
          status: 'running',
          startedAt: '2026-01-01T00:00:00Z',
        );
        const dag = DagSnapshot(
          runId: _runId,
          nodes: [
            DagNode(
              id: 'chat',
              label: 'Chat',
              kind: DagNodeKind.agent,
              state: DagNodeState.running,
            ),
          ],
          edges: [],
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ThreadListDrawer(
                run: run,
                project: _project,
                monitorService: service,
                indicatorController: controller,
                currentUserId: _userId,
                dag: dag,
                onSelectNode: (_, _) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Chat'), findsOneWidget);
        expect(find.text(promptAsLabel), findsNothing);
      },
    );
  });
}
