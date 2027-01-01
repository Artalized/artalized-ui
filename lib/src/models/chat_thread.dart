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

// A single entry in the run-level thread list (REQ-UI-040).
//
// Returned by `chat.list_threads`. Represents either the global run-notes
// thread (kind == 'global') or a per-node side-channel thread (kind == 'node').
@immutable
class ChatThread {
  const ChatThread({
    required this.threadKey,
    required this.kind,
    this.nodeId,
    this.nodeRunId,
    required this.label,
    this.lastMessagePreview,
    this.lastActivityAt,
    required this.unreadCount,
  });

  // Server-assigned stable identifier for the thread.
  final String threadKey;

  // 'global' | 'node'
  final String kind;

  // Non-null when kind == 'node'. Stable DAG node id used to match canvas badges.
  final String? nodeId;

  // Non-null when kind == 'node'. Run-scoped id from chat_message_posted broadcasts.
  final String? nodeRunId;

  // Human-readable label. For global threads: "Pipeline run notes".
  // For node threads: the node's human-assigned label (never the UUID).
  final String label;

  // Truncated (~80 chars) body of the most recent message. Null when no
  // messages exist on this thread yet.
  final String? lastMessagePreview;

  // ISO-8601 timestamp of the most recent message. Null when no messages exist.
  final String? lastActivityAt;

  // Number of messages in this thread that the current user has not yet read.
  final int unreadCount;

  /// Whether this is the run's own notes thread rather than a node's.
  bool get isRunLevel => kind == 'global';

  /// Whether the thread holds anything. The server lists a run's notes thread
  /// before the first note is posted; until then it is not a conversation.
  bool get hasActivity =>
      !isRunLevel ||
      lastActivityAt != null ||
      lastMessagePreview != null ||
      unreadCount > 0;

  factory ChatThread.fromJson(Map<String, dynamic> json) {
    return ChatThread(
      threadKey: json['thread_key'] as String? ?? '',
      kind: json['kind'] as String? ?? 'global',
      nodeId: json['node_id'] as String?,
      nodeRunId: json['node_run_id'] as String?,
      label: json['label'] as String? ?? '',
      lastMessagePreview: json['last_message_preview'] as String?,
      lastActivityAt: json['last_activity_at'] as String?,
      unreadCount: (json['unread_count'] as num?)?.toInt() ?? 0,
    );
  }

  ChatThread copyWith({
    String? threadKey,
    String? kind,
    String? nodeId,
    String? nodeRunId,
    String? label,
    String? lastMessagePreview,
    String? lastActivityAt,
    int? unreadCount,
  }) {
    return ChatThread(
      threadKey: threadKey ?? this.threadKey,
      kind: kind ?? this.kind,
      nodeId: nodeId ?? this.nodeId,
      nodeRunId: nodeRunId ?? this.nodeRunId,
      label: label ?? this.label,
      lastMessagePreview: lastMessagePreview ?? this.lastMessagePreview,
      lastActivityAt: lastActivityAt ?? this.lastActivityAt,
      unreadCount: unreadCount ?? this.unreadCount,
    );
  }
}
