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

// A question that offers choices shows them as buttons, and a tap answers it
// with the chosen value in one step.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/req_ui_096_fakes.dart';

const _contentBlocks = [
  {'type': 'text', 'text': 'How would you like to travel?'},
  {
    'type': 'choice',
    'options': [
      {'label': 'By car', 'value': 'driving'},
      'Train',
    ],
  },
];

const _options = [
  HitlChoiceOption(label: 'By car', value: 'driving'),
  HitlChoiceOption(label: 'Train', value: 'Train'),
];

/// Serves the waiting node's thread as one unanswered turn with choices.
class _ChoiceService extends FakeWaitingMonitorService
    with HitlChoiceAnswering {
  final List<String> answers = [];

  @override
  Future<NodeThreadHistory> fetchThreadHistory(
    String runId,
    String nodeId,
  ) async => const NodeThreadHistory(
    nodeRunId: waitingNodeRunId,
    turns: [
      NodeThreadTurn(
        turnIndex: 0,
        prompt: 'How would you like to travel?',
        choices: _options,
      ),
    ],
  );

  @override
  Future<void> respondToHitlChoice(
    String runId,
    String nodeRunId,
    String choice, {
    int turnIndex = 0,
  }) async => answers.add(choice);
}

Future<void> _pumpThread(
  WidgetTester tester,
  PipelineMonitorApiService service,
) async {
  await setSurface(tester, const Size(1400, 900));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: NodeThreadView(
          runId: 'run-1',
          nodeId: waitingNodeId,
          monitorService: service,
          initialStatus: NodeRunStatus.hitlNeeded,
          initialPending: fixturePendingItem(),
          manageSubscription: false,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('choices are read from a turn and from a final prompt chunk', () {
    final turn = NodeThreadTurn.fromJson(const {
      'turn_index': 0,
      'prompt': 'How would you like to travel?',
      'content_blocks': _contentBlocks,
    });
    final chunk = HitlPromptChunk.fromJson(const {
      'run_id': 'run-1',
      'node_run_id': waitingNodeRunId,
      'content': '',
      'is_final': true,
      'content_blocks': _contentBlocks,
    });

    expect(turn.choices, _options);
    expect(chunk.choices, _options);
    expect(HitlChoiceOption.fromContentBlocks(null), isEmpty);
  });

  testWidgets('tapping a choice answers with its value', (tester) async {
    final service = _ChoiceService();
    await _pumpThread(tester, service);

    expect(find.byKey(NodeThreadView.inputFieldKey), findsOneWidget);
    await tester.tap(find.byKey(NodeThreadView.choiceKey('driving')));
    await tester.pumpAndSettle();

    expect(service.answers, ['driving']);
    expect(find.byKey(NodeThreadView.choiceKey('driving')), findsNothing);
    expect(find.text('By car'), findsOneWidget);
  });

  test('a choice goes out as selected_choice on the accept verb', () async {
    final accepted = Completer<Map<String, dynamic>>();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((raw) {
        final message = jsonDecode(raw as String) as Map<String, dynamic>;
        if (message['type'] == 'resume') {
          socket.add(jsonEncode({'type': 'auth_ok'}));
          return;
        }
        if (message['type'] == 'runs.subscribe') {
          socket.add(
            jsonEncode({
              'type': 'runs_subscribed',
              'scope': message['scope'],
              'scope_id': message['scope_id'],
            }),
          );
          return;
        }
        if (message['type'] != 'hitl.respond.accept') return;
        accepted.complete(message);
        socket.add(
          jsonEncode({
            'type': 'hitl.respond.accept_ok',
            'request_id': message['request_id'],
            'run_id': message['run_id'],
            'node_run_id': message['node_run_id'],
          }),
        );
      });
    });
    final service = WebSocketPipelineMonitorApiService(
      serverConfig: ServerConfig(initialUrl: 'http://127.0.0.1:${server.port}'),
      authController: _SignedIn(),
    );
    addTearDown(service.dispose);
    await service.initialize('project-1', 'pipeline-1');

    await service.respondToHitlChoice('run-1', 'nr-1', 'driving', turnIndex: 2);

    final message = await accepted.future;
    expect(message['selected_choice'], 'driving');
    expect(message['turn_index'], 2);
  });
}

class _SignedIn extends AuthController {
  _SignedIn() : super(FakeAuthClient());

  @override
  String? get token => 'test-token';
}
