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

// REQ-UI-102 AC-2 (TC-002): opening an existing pipeline loads its review
// findings without the user having to save first.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/fake_auth_client.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

const _testProject = Project(
  id: 'proj-1',
  name: 'Review-on-open Project',
  workspacePath: '/tmp/test-review-on-open',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'pipe-1',
  pipelineConfig: '.artalized/pipelines/development.yaml',
  status: 'registered',
);

const _sampleYaml = '''
pipeline:
  id: dev-pipeline

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
    build:
      uuid: build
      name: 'Agent #2'
      type: agent
      skill: build
      input: start.output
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
  int reviewCount = 0;
  int writeCount = 0;
  ReviewReport? nextReviewReport;

  @override
  Future<PipelineReadResult> readPipeline(
          String workspace, String pipelineConfig) async =>
      PipelineReadResult(yaml: _sampleYaml);

  @override
  Future<String?> writePipeline(
      String workspace, String pipelineConfig, String yaml) async {
    writeCount++;
    return null;
  }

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
      String workspace, String pipelineConfig) async {
    reviewCount++;
    return nextReviewReport;
  }

  @override
  Future<WorkspaceBrowseResult> browseWorkspace(
          String projectId, String path) async =>
      WorkspaceBrowseResult(path: path, entries: const []);

  @override
  Future<Map<String, String>> readArtializedModels(String workspace) async =>
      const {};

  @override
  Future<Map<String, String>> readArtializedConfigKeys(
          String workspace) async =>
      const {};

  @override
  Future<List<ContractInfo>> readWorkspaceContracts(String workspace) async =>
      const [];
}

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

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
  // through real SharedPreferences by default -- unmocked, that store is
  // backed by an on-disk file that survives across separate `flutter test`
  // process invocations (and is shared by every test file that happens to
  // reuse a project id), so a tab left open by an earlier run can silently
  // restore into this one. Reset per test so the shell always starts from a
  // clean slate.
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'TC-002: opening an existing pipeline runs the reviewer without a save '
    'and renders its findings',
    (tester) async {
      final fakeEditor = _FakeEditorApiService();
      fakeEditor.nextReviewReport = const ReviewReport(
        rootPipeline: '.artalized/pipelines/development.yaml',
        pipelinesVisited: ['.artalized/pipelines/development.yaml'],
        findings: [
          ReviewFinding(
            severity: ReviewSeverity.warning,
            category: 'unused-node',
            message: "Node 'build' output is never consumed",
            path: 'dev-pipeline',
            nodeId: 'build',
          ),
        ],
        fatalCount: 0,
        warningCount: 1,
        infoCount: 0,
      );

      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      addTearDown(server.stop);

      await tester.pumpWidget(
        ArtalizedApp(
          authClient: FakeAuthClient(),
          runningPipelinesApiServiceFactory: () =>
              FakeRunningPipelinesApiService(),
          incidentsApiServiceFactory: () => FakeIncidentsApiService(),
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
          projectApiService: FakeProjectApiService(
            initialProjects: [_testProject],
          ),
          pipelineApiService: FakePipelineApiService(
            initialPipelines: [_testPipeline],
          ),
          pipelineOverviewApiServiceFactory: () =>
              FakePipelineOverviewApiService(
            initialPipelines: [_testPipeline],
          ),
          editorApiService: fakeEditor,
        ),
      );
      await tester.pumpAndSettle();

      // Before opening the editor, nothing has been reviewed or written.
      expect(fakeEditor.reviewCount, 0);
      expect(fakeEditor.writeCount, 0);

      await _navigateToEditor(tester);
      await tester.pumpAndSettle();

      // Opening the pipeline fired exactly one review, with no write.
      expect(fakeEditor.reviewCount, 1);
      expect(fakeEditor.writeCount, 0);
      expect(
        find.textContaining("Node 'build' output is never consumed"),
        findsOneWidget,
      );
    },
  );
}
