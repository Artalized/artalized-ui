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

// REQ-UI-077 AC-001/AC-003 — real-path verification.
//
// AC-001 states its guarantee in ON-DISK terms ("leaves the file byte-identical
// on disk"), so the primary regression surface has to observe the real bytes.
// The controller-level corpus check in ui/test/pipeline_editor_controller_test.dart
// asserts `writeCount == 0` against a fake service: fast, but it can only ever
// establish that no call reached a stub — never that the running editor left a
// file alone. This suite closes that altitude gap by driving the SAME
// PipelineEditorController through the REAL WebSocketPipelineEditorApiService
// against a live server and a real workspace, reading its evidence straight off
// the filesystem before and after the open.
//
// Four real files are exercised, covering each case AC-001/AC-003 name:
//   - a workspace-owned canonical pipeline (.artalized/pipelines/…),
//   - a WRITABLE pack-owned canonical pipeline: an authored pack under
//     `.artalized/packs/<pack>/pipelines/`, which is the address class AC-001
//     literally names and the only pack address a write can actually land in,
//   - a first-party pack address, whose value is the absence of the
//     `pack_is_first_party` write error a reader used to be shown (its bytes
//     are NOT asserted on — see that case for why they would prove nothing),
//   - a genuinely legacy pipeline (nodes lacking `uuid:`), whose migration must
//     still be written THROUGH to the real file.
//
// Modelled on scenario_editor_live_test.dart (the established live-editor
// precedent) and skips gracefully when no server is reachable, so the suite
// stays green in environments without the demo stack running.

import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/live_server.dart';
import 'helpers/server_check.dart';

// A workspace-owned pipeline the demo ships in the shape the platform actually
// writes: `uuid:` on every node, `name:` on none. This is exactly the shape the
// pre-fix parser mis-read as legacy.
const String _workspaceOwnedConfig = '.artalized/pipelines/hitl-dialogue.yaml';

// The pack-owned address class AC-001 names: an authored pack under the
// workspace's own `.artalized/packs/`. By `is_first_party_pack`'s definition a
// pack living there is never first-party, so the server's write path resolves
// and writes it like any other workspace file — which is exactly what makes the
// byte assertion on it falsifiable. Seeded by the test in the canonical shape
// (uuid on every node, name on none) and left in the scratch workspace.
const String _authoredPackConfig = 'req-ui-077-authored:pipelines/canonical.yaml';
const String _authoredPackRelativePath =
    '.artalized/packs/req-ui-077-authored/pipelines/canonical.yaml';
const String _authoredPackYaml = '''
pipeline:
  id: req-ui-077-authored

  nodes:
    begin:
      uuid: 8f1d2c4e-3a5b-4c6d-8e9f-0a1b2c3d4e5f
      type: start

    work:
      uuid: 1c2d3e4f-5a6b-4c7d-8e9f-0a1b2c3d4e60
      type: script
      script: demo/scripts/validate.py
''';

// A first-party pack address for the same canonical shape.
const String _firstPartyPackConfig = 'reference:pipelines/example-hitl.yaml';

// A legacy pipeline: its node carries no `uuid:`, so REQ-UI-025 migration must
// still fire and must still be persisted. Seeded into the live workspace by the
// test and left there afterwards as the on-disk evidence for AC-003.
const String _legacyConfig = '.artalized/pipelines/req_ui_077_legacy.yaml';
const String _legacyYaml = '''
pipeline:
  id: req-ui-077-legacy

  nodes:
    start:
      type: script
      script: demo/scripts/validate.py
''';

/// Builds an editor controller wired to the REAL WebSocket editor service.
///
/// The no-auth server binds a shared anonymous session on resume, so no login
/// happens here — the transport, the protocol handlers and the server-side
/// filesystem write path are all the production ones.
Future<PipelineEditorController> _liveController({
  required String serverUrl,
  required String workspace,
  required String pipelineConfig,
}) async {
  final authController = AuthController(
    _NoAuthClient(),
    sessionStore: _NoAuthSessionStore(),
  );
  await authController.bootstrap();
  final service = WebSocketPipelineEditorApiService(
    serverConfig: ServerConfig(initialUrl: serverUrl),
    authController: authController,
  );
  return PipelineEditorController(
    service: service,
    workspace: workspace,
    pipelineConfig: pipelineConfig,
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  /// Resolves the live workspace, or null when the stack is not up.
  Future<String?> resolveWorkspace(String serverUrl) async {
    if (!await isServerReachable(url: serverUrl)) return null;
    final live = await resolveDevelopmentPipeline(serverHttpUrl: serverUrl);
    return live?.workspacePath;
  }

  testWidgets(
    'TC-006 AC-001: opening a workspace-owned canonical pipeline through the '
    'real editor service leaves the file byte-identical on disk',
    (tester) async {
      final serverUrl = resolveServerHttpUrl();
      final workspace = await resolveWorkspace(serverUrl);
      if (workspace == null) {
        markTestSkipped('No live Artalized server/workspace — skipping AC-001.');
        return;
      }
      final file = File('$workspace/$_workspaceOwnedConfig');
      if (!file.existsSync()) {
        markTestSkipped('$_workspaceOwnedConfig absent — skipping AC-001.');
        return;
      }

      // The shape the defect fired on, asserted on the real file rather than on
      // a fixture: uuid on every node, name on none.
      final text = file.readAsStringSync();
      expect(RegExp(r'^\s*uuid:', multiLine: true).allMatches(text), isNotEmpty,
          reason: 'the witness pipeline must carry uuid on its nodes');
      expect(RegExp(r'^\s*name:', multiLine: true).allMatches(text), isEmpty,
          reason: 'the witness pipeline must omit name — the canonical shape');

      final bytesBefore = file.readAsBytesSync();
      final modifiedBefore = file.lastModifiedSync();

      final controller = await _liveController(
        serverUrl: serverUrl,
        workspace: workspace,
        pipelineConfig: _workspaceOwnedConfig,
      );
      addTearDown(controller.dispose);
      await controller.initialize();

      expect(controller.state, isNotNull,
          reason: 'the pipeline must load into the editor');
      expect(controller.error, isNull,
          reason: 'opening a pipeline must not surface a write error');

      // The evidence AC-001 is stated in: the bytes on disk.
      expect(file.readAsBytesSync(), orderedEquals(bytesBefore),
          reason: 'opening the pipeline must leave the file byte-identical');
      expect(file.lastModifiedSync(), modifiedBefore,
          reason: 'the file must not have been rewritten at all');
    },
  );

  testWidgets(
    'TC-006 AC-001: opening a canonical pipeline at an authored pack-owned '
    'address leaves the real file byte-identical on disk',
    (tester) async {
      final serverUrl = resolveServerHttpUrl();
      final workspace = await resolveWorkspace(serverUrl);
      if (workspace == null) {
        markTestSkipped('No live Artalized server/workspace — skipping AC-001.');
        return;
      }
      // Seeded from scratch on every run so the pre-open state is fixed. This
      // is the pack-owned class AC-001 names — `.artalized/packs/<pack>/
      // pipelines/` — and, unlike a first-party address, the server WILL write
      // it, so the byte comparison below can actually fail.
      final file = File('$workspace/$_authoredPackRelativePath');
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(_authoredPackYaml);

      final bytesBefore = file.readAsBytesSync();
      final modifiedBefore = file.lastModifiedSync();

      final controller = await _liveController(
        serverUrl: serverUrl,
        workspace: workspace,
        pipelineConfig: _authoredPackConfig,
      );
      addTearDown(controller.dispose);
      await controller.initialize();

      expect(controller.state, isNotNull,
          reason: 'the pack pipeline must load into the editor');
      expect(controller.error, isNull,
          reason: 'opening a pack pipeline must not surface a write error');

      expect(file.readAsBytesSync(), orderedEquals(bytesBefore),
          reason: 'opening the pack pipeline must leave the file byte-identical');
      expect(file.lastModifiedSync(), modifiedBefore,
          reason: 'the pack file must not have been rewritten at all');
    },
  );

  testWidgets(
    'TC-006 AC-001: opening a first-party pack pipeline raises no write error',
    (tester) async {
      final serverUrl = resolveServerHttpUrl();
      final workspace = await resolveWorkspace(serverUrl);
      if (workspace == null) {
        markTestSkipped('No live Artalized server/workspace — skipping AC-001.');
        return;
      }

      final controller = await _liveController(
        serverUrl: serverUrl,
        workspace: workspace,
        pipelineConfig: _firstPartyPackConfig,
      );
      addTearDown(controller.dispose);
      await controller.initialize();

      expect(controller.state, isNotNull,
          reason: 'the pack pipeline must load into the editor');
      // The whole of this case's evidence. A first-party pack address is
      // refused by `_handle_pipeline_write` before any path is resolved, so a
      // spurious open-time save surfaces here as the `pack_is_first_party`
      // error a reader used to be shown for a file they never edited — the
      // user-visible half of the fix, and the report that opened this
      // requirement. Byte-identity is deliberately NOT asserted here: no write
      // path can reach that file, so the comparison would hold whether or not
      // the fix is present. The falsifiable on-disk half is the authored-pack
      // case above.
      expect(controller.error, isNull,
          reason: 'opening a pack pipeline must not surface a write error');
    },
  );

  testWidgets(
    'TC-007 AC-003: a genuinely legacy pipeline is still migrated on open and '
    'the migration is written through to the real file',
    (tester) async {
      final serverUrl = resolveServerHttpUrl();
      final workspace = await resolveWorkspace(serverUrl);
      if (workspace == null) {
        markTestSkipped('No live Artalized server/workspace — skipping AC-003.');
        return;
      }
      // Seeded from scratch on every run, so the pre-open state is fixed no
      // matter what a previous run left behind. It is deliberately NOT deleted
      // afterwards: the migrated file IS the on-disk evidence for AC-003, and
      // the demo reads it straight off the filesystem rather than taking this
      // test's word for it. It lives in the scratch demo workspace, never in
      // the repository, and is not registered with the server, so leaving it
      // costs nothing.
      final file = File('$workspace/$_legacyConfig');
      file.writeAsStringSync(_legacyYaml);
      final bytesBefore = file.readAsBytesSync();

      final controller = await _liveController(
        serverUrl: serverUrl,
        workspace: workspace,
        pipelineConfig: _legacyConfig,
      );
      addTearDown(controller.dispose);
      await controller.initialize();

      expect(controller.state, isNotNull,
          reason: 'the legacy pipeline must load into the editor');
      expect(controller.error, isNull,
          reason: 'the migration save must succeed against the real server');

      // The converse of AC-001, on the same real evidence: this file MUST have
      // changed, and the change is the persisted uuid REQ-UI-025 specifies.
      final after = file.readAsBytesSync();
      expect(after, isNot(orderedEquals(bytesBefore)),
          reason: 'a legacy pipeline must still be rewritten on open');
      final migrated = file.readAsStringSync();
      expect(migrated, contains('uuid:'),
          reason: 'the persisted migration must carry the generated uuid');
      expect(migrated, contains('name: start'),
          reason: 'REQ-UI-025 still persists the inherited map-key name');
    },
  );
}

/// Minimal no-op auth client; the no-auth server binds the anonymous session on
/// resume, so no real login is performed.
class _NoAuthClient implements AuthClient {
  @override
  Future<AuthResult> login() async =>
      const AuthResult(token: '', userId: 'anonymous');

  @override
  Future<void> logout() async {}
}

class _NoAuthSessionStore implements SecureSessionStore {
  PersistedSession? _session =
      const PersistedSession(sessionToken: '', userId: 'anonymous');

  @override
  Future<PersistedSession?> read() async => _session;

  @override
  Future<void> write(PersistedSession session) async => _session = session;

  @override
  Future<void> clear() async => _session = null;
}
