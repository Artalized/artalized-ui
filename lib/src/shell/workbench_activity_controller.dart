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

import 'package:flutter/foundation.dart';

import '../incidents/incidents_controller.dart';
import '../models/chat_thread.dart';
import '../models/pipeline_run.dart';
import '../running/running_pipelines_controller.dart';

// REQ-UI-082: supplies the workspace-wide unread-thread aggregate that
// [WorkbenchActivityController] cannot derive from [RunningPipelinesController]
// or [IncidentsController] alone.
//
// Per the requirement's recorded refinement decision, thread listing stays
// run-scoped (`PipelineMonitorApiService.listChatThreads` /
// `ChatIndicatorController.unreadThreadCount`) — no workspace-wide
// `threads.list` is added. Aggregating the count therefore needs its own
// per-run subscriptions, a genuinely separate concern from composing the
// controllers this file's controller already depends on. This interface is
// the seam a concrete per-run implementation plugs into, so the activity
// controller stays decoupled from how that aggregation is wired.
abstract class WorkbenchThreadUnreadSource implements Listenable {
  /// Aggregate count of threads with `unreadCount > 0` across every run
  /// currently declared via [trackRuns].
  int get unreadThreadCount;

  /// REQ-BUG-026: every thread of the tracked runs -- the set
  /// [unreadThreadCount] counts over, read ones included.
  List<WorkbenchRunThread> get threads;

  /// Whether every tracked run's thread list has been read once (or could not
  /// be), so that an empty [threads] means there are none.
  bool get isLoaded;

  /// Reads every tracked run's thread list again.
  Future<void> refresh();

  /// Counts [threadKey] of [runId] as read from here on.
  void markThreadRead(String runId, String threadKey);

  /// Declares the full current set of runs to aggregate over. Called
  /// whenever the tracked run set changes; implementations reconcile their
  /// own per-run subscriptions against it (start new, stop removed).
  /// Idempotent — safe to call redundantly with an unchanged set.
  ///
  /// Carries [WorkbenchTrackedRun.projectId]/[WorkbenchTrackedRun.pipelineId]
  /// alongside the run id -- not just the bare id -- because a concrete
  /// implementation needs both to construct the
  /// `PipelineMonitorApiService` a run's threads are read through
  /// (`MonitorServiceFactory` is keyed by project + pipeline, not by run).
  void trackRuns(Iterable<WorkbenchTrackedRun> runs);
}

/// Identifies one live run for [WorkbenchThreadUnreadSource.trackRuns]: the
/// minimal (runId, projectId, pipelineId) triple a concrete source needs to
/// resolve that run's threads, without coupling the interface to
/// [RunningPipelineRow] itself.
typedef WorkbenchTrackedRun = ({
  String runId,
  String projectId,
  String pipelineId,
});

/// One thread of a tracked run. `nodeName` is the DAG label of a node thread's
/// node, null for the run-level thread or while the label is unknown.
typedef WorkbenchRunThread = ({
  String runId,
  ChatThread thread,
  String? nodeName,
});

/// REQ-BUG-026: one row of the Threads destination: a thread with the live run
/// it belongs to.
@immutable
class WorkbenchThreadItem {
  const WorkbenchThreadItem({
    required this.runId,
    required this.pipelineId,
    required this.pipelineName,
    required this.runNumber,
    required this.thread,
    this.nodeName,
  });

  final String runId;
  final String pipelineId;
  final String pipelineName;
  final int runNumber;
  final ChatThread thread;

  /// The node the thread belongs to; null for the run-level thread.
  final String? nodeName;

  String get runIdentity =>
      runIdentityLabel(runNumber: runNumber, runId: runId);
}

/// One entry in [WorkbenchActivityController.waitingForYouItems]: a run
/// paused on a `hitl_needed` node, awaiting human input.
@immutable
class WorkbenchWaitingItem {
  const WorkbenchWaitingItem({
    required this.runId,
    required this.pipelineName,
    required this.nodeId,
    required this.nodeName,
  });

  final String runId;
  final String pipelineName;

  /// The DAG short id of the waiting node -- what a consumer opening the run
  /// must pass as the initial selection. Distinct from [nodeName], which is
  /// a display label and is not a valid selection key (bug-001).
  final String nodeId;

  final String nodeName;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WorkbenchWaitingItem &&
          runId == other.runId &&
          pipelineName == other.pipelineName &&
          nodeId == other.nodeId &&
          nodeName == other.nodeName;

  @override
  int get hashCode => Object.hash(runId, pipelineName, nodeId, nodeName);
}

// REQ-UI-082: composes the workbench's four live activity aggregates —
// active run count (AC-004), open incident count (AC-001, AC-004), unread
// thread count (AC-001, AC-004) and the waiting-for-you set (AC-002,
// AC-004) — from controllers that already own the underlying subscriptions,
// rather than opening any new one of its own. See this task's Rationale for
// why: no new server message is added for the thread/HITL aggregates, and
// duplicating a subscription `RunningPipelinesController` /
// `IncidentsController` already hold would both double wire traffic and
// violate the project's "Single Source of Truth per Concern" principle.
class WorkbenchActivityController extends ChangeNotifier {
  WorkbenchActivityController({
    required RunningPipelinesController runningPipelines,
    required IncidentsController incidents,
    required WorkbenchThreadUnreadSource threadUnread,
  }) : _runningPipelines = runningPipelines,
       _incidents = incidents,
       _threadUnread = threadUnread {
    _runningPipelines.addListener(_onRunningPipelinesChanged);
    _incidents.addListener(_onSourceChanged);
    _threadUnread.addListener(_onSourceChanged);
    // Seed the thread-unread source with whatever runs are already tracked
    // at construction time, rather than waiting for the first change.
    _onRunningPipelinesChanged();
  }

  final RunningPipelinesController _runningPipelines;
  final IncidentsController _incidents;
  final WorkbenchThreadUnreadSource _threadUnread;

  bool _disposed = false;

  int get activeRunCount => _runningPipelines.runningRuns.length;

  int get openIncidentCount => _incidents.openCount;

  int get unreadThreadCount => _threadUnread.unreadThreadCount;

  /// Runs paused on at least one `hitl_needed` node, one entry per waiting
  /// node — a run with two waiting nodes contributes two entries. Derived
  /// from `RunningPipelineRow.hitlNeededNodes`, which
  /// `RunningPipelinesController` already tracks per run.
  ///
  /// REQ-BUG-013 SHELL-12: sourced from `runningRuns` sorted oldest-first
  /// (ascending `startedAt`, tie-broken by `runId`), the same rule the
  /// sidebar's Runs section applies -- `runningRuns` itself is documented
  /// newest-first, so iterating it directly would insert a newly-waiting run
  /// above existing rows here too.
  List<WorkbenchWaitingItem> get waitingForYouItems {
    final rows = List.of(_runningPipelines.runningRuns)
      ..sort((a, b) {
        final byStart = a.run.startedAt.compareTo(b.run.startedAt);
        return byStart != 0 ? byStart : a.runId.compareTo(b.runId);
      });
    final items = <WorkbenchWaitingItem>[];
    for (final row in rows) {
      for (final node in row.hitlNeededNodes) {
        items.add(
          WorkbenchWaitingItem(
            runId: row.runId,
            pipelineName: row.pipelineName,
            nodeId: node.shortId,
            nodeName: node.name,
          ),
        );
      }
    }
    return items;
  }

  int get waitingForYouCount => waitingForYouItems.length;

  bool get threadsLoaded => _threadUnread.isLoaded;

  /// REQ-BUG-026: the threads of the live runs, unread ones first and then
  /// most recent activity first. The unread ones among them number
  /// [unreadThreadCount]: both read the same source.
  List<WorkbenchThreadItem> get threadItems {
    final rowsByRunId = {
      for (final row in _runningPipelines.runningRuns) row.runId: row,
    };
    final items = <WorkbenchThreadItem>[];
    for (final (:runId, :thread, :nodeName) in _threadUnread.threads) {
      final row = rowsByRunId[runId];
      if (row == null || !thread.hasActivity) continue;
      items.add(
        WorkbenchThreadItem(
          runId: runId,
          pipelineId: row.pipelineId,
          pipelineName: row.pipelineName,
          runNumber: row.run.runNumber,
          thread: thread,
          nodeName: thread.isRunLevel
              ? null
              : nodeName ?? thread.nodeId ?? thread.label,
        ),
      );
    }
    return items..sort(_compareThreadItems);
  }

  static int _compareThreadItems(WorkbenchThreadItem a, WorkbenchThreadItem b) {
    final aUnread = a.thread.unreadCount > 0;
    if (aUnread != b.thread.unreadCount > 0) return aUnread ? -1 : 1;
    final byActivity = (b.thread.lastActivityAt ?? '').compareTo(
      a.thread.lastActivityAt ?? '',
    );
    if (byActivity != 0) return byActivity;
    final byRun = a.runId.compareTo(b.runId);
    return byRun != 0
        ? byRun
        : a.thread.threadKey.compareTo(b.thread.threadKey);
  }

  Future<void> refreshThreads() => _threadUnread.refresh();

  void markThreadRead(WorkbenchThreadItem item) =>
      _threadUnread.markThreadRead(item.runId, item.thread.threadKey);

  void _onRunningPipelinesChanged() {
    _threadUnread.trackRuns(
      _runningPipelines.runningRuns.map(
        (row) => (
          runId: row.runId,
          projectId: row.projectId,
          pipelineId: row.pipelineId,
        ),
      ),
    );
    _safeNotify();
  }

  void _onSourceChanged() => _safeNotify();

  void _safeNotify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _runningPipelines.removeListener(_onRunningPipelinesChanged);
    _incidents.removeListener(_onSourceChanged);
    _threadUnread.removeListener(_onSourceChanged);
    super.dispose();
  }
}
