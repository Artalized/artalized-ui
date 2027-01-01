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

// REQ-UI-102 AC-8 (TC-008c/TC-008d): the right panel shows exactly one
// heading when nothing is selected, and inspector labels never clip at the
// panel's narrow, 0.85-scaled minimum width.
//
// Harness mirrors req_ui_084_test.dart's `_openEditor`.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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
  id: 'proj-102-panel',
  name: 'Right Panel Project',
  workspacePath: '/tmp/test-editor-102-panel',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'pipe-102-panel',
  pipelineConfig: '.artalized/pipelines/panel-demo.yaml',
  status: 'registered',
);

const _sampleYaml = '''
pipeline:
  id: panel-demo

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
    build:
      uuid: build
      name: 'Agent #1'
      type: agent
      run_lane: main
      contract: build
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
  String stored = _sampleYaml;
  int writeCount = 0;

  @override
  Future<PipelineReadResult> readPipeline(
          String workspace, String pipelineConfig) async =>
      PipelineReadResult(yaml: stored);

  @override
  Future<String?> writePipeline(
      String workspace, String pipelineConfig, String yaml) async {
    writeCount++;
    stored = yaml;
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
  Future<Map<String, String>> readArtializedConfigKeys(
          String workspace) async =>
      const {};

  @override
  Future<List<ContractInfo>> readWorkspaceContracts(String workspace) async =>
      const [];
}

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

Future<_FakeEditorApiService> _openEditor(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final fakeEditor = _FakeEditorApiService();
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  addTearDown(server.stop);

  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(),
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: [_testProject]),
      pipelineApiService: FakePipelineApiService(initialPipelines: [_testPipeline]),
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
        initialPipelines: [_testPipeline],
      ),
      editorApiService: fakeEditor,
    ),
  );
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openProjectInShell(tester);
  await pumpUntil(
    tester,
    () => find.byKey(ProjectOverviewTab.availableTileKey).evaluate().isNotEmpty,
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
  return fakeEditor;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'TC-008c: with nothing selected, the header is absent and exactly one '
    "'Test cases' label (the tab) is rendered",
    (tester) async {
      await _openEditor(tester);

      expect(find.byKey(EditorRightPanel.headerKey), findsNothing);
      // Scoped to the panel itself -- the workbench sidebar has its own,
      // separate "Test cases" navigation entry outside this panel.
      expect(
        find.descendant(
          of: find.byKey(EditorRightPanel.panelKey),
          matching: find.text('Test cases'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'TC-008d: at the 240px inspector minimum, no inspector label overflows',
    (tester) async {
      await _openEditor(tester);

      await tester.tap(find.byKey(EditorDagCanvas.nodeKey('build')));
      await tester.pumpAndSettle();

      // A single heading now shows the node's name.
      expect(find.byKey(EditorRightPanel.headerKey), findsOneWidget);

      // Drag the inspector splitter far past its minimum -- `invert: true`
      // means dragging right shrinks it -- clamping lands exactly at 240px.
      await tester.drag(
        find.byKey(PipelineEditorScreen.inspectorSplitterKey),
        const Offset(400, 0),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);

      final panelFinder = find.byKey(NodePropertyPanel.panelKey);
      expect(panelFinder, findsOneWidget);
      final textFinder = find.descendant(
        of: panelFinder,
        matching: find.byType(Text),
      );
      for (final element in textFinder.evaluate()) {
        final renderObject = element.renderObject;
        if (renderObject is! RenderParagraph) continue;
        expect(
          renderObject.didExceedMaxLines,
          isFalse,
          reason: 'A label clipped at the 240px inspector minimum.',
        );
      }
      expect(tester.takeException(), isNull);
    },
  );
}
