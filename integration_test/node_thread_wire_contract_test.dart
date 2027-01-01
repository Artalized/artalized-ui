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

// Wire-contract regression for the node-thread load path (bug-012).
//
// These tests drive the REAL WebSocketPipelineMonitorApiService against a
// MockServer at the WebSocket boundary — the same transport + JSON
// serialization the app uses — rather than a hand-built ChatThread that already
// carries node_id. The original defect was that the server's `chat.threads`
// payload omitted `node_id`, so the parsed ChatThread had a null node id and the
// drawer sent an empty `node_id` on `hitl.history`, failing "Missing required
// field: node_id". A fixture that hard-codes node_id (as the prior mock did)
// cannot catch that; this test parses the server payload through the real client
// and asserts the id it derives is what the outgoing request actually carries.

import 'dart:async';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/mock_server.dart';

const _runId = 'run-wire-1';

// The `chat.threads` response shape the real server now emits: node threads
// carry a `node_id` (the DAG short id) and a `thread_key`. `label` is sourced
// server-side from the latest hitl turn's node_label (a prompt), on purpose —
// the client must NOT resurrect it as the request id.
Map<String, dynamic> _chatThreadsResponse(String runId) => {
      'type': 'chat.threads',
      'run_id': runId,
      'threads': [
        {
          'kind': 'global',
          'thread_key': 'global',
          'node_id': null,
          'node_run_id': null,
          'label': 'Run Notes',
          'unread_count': 0,
        },
        {
          'kind': 'node',
          'thread_key': 'nr-chat',
          'node_id': 'chat',
          'node_run_id': 'nr-chat',
          'label': 'Ha! Convinced of what exactly?',
          'last_message_preview': 'Ha! Convinced of what exactly?',
          'last_activity_at': '2026-01-01T00:00:03Z',
          'unread_count': 0,
        },
      ],
    };

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late MockServer server;
  late AuthController auth;
  late WebSocketPipelineMonitorApiService service;
  // Captures the `node_id` field of the `hitl.history` frame the client sends.
  Completer<String?>? historyNodeId;

  setUp(() async {
    server = await MockServer.start();
    server.respondTo('/health', (_) => const MockResponse(body: '{"status":"ok"}'));
    historyNodeId = Completer<String?>();

    server.respondToWebSocket('/', (session) async {
      // Auth handshake + project subscription performed by initialize().
      await session.receiveJson();
      session.sendJson({'type': 'auth_ok'});
      final sub = await session.receiveJson();
      session.sendJson({
        'type': 'runs_subscribed',
        'scope': sub['scope'],
        'scope_id': sub['scope_id'],
      });

      while (true) {
        final Map<String, dynamic> msg;
        try {
          msg = await session.receiveJson();
        } catch (_) {
          break;
        }
        switch (msg['type']) {
          case 'chat.list_threads':
            session.sendJson(_chatThreadsResponse(msg['run_id'] as String));
          case 'hitl.history':
            // Capture what the REAL client serialized, then echo a response so
            // fetchThreadHistory completes (it matches on the echoed node_id).
            if (!(historyNodeId!.isCompleted)) {
              historyNodeId!.complete(msg['node_id'] as String?);
            }
            session.sendJson({
              'type': 'hitl.history',
              'run_id': msg['run_id'],
              'node_id': msg['node_id'],
              'node_run_id': 'nr-chat',
              'turns': const <dynamic>[],
            });
        }
      }
    });

    auth = AuthController(FakeAuthClient(), sessionStore: null);
    await auth.login();
    service = WebSocketPipelineMonitorApiService(
      serverConfig: ServerConfig(initialUrl: server.url),
      authController: auth,
    );
    await service.initialize('proj-1', 'pipe-1');
  });

  tearDown(() async {
    service.dispose();
    await server.stop();
  });

  testWidgets(
    'bug-012: node thread parsed from the server payload carries a node id',
    (tester) async {
      final threads = await service.listChatThreads(_runId);
      final nodeThread =
          threads.firstWhere((t) => t.kind == 'node');

      // The client parsed node_id straight off the wire — not a fixture default.
      expect(nodeThread.nodeId, 'chat');
      expect(nodeThread.threadKey, 'nr-chat');
    },
  );

  testWidgets(
    'bug-012: opening the parsed thread sends node_id on hitl.history',
    (tester) async {
      final threads = await service.listChatThreads(_runId);
      final nodeThread = threads.firstWhere((t) => t.kind == 'node');

      // Derive the open-thread id exactly as ThreadListDrawer does, then issue
      // the real request through the service's own serialization.
      final openId = nodeThread.nodeId ?? nodeThread.threadKey;
      await service.fetchThreadHistory(_runId, openId);

      final sent = await historyNodeId!.future
          .timeout(const Duration(seconds: 5));
      // The outgoing frame carries the derived id — non-empty, matching the
      // node the server reported. Pre-fix (server omits node_id) this would be
      // empty and the server would reject "Missing required field: node_id".
      expect(sent, isNotNull);
      expect(sent, isNotEmpty);
      expect(sent, 'chat');
    },
  );
}
