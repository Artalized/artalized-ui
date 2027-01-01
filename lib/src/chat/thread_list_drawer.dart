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

import 'package:flutter/material.dart';

import '../models/chat_thread.dart';
import '../models/dag_snapshot.dart';
import '../models/pipeline_run.dart';
import '../models/project.dart';
import '../monitor/pipeline_monitor_api_service.dart';
import '../screens/global_chat_screen.dart';
import '../theme/app_tokens.dart';
import '../threads/thread_unread_badge.dart';
import 'chat_indicator_controller.dart';

/// Opens [runId]'s run-level thread, its notes, in the full-screen dialog;
/// completes when the user closes it.
Future<void> showRunNotes(
  BuildContext context, {
  required String runId,
  required PipelineMonitorApiService monitorService,
  required String? currentUserId,
}) => showDialog<void>(
  context: context,
  builder: (_) => Dialog.fullscreen(
    child: GlobalChatScreen(
      runId: runId,
      monitorService: monitorService,
      currentUserId: currentUserId,
    ),
  ),
);

// Thread-list panel for REQ-UI-040.
//
// REQ-UI-083 task-09 / REQ-UI-129: renders its list content directly (no
// `Drawer` wrapper) and no heading (REQ-BUG-027), hosted by the run monitor's All threads pane
// (`RunThreadsPane`) rather than as a modal. Shows the global "Pipeline run notes"
// thread pinned first, then per-node threads sorted by last_activity_at
// (most recent first). The global row still opens the existing full-screen
// `GlobalChatScreen` dialog.
//
// REQ-UI-091 AC 6: a node row's [onSelectNode] callback is now required --
// `RunThreadsPane` is this widget's only caller and always supplies its own
// inline-selection callback (routing the node's `NodeThreadView` into the
// pane itself), and the legacy full-screen `NodeDetailScreen` dialog this
// used to fall back to is gone.
class ThreadListDrawer extends StatelessWidget {
  const ThreadListDrawer({
    super.key,
    required this.run,
    required this.project,
    required this.monitorService,
    required this.indicatorController,
    required this.currentUserId,
    required this.onSelectNode,
    this.dag,
    this.scopedToDag = false,
  });

  final PipelineRun run;
  final Project project;
  final PipelineMonitorApiService monitorService;
  final ChatIndicatorController indicatorController;
  final String? currentUserId;
  final DagSnapshot? dag;

  // REQ-UI-113 AC-002: inside a sub-pipeline the list keeps only node threads
  // whose node belongs to [dag], the DAG of the scope on screen.
  final bool scopedToDag;

  // REQ-UI-083 task-09: a node thread row calls this so its `NodeThreadView`
  // renders inline in the pane (`RunThreadsPane`) rather than behind a
  // second modal surface.
  final void Function(String nodeId, String nodeLabel) onSelectNode;

  // Widget keys used by integration tests.
  static const drawerKey = Key('thread-list-drawer');
  static const globalRowKey = Key('thread-list-global-row');
  static Key nodeRowKey(String nodeId) => Key('thread-list-node-row-$nodeId');
  static Key unreadBadgeKey(String threadKey) =>
      Key('thread-list-unread-badge-$threadKey');
  static Key emptyStateKey = const Key('thread-list-empty');

  @override
  Widget build(BuildContext context) {
    final dagNodeIds = {for (final node in dag?.nodes ?? const <DagNode>[]) node.id};
    final threads = [
      for (final thread in indicatorController.threads)
        if (!scopedToDag ||
            thread.kind == 'global' ||
            dagNodeIds.contains(thread.nodeId ?? thread.threadKey))
          thread,
    ];

    return Material(
      key: drawerKey,
      color: context.tokens.colors.surface,
      child: SafeArea(
        child: threads.isEmpty
            ? Center(
                key: emptyStateKey,
                child: const Text(
                  'No messages yet.',
                  textAlign: TextAlign.center,
                ),
              )
            : ListView.builder(
                itemCount: threads.length,
                itemBuilder: (context, index) => _ThreadRow(
                  thread: threads[index],
                  run: run,
                  project: project,
                  monitorService: monitorService,
                  indicatorController: indicatorController,
                  currentUserId: currentUserId,
                  dag: dag,
                  onSelectNode: onSelectNode,
                ),
              ),
      ),
    );
  }
}

class _ThreadRow extends StatelessWidget {
  const _ThreadRow({
    required this.thread,
    required this.run,
    required this.project,
    required this.monitorService,
    required this.indicatorController,
    required this.currentUserId,
    required this.onSelectNode,
    this.dag,
  });

  final ChatThread thread;
  final PipelineRun run;
  final Project project;
  final PipelineMonitorApiService monitorService;
  final ChatIndicatorController indicatorController;
  final String? currentUserId;
  final DagSnapshot? dag;
  final void Function(String nodeId, String nodeLabel) onSelectNode;

  Key get _rowKey => thread.kind == 'global'
      ? ThreadListDrawer.globalRowKey
      : ThreadListDrawer.nodeRowKey(thread.nodeId ?? thread.threadKey);

  void _open(BuildContext context) {
    // Mark as read immediately so the badge clears optimistically.
    indicatorController.markThreadRead(thread.threadKey);

    // REQ-UI-083 task-09: this row no longer sits inside a modal `Drawer` --
    // it is content hosted by the dock (or, for a standalone caller, plain
    // page content) -- so there is no drawer route left to close here. The
    // former `Navigator.of(context).pop()` was removed with the rehome: in
    // the dock's non-modal presentation it would pop the enclosing screen's
    // own route instead of a drawer that no longer exists.
    if (thread.kind == 'global') {
      // REQ-UI-082 AC-005: still a modal dialog -- the global thread was
      // never a candidate for inline docking, only the per-node thread was.
      unawaited(
        showRunNotes(
          context,
          runId: run.id,
          monitorService: monitorService,
          currentUserId: currentUserId,
        ),
      );
      return;
    }

    // REQ-UI-091 AC 6: node selection always routes into the dock's inline
    // `NodeThreadView` -- the legacy full-screen `NodeDetailScreen` fallback
    // this used to have is gone.
    final nodeId = thread.nodeId ?? thread.threadKey;
    onSelectNode(nodeId, _resolveNodeLabel(nodeId));
  }

  String _resolveNodeLabel(String nodeId) {
    final node = dag?.nodes.where((n) => n.id == nodeId).firstOrNull;
    return node?.label ?? thread.label;
  }

  // Title shown in the thread-list row. For node threads, prefer the DAG node's
  // human label ("Chat") over `thread.label`: the server sources the node
  // thread's label from the latest hitl turn's `node_label`, which is the
  // turn's prompt text, so binding the row title to it would render a message
  // instead of the node name (bug-013). Falls back to `thread.label` when the
  // DAG (or the node) is not available.
  String get _displayLabel {
    if (thread.kind == 'global') {
      return thread.label;
    }
    return _resolveNodeLabel(thread.nodeId ?? thread.threadKey);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasUnread = thread.unreadCount > 0;

    return ListTile(
      key: _rowKey,
      onTap: () => _open(context),
      leading: Icon(
        thread.kind == 'global' ? Icons.chat_bubble_outline : Icons.forum_outlined,
        color: hasUnread
            ? context.tokens.colors.text
            : context.tokens.colors.textFaint,
      ),
      title: Text(
        _displayLabel,
        style: theme.textTheme.bodyMedium?.copyWith(
          fontWeight: hasUnread ? FontWeight.w600 : FontWeight.normal,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: thread.lastMessagePreview != null
          ? Text(
              thread.lastMessagePreview!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            )
          : (thread.kind == 'global'
              ? Text(
                  'Human-to-human notes for this run',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                )
              : null),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (thread.lastActivityAt != null)
            Text(
              _formatTimestamp(thread.lastActivityAt!),
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
              ),
            ),
          if (hasUnread) ...[
            const SizedBox(width: AppSpacing.xs),
            ThreadUnreadBadge(
              key: ThreadListDrawer.unreadBadgeKey(thread.threadKey),
              count: thread.unreadCount,
            ),
          ],
        ],
      ),
    );
  }

  String _formatTimestamp(String iso) {
    try {
      final dt = DateTime.parse(iso).toLocal();
      final now = DateTime.now();
      final diff = now.difference(dt);
      if (diff.inSeconds < 60) return 'now';
      if (diff.inMinutes < 60) return '${diff.inMinutes}m';
      if (diff.inHours < 24) return '${diff.inHours}h';
      return '${dt.day}/${dt.month}';
    } catch (_) {
      return '';
    }
  }
}
