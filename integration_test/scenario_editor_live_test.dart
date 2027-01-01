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

// AC-009: pipeline-editor edge removal and undo/redo against a live-registered
// pipeline. Reads the registered development pipeline through the REAL editor
// WebSocket service (proving the live binding), drives the editor controller —
// the engine the editor UI uses for every mutation — to remove an edge, then
// undo and redo, asserting the resulting DAG matches the expected state at each
// step. The pipeline is read-only here (no save), so the demo workspace is left
// untouched.
//
// Skips gracefully when no server is reachable.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/live_server.dart';
import 'helpers/server_check.dart';

bool _hasEdge(PipelineEditorController c, String source, String target) =>
    c.edges.any((e) => e.source == source && e.target == target);

/// Resolves a node's edge id (uuid or short id, whichever the parser uses) from
/// its author-facing YAML map key. The parser rewrites edge endpoints to the
/// node uuid, so edges are keyed by id, not by the short map key.
String _idForMapKey(PipelineEditorController c, String mapKey) =>
    c.nodes.firstWhere((n) => n.mapKey == mapKey).id;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'TC-009 AC-009: edge removal and undo/redo against the live development '
    'pipeline produce the expected DAG at each step',
    (tester) async {
      final serverUrl = resolveServerHttpUrl();
      if (!await isServerReachable(url: serverUrl)) {
        markTestSkipped('No Artalized server reachable — skipping AC-009.');
        return;
      }
      final live = await resolveDevelopmentPipeline(serverHttpUrl: serverUrl);
      if (live == null) {
        markTestSkipped('Development pipeline not registered — skipping AC-009.');
        return;
      }

      // Real editor service over WebSocket, authenticated against the no-auth
      // server via the shared anonymous session.
      final serverConfig = ServerConfig(initialUrl: serverUrl);
      final authController = AuthController(
        _NoAuthClient(),
        sessionStore: _NoAuthSessionStore(),
      );
      await authController.bootstrap();
      final service = WebSocketPipelineEditorApiService(
        serverConfig: serverConfig,
        authController: authController,
      );

      final controller = PipelineEditorController(
        service: service,
        workspace: live.workspacePath,
        pipelineConfig: live.pipelineConfig,
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      expect(controller.state, isNotNull,
          reason: 'the live development pipeline must load into the editor');
      expect(controller.edges, isNotEmpty,
          reason: 'the development pipeline has edges to remove');

      // Pick a deterministic edge known to exist in the development pipeline:
      // analyse → validate (validate consumes analyse.output). Resolve the edge
      // endpoint ids from the author-facing map keys.
      final source = _idForMapKey(controller, 'analyse');
      final target = _idForMapKey(controller, 'validate');
      expect(_hasEdge(controller, source, target), isTrue,
          reason: 'the analyse → validate edge must exist before removal');
      final edgeCountBefore = controller.edges.length;

      // Remove the edge — the resulting DAG must drop exactly that edge.
      controller.removeEdge(source, target);
      expect(_hasEdge(controller, source, target), isFalse,
          reason: 'edge removal must drop the analyse → validate edge');
      expect(controller.edges.length, edgeCountBefore - 1);
      expect(controller.canUndo, isTrue);

      // Undo — the DAG must restore the removed edge.
      controller.undo();
      expect(_hasEdge(controller, source, target), isTrue,
          reason: 'undo must restore the analyse → validate edge');
      expect(controller.edges.length, edgeCountBefore);
      expect(controller.canRedo, isTrue);

      // Redo — the DAG must drop the edge again.
      controller.redo();
      expect(_hasEdge(controller, source, target), isFalse,
          reason: 'redo must re-remove the analyse → validate edge');
      expect(controller.edges.length, edgeCountBefore - 1);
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
