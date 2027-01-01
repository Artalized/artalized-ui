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

import 'package:artalized_ui/src/monitor/pipeline_monitor_api_service.dart';
import 'package:artalized_ui/src/models/chat_message.dart';
import 'package:artalized_ui/src/models/chat_thread.dart';
import 'package:artalized_ui/src/models/dag_snapshot.dart';
import 'package:artalized_ui/src/models/hitl.dart';
import 'package:artalized_ui/src/models/hitl_draft.dart';
import 'package:artalized_ui/src/models/node_output.dart';
import 'package:artalized_ui/src/models/pipeline_run.dart';
import 'package:artalized_ui/src/shell/workbench_thread_unread_source.dart';
import 'package:flutter_test/flutter_test.dart';

const _run1 = (runId: 'run-1', projectId: 'proj-1', pipelineId: 'pipeline-1');
const _run2 = (runId: 'run-2', projectId: 'proj-1', pipelineId: 'pipeline-2');

void main() {
  group('RunningPipelinesThreadUnreadSource', () {
    late Map<String, _FakeMonitorService> servicesByRunId;
    late RunningPipelinesThreadUnreadSource source;

    // Keyed by (projectId, pipelineId) so the factory hands back the one
    // fake service seeded for whichever run is being tracked -- tests key
    // their fakes by run id for readability and this indexes into that map
    // via the pipelineId, which is 1:1 with runId in every case below.
    _FakeMonitorService factory(String projectId, String pipelineId) {
      final service = servicesByRunId.values.firstWhere(
        (s) => s.pipelineId == pipelineId,
      );
      service.constructCount++;
      return service;
    }

    setUp(() {
      servicesByRunId = {
        'run-1': _FakeMonitorService(pipelineId: 'pipeline-1'),
        'run-2': _FakeMonitorService(pipelineId: 'pipeline-2'),
      };
      source = RunningPipelinesThreadUnreadSource(
        monitorServiceFactory: factory,
      );
    });

    tearDown(() {
      source.dispose();
    });

    test('starts at zero with nothing tracked', () {
      expect(source.unreadThreadCount, 0);
    });

    test(
      'seeding a tracked run with an unread thread reflects in '
      'unreadThreadCount',
      () async {
        servicesByRunId['run-1']!.threadsToReturn = [
          const ChatThread(
            threadKey: 'global',
            kind: 'global',
            label: 'Run notes',
            unreadCount: 2,
          ),
        ];

        source.trackRuns([_run1]);
        await _flush();

        expect(source.unreadThreadCount, 1);
      },
    );

    test(
      'a chatMessagePosted broadcast updating unread state updates the '
      'count live',
      () async {
        servicesByRunId['run-1']!.threadsToReturn = [
          const ChatThread(
            threadKey: 'global',
            kind: 'global',
            label: 'Run notes',
            unreadCount: 0,
          ),
        ];
        source.trackRuns([_run1]);
        await _flush();
        expect(source.unreadThreadCount, 0);

        var notified = false;
        source.addListener(() => notified = true);

        servicesByRunId['run-1']!.emitChatMessagePosted(
          const ChatMessagePosted(
            runId: 'run-1',
            threadKind: 'global',
            messageId: 1,
            authorUserId: 'someone-else',
            createdAt: '2026-05-12T10:00:00Z',
          ),
        );
        await _flush();

        expect(source.unreadThreadCount, 1);
        expect(notified, isTrue);
      },
    );

    test(
      'removing a run from the tracked set stops counting it and disposes '
      'its subscription',
      () async {
        servicesByRunId['run-1']!.threadsToReturn = [
          const ChatThread(
            threadKey: 'global',
            kind: 'global',
            label: 'Run notes',
            unreadCount: 3,
          ),
        ];
        source.trackRuns([_run1]);
        await _flush();
        expect(source.unreadThreadCount, 1);

        source.trackRuns(const []);
        await _flush();

        expect(source.unreadThreadCount, 0);
        // The run's monitor service (and the subscription it backed) was
        // torn down rather than left open.
        expect(servicesByRunId['run-1']!.disposed, isTrue);
      },
    );

    test('aggregates unread threads across multiple tracked runs', () async {
      servicesByRunId['run-1']!.threadsToReturn = [
        const ChatThread(
          threadKey: 'global',
          kind: 'global',
          label: 'Run notes',
          unreadCount: 1,
        ),
      ];
      servicesByRunId['run-2']!.threadsToReturn = [
        const ChatThread(
          threadKey: 'global',
          kind: 'global',
          label: 'Run notes',
          unreadCount: 1,
        ),
        const ChatThread(
          threadKey: 'node-a',
          kind: 'node',
          nodeId: 'a',
          label: 'Node A',
          unreadCount: 4,
        ),
      ];

      source.trackRuns([_run1, _run2]);
      await _flush();

      // run-1 contributes 1 unread thread; run-2 contributes 2 (both of its
      // threads carry unreadCount > 0).
      expect(source.unreadThreadCount, 3);
    });

    test(
      'a run whose service fails to initialize degrades to zero rather '
      'than throwing',
      () async {
        servicesByRunId['run-1']!.initializeError = StateError('offline');

        source.trackRuns([_run1]);
        await _flush();

        expect(source.unreadThreadCount, 0);
      },
    );

    test('trackRuns is idempotent for an unchanged set', () async {
      servicesByRunId['run-1']!.threadsToReturn = [
        const ChatThread(
          threadKey: 'global',
          kind: 'global',
          label: 'Run notes',
          unreadCount: 1,
        ),
      ];
      source.trackRuns([_run1]);
      await _flush();
      expect(servicesByRunId['run-1']!.constructCount, 1);

      source.trackRuns([_run1]);
      await _flush();

      // No redundant service/subscription was opened for the same run.
      expect(servicesByRunId['run-1']!.constructCount, 1);
      expect(source.unreadThreadCount, 1);
    });

    group('threads (REQ-BUG-026)', () {
      ChatThread gate(int unread) => ChatThread(
        threadKey: 'nr-gate',
        kind: 'node',
        nodeId: 'gate',
        nodeRunId: 'nr-gate',
        label: 'Ship it?',
        unreadCount: unread,
      );

      test('is loaded once every tracked run was read or could not be', () async {
        servicesByRunId['run-2']!.initializeError = StateError('offline');
        expect(source.isLoaded, isTrue);

        source.trackRuns([_run1, _run2]);
        expect(source.isLoaded, isFalse);
        await _flush();

        expect(source.isLoaded, isTrue);
      });

      test('names a node thread after its DAG node', () async {
        servicesByRunId['run-1']!
          ..threadsToReturn = [gate(1)]
          ..dagNodes = const [
            DagNode(
              id: 'gate',
              label: 'Release gate',
              kind: DagNodeKind.hitl,
              state: DagNodeState.hitlNeeded,
            ),
          ];
        source.trackRuns([_run1]);
        await _flush();

        final (:runId, :thread, :nodeName) = source.threads.single;
        expect((runId, thread.threadKey, nodeName), (
          'run-1',
          'nr-gate',
          'Release gate',
        ));
      });

      test('a read node thread stays read over a refresh, until a new turn', () async {
        final service = servicesByRunId['run-1']!..threadsToReturn = [gate(2)];
        source.trackRuns([_run1]);
        await _flush();
        expect(source.unreadThreadCount, 1);

        source.markThreadRead('run-1', 'nr-gate');
        await source.refresh();
        expect(source.unreadThreadCount, 0);

        service.threadsToReturn = [gate(3)];
        await source.refresh();
        expect(source.threads.single.thread.unreadCount, 1);

        source.markThreadRead('run-1', 'nr-gate');
        await source.refresh();
        expect(source.unreadThreadCount, 0);
      });

      test('a repeated hitl.pending broadcast reads the threads once', () async {
        final service = servicesByRunId['run-1']!;
        source.trackRuns([_run1]);
        await _flush();
        final before = service.listCalls;

        service.threadsToReturn = [gate(1)];
        const item = HitlPendingItem(
          runId: 'run-1',
          nodeId: 'gate',
          nodeRunId: 'nr-gate',
          nodeLabel: 'Ship it?',
          timestamp: '2026-01-01T00:00:00Z',
        );
        service
          ..emitPending(item)
          ..emitPending(item);
        await _flush();

        expect(service.listCalls, before + 1);
        expect(source.unreadThreadCount, 1);
      });
    });
  });
}

Future<void> _flush() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

// Minimal fake covering the full `PipelineMonitorApiService` surface --
// only `initialize`, `listChatThreads`, `chatMessagePosted` and `dispose`
// are exercised by `RunningPipelinesThreadUnreadSource`/`ChatIndicatorController`;
// every other member throws or returns an empty default.
class _FakeMonitorService implements PipelineMonitorApiService {
  _FakeMonitorService({required this.pipelineId});

  final String pipelineId;
  int constructCount = 0;
  bool disposed = false;

  List<ChatThread> threadsToReturn = const [];
  Object? initializeError;
  int listCalls = 0;
  List<DagNode>? dagNodes;

  final _chatPosted = StreamController<ChatMessagePosted>.broadcast();
  final _pending = StreamController<HitlPendingItem>.broadcast();

  void emitPending(HitlPendingItem item) => _pending.add(item);

  void emitChatMessagePosted(ChatMessagePosted event) =>
      _chatPosted.add(event);

  @override
  Future<void> initialize(String projectId, String pipelineId) async {
    if (initializeError != null) throw initializeError!;
  }

  @override
  Future<List<ChatThread>> listChatThreads(String runId) async {
    listCalls++;
    return threadsToReturn;
  }

  @override
  Stream<ChatMessagePosted> get chatMessagePosted => _chatPosted.stream;

  @override
  void dispose() {
    disposed = true;
    _chatPosted.close();
    _pending.close();
  }

  // -- Mostly unused surface below. --

  @override
  Future<List<PipelineRun>> listRuns() async => const [];

  @override
  Future<DagSnapshot> getDag(String runId) async => switch (dagNodes) {
    final nodes? => DagSnapshot(runId: runId, nodes: nodes, edges: const []),
    null => throw UnimplementedError(),
  };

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
  Stream<HitlPendingItem> get hitlPending => _pending.stream;

  @override
  Stream<HitlPromptChunk> get hitlPromptChunks => const Stream.empty();

  @override
  Future<void> fetchPrompt(String runId, String nodeRunId) async {}

  @override
  Future<NodeThreadHistory> fetchThreadHistory(
    String runId,
    String nodeId,
  ) async => const NodeThreadHistory(nodeRunId: null, turns: []);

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
  Future<void> subscribeRun(String runId) async {}

  @override
  Future<void> unsubscribeRun(String runId) async {}
}
