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

// REQ-UI-069: the node properties panel renders no read-only ID row, and the
// node's short id stays discoverable elsewhere in the editor.
//
// AC-008 integration test — exercised on web, Linux, and Android by the
// `flutter test integration_test` run: open a pipeline whose nodes carry real
// `uuid:` sidecars distinct from their human map keys, select a node, and
// assert the properties panel renders no ID row while the node's short id is
// still visible in the YAML view as its map key and in the downstream node's
// Input field as the `<node-id>` prefix of `<node-id>.<channel>`.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _testProject = Project(
  id: 'proj-req-ui-069',
  name: 'REQ-UI-069 Test Project',
  workspacePath: '/tmp/test-req-ui-069',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'pipe-req-ui-069',
  pipelineConfig: '.artalized/pipelines/development.yaml',
  status: 'registered',
);

const _describeUuid = '22222222-bbbb-4bbb-8bbb-222222222222';
const _validateUuid = '33333333-cccc-4ccc-8ccc-333333333333';

// Every node carries a `uuid:` sidecar whose value differs from its human map
// key, so a short id surfacing anywhere is unambiguously the map key and not
// the internal id. `validate` takes its input from `describe`'s `result`
// output, which is where the short id remains visible in the panel.
const _validYaml = '''
pipeline:
  id: req-ui-069-pipeline
  next_node_index: 4

  nodes:
    main:
      uuid: 11111111-aaaa-4aaa-8aaa-111111111111
      name: 'Trigger'
      type: start
      run_lane: main
    describe:
      uuid: $_describeUuid
      name: 'Describe'
      type: script
      script: describe.sh
      input: main.output
      outputs:
        mode: return_code
        map:
          "0": result
        default: result
    validate:
      uuid: $_validateUuid
      name: 'Validate'
      type: agent
      contract: validate
      input: describe.result
''';

class _FakeEditorApiService implements PipelineEditorApiService {

  @override
  Future<List<BindingCopyTarget>> bindingCopyTargets(
    String workspace,
    String sourcePipelineConfig,
  ) async => const <BindingCopyTarget>[];

  @override
  Future<List<String>> copyBindings(
    String workspace,
    String sourcePipelineConfig,
  ) async => const <String>[];
  _FakeEditorApiService(this._yaml);

  final String _yaml;

  @override
  Future<PipelineReadResult> readPipeline(String workspace, String pipelineConfig) async =>
      PipelineReadResult(yaml: _yaml);

  @override
  Future<String?> writePipeline(
      String workspace, String pipelineConfig, String yaml) async {
    return null;
  }

  // REQ-PIPELINE-071 AC-011: on-demand stub run -- not exercised by
  // this fixture's tests, so a null report is sufficient.
  @override
  Future<StubRunReport?> stubRunPipeline(
          String workspace, String pipelineConfig) async =>
      null;

  @override
  Future<PipelineValidationResult> validatePipeline(
          String workspace, String pipelineConfig, String yaml) async =>
      const PipelineValidationResult(valid: true);

  @override
  Future<ReviewReport?> reviewPipeline(
          String workspace, String pipelineConfig) async =>
      null;

  @override
  Future<WorkspaceBrowseResult> browseWorkspace(
          String projectId, String path) async =>
      WorkspaceBrowseResult(path: path, entries: const []);

  @override
  Future<Map<String, String>> readArtializedModels(String workspace) async =>
      const {};

  @override
  Future<Map<String, String>> readArtializedConfigKeys(String workspace) async =>
      const {};

  @override
  Future<List<ContractInfo>> readWorkspaceContracts(String workspace) async =>
      const [];
}

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

Future<void> _pumpEditor(
  WidgetTester tester,
  MockServer server,
  PipelineEditorApiService editor,
) async {
  await tester.pumpWidget(
    ArtalizedApp(
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: [_testProject]),
      pipelineApiService:
          FakePipelineApiService(initialPipelines: [_testPipeline]),
      pipelineOverviewApiServiceFactory: () =>
          FakePipelineOverviewApiService(initialPipelines: [_testPipeline]),
      editorApiService: editor,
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
    () =>
        find.byKey(PipelineEditorScreen.canvasViewKey).evaluate().isNotEmpty ||
        find.byKey(PipelineEditorScreen.yamlViewKey).evaluate().isNotEmpty,
    description: 'editor loaded',
    timeout: const Duration(seconds: 10),
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // REQ-UI-082: WorkbenchShell persists per-project tab/geometry state
  // through real SharedPreferences by default -- unmocked, that store
  // is backed by an on-disk file that survives across separate
  // `flutter test` process invocations (and is shared by every test
  // file that happens to reuse a project id), so a tab left open by an
  // earlier run can silently restore into this one. Reset per test so
  // every project shell here starts from a clean slate.
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-UI-069: the properties panel renders no read-only ID row', () {
    testWidgets(
      'AC-001/AC-005/AC-008: selecting a node shows a panel with no ID row '
      'while its short id stays visible in the YAML view',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        await _pumpEditor(tester, server, _FakeEditorApiService(_validYaml));

        // Select the upstream node: its properties panel opens with no ID row.
        await tester.tap(find.byKey(EditorDagCanvas.nodeKey(_describeUuid)));
        await tester.pumpAndSettle();

        expect(find.byKey(NodePropertyPanel.panelKey), findsOneWidget);
        expect(
          find.text('ID'),
          findsNothing,
          reason: 'AC-001: the read-only ID row is removed from the panel',
        );
        expect(
          find.textContaining(_describeUuid),
          findsNothing,
          reason: 'no internal uuid may surface in the editor',
        );

        // AC-005: the short id is still reachable from a downstream node's
        // Input field as the `<node-id>` prefix of the qualified reference.
        await tester.tap(find.byKey(EditorDagCanvas.nodeKey(_validateUuid)));
        await tester.pumpAndSettle();

        expect(
          find.text('describe.result'),
          findsOneWidget,
          reason: 'AC-005: the Input reference carries the human short id',
        );
        expect(find.text('ID'), findsNothing);

        // AC-005: the short id is also the node's map key in the YAML view.
        await tester.tap(find.byKey(PipelineEditorScreen.toggleKey));
        await tester.pumpAndSettle();

        expect(find.byKey(PipelineEditorScreen.yamlViewKey), findsOneWidget);
        final yamlText = tester
            .widget<TextField>(
                find.byKey(PipelineYamlEditorWidget.editorKey))
            .controller!
            .text;
        expect(
          yamlText,
          contains('    describe:'),
          reason: 'AC-005: the YAML view shows the short id as the map key',
        );
        expect(yamlText, contains('    validate:'));
      },
    );
  });
}
