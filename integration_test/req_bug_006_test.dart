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

// REQ-BUG-006 AC-002/AC-003 — end-to-end coverage for "a pipeline copied
// into the workspace through the editor's copy-into-workspace affordance
// appears in the pipeline overview list with no extra user action".
//
// Driven through the REAL WebSocketPipelineEditorApiService (as
// req_ui_079_test.dart does) AND the real
// WebSocketPipelineOverviewApiService (no `pipelineOverviewApiServiceFactory`
// override) so the write and the list read the SAME server-side state — a
// `FakePipelineOverviewApiService` seeded with a static list, as the
// REQ-UI-079 suite uses, can never observe registration, which is exactly
// why this bug shipped unnoticed. The mock server's `pipeline.write` and
// `list_pipelines` handlers share one mutable pipeline list, mirroring
// `_handle_pipeline_write`'s bug-006 auto-registration and `_pipeline_to_dict`
// (server/artalized_server/api.py) field-for-field.
//
// This suite needs no live server, so it never skips — part of the
// always-on regression net.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _testProject = Project(
  id: 'proj-1',
  name: 'Test Project',
  workspacePath: '/tmp/test-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _packConfig = 'reference:pipelines/example-fan-out-static.yaml';
const _copyTargetPath = '.artalized/pipelines/example-fan-out-static.yaml';

const _testPipeline = Pipeline(
  id: 'pipe-1',
  pipelineConfig: _packConfig,
  status: 'registered',
  pack: 'artalized/reference',
);

const _packYaml = '''
pipeline:
  id: example-fan-out-static

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
''';

// The wire shape `_pipeline_to_dict` (server/artalized_server/api.py)
// produces for a live registration record, field names copied verbatim so a
// fixture drift there would fail this test instead of silently passing.
Map<String, dynamic> _pipelineDict({
  required String id,
  required String pipelineConfig,
  String? pack,
}) => {
  'id': id,
  'name': pipelineConfig.split('/').last.split('.').first,
  'workspace_path': _testProject.workspacePath,
  'pipeline_config': pipelineConfig,
  'status': 'registered',
  'retry_count': 0,
  'last_error': null,
  'created_at': '2026-01-01T00:00:00Z',
  'updated_at': '2026-01-01T00:00:00Z',
  'user_invocable': true,
  'pack': pack,
  'quarantined': false,
  'declared_binding_profile': 'default',
};

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

// Installs the mocked wire protocol shared by the editor's short-lived,
// per-call connections (`WebSocketPipelineEditorApiService`) and the
// overview's single persistent connection
// (`WebSocketPipelineOverviewApiService`) -- both dial the same URL, so one
// handler routes every new connection by the first message it sends after
// auth. `pipelines` is the SAME mutable list both sides read/write, which is
// the whole point: the copy's visibility must be caused by the code under
// test, not by two disconnected fixtures that happen to agree.
//
// [registerOnWrite] defaults to true (the fixed behavior). The negative
// control below flips it to false to reproduce the original symptom.
void _installWsHandler(
  MockServer server, {
  required Map<String, String> workspaceFiles,
  required List<Map<String, dynamic>> pipelines,
  bool registerOnWrite = true,
}) {
  var nextPipelineId = 2;
  server.respondToWebSocket('/', (session) async {
    try {
      await session.receiveJson(); // resume
      session.sendJson({'type': 'auth_ok'});

      final first = await session.receiveJson();
      if (first['type'] == 'runs.subscribe') {
        // The overview's single persistent connection.
        session.sendJson({
          'type': 'runs_subscribed',
          'scope': first['scope'],
          'scope_id': first['scope_id'],
        });
        while (true) {
          final msg = await session.receiveJson();
          switch (msg['type']) {
            case 'list_pipelines':
              session.sendJson({
                'type': 'pipelines_list',
                'pipelines': pipelines,
              });
            case 'runs.list':
              session.sendJson({'type': 'runs_list', 'runs': <dynamic>[]});
            case 'runs.subscribe':
              session.sendJson({
                'type': 'runs_subscribed',
                'scope': msg['scope'],
                'scope_id': msg['scope_id'],
              });
          }
        }
      }

      // The editor's own single connection, held and reused across every
      // `pipeline.read` / `pipeline.write` / `workspace.browse` /
      // `review_pipeline` call it makes (bug-013's `_withAuth` caches one
      // connection rather than opening a fresh one per call) -- so this
      // loops for as many requests as the session sends, rather than
      // replying once and falling off the end of the handler.
      var msg = first;
      while (true) {
        switch (msg['type']) {
          case 'pipeline.read':
            final config = msg['pipeline_config'] as String;
            final yaml = workspaceFiles[config];
            if (yaml == null) {
              session.sendJson({
                'type': 'error',
                'message': 'Pipeline file not found: $config',
              });
            } else {
              session.sendJson({
                'type': 'pipeline.read_ok',
                'workspace': msg['workspace'],
                'pipeline_config': config,
                'yaml': yaml,
              });
            }
          // REQ-UI-107: the copy flow now probes and copies the pack
          // pipeline's bindings; this pipeline ships none.
          case 'pipeline.bindings.copy_targets':
            session.sendJson({
              'type': 'pipeline.bindings.copy_targets',
              'pipeline_config': msg['pipeline_config'],
              'targets': <Map<String, dynamic>>[],
            });
            break;
          case 'pipeline.bindings.copy':
            session.sendJson({
              'type': 'pipeline.bindings.copy_ok',
              'pipeline_config': msg['pipeline_config'],
              'written': <String>[],
            });
            break;
          case 'pipeline.write':
            final config = msg['pipeline_config'] as String;
            final yaml = msg['yaml'] as String;
            final colon = config.indexOf(':');
            final pack = colon >= 0 ? config.substring(0, colon) : null;
            if (pack == 'reference') {
              session.sendJson({
                'type': 'pipeline.write_error',
                'code': 'pack_is_first_party',
                'message':
                    "Pipeline '$config' belongs to pack '$pack', which "
                    'ships with the platform and is not editable in this '
                    'project. Copy the pipeline into .artalized/pipelines/ '
                    'and edit that copy instead.',
                'field': 'pipeline_config',
              });
            } else {
              final isNew = !workspaceFiles.containsKey(config);
              workspaceFiles[config] = yaml;
              String? pipelineId;
              if (isNew && registerOnWrite) {
                pipelineId = 'pipe-${nextPipelineId++}';
                pipelines.add(
                  _pipelineDict(id: pipelineId, pipelineConfig: config),
                );
              }
              session.sendJson({
                'type': 'pipeline.write_ok',
                'workspace': msg['workspace'],
                'pipeline_config': config,
                'pipeline_id': pipelineId,
              });
            }
          case 'workspace.browse':
            final path = msg['path'] as String;
            final prefix = '$path/';
            final matches = workspaceFiles.keys.where(
              (k) => !k.contains(':') && k.startsWith(prefix),
            );
            if (matches.isEmpty) {
              session.sendJson({
                'type': 'error',
                'message': 'path is not a directory',
                'field': 'path',
              });
            } else {
              session.sendJson({
                'type': 'workspace.browse',
                'path': path,
                'entries': [
                  for (final key in matches)
                    {'name': key.substring(prefix.length), 'kind': 'file'},
                ],
              });
            }
          case 'review_pipeline':
            session.sendJson({'type': 'review_pipeline', 'report': null});
        }
        msg = await session.receiveJson();
      }
    } on StateError {
      // Socket closed — normal end of a one-shot round trip, the overview
      // connection's teardown, or test teardown.
    }
  });
}

// Drives login -> project shell -> pipelines overview tab, then opens the
// pack pipeline's editor. Leaves the overview list mounted underneath so a
// later look at it (no navigation, no refresh action) is the real assertion.
Future<void> _pumpToEditor(
  WidgetTester tester, {
  required Map<String, String> workspaceFiles,
  required List<Map<String, dynamic>> pipelines,
  bool registerOnWrite = true,
}) async {
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  _installWsHandler(
    server,
    workspaceFiles: workspaceFiles,
    pipelines: pipelines,
    registerOnWrite: registerOnWrite,
  );
  addTearDown(server.stop);

  await tester.pumpWidget(
    ArtalizedApp(
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: [_testProject]),
      pipelineApiService: FakePipelineApiService(
        initialPipelines: [_testPipeline],
      ),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      // Deliberately no `pipelineOverviewApiServiceFactory` override: the
      // overview must run on the real WebSocketPipelineOverviewApiService so
      // the copy's visibility is read from the same server state the write
      // landed in — an overridden fake list is exactly the false-green this
      // suite exists to rule out.
      // Also no `editorService` override, for the same reason on the write
      // side (mirrors req_ui_079_test.dart).
    ),
  );
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openProjectInShell(tester);
  await pumpUntil(
    tester,
    () => find
        .byKey(ProjectOverviewTab.availableTileKey)
        .evaluate()
        .isNotEmpty,
    description: 'available pipeline tile',
  );
  // Exactly one tile before the copy: the pack pipeline only.
  expect(find.byKey(ProjectOverviewTab.availableTileKey), findsOneWidget);

  // Opening the row's editor is a NEW shell tab, not a pushed route -- the
  // overview list is switched away from, not left behind it, so viewing it
  // again after the copy requires an explicit rail navigation back (below).
  await tester.tap(find.byKey(ProjectOverviewTab.availableTileKey));
  await tester.pumpAndSettle();
  await pumpUntil(
    tester,
    () => find.byKey(PipelineEditorScreen.canvasViewKey).evaluate().isNotEmpty,
    description: 'editor loaded',
    timeout: const Duration(seconds: 10),
  );
}

Future<void> _copyIntoWorkspace(WidgetTester tester) async {
  await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
  await tester.pumpAndSettle();
  await pumpUntil(
    tester,
    () => find
        .byKey(PipelineEditorScreen.copyIntoWorkspaceButtonKey)
        .evaluate()
        .isNotEmpty,
    description: 'copy-into-workspace offer',
  );
  await tester.tap(find.byKey(PipelineEditorScreen.copyIntoWorkspaceButtonKey));
  await tester.pumpAndSettle();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // REQ-UI-082: reset the on-disk SharedPreferences store per test — see
  // req_ui_079_test.dart's identical note.
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-BUG-006: copied pipeline files are registered and visible', () {
    testWidgets(
      'AC-002/AC-003: copying a pack pipeline into the workspace makes it '
      'appear in the overview list with no extra user action',
      (tester) async {
        final workspaceFiles = <String, String>{_packConfig: _packYaml};
        final pipelines = <Map<String, dynamic>>[
          _pipelineDict(
            id: 'pipe-1',
            pipelineConfig: _packConfig,
            pack: 'artalized/reference',
          ),
        ];
        await _pumpToEditor(
          tester,
          workspaceFiles: workspaceFiles,
          pipelines: pipelines,
        );

        await _copyIntoWorkspace(tester);

        // Switch back to the pipelines rail destination (the copy opened no
        // new route to "return" through — the editor is a shell tab, and
        // this is the same navigation `openProjectInShell` used to land on
        // it originally). No manual refresh action follows: the editor's
        // own post-copy `refreshPipelines()` call (task-02) is the only
        // thing standing between the write and this assertion.
        await openRailDestination(tester, WorkbenchRail.overviewKey);
        await pumpUntil(
          tester,
          () =>
              find
                  .byKey(ProjectOverviewTab.availableTileKey)
                  .evaluate()
                  .length ==
              2,
          description:
              'overview showing both the pack pipeline and its '
              'workspace copy',
        );
        expect(workspaceFiles.containsKey(_copyTargetPath), isTrue);
        expect(pipelines, hasLength(2));
        expect(pipelines.last['pipeline_config'], _copyTargetPath);
        expect(pipelines.last['pack'], isNull);
      },
    );

    testWidgets(
      'negative control: a server that does not auto-register the write '
      'reproduces the original symptom -- the copy stays invisible',
      (tester) async {
        final workspaceFiles = <String, String>{_packConfig: _packYaml};
        final pipelines = <Map<String, dynamic>>[
          _pipelineDict(
            id: 'pipe-1',
            pipelineConfig: _packConfig,
            pack: 'artalized/reference',
          ),
        ];
        await _pumpToEditor(
          tester,
          workspaceFiles: workspaceFiles,
          pipelines: pipelines,
          registerOnWrite: false,
        );

        await _copyIntoWorkspace(tester);

        // The file is written (the copy itself always worked)...
        await pumpUntil(
          tester,
          () => workspaceFiles.containsKey(_copyTargetPath),
          description: 'workspace copy written to disk',
        );
        // ...but with no registration, `list_pipelines` never grows, so a
        // second tile never appears no matter how long we wait.
        await openRailDestination(tester, WorkbenchRail.overviewKey);
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(
          find.byKey(ProjectOverviewTab.availableTileKey),
          findsOneWidget,
          reason:
              'reproduces the pre-fix symptom: an unregistered write is '
              'invisible to the overview',
        );
        expect(pipelines, hasLength(1));
      },
    );
  });
}
