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

// REQ-UI-028: the pipeline editor renders node references as
// `<node-id>.<output-name>` and never surfaces an internal node UUID in any
// user-visible string.
//
// AC-005 integration test — exercised on web, Linux, and Android by the
// `flutter test integration_test` run:
//   - open the editor for a pipeline whose nodes carry real `uuid:` sidecars
//     (distinct from their human dict keys) and multi-node input references →
//     the properties panel renders the reference in fully-qualified human form
//     (`<node-id>.<output-name>`), the panel renders no ID row, and no UUID
//     string appears anywhere on the surface;
//   - trigger a save-validation error → the error banner names the offending
//     node by its human name, never its UUID.

import 'package:artalized_ui/artalized_ui.dart';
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
  id: 'proj-req-ui-028',
  name: 'REQ-UI-028 Test Project',
  workspacePath: '/tmp/test-req-ui-028',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'pipe-req-ui-028',
  pipelineConfig: '.artalized/pipelines/development.yaml',
  status: 'registered',
);

// Distinct UUID fragments so `find.textContaining` can assert a leak if the UI
// ever surfaces one.
const _describeUuid = '22222222-bbbb-4bbb-8bbb-222222222222';
const _validateUuid = '33333333-cccc-4ccc-8ccc-333333333333';

// A valid pipeline: every node carries a real `uuid:` sidecar whose value
// differs from its human dict key, plus a friendly `name:`. `validate` takes a
// multi-node input referencing `describe`'s `result` output. No migration runs
// (every node already has both uuid and name), so the stored input ref is the
// canonical `<uuid>.result` form the canvas resolves edges by.
const _validYaml = '''
pipeline:
  id: req-ui-028-pipeline
  next_node_index: 4

  nodes:
    start:
      uuid: 11111111-aaaa-4aaa-8aaa-111111111111
      name: 'Trigger'
      type: start
      branch: main
    describe:
      uuid: $_describeUuid
      name: 'Describe'
      type: script
      script: describe.sh
      input: start.output
    validate:
      uuid: $_validateUuid
      name: 'Validate'
      type: workflow
      contract: validate
      input: describe.result
''';

// A pipeline that fails the cross-node outputs invariant: `describe` declares a
// single `result` output, but `validate` references `describe.missing`, an
// undeclared channel. Saving surfaces the save-validation banner naming the
// offending node.
const _danglingRefYaml = '''
pipeline:
  id: req-ui-028-dangling
  next_node_index: 4

  nodes:
    start:
      uuid: 11111111-aaaa-4aaa-8aaa-111111111111
      name: 'Trigger'
      type: start
      branch: main
    describe:
      uuid: $_describeUuid
      name: 'Describe'
      type: script
      script: describe.sh
      input: start.output
      outputs:
        mode: return_code
        map:
          "0": result
        default: result
    validate:
      uuid: $_validateUuid
      name: 'Validate'
      type: workflow
      contract: validate
      input: describe.missing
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

  group('REQ-UI-028: editor renders node references without UUIDs', () {
    testWidgets(
      'AC-002/AC-003: input reference renders as <node-id>.<output-name> and '
      'no UUID appears in the editor',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        await _pumpEditor(tester, server, _FakeEditorApiService(_validYaml));

        // Nodes are keyed by their internal uuid; the canvas renders their
        // friendly names, never the uuid.
        expect(
          find.byKey(EditorDagCanvas.nodeKey(_validateUuid)),
          findsOneWidget,
          reason: 'validate node card should render on the canvas',
        );

        // Open the downstream node's property panel.
        await tester.tap(find.byKey(EditorDagCanvas.nodeKey(_validateUuid)));
        await tester.pumpAndSettle();
        expect(find.byKey(NodePropertyPanel.panelKey), findsOneWidget);

        // AC-003: the input reference renders in fully-qualified form — the
        // referenced node's node-id (its human short id / mapKey, the exact
        // token used in `${nodes.<id>.<channel>}`) plus the output channel.
        // The friendly `name` ('Describe') is deliberately NOT used here.
        expect(
          find.text('describe.result'),
          findsOneWidget,
          reason: 'AC-003: input ref must render as <node-id>.<output-name>',
        );
        // The friendly-name form must NOT be used for the reference.
        expect(
          find.text('Describe.result'),
          findsNothing,
          reason: 'AC-003: the reference uses the node-id, not the friendly name',
        );
        // The canonical UUID-keyed storage form must never surface.
        expect(
          find.text('$_describeUuid.result'),
          findsNothing,
          reason: 'AC-002: the UUID-keyed input ref must not be shown',
        );

        // AC-002: no UUID fragment appears anywhere while the panel is open.
        expect(find.textContaining('22222222'), findsNothing);
        expect(find.textContaining('33333333'), findsNothing);
        expect(find.textContaining('11111111'), findsNothing);

        // Open the referenced node and confirm its own panel never surfaces
        // the uuid. REQ-UI-069 removed the read-only ID row; the node's short
        // id stays discoverable in the YAML view map key and in a downstream
        // node's Input prefix, both asserted in req_ui_069_test.dart.
        await tester.tap(find.byKey(EditorDagCanvas.nodeKey(_describeUuid)));
        await tester.pumpAndSettle();
        expect(
          find.text('ID'),
          findsNothing,
          reason: 'REQ-UI-069 AC-001: the read-only ID row is removed',
        );
        expect(find.textContaining('22222222'), findsNothing);
        expect(find.textContaining('33333333'), findsNothing);
      },
    );

    testWidgets(
      'AC-005: a save-validation error names the node by its human name, '
      'never its UUID',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        await _pumpEditor(
            tester, server, _FakeEditorApiService(_danglingRefYaml));

        // Trigger the cross-node outputs validation: `validate` references
        // `describe.missing`, an output `describe` does not declare.
        await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
        await tester.pumpAndSettle();

        // The save-validation banner is shown and names the offending node by
        // its friendly name.
        expect(
          find.byKey(PipelineEditorScreen.saveValidationErrorBannerKey),
          findsOneWidget,
          reason: 'save must be blocked by the dangling downstream reference',
        );
        expect(
          find.textContaining("Node 'Describe'"),
          findsOneWidget,
          reason: 'AC-005: error message uses the node name, not its uuid',
        );
        // The offending node's uuid must not leak into the error banner.
        expect(find.textContaining('22222222'), findsNothing);
      },
    );
  });
}
