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
import 'dart:io';

import 'package:artalized_ui/src/auth/auth_client.dart';
import 'package:artalized_ui/src/auth/auth_controller.dart';
import 'package:artalized_ui/src/config/server_config.dart';
import 'package:artalized_ui/src/monitor/pipeline_monitor_api_service.dart';
import 'package:artalized_ui/src/monitor/web_socket_pipeline_monitor_api_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// REQ-UI-083 bug-002: an `error` frame must fail only the request it names.
///
/// A real loopback socket is used rather than a fake channel because the whole
/// defect lives in the JSON envelope: the client has to put a `request_id` on
/// the wire and read the echoed one back off it, and a fake that hands the
/// service pre-built maps would skip exactly that round trip.
class _StubServer {
  _StubServer._(this._server, this._onMessage);

  final HttpServer _server;
  final void Function(WebSocket socket, Map<String, dynamic> message)
      _onMessage;

  final List<Map<String, dynamic>> received = [];

  String get httpUrl => 'http://127.0.0.1:${_server.port}';

  static Future<_StubServer> start(
    void Function(WebSocket socket, Map<String, dynamic> message) onMessage,
  ) async {
    final httpServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final stub = _StubServer._(httpServer, onMessage);
    httpServer.listen((request) async {
      try {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.listen((raw) {
          final message = jsonDecode(raw as String) as Map<String, dynamic>;
          stub.received.add(message);
          if (message['type'] == 'resume') {
            socket.add(jsonEncode({
              'type': 'auth_ok',
              'session_token': 'test-token',
              'user_id': 'tester',
              'principal': 'user',
            }));
            return;
          }
          stub._onMessage(socket, message);
        });
      } catch (_) {
        // Torn down with force:true, so an in-flight upgrade can legitimately
        // fail; `listen` discards the callback's future, so swallowing here
        // keeps that off whichever test happens to be running.
      }
    });
    return stub;
  }

  Future<void> stop() => _server.close(force: true);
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

void main() {
  test('the service remembers per run whether this account may answer',
      () async {
    late final _StubServer server;
    server = await _StubServer.start((socket, message) {
      if (message['type'] == 'runs.subscribe') {
        socket.add(jsonEncode({
          'type': 'runs_subscribed',
          'scope': message['scope'],
          'scope_id': message['scope_id'],
          if (message['scope_id'] == 'run-followed') 'can_answer': false,
        }));
      }
    });
    addTearDown(server.stop);
    final service = WebSocketPipelineMonitorApiService(
      serverConfig: ServerConfig(initialUrl: server.httpUrl),
      authController: _TokenAuthController(),
    );
    addTearDown(service.dispose);
    await service.initialize('proj-1', 'pipeline-1');

    await service.subscribeRun('run-followed');
    await service.subscribeRun('run-of-older-server');

    expect(service.mayAnswerRun('run-followed'), isFalse);
    expect(service.mayAnswerRun('run-of-older-server'), isTrue);
  });

  test(
    'bug-002: a correlated error fails only the request it names, leaving a '
    'concurrent request free to succeed',
    () async {
      // The live reproduction: the Thread tab and the bottom panel each open
      // their own request for the same node. The server rejects one of them;
      // the other genuinely succeeds and must be seen to succeed.
      late final _StubServer server;
      server = await _StubServer.start((socket, message) {
        switch (message['type'] as String?) {
          case 'runs.subscribe':
            socket.add(jsonEncode({
              'type': 'runs_subscribed',
              'scope': message['scope'],
              'scope_id': message['scope_id'],
            }));
          case 'hitl.history':
            // The rejected request -- the server echoes the id back on error,
            // which is what makes the failure attributable.
            socket.add(jsonEncode({
              'type': 'error',
              'message': "Unknown message type: 'hitl.history'",
              'request_id': message['request_id'],
            }));
          case 'hitl.respond.message':
            // The genuinely-successful request, answered after the error above
            // has already been delivered.
            socket.add(jsonEncode({'type': 'hitl.respond.message_ok'}));
        }
      });
      addTearDown(server.stop);

      final service = WebSocketPipelineMonitorApiService(
        serverConfig: ServerConfig(initialUrl: server.httpUrl),
        authController: _TokenAuthController(),
      );
      addTearDown(service.dispose);
      await service.initialize('proj-1', 'pipeline-1');

      final history = service.fetchThreadHistory('run-1', 'ask_destination');
      final reply = service.respondToHitlMessage(
        'run-1',
        'node-run-1',
        'Rome',
      );

      await expectLater(history, throwsA(isA<PipelineMonitorApiException>()));
      // Before the fix this expectation failed: the anonymous error frame for
      // hitl.history completed *every* outstanding completer with an error, so
      // a message the server had accepted surfaced to the user as a send
      // failure.
      await expectLater(reply, completes);

      final requestIds = server.received
          .where((m) => m['type'] != 'resume')
          .map((m) => m['request_id'])
          .toList();
      expect(
        requestIds.every((id) => id is String && id.isNotEmpty),
        isTrue,
        reason: 'every one-shot request must carry a correlation id',
      );
      expect(
        requestIds.toSet().length,
        requestIds.length,
        reason: 'correlation ids must be unique per request',
      );
    },
  );

  test(
    'bug-002: an error frame naming no request still fails everything '
    'outstanding, so an older server cannot hang the client',
    () async {
      late final _StubServer server;
      server = await _StubServer.start((socket, message) {
        switch (message['type'] as String?) {
          case 'runs.subscribe':
            socket.add(jsonEncode({
              'type': 'runs_subscribed',
              'scope': message['scope'],
              'scope_id': message['scope_id'],
            }));
          case 'runs.list':
            socket.add(jsonEncode({
              'type': 'error',
              'message': 'boom',
            }));
        }
      });
      addTearDown(server.stop);

      final service = WebSocketPipelineMonitorApiService(
        serverConfig: ServerConfig(initialUrl: server.httpUrl),
        authController: _TokenAuthController(),
      );
      addTearDown(service.dispose);
      await service.initialize('proj-1', 'pipeline-1');

      final runs = service.listRuns();
      final dag = service.getDag('run-1');

      await expectLater(runs, throwsA(isA<PipelineMonitorApiException>()));
      await expectLater(dag, throwsA(isA<PipelineMonitorApiException>()));
    },
  );

  test(
    'bug-006: a stale run\'s hitl.history reply does not settle a newer '
    'run\'s request for a node id the two runs share',
    () async {
      // Reproduces the live sequence: Run A's history is in flight for node
      // X; before its reply lands, the caller switches to Run B and requests
      // the SAME node id X (nodes share ids across runs of one pipeline).
      // The stub defers both replies until it has seen both requests, then
      // answers Run A's (stale) request first and Run B's (fresh) request
      // second -- the ordering the live bug depends on, since it is the
      // later-arriving reply that must win.
      late final _StubServer server;
      WebSocket? runASocket;
      Map<String, dynamic>? runARequest;
      WebSocket? runBSocket;
      Map<String, dynamic>? runBRequest;
      final bothRequested = Completer<void>();
      server = await _StubServer.start((socket, message) {
        switch (message['type'] as String?) {
          case 'runs.subscribe':
            socket.add(jsonEncode({
              'type': 'runs_subscribed',
              'scope': message['scope'],
              'scope_id': message['scope_id'],
            }));
          case 'hitl.history':
            if (message['run_id'] == 'run-a') {
              runASocket = socket;
              runARequest = message;
            } else {
              runBSocket = socket;
              runBRequest = message;
            }
            if (runARequest != null && runBRequest != null) {
              bothRequested.complete();
            }
        }
      });
      addTearDown(server.stop);

      final service = WebSocketPipelineMonitorApiService(
        serverConfig: ServerConfig(initialUrl: server.httpUrl),
        authController: _TokenAuthController(),
      );
      addTearDown(service.dispose);
      await service.initialize('proj-1', 'pipeline-1');

      final runAHistory = service.fetchThreadHistory('run-a', 'node-x');
      final runBHistory = service.fetchThreadHistory('run-b', 'node-x');

      // Wait until the stub has observed both requests before replying, so
      // run-b's request has already overwritten the client's pending
      // run/node fields by the time run-a's reply is delivered.
      await bothRequested.future.timeout(const Duration(seconds: 10));

      runASocket!.add(jsonEncode({
        'type': 'hitl.history',
        'run_id': 'run-a',
        'node_id': 'node-x',
        'node_run_id': 'stale-run-a-node-run',
        'turns': <Map<String, dynamic>>[],
      }));
      await pumpEventQueue();
      runBSocket!.add(jsonEncode({
        'type': 'hitl.history',
        'run_id': 'run-b',
        'node_id': 'node-x',
        'node_run_id': 'fresh-run-b-node-run',
        'turns': <Map<String, dynamic>>[],
      }));

      // run-b's history must resolve from run-b's own reply, identified by
      // its distinct node_run_id -- never from run-a's stale payload, which
      // is the cross-run leak bug-006 describes.
      final runBResult = await runBHistory;
      expect(runBResult.nodeRunId, 'fresh-run-b-node-run');

      // run-a's own completer is still pending after its reply arrived,
      // because the fix ignores that reply (it no longer matches the
      // then-current pending run/node fields, which by then point at
      // run-b). This documents the accepted trade-off named in the fix: a
      // superseded request's caller is left unsettled rather than risking a
      // cross-run leak -- exactly mirroring the pre-existing node-id-only
      // guard's behavior for a stale node switch.
      expect(runAHistory, doesNotComplete);
    },
  );

  // REQ-UI-113 bug-001 / bug-005: `runs.dag` and `hitl.history` carry the
  // optional `variable_scope`, and concurrent DAG requests settle off their
  // own replies.
  Map<String, dynamic> dagReply(String runId, String scope, String nodeId) => {
        'type': 'run_dag',
        'dag': {
          'run_id': runId,
          'variable_scope': scope,
          'nodes': [
            {'id': nodeId, 'type': 'script', 'name': nodeId, 'run_state': null},
          ],
          'edges': <Map<String, dynamic>>[],
        },
      };

  test(
    'bug-001: a top-level and a scoped runs.dag in flight together each '
    'resolve from their own reply, whatever order the replies arrive in',
    () async {
      final pendingRequests = <Map<String, dynamic>>[];
      late final _StubServer server;
      WebSocket? dagSocket;
      server = await _StubServer.start((socket, message) {
        switch (message['type'] as String?) {
          case 'runs.subscribe':
            socket.add(jsonEncode({
              'type': 'runs_subscribed',
              'scope': message['scope'],
              'scope_id': message['scope_id'],
            }));
          case 'runs.dag':
            dagSocket = socket;
            pendingRequests.add(message);
        }
      });
      addTearDown(server.stop);
      final service = WebSocketPipelineMonitorApiService(
        serverConfig: ServerConfig(initialUrl: server.httpUrl),
        authController: _TokenAuthController(),
      );
      addTearDown(service.dispose);
      await service.initialize('proj-1', 'pipeline-1');

      final top = service.getDag('run-1');
      final scoped = service.getScopedDag('run-1', 'run-1/child');
      while (pendingRequests.length < 2) {
        await pumpEventQueue();
      }
      dagSocket!.add(jsonEncode(dagReply('run-1', 'run-1/child', 'inner_node')));
      dagSocket!.add(jsonEncode(dagReply('run-1', 'run-1', 'outer_node')));

      expect((await scoped).nodes.single.id, 'inner_node');
      expect((await top).nodes.single.id, 'outer_node');
    },
  );

  test(
    'bug-005: scoped requests put variable_scope on the wire and the '
    'top-level requests omit it',
    () async {
      late final _StubServer server;
      server = await _StubServer.start((socket, message) {
        switch (message['type'] as String?) {
          case 'runs.subscribe':
            socket.add(jsonEncode({
              'type': 'runs_subscribed',
              'scope': message['scope'],
              'scope_id': message['scope_id'],
            }));
          case 'runs.dag':
            socket.add(jsonEncode(dagReply(
              message['run_id'] as String,
              (message['variable_scope'] as String?) ??
                  message['run_id'] as String,
              'n',
            )));
          case 'hitl.history':
            socket.add(jsonEncode({
              'type': 'hitl.history',
              'run_id': message['run_id'],
              'node_id': message['node_id'],
              'node_run_id': message['variable_scope'] ?? 'top-node-run',
              'turns': <Map<String, dynamic>>[],
            }));
        }
      });
      addTearDown(server.stop);
      final service = WebSocketPipelineMonitorApiService(
        serverConfig: ServerConfig(initialUrl: server.httpUrl),
        authController: _TokenAuthController(),
      );
      addTearDown(service.dispose);
      await service.initialize('proj-1', 'pipeline-1');

      await service.getDag('run-1');
      await service.getScopedDag('run-1', 'run-1/child');
      final topHistory = await service.fetchThreadHistory('run-1', 'ask');
      final scopedHistory =
          await service.fetchScopedThreadHistory('run-1', 'ask', 'run-1/child');

      Map<String, dynamic> sent(String type, {required bool scoped}) =>
          server.received.firstWhere((m) =>
              m['type'] == type && m.containsKey('variable_scope') == scoped);
      expect(sent('runs.dag', scoped: true)['variable_scope'], 'run-1/child');
      expect(sent('runs.dag', scoped: false), isNot(contains('variable_scope')));
      expect(
          sent('hitl.history', scoped: true)['variable_scope'], 'run-1/child');
      expect(sent('hitl.history', scoped: false),
          isNot(contains('variable_scope')));
      // The scoped request was not coalesced into the earlier top-level one.
      expect(topHistory.nodeRunId, 'top-node-run');
      expect(scopedHistory.nodeRunId, 'run-1/child');
    },
  );
}
