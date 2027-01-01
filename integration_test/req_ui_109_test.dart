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

// REQ-UI-109: the skill editor against a MockServer at the WebSocket boundary,
// replaying the server's real reply shapes (fixtures/skill_wire.json, kept in
// step with the handlers by server/tests/test_skill_verbs.py). Opened from the
// node property panel's 'Open skill' action, as a user does.

import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/mock_server.dart';

Map<String, Map<String, dynamic>> _loadFixture() {
  final raw = jsonDecode(
          File('integration_test/fixtures/skill_wire.json').readAsStringSync())
      as Map<String, dynamic>;
  return raw.map((key, value) => MapEntry(key, value as Map<String, dynamic>));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late MockServer server;
  late WebSocketSkillApiService service;
  late Map<String, Map<String, dynamic>> wire;
  late List<Map<String, dynamic>> writes;
  late List<Map<String, dynamic>> reads;
  var writeAttempt = 0;

  setUp(() async {
    wire = _loadFixture();
    writes = [];
    reads = [];
    writeAttempt = 0;
    server = await MockServer.start();
    server.respondTo(
        '/health', (_) => const MockResponse(body: '{"status":"ok"}'));
    server.respondToWebSocket('/', (session) async {
      await session.receiveJson();
      session.sendJson({'type': 'auth_ok'});
      while (true) {
        final Map<String, dynamic> msg;
        try {
          msg = await session.receiveJson();
        } catch (_) {
          break;
        }
        switch (msg['type']) {
          case 'skill.read':
            reads.add(msg);
            final firstParty =
                (msg['skill_ref'] as String).startsWith('reference:');
            session.sendJson({
              ...wire[firstParty ? 'read_only_read_ok' : 'read_ok']!,
              'skill_ref': msg['skill_ref'],
            });
          case 'skill.write':
            writes.add(msg);
            writeAttempt++;
            // First save succeeds; the next one with a hash is stale.
            final stale = writeAttempt == 2 && msg['expected_hash'] != null;
            session.sendJson({
              ...wire[stale ? 'write_conflict' : 'write_ok']!,
              'skill_ref': msg['skill_ref'],
            });
        }
      }
    });
    final auth = AuthController(FakeAuthClient(), sessionStore: null);
    await auth.login();
    service = WebSocketSkillApiService(
      serverConfig: ServerConfig(initialUrl: server.url),
      authController: auth,
    );
  });

  tearDown(() async {
    await server.stop();
  });

  Future<void> pumpPanel(WidgetTester tester, String contract,
      {SkillBinding? binding}) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1400, 1400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      Provider<SkillApiService>.value(
        value: service,
        child: MaterialApp(
          home: Scaffold(
            body: NodePropertyPanel(
              node: EditorNode(
                  id: 'a', type: DagNodeKind.agent, contract: contract),
              onUpdate: (_, {coalesceKey}) {},
              skillWorkspacePath: '/ws',
              skillBinding: binding,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> settleIo(WidgetTester tester) async {
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  testWidgets('open, edit, save, stale save conflict, overwrite',
      (tester) async {
    await pumpPanel(tester, 'analyse');
    await tester.tap(find.byKey(NodePropertyPanel.openSkillKey));
    await settleIo(tester);

    expect(find.byKey(SkillEditorScreen.sourceFieldKey), findsOneWidget);
    expect(find.text('Review the diff.'), findsWidgets);

    await tester.enterText(
        find.byKey(SkillEditorScreen.sourceFieldKey), '# Edited');
    await tester.pump();
    await tester.tap(find.byKey(SkillEditorScreen.saveButtonKey));
    await settleIo(tester);
    expect(find.byKey(SkillEditorScreen.dirtyIndicatorKey), findsNothing);
    expect(writes.first['expected_hash'], wire['read_ok']!['content_hash']);

    await tester.tap(find.byKey(SkillEditorScreen.sourceFieldKey));
    await tester.pump();
    await tester.enterText(
        find.byKey(SkillEditorScreen.sourceFieldKey), '# Edited again');
    await tester.pump();
    await tester.tap(find.byKey(SkillEditorScreen.saveButtonKey));
    await settleIo(tester);
    expect(find.byKey(SkillEditorScreen.conflictDialogKey), findsOneWidget);

    await tester.tap(find.byKey(SkillEditorScreen.conflictOverwriteKey));
    await settleIo(tester);
    expect(writes.last['expected_hash'], isNull);
    expect(find.byKey(SkillEditorScreen.dirtyIndicatorKey), findsNothing);
  });

  testWidgets('a first-party skill opens read-only with its reason',
      (tester) async {
    await pumpPanel(tester, 'reference:judge');
    await tester.tap(find.byKey(NodePropertyPanel.openSkillKey));
    await settleIo(tester);

    expect(find.byKey(SkillEditorScreen.readOnlyBannerKey), findsOneWidget);
    expect(find.text(wire['read_only_read_ok']!['read_only_reason'] as String),
        findsOneWidget);
    expect(find.byKey(SkillEditorScreen.saveButtonKey), findsNothing);
  });

  // REQ-UI-117: the editor sends the pipeline context the server resolves the
  // node's contract through; without a pipeline it sends none.
  testWidgets('a bound contract carries pipeline_id and binding_profile',
      (tester) async {
    await pumpPanel(tester, 'acme-breakdown.check_ready',
        binding: const SkillBinding(
            pipelineId: 'pl-1', bindingProfile: 'mock'));
    await tester.tap(find.byKey(NodePropertyPanel.openSkillKey));
    await settleIo(tester);

    expect(reads.single['skill_ref'],
        'acme-breakdown.check_ready');
    expect(reads.single['pipeline_id'], 'pl-1');
    expect(reads.single['binding_profile'], 'mock');
  });

  testWidgets('a contract without a pipeline sends no binding fields',
      (tester) async {
    await pumpPanel(tester, 'analyse');
    await tester.tap(find.byKey(NodePropertyPanel.openSkillKey));
    await settleIo(tester);

    expect(reads.single.containsKey('pipeline_id'), isFalse);
    expect(reads.single.containsKey('binding_profile'), isFalse);
  });
}
