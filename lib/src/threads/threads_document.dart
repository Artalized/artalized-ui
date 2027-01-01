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
import 'package:provider/provider.dart';

import '../running/running_pipelines_controller.dart';
import '../shell/workbench_activity_controller.dart';
import '../theme/app_tokens.dart';
import '../widgets/empty_state.dart';
import '../widgets/error_notice.dart';
import '../widgets/relative_time.dart';
import '../widgets/skeleton.dart';
import '../widgets/truncated_name.dart';
import 'thread_unread_badge.dart';

/// REQ-BUG-026: the Threads destination's body on the desktop and the compact
/// shell: one row per thread of the project's live runs, unread ones first.
/// It reads the same per-run source the rail's Threads badge counts, so the
/// marked rows and the badge cannot disagree. The shell owns navigation and
/// passes it in.
class ThreadsDocument extends StatefulWidget {
  const ThreadsDocument({
    super.key,
    required this.onOpenThread,
    this.onBrowsePipelines,
  });

  final ValueChanged<WorkbenchThreadItem> onOpenThread;

  /// The empty state's action; without it the empty state offers none.
  final VoidCallback? onBrowsePipelines;

  static const listKey = Key('workbench-threads-document-list');
  static const emptyKey = Key('workbench-threads-document-empty');
  static const loadingKey = Key('workbench-threads-document-loading');
  static const errorKey = Key('workbench-threads-document-error');

  static Key rowKey(String runId, String threadKey) =>
      Key('workbench-threads-document-row-$runId-$threadKey');

  @override
  State<ThreadsDocument> createState() => _ThreadsDocumentState();
}

class _ThreadsDocumentState extends State<ThreadsDocument> {
  @override
  void initState() {
    super.initState();
    // The per-run lists were read when each run started being tracked; read
    // them again so the page opens on the server's current threads.
    final activity = context.read<WorkbenchActivityController>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(activity.refreshThreads());
    });
  }

  void _open(WorkbenchThreadItem item) {
    context.read<WorkbenchActivityController>().markThreadRead(item);
    widget.onOpenThread(item);
  }

  @override
  Widget build(BuildContext context) {
    final runningPipelines = context.watch<RunningPipelinesController>();
    final activity = context.watch<WorkbenchActivityController>();
    final initializationError = runningPipelines.initializationError;
    if (initializationError != null) {
      return Center(
        key: ThreadsDocument.errorKey,
        child: ErrorNotice(
          message: 'Could not connect to the server to load threads.',
          onRetry: () => unawaited(runningPipelines.retry()),
          details: initializationError,
        ),
      );
    }
    if (!runningPipelines.isInitialized || !activity.threadsLoaded) {
      return const SkeletonList(key: ThreadsDocument.loadingKey);
    }
    final items = activity.threadItems;
    if (items.isEmpty) {
      return EmptyState(
        key: ThreadsDocument.emptyKey,
        icon: Icons.forum_outlined,
        title: 'No threads yet',
        message:
            'A thread appears here when a live run asks for input or gets a '
            'run note.',
        actionLabel: widget.onBrowsePipelines == null
            ? null
            : 'Browse pipelines',
        onAction: widget.onBrowsePipelines,
      );
    }
    return ListView.builder(
      key: ThreadsDocument.listKey,
      itemCount: items.length,
      itemBuilder: (context, index) =>
          _ThreadRow(item: items[index], onTap: () => _open(items[index])),
    );
  }
}

class _ThreadRow extends StatelessWidget {
  _ThreadRow({required this.item, required this.onTap})
    : super(key: ThreadsDocument.rowKey(item.runId, item.thread.threadKey));

  final WorkbenchThreadItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    final textTheme = Theme.of(context).textTheme;
    final thread = item.thread;
    final isUnread = thread.unreadCount > 0;
    final mutedStyle = textTheme.bodySmall?.copyWith(color: colors.textMuted);
    final lastActivityAt = thread.lastActivityAt;
    final preview = thread.lastMessagePreview;
    return ListTile(
      onTap: onTap,
      leading: Icon(
        thread.isRunLevel ? Icons.chat_bubble_outline : Icons.forum_outlined,
        color: isUnread ? colors.text : colors.textFaint,
      ),
      title: Text(
        item.nodeName ?? 'Run notes',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: textTheme.bodyMedium?.copyWith(
          fontWeight: isUnread ? FontWeight.w600 : FontWeight.normal,
        ),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: TruncatedName(item.pipelineName, style: mutedStyle),
              ),
              Text(' · ${item.runIdentity}', style: mutedStyle),
              if (lastActivityAt != null) ...[
                Text(' · ', style: mutedStyle),
                RelativeTimestamp(lastActivityAt, style: mutedStyle),
              ],
            ],
          ),
          if (preview != null && preview.isNotEmpty)
            Text(
              preview,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: mutedStyle,
            ),
        ],
      ),
      trailing: isUnread ? ThreadUnreadBadge(count: thread.unreadCount) : null,
    );
  }
}
