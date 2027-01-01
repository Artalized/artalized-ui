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

/// REQ-BUG-039: the state of a service's long-lived server connection.
enum LiveConnectionState { connected, disconnected, reconnecting }

/// Mixed in by a run-list service whose connection can drop and come back.
/// A service without it (a fake, the demo) is always connected.
abstract mixin class LiveConnectionSource {
  Stream<LiveConnectionState> get connectionStates;
}

/// Waits between two reconnect attempts. Tests inject one they control.
typedef ReconnectDelay = Future<void> Function(Duration delay);

/// Restores a dropped connection: calls [attempt] with exponential backoff,
/// from 1 s doubling to 30 s, until it succeeds or [dispose] is called.
class Reconnector {
  Reconnector({required this.attempt, ReconnectDelay? delay}) : _delay = delay;

  /// Opens, authenticates and resubscribes a new connection; throws when it
  /// could not.
  final Future<void> Function() attempt;

  static const initialDelay = Duration(seconds: 1);
  static const maxDelay = Duration(seconds: 30);
  static const _attemptTimeout = Duration(seconds: 30);

  final ReconnectDelay? _delay;

  // The owning service's zone. A loss can be reported from the guarded zone a
  // socket listens in, and a future that fails in one error zone never reaches
  // a listener in another, so the loop always runs in the owner's.
  final Zone _zone = Zone.current;

  final _states = StreamController<LiveConnectionState>.broadcast();
  Timer? _timer;
  bool _running = false;
  bool _disposed = false;

  Stream<LiveConnectionState> get states => _states.stream;

  /// Starts reconnecting; a no-op while an earlier loss is still being mended.
  void connectionLost() {
    if (_running || _disposed) return;
    _running = true;
    _zone.run(() => unawaited(_reconnect()));
  }

  Future<void> _reconnect() async {
    _emit(LiveConnectionState.disconnected);
    var wait = initialDelay;
    while (!_disposed) {
      await _wait(wait);
      if (_disposed) return;
      _emit(LiveConnectionState.reconnecting);
      try {
        await attempt().timeout(_attemptTimeout);
        _running = false;
        _emit(LiveConnectionState.connected);
        return;
      } catch (_) {
        _emit(LiveConnectionState.disconnected);
        wait = wait * 2 > maxDelay ? maxDelay : wait * 2;
      }
    }
  }

  // A [Timer] rather than [Future.delayed] so [dispose] leaves none pending.
  Future<void> _wait(Duration duration) {
    final delay = _delay;
    if (delay != null) return delay(duration);
    final completer = Completer<void>();
    _timer = Timer(duration, completer.complete);
    return completer.future;
  }

  void _emit(LiveConnectionState state) {
    if (!_disposed) _states.add(state);
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _states.close();
  }
}
