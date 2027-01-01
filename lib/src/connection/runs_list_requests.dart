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

import '../pipelines/pipeline_api_service.dart';

/// REQ-BUG-039: the `runs.list` requests in flight on one connection, each
/// matched to its reply by the `request_id` the server echoes.
class RunsListRequests {
  final Map<String, Completer<Map<String, dynamic>>> _pending = {};
  int _sequence = 0;

  /// Registers a request. Its id starts with [prefix], by which [failFirst]
  /// finds it; [reply] completes with the whole `runs_list` message.
  ({String id, Future<Map<String, dynamic>> reply}) open([
    String prefix = 'runs-',
  ]) {
    final id = '$prefix${_sequence++}';
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;
    return (id: id, reply: completer.future);
  }

  /// Completes the request a `runs_list` message answers. A server that does
  /// not echo the id can only be understood while one request is pending; with
  /// more, they are all failed rather than guessed at or left hanging.
  void complete(Map<String, dynamic> message) {
    final id = message['request_id'] as String?;
    if (id != null) {
      _pending.remove(id)?.complete(message);
    } else if (_pending.length == 1) {
      _pending.remove(_pending.keys.single)!.complete(message);
    } else {
      failAll(
        PipelineApiException(
          'The server did not say which run list it answered. '
          'Update the server.',
        ),
      );
    }
  }

  /// Fails the request [id]; false when no such request is pending.
  bool fail(String id, Object error) {
    final completer = _pending.remove(id);
    completer?.completeError(error);
    return completer != null;
  }

  /// Fails the oldest request whose id starts with [prefix].
  bool failFirst(String prefix, Object error) {
    final id = _pending.keys.where((id) => id.startsWith(prefix)).firstOrNull;
    return id != null && fail(id, error);
  }

  void failAll(Object error) {
    final completers = _pending.values.toList();
    _pending.clear();
    for (final completer in completers) {
      completer.completeError(error);
    }
  }
}
