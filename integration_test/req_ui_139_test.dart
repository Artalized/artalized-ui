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

// REQ-UI-139 AC-001: the agent editor's three-way Contract / Prompt
// text / Prompt file control keeps each mode's value in memory while cycling
// and saves only the active mode's key.
// AC-002: a file that still declares script_with_context opens, says what
// replaced the type, and is saved unchanged until the user replaces the node.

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

// Explicit uuid+name fields so the parser does not trigger a key migration.
const _sampleYaml = '''
pipeline:
  id: dev-pipeline

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      branch: main
    worker:
      uuid: worker
      name: 'Agent #2'
      type: agent
      contract: research
      input: start.output
''';

const _removedTypeYaml = '''
pipeline:
  id: dev-pipeline

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      branch: main
    worker:
      uuid: worker
      name: 'Contextual #2'
      type: script_with_context
      script: reference:pipelines/old.prompt.txt
      additional_context: extra
      input: start.output
''';

class _FakeEditorApiService implements PipelineEditorApiService {
  _FakeEditorApiService(this.stored);

  String stored;
  String? lastWrittenYaml;

  @override
  Future<List<BindingCopyTarget>> bindingCopyTargets(
    String workspace,
    String sourcePipelineConfig,
  ) async =>
      const <BindingCopyTarget>[];

  @override
  Future<List<String>> copyBindings(
    String workspace,
    String sourcePipelineConfig,
  ) async =>
      const <String>[];

  @override
  Future<PipelineReadResult> readPipeline(String workspace, String pipelineConfig) async {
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
  Future<PipelineValidationResult> validatePipeline(
          String workspace, String pipelineConfig, String yaml) async =>
      const PipelineValidationResult(valid: true);

  // REQ-PIPELINE-071 AC-011: on-demand stub run -- not exercised by
  // this fixture's tests, so a null report is sufficient.
  @override
  Future<StubRunReport?> stubRunPipeline(
          String workspace, String pipelineConfig) async =>
      null;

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
  Future<Map<String, String>> readArtializedConfigKeys(String workspace) async =>
      const {};

  @override
  Future<List<ContractInfo>> readWorkspaceContracts(String workspace) async =>
      const [];
}

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

Future<_FakeEditorApiService> _pumpEditor(
  WidgetTester tester, {
  String yaml = _sampleYaml,
}) async {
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

  // Log in, open the project, open the pipeline in the editor.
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
  return fakeEditor;
}

Future<void> _selectNode(WidgetTester tester, String nodeId) async {
  await tester.tap(find.byKey(EditorDagCanvas.nodeKey(nodeId)));
  await tester.pumpAndSettle();
  expect(find.byKey(NodePropertyPanel.panelKey), findsOneWidget);
}

Finder _segment(String label) => find.descendant(
    of: find.byKey(NodePropertyPanel.agentModeSwitchKey),
    matching: find.text(label));

Future<void> _selectMode(WidgetTester tester, String label) async {
  final switchFinder = find.byKey(NodePropertyPanel.agentModeSwitchKey);
  await tester.scrollUntilVisible(
    switchFinder,
    -100,
    scrollable: find
        .descendant(
          of: find.byKey(NodePropertyPanel.panelKey),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.tap(_segment(label));
  await tester.pumpAndSettle();
}

String _fieldText(WidgetTester tester, Key key) =>
    tester.widget<TextField>(find.byKey(key)).controller!.text;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-UI-139: three-way agent prompt source', () {
    testWidgets(
        'AC-001: each mode keeps its value while cycling, and a save writes '
        'only the active mode key', (tester) async {
      final fakeEditor = await _pumpEditor(tester);
      await _selectNode(tester, 'worker');

      // Author a prompt text and a prompt file.
      await _selectMode(tester, 'Prompt text');
      await tester.enterText(
          find.byKey(NodePropertyPanel.promptFieldKey), 'Do the thing.');
      await tester.pumpAndSettle();
      await _selectMode(tester, 'Prompt file');
      await tester.enterText(find.byKey(NodePropertyPanel.promptFileFieldKey),
          'reference:prompts/do.md');
      await tester.pumpAndSettle();

      // Cycle back through all three; every authored value is still there.
      await _selectMode(tester, 'Prompt text');
      expect(_fieldText(tester, NodePropertyPanel.promptFieldKey),
          'Do the thing.');
      await _selectMode(tester, 'Prompt file');
      expect(_fieldText(tester, NodePropertyPanel.promptFileFieldKey),
          'reference:prompts/do.md');
      await _selectMode(tester, 'Contract');
      await tester.tap(find.byKey(EditorRightPanel.contractTabKey));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Contract'), findsOneWidget);
      expect(
          tester
              .widget<TextField>(find.widgetWithText(TextField, 'Contract'))
              .controller!
              .text,
          'research');
      await tester.tap(find.byKey(EditorRightPanel.propertiesTabKey));
      await tester.pumpAndSettle();

      Future<NodeParseResult> saveAndParse() async {
        await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
        await tester.pumpAndSettle();
        final written = fakeEditor.lastWrittenYaml;
        expect(written, isNotNull);
        return NodeParseResult(written!);
      }

      // Contract mode saved.
      var result = await saveAndParse();
      expect(result.text, contains('contract: research'));
      expect(result.text, isNot(contains('prompt:')));
      expect(result.text, isNot(contains('prompt_file:')));
      expect(result.node.contract, 'research');

      // Prompt text mode saved.
      await _selectMode(tester, 'Prompt text');
      result = await saveAndParse();
      expect(result.text, contains('prompt: Do the thing.'));
      expect(result.text, isNot(contains('contract:')));
      expect(result.text, isNot(contains('prompt_file:')));
      expect(result.node.prompt, 'Do the thing.');

      // Prompt file mode saved.
      await _selectMode(tester, 'Prompt file');
      result = await saveAndParse();
      expect(result.text, contains('prompt_file:'));
      expect(result.text, isNot(contains('contract:')));
      expect(result.text, isNot(contains('prompt: ')));
      expect(result.node.promptFile, 'reference:prompts/do.md');
    });

    testWidgets(
        'AC-001: a kept value survives selecting another node', (tester) async {
      await _pumpEditor(tester);
      await _selectNode(tester, 'worker');
      await _selectMode(tester, 'Prompt text');
      await tester.enterText(
          find.byKey(NodePropertyPanel.promptFieldKey), 'Do the thing.');
      await tester.pumpAndSettle();
      await _selectMode(tester, 'Prompt file');

      await _selectNode(tester, 'start');
      await _selectNode(tester, 'worker');

      expect(find.byKey(NodePropertyPanel.promptFileFieldKey), findsOneWidget);
      await _selectMode(tester, 'Prompt text');
      expect(_fieldText(tester, NodePropertyPanel.promptFieldKey),
          'Do the thing.');
    });

    testWidgets(
        'AC-002: a script_with_context node opens, says what replaced it, and '
        'is replaced on request', (tester) async {
      final fakeEditor = await _pumpEditor(tester, yaml: _removedTypeYaml);
      expect(fakeEditor.lastWrittenYaml, isNull);
      expect(find.text('Replaced type: use an agent node with a prompt file'),
          findsOneWidget);

      await _selectNode(tester, 'worker');
      expect(
          find.byKey(NodePropertyPanel.removedTypeNoticeKey), findsOneWidget);

      // An unrelated edit keeps the declared type and its script.
      await tester.enterText(
          find.byKey(NodePropertyPanel.nameFieldKey), 'Renamed');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
      await tester.pumpAndSettle();
      expect(fakeEditor.lastWrittenYaml, contains('type: script_with_context'));
      expect(fakeEditor.lastWrittenYaml, contains('reference:pipelines/old.prompt.txt'));

      await tester
          .tap(find.byKey(NodePropertyPanel.replaceRemovedTypeKey));
      await tester.pumpAndSettle();
      expect(_fieldText(tester, NodePropertyPanel.promptFileFieldKey),
          'reference:pipelines/old.prompt.txt');
      await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
      await tester.pumpAndSettle();
      final saved = NodeParseResult(fakeEditor.lastWrittenYaml!);
      expect(saved.text, isNot(contains('script_with_context')));
      expect(saved.node.promptFile, 'reference:pipelines/old.prompt.txt');
      expect(saved.node.script, isNull);
      expect(saved.node.additionalContext, 'extra');
    });
  });
}

class NodeParseResult {
  NodeParseResult(this.text) {
    final parsed = parsePipelineYaml(text);
    expect(parsed.isSuccess, isTrue);
    node = parsed.state!.nodes.firstWhere((n) => n.id == 'worker');
  }

  final String text;
  late final EditorNode node;
}
