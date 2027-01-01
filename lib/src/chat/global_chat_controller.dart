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
import '../monitor/pipeline_monitor_api_service.dart';

enum GlobalChatLoadState { idle, loading, ready, error }

// Manages the global (run-level) chat thread for [GlobalChatScreen].
//
// On [initialize]: fetches the full thread history, subscribes to
// [chatMessagePosted] broadcasts, and issues [markChatRead] for the latest
// visible message so the unread counter in REQ-UI-040 reflects zero.
//
// Optimistic send: [postMessage] appends the message to the list immediately
// with a locally-generated negative id, then calls [postChatMessage] on the
// service. When the server response arrives the optimistic entry is replaced
// with the real id/timestamp. Incoming broadcasts for the same id are
// suppressed (deduplication by id).
//
// Live appends: when a [chatMessagePosted] broadcast arrives for the active
// run's global thread, [_fetchNewMessages] is called with the current highest
// known id as cursor; this returns only messages we have not yet seen and
// appends them without re-fetching the full history (AC-004).
class GlobalChatController extends ChangeNotifier {
  GlobalChatController({
    required PipelineMonitorApiService service,
    required this.runId,
    this.currentUserId,
  }) : _service = service;

  final PipelineMonitorApiService _service;
  final String runId;
  final String? currentUserId;

  StreamSubscription<ChatMessagePosted>? _broadcastSub;

  GlobalChatLoadState loadState = GlobalChatLoadState.idle;
  String? loadError;

  final List<ChatMessage> _messages = [];

  bool _isPosting = false;
  String? _postError;

  // Locally-generated negative ids for optimistic messages.
  int _nextOptimisticId = -1;

  // The highest server-assigned message id we have received; used as cursor
  // when fetching incremental updates on broadcast.
  int _highestMessageId = 0;

  List<ChatMessage> get messages => List.unmodifiable(_messages);

  bool get isPosting => _isPosting;

  String? get postError => _postError;

  Future<void> initialize() async {
    loadState = GlobalChatLoadState.loading;
    loadError = null;
    notifyListeners();

    try {
      final history = await _service.getGlobalThread(runId);
      _messages
        ..clear()
        ..addAll(history);
      _highestMessageId =
          history.isEmpty ? 0 : history.last.id;

      _broadcastSub =
          _service.chatMessagePosted.listen(_onBroadcast);

      if (history.isNotEmpty) {
        // Fire-and-forget; a mark_read failure is non-fatal (the server
        // keeps the counter accurate on the next broadcast cycle).
        _service
            .markChatRead(runId, 'global', _highestMessageId)
            .ignore();
      }

      loadState = GlobalChatLoadState.ready;
    } catch (error) {
      loadError = error.toString();
      loadState = GlobalChatLoadState.error;
    }
    notifyListeners();
  }

  Future<void> postMessage(String body) async {
    final trimmed = body.trim();
    if (trimmed.isEmpty || _isPosting) {
      return;
    }

    _isPosting = true;
    _postError = null;

    final tempId = _nextOptimisticId--;
    final optimistic = ChatMessage(
      id: tempId,
      runId: runId,
      authorUserId: currentUserId ?? '',
      authorDisplayName: currentUserId ?? '',
      body: trimmed,
      createdAt: DateTime.now().toUtc().toIso8601String(),
      isOptimistic: true,
    );
    _messages.add(optimistic);
    notifyListeners();

    try {
      final (:id, :createdAt) =
          await _service.postChatMessage(runId, trimmed);
      final idx = _messages.indexWhere((m) => m.id == tempId);
      if (idx != -1) {
        _messages[idx] = optimistic.copyWith(
          id: id,
          createdAt: createdAt,
          isOptimistic: false,
        );
      }
      if (id > _highestMessageId) {
        _highestMessageId = id;
      }
    } catch (error) {
      _messages.removeWhere((m) => m.id == tempId);
      _postError = error is PipelineMonitorApiException
          ? error.message
          : error.toString();
    } finally {
      _isPosting = false;
      notifyListeners();
    }
  }

  void clearPostError() {
    if (_postError == null) {
      return;
    }
    _postError = null;
    notifyListeners();
  }

  void _onBroadcast(ChatMessagePosted event) {
    if (event.runId != runId || event.threadKind != 'global') {
      return;
    }
    // Already reconciled from our own optimistic send — skip.
    if (_messages.any((m) => m.id == event.messageId)) {
      return;
    }
    _fetchNewMessages();
  }

  Future<void> _fetchNewMessages() async {
    try {
      final incoming =
          await _service.getGlobalThread(runId, cursor: _highestMessageId);
      var changed = false;
      for (final m in incoming) {
        if (!_messages.any((existing) => existing.id == m.id)) {
          _messages.add(m);
          if (m.id > _highestMessageId) {
            _highestMessageId = m.id;
          }
          changed = true;
        }
      }
      if (changed) {
        notifyListeners();
      }
    } catch (_) {
      // Incremental fetch failures are silent; the panel shows what it has.
    }
  }

  @override
  void dispose() {
    _broadcastSub?.cancel();
    super.dispose();
  }
}
