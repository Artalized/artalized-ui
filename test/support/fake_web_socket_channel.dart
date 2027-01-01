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
import 'dart:convert';

import 'package:artalized_ui/src/auth/auth_client.dart';
import 'package:artalized_ui/src/auth/auth_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// An in-memory [WebSocketChannel]: records what the client sends and lets the
/// test push server frames and drop the connection.
class FakeWebSocketChannel implements WebSocketChannel {
  FakeWebSocketChannel(this._onFrame);

  final void Function(FakeWebSocketChannel, Map<String, dynamic>) _onFrame;
  final _incoming = StreamController<dynamic>();

  /// Every frame the client sent, decoded.
  final sent = <Map<String, dynamic>>[];

  List<Map<String, dynamic>> sentOfType(String type) =>
      sent.where((frame) => frame['type'] == type).toList();

  void push(Map<String, dynamic> frame) {
    if (!_incoming.isClosed) _incoming.add(jsonEncode(frame));
  }

  /// Closes the connection from the server side.
  void drop([int? code]) {
    closeCode ??= code;
    if (!_incoming.isClosed) unawaited(_incoming.close());
  }

  @override
  int? closeCode;

  void receive(String raw) {
    final frame = jsonDecode(raw) as Map<String, dynamic>;
    sent.add(frame);
    _onFrame(this, frame);
  }

  @override
  Stream<dynamic> get stream => _incoming.stream;

  @override
  late final WebSocketSink sink = _FakeSink(this);

  @override
  Future<void> get ready => Future.value();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSink implements WebSocketSink {
  _FakeSink(this._channel);

  final FakeWebSocketChannel _channel;

  @override
  void add(dynamic data) => _channel.receive(data as String);

  @override
  Future<void> close([int? closeCode, String? closeReason]) async =>
      _channel.drop();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A scripted server: one [FakeWebSocketChannel] per connection, and a backoff
/// whose waits the test releases by hand.
class FakeRunServer {
  final channels = <FakeWebSocketChannel>[];

  /// While true every new connection is closed before it authenticates.
  bool down = false;

  /// While true the server no longer knows the client's sign-in.
  bool refusesSession = false;

  /// Whether the client may see who wants to sign in, and who does.
  bool ownsServer = true;
  final requests = <Map<String, dynamic>>[];

  /// Run rows `runs.list` answers with.
  final runs = <Map<String, dynamic>>[];

  /// While false `runs.list` requests stay unanswered.
  bool answerRunsList = true;

  final delays = <Duration>[];
  final _waits = <Completer<void>>[];

  WebSocketConnector get connector => (_) {
    final channel = FakeWebSocketChannel(_handle);
    channels.add(channel);
    if (down) channel.drop();
    return channel;
  };

  Future<void> delay(Duration duration) {
    delays.add(duration);
    final completer = Completer<void>();
    _waits.add(completer);
    return completer.future;
  }

  /// Lets the pending backoff wait elapse.
  Future<void> elapse() async {
    if (_waits.isNotEmpty) _waits.removeAt(0).complete();
    await pumpEventQueue();
  }

  static Map<String, dynamic> run(
    String id,
    int number,
    String status, {
    String pipelineId = 'p1',
  }) => {
    'id': id,
    'run_number': number,
    'pipeline_id': pipelineId,
    'branch_name': 'main',
    'status': status,
    'start_timestamp': '2026-01-01T00:${'$number'.padLeft(2, '0')}:00Z',
  };

  void _handle(FakeWebSocketChannel channel, Map<String, dynamic> frame) {
    if (down) return;
    switch (frame['type']) {
      case 'resume':
        channel.push(
          refusesSession
              ? {'type': 'auth_error', 'error': 'Unknown or expired session'}
              : {'type': 'auth_ok'},
        );
      case 'accounts.subscribe':
        channel.push(
          ownsServer
              ? {'type': 'accounts.subscribed', 'requests': requests}
              : {'type': 'error', 'code': 'not_authorized'},
        );
      case 'runs.subscribe':
        channel.push({
          'type': 'runs_subscribed',
          'scope': frame['scope'],
          'scope_id': frame['scope_id'],
        });
      case 'list_pipelines':
        channel.push({
          'type': 'pipelines_list',
          'pipelines': [
            {'id': 'p1', 'pipeline_config': 'p1.yaml', 'status': 'registered'},
          ],
        });
      case 'runs.list':
        if (!answerRunsList) return;
        final statuses = (frame['statuses'] as List?)?.cast<String>();
        channel.push({
          'type': 'runs_list',
          'request_id': frame['request_id'],
          'runs': [
            for (final row in runs)
              if ((frame['pipeline_id'] == null ||
                      row['pipeline_id'] == frame['pipeline_id']) &&
                  (statuses == null || statuses.contains(row['status'])))
                row,
          ],
          'has_more': false,
        });
    }
  }
}

class _NoopAuthClient implements AuthClient {
  @override
  Future<AuthResult> login() async =>
      const AuthResult(token: 'test-token', userId: 'tester');

  @override
  Future<void> logout() async {}
}

class _TokenAuthController extends AuthController {
  _TokenAuthController() : super(_NoopAuthClient());

  @override
  String? get token => 'test-token';
}

/// A signed-in [AuthController].
AuthController signedInAuth() => _TokenAuthController();
