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

// REQ-PIPELINE-079: the editor offers a `pipeline` node the same
// base-session kind/node dropdowns a shared-context agent gets -- with no
// context-mode dropdown (a `pipeline` node has no context mode) and no
// free-text fallback -- and round-trips a declared `base_session` plus the
// callee's `type: session` input through save unchanged (AC-007).

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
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
  name: 'Editor Project',
  workspacePath: '/tmp/test-editor',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'pipe-1',
  pipelineConfig: '.artalized/pipelines/development.yaml',
  status: 'registered',
);

// `begin` -> `base` (agent) -> `sub` (pipeline, hands `base` down as its
// base session). `sub` already declares `base_session: base` (round-trip
// fixture).
const _pipelineBaseSessionYaml = '''
pipeline:
  id: dev-pipeline

  nodes:
    begin:
      uuid: begin
      name: 'Begin'
      type: start
    base:
      uuid: base
      name: 'Base'
      type: agent
      contract: base-contract
      input: begin.output
    sub:
      uuid: sub
      name: 'Sub'
      type: pipeline
      pipeline: callee-pipeline
      base_session: base
      input: base.output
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
  _FakeEditorApiService(this.stored);

  String stored;
  String? lastWrittenYaml;

  @override
  Future<PipelineReadResult> readPipeline(
      String workspace, String pipelineConfig) async {
    return PipelineReadResult(yaml: stored);
  }

  @override
  Future<String?> writePipeline(
      String workspace, String pipelineConfig, String yaml) async {
    lastWrittenYaml = yaml;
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
      String workspace, String pipelineConfig) async {
    return null;
  }

  @override
  Future<WorkspaceBrowseResult> browseWorkspace(
      String projectId, String path) async {
    return WorkspaceBrowseResult(path: path, entries: const []);
  }

  @override
  Future<Map<String, String>> readArtializedModels(String workspace) async =>
      {};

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

Future<_FakeEditorApiService> _pumpEditor(
  WidgetTester tester,
  String yaml,
) async {
  final fakeEditor = _FakeEditorApiService(yaml);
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
      projectApiService: FakeProjectApiService(
        initialProjects: [_testProject],
      ),
      pipelineApiService: FakePipelineApiService(
        initialPipelines: [_testPipeline],
      ),
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
        initialPipelines: [_testPipeline],
      ),
      editorApiService: fakeEditor,
    ),
  );
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await waitForWorkbench(tester);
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
  return fakeEditor;
}

Future<void> _selectNode(WidgetTester tester, String nodeId) async {
  await tester.tap(find.byKey(EditorDagCanvas.nodeKey(nodeId)));
  await tester.pumpAndSettle();
  expect(find.byKey(NodePropertyPanel.panelKey), findsOneWidget);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // A relaunch restores the project's last shown tab (REQ-UI-128), so each
  // case starts from an empty store to land on the Overview destination
  // instead of the editor tab an earlier case left open.
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-PIPELINE-079: pipeline-node base_session in the editor', () {
    testWidgets(
        'AC-007: selecting a pipeline node shows the base-session kind and '
        'node dropdowns, no context-mode dropdown, and no node-id text '
        'field', (tester) async {
      await _pumpEditor(tester, _pipelineBaseSessionYaml);
      await _selectNode(tester, 'sub');

      // A `pipeline` node has no context mode -- only the kind/node chain.
      expect(
        find.byKey(NodePropertyPanel.contextModeDropdownKey),
        findsNothing,
      );
      expect(
        find.byKey(NodePropertyPanel.baseSessionKindDropdownKey),
        findsOneWidget,
      );
      expect(
        find.byKey(NodePropertyPanel.baseSessionNodeDropdownKey),
        findsOneWidget,
      );

      // No free-text field exists for authoring the base node id -- the
      // 'specific' choice is dropdown-only, same as the agent-node case.
      expect(find.widgetWithText(TextField, 'Base node'), findsNothing);
      expect(find.widgetWithText(TextField, 'Base session'), findsNothing);
    });

    testWidgets(
        'AC-007: the node dropdown lists exactly the valid upstream agent '
        'nodes', (tester) async {
      await _pumpEditor(tester, _pipelineBaseSessionYaml);
      await _selectNode(tester, 'sub');

      final nodeFinder =
          find.byKey(NodePropertyPanel.baseSessionNodeDropdownKey);
      await tester.tap(nodeFinder);
      await tester.pumpAndSettle();
      expect(find.text('Base').hitTestable(), findsWidgets);
      // 'begin' is a start node, not an agent -- it is not offered.
      expect(find.text('Begin').hitTestable(), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
    });

    testWidgets(
        'AC-007: opening a pipeline with a declared base_session and saving '
        'it untouched preserves the field', (tester) async {
      final fakeEditor = await _pumpEditor(tester, _pipelineBaseSessionYaml);

      await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
      await tester.pumpAndSettle();

      expect(fakeEditor.lastWrittenYaml, isNotNull);
      expect(fakeEditor.lastWrittenYaml, contains('base_session: base'));
      // A `pipeline` node never emits a `context:` value.
      expect(fakeEditor.lastWrittenYaml, isNot(contains('context: shared')));
    });
  });
}
