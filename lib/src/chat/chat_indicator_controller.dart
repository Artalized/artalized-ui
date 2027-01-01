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

import '../models/chat_message.dart';
import '../models/chat_thread.dart';
import '../monitor/pipeline_monitor_api_service.dart';

// Manages the run-level chat indicator state for REQ-UI-040.
//
// Loaded once per run via [loadForRun]. Applies [ChatMessagePosted] broadcast
// deltas directly — does NOT re-fetch [listChatThreads] on every event (AC-006).
//
// Exposes [threads] for the thread-list drawer, [unreadThreadCount] for the
// header badge, and [unreadCountForNode] for per-node canvas badges.
class ChatIndicatorController extends ChangeNotifier {
  ChatIndicatorController({
    required PipelineMonitorApiService service,
    this.currentUserId,
  }) : _service = service;

  final PipelineMonitorApiService _service;
  final String? currentUserId;

  StreamSubscription<ChatMessagePosted>? _broadcastSub;

  String? _runId;
  final List<ChatThread> _threads = [];
  bool _loaded = false;
  bool _disposed = false;

  // REQ-BUG-026: node threads opened here, with the unread count the server
  // reported at that moment. The server counts a node thread's turns since the
  // last `chat.mark_read`, which no client sends for one (it needs a turn id
  // the client never receives), so without this a reload would report the
  // turns just read as unread again.
  final Map<String, int> _readCountByThreadKey = {};

  List<ChatThread> get threads => List.unmodifiable(_threads);

  // Number of threads with unread_count > 0 (drives the AppBar badge).
  int get unreadThreadCount =>
      _threads.where((t) => t.unreadCount > 0).length;

  // Unread message count for the global thread (for direct access).
  int get globalUnreadCount {
    final t = _threads.where((t) => t.kind == 'global').firstOrNull;
    return t?.unreadCount ?? 0;
  }

  // Unread message count for a specific node's thread.
  // Returns 0 when no node thread is tracked (no unread, or no thread exists).
  int unreadCountForNode(String nodeId) {
    final t =
        _threads.where((t) => t.kind == 'node' && t.nodeId == nodeId).firstOrNull;
    return t?.unreadCount ?? 0;
  }

  // Re-loads the thread list for [runId], cancelling any prior subscription.
  // Errors are swallowed — the indicator degrades to 0 unread rather than
  // crashing the monitor screen if the chat endpoint is unavailable.
  Future<void> loadForRun(String runId) async {
    if (_runId == runId && _loaded) {
      return;
    }
    _runId = runId;
    _loaded = false;
    _threads.clear();
    _readCountByThreadKey.clear();
    _broadcastSub?.cancel();
    _broadcastSub = null;
    notifyListeners();

    try {
      final fetched = await _service.listChatThreads(runId);
      _threads
        ..clear()
        ..addAll(fetched);
      _loaded = true;
      _broadcastSub = _service.chatMessagePosted.listen(_onBroadcast);
    } catch (_) {
      // Non-fatal: indicators stay at 0.
      _loaded = true;
    }
    notifyListeners();
  }

  // Reads the thread list of the loaded run again, keeping what is shown while
  // the request runs and when it fails.
  Future<void> reload() async {
    final runId = _runId;
    if (runId == null || !_loaded) return;
    try {
      final fetched = await _service.listChatThreads(runId);
      if (_disposed || _runId != runId) return;
      _threads
        ..clear()
        ..addAll(fetched.map(_withoutReadTurns));
      notifyListeners();
    } catch (_) {
      // Non-fatal: the last known threads stay.
    }
  }

  ChatThread _withoutReadTurns(ChatThread thread) {
    final readCount = _readCountByThreadKey[thread.threadKey];
    if (readCount == null) return thread;
    if (thread.unreadCount < readCount) {
      // The server moved its own read marker; its count stands.
      _readCountByThreadKey.remove(thread.threadKey);
      return thread;
    }
    return thread.copyWith(unreadCount: thread.unreadCount - readCount);
  }

  // Decrements unread count for a thread when the user opens it.
  // Called by the thread-list drawer and the GlobalChatScreen/NodeDetailScreen
  // on successful [markChatRead].
  void markThreadRead(String threadKey) {
    final idx = _threads.indexWhere((t) => t.threadKey == threadKey);
    if (idx == -1) return;
    final unreadCount = _threads[idx].unreadCount;
    if (unreadCount == 0) return;
    if (!_threads[idx].isRunLevel) {
      _readCountByThreadKey[threadKey] =
          (_readCountByThreadKey[threadKey] ?? 0) + unreadCount;
    }
    _threads[idx] = _threads[idx].copyWith(unreadCount: 0);
    notifyListeners();
  }

  void _onBroadcast(ChatMessagePosted event) {
    if (event.runId != _runId) return;

    final isOwnMessage = currentUserId != null &&
        event.authorUserId == currentUserId;

    // Locate the matching thread entry.
    int idx;
    if (event.threadKind == 'global') {
      idx = _threads.indexWhere((t) => t.kind == 'global');
    } else {
      // Match by nodeRunId when the broadcast carries one.
      idx = _threads.indexWhere(
          (t) => t.kind == 'node' && t.nodeRunId == event.nodeRunId);
    }

    if (idx == -1) {
      // Thread not yet in the list (first ever message on this thread).
      // Re-fetch so the drawer shows it without requiring a manual reload.
      unawaited(reload());
      return;
    }

    final current = _threads[idx];
    final newUnread =
        isOwnMessage ? current.unreadCount : current.unreadCount + 1;

    _threads[idx] = current.copyWith(
      unreadCount: newUnread,
      lastActivityAt: event.createdAt,
    );
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _broadcastSub?.cancel();
    super.dispose();
  }
}
