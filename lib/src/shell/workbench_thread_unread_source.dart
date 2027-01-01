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

import 'package:flutter/foundation.dart';

import '../chat/chat_indicator_controller.dart';
import '../models/hitl.dart';
import '../monitor/pipeline_monitor_api_service.dart';
import 'workbench_activity_controller.dart';

// REQ-UI-082 (DEV-002): the concrete [WorkbenchThreadUnreadSource] that
// closes the gap the previous `_NoOpThreadUnreadSource` placeholder left
// open. Per run declared via [trackRuns], it opens its own
// [PipelineMonitorApiService] (via [MonitorServiceFactory], the same
// callback `app.dart`/`workbench_shell.dart` already use to construct one
// per (projectId, pipelineId)) and reuses [ChatIndicatorController] --
// unread-thread aggregation is exactly what that controller already does
// for a single run inside `PipelineMonitorScreen` -- rather than
// re-implementing the seed-fetch-then-listen-to-broadcast logic here.
//
// [unreadThreadCount] sums each tracked run's own
// `ChatIndicatorController.unreadThreadCount` (threads with
// `unreadCount > 0` for that run). A run leaving the tracked set disposes
// its `ChatIndicatorController` and the `PipelineMonitorApiService` backing
// it, so no subscription or socket outlives the run it was opened for.
class RunningPipelinesThreadUnreadSource extends ChangeNotifier
    implements WorkbenchThreadUnreadSource {
  RunningPipelinesThreadUnreadSource({
    required MonitorServiceFactory monitorServiceFactory,
  }) : _monitorServiceFactory = monitorServiceFactory;

  final MonitorServiceFactory _monitorServiceFactory;

  final Map<String, _TrackedRun> _byRunId = {};
  bool _disposed = false;

  @override
  int get unreadThreadCount => _byRunId.values.fold(
    0,
    (sum, tracked) => sum + tracked.chatIndicator.unreadThreadCount,
  );

  @override
  List<WorkbenchRunThread> get threads => [
    for (final MapEntry(key: runId, value: tracked) in _byRunId.entries)
      for (final thread in tracked.chatIndicator.threads)
        (
          runId: runId,
          thread: thread,
          nodeName: tracked.nodeNames[thread.nodeId],
        ),
  ];

  @override
  bool get isLoaded => _byRunId.values.every((tracked) => tracked.isLoaded);

  @override
  Future<void> refresh() => Future.wait([
    for (final MapEntry(key: runId, value: tracked) in _byRunId.entries)
      tracked.reload(runId),
  ]);

  @override
  void markThreadRead(String runId, String threadKey) =>
      _byRunId[runId]?.chatIndicator.markThreadRead(threadKey);

  @override
  void trackRuns(Iterable<WorkbenchTrackedRun> runs) {
    final wanted = {for (final run in runs) run.runId: run};

    final noLongerTracked = _byRunId.keys
        .where((runId) => !wanted.containsKey(runId))
        .toList(growable: false);
    for (final runId in noLongerTracked) {
      _byRunId.remove(runId)?.dispose();
    }

    for (final run in wanted.values) {
      if (_byRunId.containsKey(run.runId)) continue;
      _startTracking(run);
    }

    if (noLongerTracked.isNotEmpty) _safeNotify();
  }

  void _startTracking(WorkbenchTrackedRun run) {
    final service = _monitorServiceFactory(run.projectId, run.pipelineId);
    final chatIndicator = ChatIndicatorController(service: service);
    final tracked = _TrackedRun(
      service: service,
      chatIndicator: chatIndicator,
      onChanged: _safeNotify,
    );
    _byRunId[run.runId] = tracked;
    unawaited(_connectAndSeed(run, tracked));
  }

  // Connects this run's own service and seeds its `ChatIndicatorController`
  // from `listChatThreads`. Errors (connection failure, an unreachable
  // server) are swallowed -- matching `ChatIndicatorController.loadForRun`'s
  // own non-fatal degrade-to-zero contract -- so one run's chat endpoint
  // being unavailable never surfaces as a workbench-wide crash.
  Future<void> _connectAndSeed(
    WorkbenchTrackedRun run,
    _TrackedRun tracked,
  ) async {
    try {
      await tracked.service.initialize(run.projectId, run.pipelineId);
      // The run may have left the tracked set (and been disposed) while
      // this connection was in flight -- bail out rather than seed an
      // already-disposed controller.
      if (!identical(_byRunId[run.runId], tracked)) return;
      tracked.listenForNewTurns(run.runId);
      await tracked.chatIndicator.loadForRun(run.runId);
      await tracked.loadNodeNames(run.runId);
    } catch (_) {
      // Non-fatal: this run's contribution to the aggregate stays at 0.
    } finally {
      tracked.isLoaded = true;
      if (identical(_byRunId[run.runId], tracked)) _safeNotify();
    }
  }

  void _safeNotify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final tracked in _byRunId.values) {
      tracked.dispose();
    }
    _byRunId.clear();
    super.dispose();
  }
}

/// One tracked run's live resources: the run-scoped monitor service and the
/// [ChatIndicatorController] reading unread state through it.
class _TrackedRun {
  _TrackedRun({
    required this.service,
    required this.chatIndicator,
    required VoidCallback onChanged,
  }) : _onChanged = onChanged {
    chatIndicator.addListener(_onChanged);
  }

  final PipelineMonitorApiService service;
  final ChatIndicatorController chatIndicator;
  final VoidCallback _onChanged;

  /// Whether the run's threads were read once, or could not be.
  bool isLoaded = false;

  /// The run's node labels by DAG id. The server labels a node thread with its
  /// latest prompt, so the name comes from the run's DAG.
  Map<String, String> nodeNames = const {};

  bool _disposed = false;
  StreamSubscription<HitlPendingItem>? _pendingSub;

  // `<node run>/<turn>` of every pending item seen: the server repeats the
  // broadcast for as long as the item waits.
  final Set<String> _seenTurns = {};

  /// A node's first turn starts its thread and a later one makes it unread.
  /// The server announces both only as `hitl.pending`, never as a chat message.
  void listenForNewTurns(String runId) {
    _pendingSub = service.hitlPending.listen((item) {
      if (item.runId != runId) return;
      if (!_seenTurns.add('${item.nodeRunId}/${item.turnIndex}')) return;
      unawaited(reload(runId));
    });
  }

  Future<void> reload(String runId) async {
    await chatIndicator.reload();
    await loadNodeNames(runId);
  }

  /// Reads the node labels when a node thread has none yet. Best effort: a
  /// thread without one is shown under its node id.
  Future<void> loadNodeNames(String runId) async {
    final isMissing = chatIndicator.threads.any(
      (thread) => !thread.isRunLevel && !nodeNames.containsKey(thread.nodeId),
    );
    if (_disposed || !isMissing) return;
    try {
      final dag = await service.getDag(runId);
      if (_disposed) return;
      nodeNames = {for (final node in dag.nodes) node.id: node.label};
      _onChanged();
    } catch (_) {
      // See above.
    }
  }

  void dispose() {
    _disposed = true;
    unawaited(_pendingSub?.cancel());
    chatIndicator.removeListener(_onChanged);
    chatIndicator.dispose();
    service.dispose();
  }
}
