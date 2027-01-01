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

// A single message in the global (run-level) chat thread.
// The [id] is the server-assigned integer primary key; negative values
// are reserved for locally-generated optimistic messages that have not yet
// been acknowledged by the server.
@immutable
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.runId,
    required this.authorUserId,
    required this.authorDisplayName,
    required this.body,
    required this.createdAt,
    this.isOptimistic = false,
  });

  final int id;
  final String runId;
  final String authorUserId;

  // Display name resolved from auth profile; falls back to [authorUserId]
  // when the server does not supply a human-readable name.
  final String authorDisplayName;

  final String body;

  // ISO-8601 timestamp string as returned by the server.
  final String createdAt;

  // True for locally-created messages that have been appended to the list
  // before the server acknowledges the post. Cleared when the server
  // returns the real id via the chat.message_posted response.
  final bool isOptimistic;

  factory ChatMessage.fromJson(Map<String, dynamic> json, String runId) {
    final authorUserId = json['author_user_id'] as String? ?? '';
    return ChatMessage(
      id: (json['id'] as num).toInt(),
      runId: runId,
      authorUserId: authorUserId,
      authorDisplayName:
          json['display_name'] as String? ?? authorUserId,
      body: json['body'] as String? ?? '',
      createdAt: json['created_at'] as String? ?? '',
    );
  }

  ChatMessage copyWith({
    int? id,
    String? runId,
    String? authorUserId,
    String? authorDisplayName,
    String? body,
    String? createdAt,
    bool? isOptimistic,
  }) {
    return ChatMessage(
      id: id ?? this.id,
      runId: runId ?? this.runId,
      authorUserId: authorUserId ?? this.authorUserId,
      authorDisplayName: authorDisplayName ?? this.authorDisplayName,
      body: body ?? this.body,
      createdAt: createdAt ?? this.createdAt,
      isOptimistic: isOptimistic ?? this.isOptimistic,
    );
  }
}

// Payload of the server-pushed chat_message_posted broadcast.
// The full message body is omitted — clients fetch new messages via
// chat.get_thread with a cursor when this arrives.
@immutable
class ChatMessagePosted {
  const ChatMessagePosted({
    required this.runId,
    required this.threadKind,
    this.nodeRunId,
    required this.messageId,
    required this.authorUserId,
    required this.createdAt,
  });

  final String runId;

  // 'global' | 'node'
  final String threadKind;

  // Non-null when threadKind == 'node'.
  final String? nodeRunId;

  final int messageId;
  final String authorUserId;
  final String createdAt;

  factory ChatMessagePosted.fromJson(Map<String, dynamic> json) {
    final thread = json['thread'] as Map<String, dynamic>? ?? const {};
    final message = json['message'] as Map<String, dynamic>? ?? const {};
    return ChatMessagePosted(
      runId: json['run_id'] as String,
      threadKind: thread['kind'] as String? ?? 'global',
      nodeRunId: thread['node_run_id'] as String?,
      messageId: (message['id'] as num).toInt(),
      authorUserId: message['author_user_id'] as String? ?? '',
      createdAt: message['created_at'] as String? ?? '',
    );
  }
}
