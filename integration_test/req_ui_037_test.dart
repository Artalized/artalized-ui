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

// REQ-UI-037 AC-007: editor-surface coverage for inline-prompt agent nodes —
// mode switch rendering, mode-switch field clearing (both directions),
// multi-paragraph prompt persistence through save, the node-card Line 2
// prompt excerpt, and the interactive toggle composing with both modes.
// The detail-panel full-prompt rendering (AC-004) is asserted in
// req_ui_036_test.dart against the monitor's MockServer wire fixtures.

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
// `research` is a Workflow (contract-bound) agent; `summarise` is an
// inline-prompt agent.
const _sampleYaml = '''
pipeline:
  id: dev-pipeline

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      branch: main
    research:
      uuid: research
      name: 'Agent #2'
      type: agent
      contract: research
      input: start.output
    summarise:
      uuid: summarise
      name: 'Agent #3'
      type: agent
      prompt: "Summarise the research output in one sentence."
      input: research.output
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
  String? lastWrittenYaml;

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

Future<_FakeEditorApiService> _pumpEditor(WidgetTester tester) async {
  final fakeEditor = _FakeEditorApiService();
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

// A segment of the agent prompt-source switch, located by key because the
// 'Contract' label is also the contract tab/field label.
Finder _segment(String label) => find.descendant(
    of: find.byKey(NodePropertyPanel.agentModeSwitchKey),
    matching: find.text(label));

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

  group('REQ-UI-037: inline-prompt agent nodes in the editor', () {
    testWidgets(
        'AC-001/AC-003: mode switch renders; inline-prompt card shows the '
        'Line 2 prompt excerpt', (tester) async {
      await _pumpEditor(tester);

      // AC-003: the inline-prompt agent's card carries the prompt excerpt
      // on Line 2 instead of a (missing) contract name.
      expect(
        find.text('prompt: "Summarise the research output in one sentence."'),
        findsOneWidget,
      );
      // The contract-bound agent keeps its contract resource on Line 2. The
      // kind is in the card's header and not repeated there (REQ-UI-090).
      expect(
        find.descendant(
          of: find.byKey(EditorDagCanvas.nodeKey('research')),
          matching: find.text('research'),
        ),
        findsOneWidget,
      );

      // AC-001: selecting an agent shows the two-option mode switch.
      await _selectNode(tester, 'research');
      expect(
          find.byKey(NodePropertyPanel.agentModeSwitchKey), findsOneWidget);
      expect(_segment('Contract'), findsOneWidget);
      expect(_segment('Prompt text'), findsOneWidget);
      // Workflow mode: contract field, no prompt textarea.
      //
      // REQ-UI-092: the Contract field lives on its own tab now.
      await tester.tap(find.byKey(EditorRightPanel.contractTabKey));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Contract'), findsOneWidget);
      expect(find.byKey(NodePropertyPanel.promptFieldKey), findsNothing);
    });

    testWidgets(
        'AC-001/AC-002: switching to Prompt text drops the contract key, '
        'and a multi-paragraph prompt persists through save', (tester) async {
      final fakeEditor = await _pumpEditor(tester);

      await _selectNode(tester, 'research');
      await tester.tap(_segment('Prompt text'));
      await tester.pumpAndSettle();

      // The prompt textarea replaces the contract field.
      final promptFinder = find.byKey(NodePropertyPanel.promptFieldKey);
      expect(promptFinder, findsOneWidget);
      expect(find.widgetWithText(TextField, 'Contract'), findsNothing);

      const prompt = 'Ask the user which README section needs a rewrite.\n'
          '\n'
          'Then rewrite it using \${nodes.start.output} as context.';
      await tester.enterText(promptFinder, prompt);
      await tester.pumpAndSettle();

      // Save and verify the written YAML: prompt present (as a literal
      // block, multi-paragraph intact), contract removed.
      await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
      await tester.pumpAndSettle();
      final written = fakeEditor.lastWrittenYaml;
      expect(written, isNotNull);
      expect(written, contains('prompt: |'));
      expect(written,
          contains('Ask the user which README section needs a rewrite.'));
      expect(written,
          contains('Then rewrite it using \${nodes.start.output} as context.'));
      expect(written, isNot(contains('contract: research')));

      // Round-trip through the parser: the multi-paragraph content is intact.
      final reparsed = parsePipelineYaml(written!);
      expect(reparsed.isSuccess, isTrue);
      final research =
          reparsed.state!.nodes.firstWhere((n) => n.id == 'research');
      expect(research.prompt, prompt,
          reason: 'the multi-line prompt round-trips verbatim — a value '
              'without a trailing newline must not gain one');
      expect(research.contract, isNull);
    });

    testWidgets(
        'AC-001/AC-002: switching from Prompt text back to Contract drops '
        'the saved prompt key', (tester) async {
      final fakeEditor = await _pumpEditor(tester);

      await _selectNode(tester, 'summarise');
      // The inline-prompt agent opens in Prompt text mode, populated.
      final promptFinder = find.byKey(NodePropertyPanel.promptFieldKey);
      expect(promptFinder, findsOneWidget);
      expect(
        tester.widget<TextField>(promptFinder).controller!.text,
        'Summarise the research output in one sentence.',
      );

      await tester.tap(_segment('Contract'));
      await tester.pumpAndSettle();
      expect(promptFinder, findsNothing);
      // REQ-UI-092: the Contract field lives on its own tab now; switch to
      // it, assert, then switch back to Properties -- the mode switch
      // tapped below lives there.
      await tester.tap(find.byKey(EditorRightPanel.contractTabKey));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Contract'), findsOneWidget);
      await tester.tap(find.byKey(EditorRightPanel.propertiesTabKey));
      await tester.pumpAndSettle();

      // REQ-UI-139 AC-001: flipping back to Prompt text restores the
      // value that was authored before leaving the mode.
      await tester.tap(_segment('Prompt text'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(promptFinder).controller!.text,
        'Summarise the research output in one sentence.',
      );
      await tester.tap(_segment('Contract'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
      await tester.pumpAndSettle();
      final written = fakeEditor.lastWrittenYaml;
      expect(written, isNotNull);
      expect(written, isNot(contains('prompt:')));

      // AC-005: the node card falls back to the bare type label once neither
      // a contract nor a prompt is set.
      final reparsed = parsePipelineYaml(written!);
      final summarise =
          reparsed.state!.nodes.firstWhere((n) => n.id == 'summarise');
      expect(summarise.prompt, isNull);
      expect(summarise.contract, isNull);
    });

    testWidgets(
        'AC-005/AC-006: a new agent node defaults to Workflow mode, and '
        'the interactive toggle is visible in both modes', (tester) async {
      await _pumpEditor(tester);

      // AC-005: a freshly added agent node opens in Workflow mode with
      // an empty contract (skill) selection.
      await tester.tap(find.byKey(PipelineEditorScreen.addNodeButtonKey));
      await tester.pumpAndSettle();
      // Tap the ListTile so the hit test reaches its onTap. The node-type
      // picker's option label is 'Agent' (EditorNodeStyle.forKind), not
      // 'Workflow' -- this finder was stale (pre-existing, unrelated to this
      // requirement's instruction-source relabeling) and never matched.
      await tester.tap(find.widgetWithText(ListTile, 'Agent'));
      await tester.pumpAndSettle();
      // The sample pipeline has three nodes, so the added node is the fourth.
      await _selectNode(tester, 'new_node_4');
      expect(
          find.byKey(NodePropertyPanel.agentModeSwitchKey), findsOneWidget);
      // REQ-UI-092: the Contract field lives on its own tab now; switch to
      // it, assert, then switch back to Properties for the rest of the test.
      await tester.tap(find.byKey(EditorRightPanel.contractTabKey));
      await tester.pumpAndSettle();
      final contractField = find.widgetWithText(TextField, 'Contract');
      expect(contractField, findsOneWidget);
      expect(
        tester.widget<TextField>(contractField).controller!.text,
        isEmpty,
      );
      expect(find.byKey(NodePropertyPanel.promptFieldKey), findsNothing);
      await tester.tap(find.byKey(EditorRightPanel.propertiesTabKey));
      await tester.pumpAndSettle();

      // AC-006: interactive toggle visible in Workflow mode...
      final switchFinder = find.byKey(NodePropertyPanel.interactiveSwitchKey);
      await tester.scrollUntilVisible(
        switchFinder,
        100,
        scrollable: find
            .descendant(
              of: find.byKey(NodePropertyPanel.panelKey),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(switchFinder, findsOneWidget);

      // ...and still visible alongside the prompt textarea in inline mode.
      // REQ-UI-082: the shell narrows the property panel's available width
      // (it now shares the window with the rail and sidebar), so the mode
      // switch scrolled out of view above needs to be scrolled back into
      // view before it can be tapped by its label text.
      final modeSwitchFinder =
          find.byKey(NodePropertyPanel.agentModeSwitchKey);
      await tester.scrollUntilVisible(
        modeSwitchFinder,
        -100,
        scrollable: find
            .descendant(
              of: find.byKey(NodePropertyPanel.panelKey),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(_segment('Prompt text'));
      await tester.pumpAndSettle();
      expect(find.byKey(NodePropertyPanel.promptFieldKey), findsOneWidget);
      await tester.scrollUntilVisible(
        switchFinder,
        100,
        scrollable: find
            .descendant(
              of: find.byKey(NodePropertyPanel.panelKey),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(switchFinder, findsOneWidget);
    });
  });
}
