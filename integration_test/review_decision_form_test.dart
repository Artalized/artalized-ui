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

// REQ-PIPELINE-129 AC-003, AC-004, AC-006 -- a review gate shows the decision
// form its producer declared and sends a per-row edited approval.
//
// Driven through the REAL WebSocketPipelineMonitorApiService against a
// MockServer serving `fixtures/decision_form_review_wire.json`, whose
// `content_blocks` pipeline/tests/test_decision_form_wire_fixture.py re-derives
// from a real engine run, so the panel never renders a hand-written shape.
// The last test boots the offline demo's own service and finds the same form.
//
// Needs no live server, so it never skips.

import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/mock_server.dart';
import 'helpers/token_wire_fixtures.dart';

const _gateNodeId = 'gate';

Map<String, dynamic> _fixtureChunk() =>
    loadTokenWireFixture('decision_form_review_wire.json')['hitl_get_chunk']
        as Map<String, dynamic>;

List<dynamic> _fixtureBlocks() =>
    _fixtureChunk()['content_blocks'] as List<dynamic>;

// The fixture's typed output, as the producer emitted it.
Map<String, dynamic> _fixtureOutput() {
  final block = _fixtureBlocks().single as Map<String, dynamic>;
  return jsonDecode(block['in_band_output'] as String) as Map<String, dynamic>;
}

// The same gate with the decision form removed: a producer that declared none.
List<dynamic> _blocksWithoutForm() {
  final block = Map<String, dynamic>.of(
    _fixtureBlocks().single as Map<String, dynamic>,
  )..remove('decision_form');
  return [block];
}

// The same gate whose form declares pictures: the first row has [pictures].
List<dynamic> _blocksWithPictures(List<Map<String, String>> pictures) {
  final block = Map<String, dynamic>.of(
    _fixtureBlocks().single as Map<String, dynamic>,
  );
  final output = _fixtureOutput();
  ((output['rows'] as List<dynamic>).first as Map<String, dynamic>)['photos'] =
      pictures;
  block['in_band_output'] = jsonEncode(output);
  block['decision_form'] = {
    ...block['decision_form'] as Map<String, dynamic>,
    'pictures': 'photos',
  };
  return [block];
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late MockServer server;
  late AuthController auth;
  late WebSocketPipelineMonitorApiService service;
  late List<Map<String, dynamic>> received;
  late List<dynamic> servedBlocks;
  Map<String, dynamic>? decideError;

  setUp(() async {
    received = [];
    servedBlocks = _fixtureBlocks();
    decideError = null;
    server = await MockServer.start();
    server.respondTo(
      '/health',
      (_) => const MockResponse(body: '{"status":"ok"}'),
    );
    server.respondToWebSocket('/', (session) async {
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
        received.add(msg);
        final chunk = _fixtureChunk();
        switch (msg['type']) {
          case 'hitl.history':
            session.sendJson({
              'type': 'hitl.history',
              'run_id': msg['run_id'],
              'node_id': msg['node_id'],
              'node_run_id': chunk['node_run_id'],
              'turns': [
                {
                  'turn_index': chunk['turn_index'],
                  'prompt': chunk['content'],
                  'response': null,
                  'content_blocks': servedBlocks,
                },
              ],
              'output_chunks': const <dynamic>[],
            });
          case 'hitl.get':
            session.sendJson({...chunk, 'content_blocks': servedBlocks});
          case 'node_run.draft.get':
            session.sendJson({
              'type': 'node_run.draft',
              'run_id': msg['run_id'],
              'node_run_id': msg['node_run_id'],
              'draft': null,
            });
          case 'hitl.review.decide':
            session.sendJson(
              decideError ??
                  {
                    'type': 'hitl.review.decide_ok',
                    'run_id': msg['run_id'],
                    'node_run_id': msg['node_run_id'],
                  },
            );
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

  Future<void> openGate(WidgetTester tester) async {
    final chunk = _fixtureChunk();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NodeThreadView(
            runId: chunk['run_id'] as String,
            nodeId: _gateNodeId,
            monitorService: service,
            initialStatus: NodeRunStatus.hitlNeeded,
            manageSubscription: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  List<Map<String, dynamic>> decides() =>
      received.where((m) => m['type'] == 'hitl.review.decide').toList();

  bool selected(WidgetTester tester, int row, String choice) => tester
      .widget<ChoiceChip>(
        find.byKey(ReviewDecisionPanel.decisionFormChoiceKey(row, choice)),
      )
      .selected;

  testWidgets('AC-003: the form renders one card per row, preselected', (
    tester,
  ) async {
    await openGate(tester);

    expect(find.byKey(ReviewDecisionPanel.decisionFormKey), findsOneWidget);
    for (var row = 0; row < 3; row++) {
      expect(
        find.byKey(ReviewDecisionPanel.decisionFormRowKey(row)),
        findsOneWidget,
      );
    }
    expect(find.text('flour'), findsOneWidget);
    expect(find.text('500 g'), findsOneWidget);
    expect(find.text('butter'), findsOneWidget);
    expect(find.text('sugar'), findsOneWidget);
    expect(selected(tester, 0, 'keep'), isTrue);
    expect(selected(tester, 1, 'keep'), isTrue);
    expect(selected(tester, 2, 'drop'), isTrue);
    expect(selected(tester, 2, 'keep'), isFalse);
    expect(
      tester
          .widget<TextField>(
            find.byKey(ReviewDecisionPanel.decisionFormTextKey(2, 'comment')),
          )
          .controller!
          .text,
      'too sweet',
    );
    expect(find.byKey(ReviewDecisionPanel.inBandOutputKey), findsNothing);
  });

  testWidgets(
    'AC-003: a gate whose producer declared no form renders as today',
    (tester) async {
      servedBlocks = _blocksWithoutForm();

      await openGate(tester);

      expect(find.byKey(ReviewDecisionPanel.decisionFormKey), findsNothing);
      expect(find.byKey(ReviewDecisionPanel.inBandOutputKey), findsOneWidget);
    },
  );

  testWidgets('a declared picture stands under its row and opens large; one '
      'that cannot load says so', (tester) async {
    final photo = File('assets/brand/artalized-icon-1024.png');
    final host = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => host.close(force: true));
    host.listen((request) {
      if (request.uri.path == '/top.png') {
        request.response.add(photo.readAsBytesSync());
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
      request.response.close();
    });
    final base = 'http://127.0.0.1:${host.port}';
    servedBlocks = _blocksWithPictures([
      {
        'url': '$base/top.png',
        'caption': 'Top of the page',
        'description': 'The loaf',
      },
      {'url': '$base/gone.png', 'caption': 'Step 2', 'description': ''},
    ]);
    await openGate(tester);

    final drawn = find.byWidgetPredicate(
      (widget) => widget is RawImage && widget.image != null,
    );
    final unavailable = find.text('This picture cannot be shown.');
    for (
      var turn = 0;
      turn < 100 &&
          (drawn.evaluate().isEmpty || unavailable.evaluate().isEmpty);
      turn++
    ) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(drawn, findsOneWidget);
    expect(unavailable, findsOneWidget);
    expect(find.text('Top of the page'), findsOneWidget);
    expect(find.text('The loaf'), findsOneWidget);
    expect(find.text('Step 2'), findsOneWidget);

    await tester.tap(drawn);
    await tester.pumpAndSettle();
    expect(find.byType(DecisionPictureDialog), findsOneWidget);
  });

  testWidgets(
    'AC-004: approving after two edits sends the full edited output',
    (tester) async {
      await openGate(tester);

      await tester.tap(
        find.byKey(ReviewDecisionPanel.decisionFormChoiceKey(0, 'swap')),
      );
      await tester.pump();
      await tester.enterText(
        find.byKey(ReviewDecisionPanel.decisionFormTextKey(1, 'comment')),
        'use margarine',
      );
      await tester.pump();
      await tester.tap(find.byKey(ReviewDecisionPanel.approveButtonKey));
      await tester.pumpAndSettle();

      final expected = _fixtureOutput();
      final rows = (expected['rows'] as List<dynamic>)
          .map((row) => Map<String, dynamic>.of(row as Map<String, dynamic>))
          .toList();
      rows[0]['decision'] = 'swap';
      rows[1]['comment'] = 'use margarine';
      expected['rows'] = rows;
      expect(decides(), hasLength(1));
      expect(decides().single['decision'], 'approved');
      expect(decides().single['edited_output'], expected);
    },
  );

  testWidgets('AC-004: approving with nothing changed sends no edited_output', (
    tester,
  ) async {
    await openGate(tester);

    await tester.tap(find.byKey(ReviewDecisionPanel.approveButtonKey));
    await tester.pumpAndSettle();

    expect(decides(), hasLength(1));
    expect(decides().single['decision'], 'approved');
    expect(decides().single.containsKey('edited_output'), isFalse);
  });

  testWidgets('AC-004: rejecting after an edit sends feedback only', (
    tester,
  ) async {
    await openGate(tester);

    await tester.tap(
      find.byKey(ReviewDecisionPanel.decisionFormChoiceKey(0, 'drop')),
    );
    await tester.pump();
    await tester.enterText(
      find.byKey(ReviewDecisionPanel.feedbackFieldKey),
      'start over',
    );
    await tester.pump();
    await tester.tap(find.byKey(ReviewDecisionPanel.rejectButtonKey));
    await tester.pumpAndSettle();

    expect(decides(), hasLength(1));
    expect(decides().single['decision'], 'rejected');
    expect(decides().single['feedback'], 'start over');
    expect(decides().single.containsKey('edited_output'), isFalse);
  });

  testWidgets('AC-004: a server refusal shows the panel error text', (
    tester,
  ) async {
    decideError = {
      'type': 'error',
      'code': 'invalid_edited_output',
      'message': "rows[0].decision: 'burn' is not one of the form's choices",
      'field': 'edited_output.rows[0].decision',
    };
    await openGate(tester);

    await tester.tap(
      find.byKey(ReviewDecisionPanel.decisionFormChoiceKey(0, 'swap')),
    );
    await tester.pump();
    await tester.tap(find.byKey(ReviewDecisionPanel.approveButtonKey));
    await tester.pumpAndSettle();

    expect(find.byKey(ReviewDecisionPanel.errorKey), findsOneWidget);
    expect(find.textContaining('is not one of the form'), findsOneWidget);
  });

  testWidgets('AC-006: the offline demo shows the decision form on its gate', (
    tester,
  ) async {
    final demo = DemoPipelineMonitorApiService();
    addTearDown(demo.dispose);
    await demo.initialize('demo-project', 'demo-decision-form');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NodeThreadView(
            runId: 'demo-run-dform001',
            nodeId: _gateNodeId,
            monitorService: demo,
            initialStatus: NodeRunStatus.hitlNeeded,
            manageSubscription: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(ReviewDecisionPanel.decisionFormKey), findsOneWidget);
    expect(
      find.byKey(ReviewDecisionPanel.decisionFormRowKey(2)),
      findsOneWidget,
    );
    expect(selected(tester, 2, 'drop'), isTrue);

    await tester.tap(
      find.byKey(ReviewDecisionPanel.decisionFormChoiceKey(0, 'swap')),
    );
    await tester.pump();
    await tester.tap(find.byKey(ReviewDecisionPanel.approveButtonKey));
    await tester.pumpAndSettle();

    expect(find.byKey(ReviewDecisionPanel.errorKey), findsNothing);
  });
}
