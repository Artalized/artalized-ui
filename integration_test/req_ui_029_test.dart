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

// REQ-UI-029: Pipeline editor omits Input section and input port on start node.
//
// AC-004 integration test: exercises on web, Linux, and Android:
//   - select a start node → no Input section visible in the properties panel
//   - no input anchor on the canvas card
//   - attempt to drag an edge from another node into the start-node card →
//     no drop target is offered

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/gestures.dart';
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
  id: 'proj-req-ui-029',
  name: 'REQ-UI-029 Test Project',
  workspacePath: '/tmp/test-req-ui-029',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'pipe-req-ui-029',
  pipelineConfig: '.artalized/pipelines/development.yaml',
  status: 'registered',
);

// Pipeline with a start node and a downstream agent node so we can attempt
// to drag an edge from the agent out-port back toward the start node.
const _pipelineYaml = '''
pipeline:
  id: req-ui-029-pipeline
  next_node_index: 2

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
  @override
  Future<PipelineReadResult> readPipeline(String workspace, String pipelineConfig) async =>
      PipelineReadResult(yaml: _pipelineYaml);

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
      String workspace, String pipelineConfig) async => null;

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
  // through real SharedPreferences by default -- unmocked, that store
  // is backed by an on-disk file that survives across separate
  // `flutter test` process invocations (and is shared by every test
  // file that happens to reuse a project id), so a tab left open by an
  // earlier run can silently restore into this one. Reset per test so
  // every project shell here starts from a clean slate.
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-UI-029: start node omits Input section and input anchor', () {
    testWidgets(
      'AC-001/AC-003: selecting the start node shows run_lane and Max Concurrent '
      'Runs but no Input field in the properties panel',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        await tester.pumpWidget(
          ArtalizedApp(
            runningPipelinesApiServiceFactory: () =>
                FakeRunningPipelinesApiService(),
            incidentsApiServiceFactory: () => FakeIncidentsApiService(),
            authClient: FakeAuthClient(),
            initialServerUrl: server.url,
            connectionPollInterval: const Duration(milliseconds: 200),
            connectionRequestTimeout: const Duration(seconds: 1),
            projectApiService:
                FakeProjectApiService(initialProjects: [_testProject]),
            pipelineApiService:
                FakePipelineApiService(initialPipelines: [_testPipeline]),
            pipelineOverviewApiServiceFactory: () =>
                FakePipelineOverviewApiService(
                    initialPipelines: [_testPipeline]),
            editorApiService: _FakeEditorApiService(),
          ),
        );
        await tester.pumpAndSettle();
        await _navigateToEditor(tester);

        // Tap the start node to open the property panel.
        await tester.tap(find.byKey(EditorDagCanvas.nodeKey('start')));
        await tester.pumpAndSettle();

        // AC-001: no Input section or field.
        expect(
          find.byKey(NodePropertyPanel.panelKey),
          findsOneWidget,
          reason: 'Properties panel should be open.',
        );
        expect(
          find.text('Input'),
          findsNothing,
          reason: 'AC-001: start node must not show an Input field.',
        );

        // AC-003: entry-point properties are still rendered.
        expect(
          find.text('run_lane'),
          findsOneWidget,
          reason: 'AC-003: run_lane field must be visible on start node.',
        );
        expect(
          find.text('Max Concurrent Runs'),
          findsOneWidget,
          reason:
              'AC-003: Max Concurrent Runs field must be visible on start node.',
        );
        expect(
          find.byKey(NodePropertyPanel.nameFieldKey),
          findsOneWidget,
          reason: 'AC-003: Name field must be visible on start node.',
        );
      },
    );

    testWidgets(
      'AC-002: dragging an edge from another node toward the start-node card '
      'offers no hover drop target',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        await tester.pumpWidget(
          ArtalizedApp(
            runningPipelinesApiServiceFactory: () =>
                FakeRunningPipelinesApiService(),
            incidentsApiServiceFactory: () => FakeIncidentsApiService(),
            authClient: FakeAuthClient(),
            initialServerUrl: server.url,
            connectionPollInterval: const Duration(milliseconds: 200),
            connectionRequestTimeout: const Duration(seconds: 1),
            projectApiService:
                FakeProjectApiService(initialProjects: [_testProject]),
            pipelineApiService:
                FakePipelineApiService(initialPipelines: [_testPipeline]),
            pipelineOverviewApiServiceFactory: () =>
                FakePipelineOverviewApiService(
                    initialPipelines: [_testPipeline]),
            editorApiService: _FakeEditorApiService(),
          ),
        );
        await tester.pumpAndSettle();
        await _navigateToEditor(tester);

        // AC-002: start node has no input anchor widget — only the out-port.
        expect(
          find.byKey(EditorDagCanvas.outPortKey('start')),
          findsOneWidget,
          reason:
              'AC-002: out-port must be present on the start node canvas card.',
        );

        // Drag from the 'build' out-port toward the 'start' body.
        final buildPortCenter =
            tester.getCenter(find.byKey(EditorDagCanvas.outPortKey('build')));
        final startBodyCenter =
            tester.getCenter(find.byKey(EditorDagCanvas.nodeKey('start')));

        final gesture = await tester.startGesture(
          buildPortCenter,
          kind: PointerDeviceKind.mouse,
        );
        // First move crosses pan-slop to trigger the drag.
        await gesture.moveTo(buildPortCenter + const Offset(0, -20));
        await tester.pump();
        // Second move lands on the start-node body.
        await gesture.moveTo(startBodyCenter);
        await tester.pump();

        // No hover-target marker should appear over the start node.
        expect(
          find.byKey(EditorDagCanvas.hoverTargetKey('start')),
          findsNothing,
          reason:
              'AC-002: start node must not display a hover drop-target marker.',
        );

        await gesture.up();
        await tester.pumpAndSettle();
      },
    );
  });
}
