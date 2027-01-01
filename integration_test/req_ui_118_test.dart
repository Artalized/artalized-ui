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

// REQ-UI-118: the Open script flow of the pipeline editor's node property
// panel and the run monitor's node detail, over a real WebSocket against the
// MockServer. The MockServer replays the server's real script.read replies
// (fixtures/script_wire.json, kept in step with the handler by
// server/tests/test_script_read.py). The viewer is opened as a user opens it,
// by pressing the Open script button.
//
// Run later with: cd ui && flutter test integration_test/req_ui_118_test.dart
// (the verification against a real server on a generated pack lives in
// server/tests/test_script_read.py).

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
  final raw =
      jsonDecode(
            File(
              'integration_test/fixtures/script_wire.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  return raw.map((key, value) => MapEntry(key, value as Map<String, dynamic>));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late MockServer server;
  late WebSocketScriptApiService service;
  late Map<String, Map<String, dynamic>> wire;
  late List<Map<String, dynamic>> reads;

  String packRef() => wire['read_ok_pack_shell']!['script_ref'] as String;
  String workspaceRef() =>
      wire['read_ok_workspace_python']!['script_ref'] as String;
  String missingRef() => wire['read_error_not_found']!['script_ref'] as String;

  setUp(() async {
    wire = _loadFixture();
    reads = [];
    server = await MockServer.start();
    server.respondTo(
      '/health',
      (_) => const MockResponse(body: '{"status":"ok"}'),
    );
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
        if (msg['type'] != 'script.read') continue;
        reads.add(msg);
        final ref = msg['script_ref'] as String;
        final reply = ref == packRef()
            ? wire['read_ok_pack_shell']!
            : ref == workspaceRef()
            ? wire['read_ok_workspace_python']!
            : wire['read_error_not_found']!;
        session.sendJson({...reply, 'script_ref': ref});
      }
    });
    final auth = AuthController(FakeAuthClient(), sessionStore: null);
    await auth.login();
    service = WebSocketScriptApiService(
      serverConfig: ServerConfig(initialUrl: server.url),
      authController: auth,
    );
  });

  tearDown(() async {
    await server.stop();
  });

  Future<void> sizeView(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1400, 1400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  Future<void> pumpPanel(
    WidgetTester tester,
    String script, {
    bool promptFile = false,
  }) async {
    await sizeView(tester);
    await tester.pumpWidget(
      Provider<ScriptApiService>.value(
        value: service,
        child: MaterialApp(
          home: Scaffold(
            body: NodePropertyPanel(
              node: promptFile
                  ? EditorNode(
                      id: 's',
                      type: DagNodeKind.agent,
                      promptFile: script,
                    )
                  : EditorNode(
                      id: 's',
                      type: DagNodeKind.script,
                      script: script,
                    ),
              onUpdate: (_, {coalesceKey}) {},
              skillWorkspacePath: '/ws',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pumpMonitorSource(WidgetTester tester, String script) async {
    await sizeView(tester);
    await tester.pumpWidget(
      Provider<ScriptApiService>.value(
        value: service,
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Builder(
                builder: (context) => MonitorDetailSections.buildSourceSection(
                  context,
                  DagNode(
                    id: 's',
                    label: 'Script',
                    kind: DagNodeKind.script,
                    state: DagNodeState.completed,
                    config: NodeConfig(script: script),
                  ),
                  workspacePath: '/ws',
                ),
              ),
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
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  testWidgets('the editor opens a pack script read-only with its source pack', (
    tester,
  ) async {
    await pumpPanel(tester, packRef());
    await tester.tap(find.byKey(NodePropertyPanel.openScriptKey));
    await settleIo(tester);

    expect(reads.single['script_ref'], packRef());
    expect(reads.single['workspace'], '/ws');
    expect(find.byKey(ScriptViewerScreen.contentKey), findsOneWidget);
    expect(
      find.textContaining('echo flow', findRichText: true),
      findsOneWidget,
    );
    expect(find.byKey(ScriptViewerScreen.readOnlyBannerKey), findsOneWidget);
    expect(find.textContaining("belongs to pack 'flowpack'"), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Save'), findsNothing);
  });

  testWidgets("the editor opens an agent node's prompt file the same way", (
    tester,
  ) async {
    await pumpPanel(tester, workspaceRef(), promptFile: true);
    await tester.tap(find.byKey(NodePropertyPanel.openScriptKey));
    await settleIo(tester);

    expect(reads.single['script_ref'], workspaceRef());
    expect(find.byKey(ScriptViewerScreen.contentKey), findsOneWidget);
    expect(find.textContaining('belongs to pack'), findsNothing);
  });

  testWidgets('the run monitor opens the script from the Source section', (
    tester,
  ) async {
    await pumpMonitorSource(tester, workspaceRef());
    await tester.tap(find.byKey(PipelineMonitorScreen.sourceOpenScriptKey));
    await settleIo(tester);

    expect(reads.single['script_ref'], workspaceRef());
    expect(find.byKey(ScriptViewerScreen.contentKey), findsOneWidget);
    expect(find.byKey(ScriptViewerScreen.readOnlyBannerKey), findsOneWidget);
  });

  testWidgets('a script the server cannot find shows its not-found message', (
    tester,
  ) async {
    await pumpPanel(tester, missingRef());
    await tester.tap(find.byKey(NodePropertyPanel.openScriptKey));
    await settleIo(tester);

    expect(find.byKey(ScriptViewerScreen.errorKey), findsOneWidget);
    expect(
      find.text(wire['read_error_not_found']!['message'] as String),
      findsOneWidget,
    );
  });

  testWidgets('an inline script body offers no Open script and sends nothing', (
    tester,
  ) async {
    await pumpPanel(tester, 'echo hello');

    expect(find.byKey(NodePropertyPanel.openScriptKey), findsNothing);
    expect(reads, isEmpty);
  });
}
