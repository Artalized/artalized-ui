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

// REQ-UI-030 AC-004: consolidated cross-platform integration test.
//
// Exercises, in one file, the full acceptance flow on the properties panel of
// a start node:
//   1. AC-001: the entry-point lane field is labelled `run_lane`, never
//      "Branch";
//   2. AC-002: an info affordance sits on the field and reveals the exact
//      "not a git branch" help copy when tapped;
//   3. AC-003: editing the field and saving persists the `run_lane` key into
//      the pipeline YAML.
//
// Per the project's Flutter integration-first strategy this file runs
// unmodified via `flutter test integration_test/req_ui_030_test.dart -d
// <device>` on any target. `flutter devices` here reports `linux` and an
// `android` emulator; `chrome` (web) is targeted the same way. Any target that
// cannot be exercised in CI is documented as a manual step in the test plan
// rather than silently skipped.

const _testProject = Project(
  id: 'proj-req-ui-030',
  name: 'REQ-UI-030 Project',
  workspacePath: '/tmp/test-req-ui-030',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'pipe-req-ui-030',
  pipelineConfig: '.artalized/pipelines/req-ui-030.yaml',
  status: 'registered',
);

const _sampleYaml = '''
pipeline:
  id: req-ui-030-pipeline

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
    build:
      uuid: build
      name: 'Workflow #2'
      type: workflow
      contract: build
      input: start.output
''';

const _helpText =
    'Identifies a concurrency lane for runs starting at this entry point '
    '— not a git branch.';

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
  _FakeEditorApiService(this.stored);

  String stored;
  String? lastWrittenYaml;

  @override
  Future<PipelineReadResult> readPipeline(String workspace, String pipelineConfig) async =>
      PipelineReadResult(yaml: stored);

  @override
  Future<String?> writePipeline(
      String workspace, String pipelineConfig, String yaml) async {
    lastWrittenYaml = yaml;
    stored = yaml;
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

Widget _app({
  required PipelineEditorApiService editorApiService,
  required String serverUrl,
}) {
  return ArtalizedApp(
    runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
    incidentsApiServiceFactory: () => FakeIncidentsApiService(),
    authClient: FakeAuthClient(),
    initialServerUrl: serverUrl,
    connectionPollInterval: const Duration(milliseconds: 200),
    connectionRequestTimeout: const Duration(seconds: 1),
    projectApiService: FakeProjectApiService(initialProjects: [_testProject]),
    pipelineApiService:
        FakePipelineApiService(initialPipelines: [_testPipeline]),
    pipelineOverviewApiServiceFactory: () =>
        FakePipelineOverviewApiService(initialPipelines: [_testPipeline]),
    editorApiService: editorApiService,
  );
}

Future<void> _navigateToEditor(WidgetTester tester) async {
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
    () => find.byKey(PipelineEditorScreen.canvasViewKey).evaluate().isNotEmpty,
    description: 'editor loaded',
    timeout: const Duration(seconds: 10),
  );
}

Future<void> _openStartPanel(WidgetTester tester) async {
  await tester.tap(find.byKey(EditorDagCanvas.nodeKey('start')));
  await tester.pumpAndSettle();
  expect(find.byKey(NodePropertyPanel.panelKey), findsOneWidget);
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

  group('REQ-UI-030 AC-004: run_lane label, help, and YAML round-trip', () {
    testWidgets(
      'AC-001/AC-002: the start node field reads run_lane, never "Branch", and '
      'the info affordance reveals the "not a git branch" copy',
      (tester) async {
        final fakeEditor = _FakeEditorApiService(_sampleYaml);
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        await tester.pumpWidget(
            _app(editorApiService: fakeEditor, serverUrl: server.url));
        await tester.pumpAndSettle();
        await _navigateToEditor(tester);
        await _openStartPanel(tester);

        // AC-001: the field is labelled run_lane and never "Branch".
        expect(find.text('run_lane'), findsOneWidget,
            reason: 'AC-001: the entry-point lane field reads run_lane.');
        expect(find.text('Branch'), findsNothing,
            reason: 'AC-001: no UI label uses the word "branch".');

        // AC-002: the help affordance carries the exact copy.
        final helpFinder = find.byKey(NodePropertyPanel.runLaneHelpKey);
        expect(helpFinder, findsOneWidget,
            reason: 'AC-002: an info affordance sits on the run_lane field.');
        expect(tester.widget<Tooltip>(helpFinder).message, _helpText);
        expect(NodePropertyPanel.runLaneHelpText, _helpText);

        // AC-002: tapping the affordance reveals the help text.
        await tester.tap(helpFinder);
        await tester.pumpAndSettle();
        expect(find.text(_helpText), findsOneWidget,
            reason: 'AC-002: the affordance reveals the help copy on tap.');
      },
    );

    testWidgets(
      'AC-003: editing the run_lane field and saving writes the run_lane key '
      'into the pipeline YAML',
      (tester) async {
        final fakeEditor = _FakeEditorApiService(_sampleYaml);
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        await tester.pumpWidget(
            _app(editorApiService: fakeEditor, serverUrl: server.url));
        await tester.pumpAndSettle();
        await _navigateToEditor(tester);
        await _openStartPanel(tester);

        final runLaneField = find.widgetWithText(TextField, 'run_lane');
        expect(runLaneField, findsOneWidget);
        await tester.enterText(runLaneField, 'release');
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
        await tester.pumpAndSettle();

        expect(fakeEditor.lastWrittenYaml, isNotNull);
        expect(fakeEditor.lastWrittenYaml, contains('run_lane: release'),
            reason: 'AC-003: the editor writes the field as run_lane.');
        expect(fakeEditor.lastWrittenYaml, isNot(contains('branch: release')),
            reason: 'AC-003: no branch key is emitted for this field.');
      },
    );
  });
}
