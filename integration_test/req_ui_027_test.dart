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

// REQ-UI-027 AC-005: editor-surface coverage for the multi-line "Additional
// Context" field — a multi-paragraph passage round-trips through save/reload,
// the expand modal commits edits on accept, and discards them on cancel. The
// same shared field backs both the agent (workflow) node and the agent router node.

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

// `research` is an agent node carrying an Additional Context seed; `gate` is a
// agent router node that shares the same Additional Context field. `done` gives the
// agent router node a downstream consumer so the pipeline is well-formed.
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
      additional_context: "Seed context line."
    gate:
      uuid: gate
      name: 'Agent router #3'
      type: agent_router
      contract: route
      input: research.output
      additional_context: "Route the upstream output."
    done:
      uuid: done
      name: 'Script #4'
      type: script
      script: echo done
      input: gate.approved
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

  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openProjectInShell(tester);
  await _openPipeline(tester);
  return fakeEditor;
}

// Opens the pipeline in the editor from the pipeline-overview screen. Reused by
// the reload step, which returns to overview and re-enters the editor.
Future<void> _openPipeline(WidgetTester tester) async {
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

Future<void> _selectNode(WidgetTester tester, String nodeId) async {
  await tester.tap(find.byKey(EditorDagCanvas.nodeKey(nodeId)));
  await tester.pumpAndSettle();
  expect(find.byKey(NodePropertyPanel.panelKey), findsOneWidget);
}

// Scrolls [finder] into view inside the property panel's own scrollable.
Future<void> _scrollInPanel(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    100,
    scrollable: find
        .descendant(
          of: find.byKey(NodePropertyPanel.panelKey),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
}

String _additionalContextOf(WidgetTester tester) {
  return tester
      .widget<TextField>(
          find.byKey(NodePropertyPanel.additionalContextFieldKey))
      .controller!
      .text;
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

  group('REQ-UI-027: multi-line Additional Context field in the editor', () {
    testWidgets(
        'AC-004/AC-005: a multi-paragraph passage saves as a block scalar and '
        'survives an editor reload', (tester) async {
      final fakeEditor = await _pumpEditor(tester);

      await _selectNode(tester, 'research');
      final fieldFinder =
          find.byKey(NodePropertyPanel.additionalContextFieldKey);
      await _scrollInPanel(tester, fieldFinder);

      const passage = 'First paragraph of guidance.\n'
          '\n'
          'Second paragraph with a \${nodes.start.output} reference.';
      await tester.enterText(fieldFinder, passage);
      await tester.pumpAndSettle();

      // Save and confirm the written YAML preserves the newlines verbatim as a
      // literal block scalar (AC-004), with no contract/schema change.
      await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
      await tester.pumpAndSettle();
      final written = fakeEditor.lastWrittenYaml;
      expect(written, isNotNull);
      expect(written, contains('additional_context: |'));
      expect(written, contains('First paragraph of guidance.'));
      expect(written, contains('Second paragraph with a'));

      final reparsed = parsePipelineYaml(written!);
      expect(reparsed.isSuccess, isTrue);
      final research =
          reparsed.state!.nodes.firstWhere((n) => n.id == 'research');
      expect(research.additionalContext, passage,
          reason: 'AC-004: newlines preserved verbatim — a value without a '
              'trailing newline must not gain one on the round-trip');
      expect(research.contract, 'research',
          reason: 'AC-004: presentation-only change; contract untouched');

      // Genuine reload: leaving the editor closes it, so opening it again
      // builds a brand-new controller that reads the saved YAML from scratch.
      await leavePage(tester);
      await _openPipeline(tester);
      await _selectNode(tester, 'research');
      await _scrollInPanel(tester, fieldFinder);
      expect(_additionalContextOf(tester), passage,
          reason: 'AC-004: the reloaded field shows the authored passage '
              'verbatim, with no appended trailing newline');
    });

    testWidgets(
        'AC-002: the Expand modal opens prefilled, and Done commits the edits '
        'back into the field', (tester) async {
      final fakeEditor = await _pumpEditor(tester);

      await _selectNode(tester, 'research');
      final expandFinder =
          find.byKey(NodePropertyPanel.additionalContextExpandKey);
      await _scrollInPanel(tester, expandFinder);
      await tester.tap(expandFinder);
      await tester.pumpAndSettle();

      final modalField =
          find.byKey(NodePropertyPanel.additionalContextModalFieldKey);
      expect(modalField, findsOneWidget);
      expect(
        tester.widget<TextField>(modalField).controller!.text,
        'Seed context line.',
        reason: 'AC-002: modal opens prefilled with the field content',
      );

      const edited = 'Rewritten in the\nfullscreen modal editor.';
      await tester.enterText(modalField, edited);
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(NodePropertyPanel.additionalContextModalAcceptKey));
      await tester.pumpAndSettle();

      expect(
          find.byKey(NodePropertyPanel.additionalContextModalKey), findsNothing);
      expect(_additionalContextOf(tester), edited,
          reason: 'AC-002: accepting commits the modal edits into the field');

      await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
      await tester.pumpAndSettle();
      final reparsed = parsePipelineYaml(fakeEditor.lastWrittenYaml!);
      final research =
          reparsed.state!.nodes.firstWhere((n) => n.id == 'research');
      expect(research.additionalContext, edited,
          reason: 'AC-004: the modal-edited value round-trips verbatim, with '
              'no appended trailing newline');
    });

    testWidgets(
        'AC-002: the Expand modal Cancel discards edits and leaves the field '
        'unchanged', (tester) async {
      await _pumpEditor(tester);

      await _selectNode(tester, 'research');
      final expandFinder =
          find.byKey(NodePropertyPanel.additionalContextExpandKey);
      await _scrollInPanel(tester, expandFinder);
      await tester.tap(expandFinder);
      await tester.pumpAndSettle();

      await tester.enterText(
          find.byKey(NodePropertyPanel.additionalContextModalFieldKey),
          'discarded edit');
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(NodePropertyPanel.additionalContextModalCancelKey));
      await tester.pumpAndSettle();

      expect(
          find.byKey(NodePropertyPanel.additionalContextModalKey), findsNothing);
      expect(_additionalContextOf(tester), 'Seed context line.',
          reason: 'AC-002: cancelling leaves the field unchanged');
    });

    testWidgets(
        'AC-001: the agent router node exposes the same multi-line Additional Context '
        'field with an Expand affordance', (tester) async {
      await _pumpEditor(tester);

      await _selectNode(tester, 'gate');
      final fieldFinder =
          find.byKey(NodePropertyPanel.additionalContextFieldKey);
      await _scrollInPanel(tester, fieldFinder);
      expect(fieldFinder, findsOneWidget);
      final field = tester.widget<TextField>(fieldFinder);
      expect(field.expands, isTrue);
      expect(field.maxLines, isNull);
      expect(_additionalContextOf(tester), 'Route the upstream output.');
      expect(find.byKey(NodePropertyPanel.additionalContextExpandKey),
          findsOneWidget);
    });
  });
}
