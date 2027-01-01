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

// REQ-UI-042 AC-005: end-to-end editor coverage for the conditional-execution
// section and the canvas gated-icon badge. Exercises: open editor, select a
// node, choose a boolean key (the operator offers "is true" / "is false" and
// no value input), save -> canvas shows the badge; flip the polarity to
// "is false" -> the negated gate persists; switch to a number key, set `> 0`,
// save -> the expression persists; clear the key, save -> the badge is removed.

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

const _sampleYaml = '''
pipeline:
  id: dev-pipeline

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      branch: main
    gate_me:
      uuid: gate_me
      name: 'Script #2'
      type: script
      script: run.sh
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
  String? lastWrittenYaml;
  Map<String, String> configKeysFixture = const {
    'feature_on': 'boolean',
    'min_score': 'number',
    'environment': 'string',
  };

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
      const {};

  @override
  Future<Map<String, String>> readArtializedConfigKeys(String workspace) async =>
      configKeysFixture;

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

// Scrolls the property panel until [key] is visible, then returns.
Future<void> _revealInPanel(WidgetTester tester, Key key) async {
  await tester.scrollUntilVisible(
    find.byKey(key),
    120,
    scrollable: find
        .descendant(
          of: find.byKey(NodePropertyPanel.panelKey),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
}

// Opens the config-key dropdown and selects the item whose visible label is
// [label]. `.last` targets the menu overlay entry rather than the closed
// button's copy of the same text.
Future<void> _pickKey(WidgetTester tester, String label) async {
  await _revealInPanel(tester, NodePropertyPanel.whenKeyDropdownKey);
  await tester.tap(find.byKey(NodePropertyPanel.whenKeyDropdownKey));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
  await tester.pumpAndSettle();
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

  group('REQ-UI-042: conditional-execution editor and canvas badge', () {
    testWidgets(
        'AC-005: author a boolean gate then a number gate, then clear it',
        (tester) async {
      final fakeEditor = await _pumpEditor(tester);

      // No gate initially -> no badge on the target node.
      expect(find.byKey(EditorDagCanvas.gatedBadgeKey('gate_me')), findsNothing);

      await _selectNode(tester, 'gate_me');

      // --- Boolean key: the operator states the gate polarity directly. ---
      await _pickKey(tester, 'config.feature_on (boolean)');
      await _revealInPanel(tester, NodePropertyPanel.whenOperatorDropdownKey);
      final boolOperator = tester.widget<DropdownButton<bool>>(
          find.byKey(NodePropertyPanel.whenOperatorDropdownKey));
      expect(
        boolOperator.items!.map((item) => (item.child as Text).data).toList(),
        ['is true', 'is false'],
      );
      expect(boolOperator.value, isTrue);
      expect(find.byKey(NodePropertyPanel.whenValueFieldKey), findsNothing,
          reason: 'AC-001a: a boolean gate has no separate value input');

      await _save(tester);
      expect(fakeEditor.lastWrittenYaml, contains('when: config.feature_on'));
      // AC-003: the canvas now shows the gated badge.
      expect(
        find.byKey(EditorDagCanvas.gatedBadgeKey('gate_me')),
        findsOneWidget,
      );

      // --- Flip the polarity: "is false" saves the negated gate. ---
      await tester.tap(find.byKey(NodePropertyPanel.whenOperatorDropdownKey));
      await tester.pumpAndSettle();
      await tester.tap(find.text('is false').last);
      await tester.pumpAndSettle();

      await _save(tester);
      expect(
        fakeEditor.lastWrittenYaml,
        contains('when: config.feature_on == false'),
      );
      expect(
        find.byKey(EditorDagCanvas.gatedBadgeKey('gate_me')),
        findsOneWidget,
      );

      // --- Switch to a number key with `> 0`. ---
      await _pickKey(tester, 'config.min_score (number)');
      await _revealInPanel(tester, NodePropertyPanel.whenOperatorDropdownKey);
      await tester.tap(find.byKey(NodePropertyPanel.whenOperatorDropdownKey));
      await tester.pumpAndSettle();
      await tester.tap(find.text('>').last);
      await tester.pumpAndSettle();
      await _revealInPanel(tester, NodePropertyPanel.whenValueFieldKey);
      await tester.enterText(
          find.byKey(NodePropertyPanel.whenValueFieldKey), '0');
      await tester.pumpAndSettle();

      await _save(tester);
      expect(
        fakeEditor.lastWrittenYaml,
        contains('when: config.min_score > 0'),
      );
      // Round-trips through the parser as a valid single expression.
      final reparsed = parsePipelineYaml(fakeEditor.lastWrittenYaml!);
      expect(reparsed.isSuccess, isTrue);
      expect(
        reparsed.state!.nodes.firstWhere((n) => n.id == 'gate_me').when,
        'config.min_score > 0',
      );
      expect(
        find.byKey(EditorDagCanvas.gatedBadgeKey('gate_me')),
        findsOneWidget,
      );

      // --- Clear the key: the gate and badge are removed. ---
      await _pickKey(tester, 'None (always run)');
      await _save(tester);
      expect(fakeEditor.lastWrittenYaml, isNot(contains('when:')));
      expect(
        find.byKey(EditorDagCanvas.gatedBadgeKey('gate_me')),
        findsNothing,
      );
    });

    testWidgets('AC-004: empty config disables the key dropdown with a hint',
        (tester) async {
      final fakeEditor = await _pumpEditor(tester);
      fakeEditor.configKeysFixture = const {};

      await _selectNode(tester, 'gate_me');
      await _revealInPanel(tester, NodePropertyPanel.whenDisabledHintKey);

      expect(
        find.byKey(NodePropertyPanel.whenDisabledHintKey),
        findsOneWidget,
      );
      expect(find.textContaining('No config keys defined'), findsOneWidget);
      final dropdown = tester.widget<DropdownButton<String?>>(
          find.byKey(NodePropertyPanel.whenKeyDropdownKey));
      expect(dropdown.onChanged, isNull);
    });
  });
}
