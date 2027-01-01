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

// REQ-UI-107 AC-1, AC-3, AC-5: Copy to workspace carries a pack pipeline's
// bindings, behind one combined overwrite confirmation.
//
// Runs the REAL WebSocketPipelineEditorApiService against a MockServer whose
// `pipeline.bindings.*` fixtures mirror the server's wire shape
// (doc/server-websocket-api.md).

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

const _testProject = Project(
  id: 'proj-1',
  name: 'Test Project',
  workspacePath: '/tmp/test-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _packConfig = 'reference:pipelines/example-inline-prompt.yaml';
const _copyTargetPath = '.artalized/pipelines/example-inline-prompt.yaml';
const _bindingPaths = [
  '.artalized/bindings/example-inline-prompt.default.binding.yaml',
  '.artalized/bindings/example-inline-prompt.mock.binding.yaml',
];

const _testPipeline = Pipeline(
  id: 'pipe-1',
  pipelineConfig: _packConfig,
  status: 'registered',
);

const _packYaml = '''
pipeline:
  id: example-inline-prompt

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
''';

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

// Records every write-class message type, in order, across connections.
void _installWsHandler(
  MockServer server, {
  required Set<String> existingBindings,
  required List<String> messageLog,
  required Map<String, String> workspaceFiles,
}) {
  server.respondToWebSocket('/', (session) async {
    try {
      while (true) {
        final msg = await session.receiveJson();
        switch (msg['type']) {
          case 'resume':
            session.sendJson({'type': 'auth_ok'});
            break;
          case 'pipeline.read':
            session.sendJson({
              'type': 'pipeline.read_ok',
              'workspace': msg['workspace'],
              'pipeline_config': msg['pipeline_config'],
              'yaml': _packYaml,
              'read_only': true,
            });
            break;
          case 'pipeline.bindings.copy_targets':
            session.sendJson({
              'type': 'pipeline.bindings.copy_targets',
              'pipeline_config': msg['pipeline_config'],
              'targets': [
                for (final path in _bindingPaths)
                  {
                    'profile': path.split('.').reversed.elementAt(2),
                    'path': path,
                    'exists': existingBindings.contains(path),
                  },
              ],
            });
            break;
          case 'pipeline.bindings.copy':
            messageLog.add('pipeline.bindings.copy');
            session.sendJson({
              'type': 'pipeline.bindings.copy_ok',
              'pipeline_config': msg['pipeline_config'],
              'written': _bindingPaths,
            });
            break;
          case 'pipeline.write':
            messageLog.add('pipeline.write');
            workspaceFiles[msg['pipeline_config'] as String] =
                msg['yaml'] as String;
            session.sendJson({
              'type': 'pipeline.write_ok',
              'workspace': msg['workspace'],
              'pipeline_config': msg['pipeline_config'],
            });
            break;
          case 'workspace.browse':
            session.sendJson({
              'type': 'error',
              'message': 'path is not a directory',
              'field': 'path',
            });
            break;
          case 'review_pipeline':
            session.sendJson({'type': 'review_pipeline', 'report': null});
            break;
          default:
            break;
        }
      }
    } on StateError {
      // Socket closed.
    }
  });
}

Future<void> _pumpEditor(
  WidgetTester tester, {
  required Set<String> existingBindings,
  required List<String> messageLog,
  required Map<String, String> workspaceFiles,
}) async {
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  _installWsHandler(
    server,
    existingBindings: existingBindings,
    messageLog: messageLog,
    workspaceFiles: workspaceFiles,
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
      pipelineApiService:
          FakePipelineApiService(initialPipelines: [_testPipeline]),
      pipelineOverviewApiServiceFactory: () =>
          FakePipelineOverviewApiService(initialPipelines: [_testPipeline]),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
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
  await tester.tap(find.byKey(ProjectOverviewTab.availableTileKey));
  await tester.pumpAndSettle();
  await pumpUntil(
    tester,
    () => find
        .byKey(PipelineEditorScreen.copyIntoWorkspaceButtonKey)
        .evaluate()
        .isNotEmpty,
    description: 'read-only banner with Copy to workspace',
    timeout: const Duration(seconds: 10),
  );
}

Future<void> _pressCopy(WidgetTester tester) async {
  await tester.tap(find.byKey(PipelineEditorScreen.copyIntoWorkspaceButtonKey));
  await tester.pumpAndSettle();
}

// The copy finishes (editor retargeted, banner gone) a moment after the last
// message; wait so the test never ends with the copy still in flight.
Future<void> _waitForCopyDone(WidgetTester tester) => pumpUntil(
      tester,
      () => find
          .byKey(PipelineEditorScreen.copyIntoWorkspaceButtonKey)
          .evaluate()
          .isEmpty,
      description: 'copy finished and editor retargeted',
    );

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-UI-107: Copy to workspace carries the pipeline bindings', () {
    testWidgets('TC-001: copy sends bindings.copy and then pipeline.write',
        (tester) async {
      final log = <String>[];
      await _pumpEditor(
        tester,
        existingBindings: {},
        messageLog: log,
        workspaceFiles: {},
      );
      await _pressCopy(tester);
      await pumpUntil(
        tester,
        () => log.length >= 2,
        description: 'bindings copy then pipeline write',
      );
      await _waitForCopyDone(tester);
      expect(log, ['pipeline.bindings.copy', 'pipeline.write']);
    });

    testWidgets(
        'TC-003: an existing binding shows one dialog; Cancel writes nothing, '
        'Confirm writes both', (tester) async {
      final log = <String>[];
      await _pumpEditor(
        tester,
        existingBindings: {..._bindingPaths},
        messageLog: log,
        workspaceFiles: {},
      );
      await _pressCopy(tester);
      await pumpUntil(
        tester,
        () => find
            .byKey(PipelineEditorScreen.overwriteConfirmDialogKey)
            .evaluate()
            .isNotEmpty,
        description: 'combined overwrite dialog',
      );
      expect(find.text('Overwrite existing files?'), findsOneWidget);
      expect(
        find.byKey(
          PipelineEditorScreen.overwriteTargetPathKey(_bindingPaths.first),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(PipelineEditorScreen.overwriteCancelKey));
      await tester.pumpAndSettle();
      expect(log, isEmpty, reason: 'Cancel writes neither pipeline nor binding');

      await _pressCopy(tester);
      await pumpUntil(
        tester,
        () => find
            .byKey(PipelineEditorScreen.overwriteConfirmKey)
            .evaluate()
            .isNotEmpty,
        description: 'combined overwrite dialog (retry)',
      );
      await tester.tap(find.byKey(PipelineEditorScreen.overwriteConfirmKey));
      await tester.pumpAndSettle();
      await pumpUntil(
        tester,
        () => log.length >= 2,
        description: 'bindings copy then pipeline write after confirm',
      );
      await _waitForCopyDone(tester);
      expect(log, ['pipeline.bindings.copy', 'pipeline.write']);
    });

    testWidgets(
        'TC-005: only the pipeline exists -> the single-file dialog wording '
        'is unchanged', (tester) async {
      final log = <String>[];
      await _pumpEditor(
        tester,
        existingBindings: {},
        messageLog: log,
        workspaceFiles: {_copyTargetPath: 'pipeline:\n  id: pre-existing\n'},
      );
      // The browse probe in this mock reports no pipelines dir, so the
      // single-file path is asserted at the controller level in
      // pipeline_editor_controller_test.dart; here, no binding overwrite
      // means no combined dialog.
      await _pressCopy(tester);
      await pumpUntil(
        tester,
        () => log.length >= 2,
        description: 'copy completes without a combined dialog',
      );
      await _waitForCopyDone(tester);
      expect(find.text('Overwrite existing files?'), findsNothing);
    });
  });
}
