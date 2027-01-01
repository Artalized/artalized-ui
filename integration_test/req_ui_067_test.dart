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

// REQ-UI-067: autocomplete for node references in every reference-accepting
// editor field.
//
// Exercised on the real editor screen, a real PipelineEditorController and a
// real EditorPipelineState, because that is the only place the suggestion
// list's inputs (the live in-memory graph, mid-edit) actually exist:
//   - AC-002/AC-004: focusing the Input field of `review` (a node with one
//     upstream ancestor chain and one downstream descendant) lists every
//     other node's output channel and every pipeline variable, excluding
//     the edited node itself and its descendant;
//   - AC-003: typing filters case-insensitively, and both a mouse click and
//     arrow-keys + Enter insert the complete reference;
//   - AC-005: Escape dismisses the overlay without touching the field, and
//     arbitrary non-matching free text is preserved through to the saved
//     YAML;
//   - the Prompt field (inline-prompt agent mode) and the Additional Context
//     expand modal both use `ReferenceInsertionMode.inlineToken`, replacing
//     only the partial token under the caret and leaving surrounding prose
//     untouched.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  id: 'proj-req-ui-067',
  name: 'REQ-UI-067 Test Project',
  workspacePath: '/tmp/test-req-ui-067',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'pipe-req-ui-067',
  pipelineConfig: '.artalized/pipelines/development.yaml',
  status: 'registered',
);

// The fixture from `test-plan.md`: start -> build -> review -> deploy, plus
// two pipeline variables. Editing `review`'s fields therefore offers exactly
// `start` and `build` (not itself, not its descendant `deploy`) plus both
// variables -- the inclusion rule, the self-exclusion rule and the
// descendant-exclusion rule are all exercised by a single selection. `review`
// is an `agent` node (not `type: workflow` -- see test-plan.md's Notes) so it
// carries the instruction-source mode switch, the Prompt field and the
// Additional Context field this file's inline-mode cases need.
const _startId = '11111111-aaaa-4aaa-8aaa-111111111111';
const _buildId = '22222222-bbbb-4bbb-8bbb-222222222222';
const _reviewId = '33333333-cccc-4ccc-8ccc-333333333333';
const _deployId = '44444444-dddd-4ddd-8ddd-444444444444';

const _sampleYaml =
    '''
pipeline:
  id: req-ui-067-pipeline
  next_node_index: 5
  variables:
    target_branch: main
    release_tag: v1
  nodes:
    start:
      uuid: $_startId
      name: 'Trigger'
      type: start
      branch: main
    build:
      uuid: $_buildId
      name: 'Build'
      type: script
      script: build.sh
      input: start.output
      outputs:
        mode: return_code
        map:
          "0": artifact
    review:
      uuid: $_reviewId
      name: 'Review'
      type: agent
      contract: review
      input: build.artifact
    deploy:
      uuid: $_deployId
      name: 'Deploy'
      type: script
      script: deploy.sh
      input: review.output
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
  String? lastWrittenYaml;

  @override
  Future<PipelineReadResult> readPipeline(
    String workspace,
    String pipelineConfig,
  ) async => PipelineReadResult(yaml: _yaml);

  @override
  Future<String?> writePipeline(
    String workspace,
    String pipelineConfig,
    String yaml,
  ) async {
    lastWrittenYaml = yaml;
    return null;
  }

  // REQ-PIPELINE-071 AC-011: on-demand stub run -- not exercised by
  // this fixture's tests, so a null report is sufficient.
  @override
  Future<StubRunReport?> stubRunPipeline(
    String workspace,
    String pipelineConfig,
  ) async => null;

  @override
  Future<PipelineValidationResult> validatePipeline(
          String workspace, String pipelineConfig, String yaml) async =>
      const PipelineValidationResult(valid: true);

  @override
  Future<ReviewReport?> reviewPipeline(
    String workspace,
    String pipelineConfig,
  ) async => null;

  @override
  Future<WorkspaceBrowseResult> browseWorkspace(
    String projectId,
    String path,
  ) async => WorkspaceBrowseResult(path: path, entries: const []);

  @override
  Future<Map<String, String>> readArtializedModels(String workspace) async =>
      const {};

  @override
  Future<Map<String, String>> readArtializedConfigKeys(
    String workspace,
  ) async => const {};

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
      pipelineApiService: FakePipelineApiService(
        initialPipelines: [_testPipeline],
      ),
      pipelineOverviewApiServiceFactory: () =>
          FakePipelineOverviewApiService(initialPipelines: [_testPipeline]),
      editorApiService: editor,
    ),
  );
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();

  // REQ-UI-082 task-10: selecting a project tile lands on the persistent
  // `WorkbenchShell` with no tabs open (AC-003), not directly on
  // `ProjectOverviewTab` -- the rail's Pipelines destination must be
  // opened explicitly first. See `shell_navigation.dart`'s doc comment.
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

Future<void> _selectReviewNode(WidgetTester tester) async {
  await tester.tap(find.byKey(EditorDagCanvas.nodeKey(_reviewId)));
  await tester.pumpAndSettle();
  expect(find.byKey(NodePropertyPanel.panelKey), findsOneWidget);
}

// Scrolls [finder] into view inside the property panel's own scrollable, so a
// field further down the agent-node form (Prompt, Additional Context, its
// expand button) can be tapped/entered regardless of viewport height.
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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // REQ-UI-082/REQ-UI-094: `AuthGate` resumes the last active project
  // through real `SharedPreferences`, backed by an on-disk file that
  // survives across separate `flutter test` process invocations. A prior
  // run of this file persists `proj-req-ui-067` as `test-user`'s active
  // project; reset per test so every run starts from a clean slate,
  // matching `req_ui_028_test.dart`'s same fix for the same on-disk leak.
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-UI-067: reference autocomplete', () {
    testWidgets(
      'AC-002/AC-004: Input field lists non-descendant nodes and pipeline '
      'variables, excluding the edited node and its descendant',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        final fakeEditor = _FakeEditorApiService(_sampleYaml);
        await _pumpEditor(tester, server, fakeEditor);
        await _selectReviewNode(tester);

        // The Input field carries no dedicated key; it is located by its
        // 'Input' label, the same pattern `req_ui_029_test.dart` uses.
        final inputFieldFinder = find.ancestor(
          of: find.text('Input'),
          matching: find.byType(TextField),
        );
        await _scrollInPanel(tester, inputFieldFinder);
        // `review`'s Input field loads pre-populated with its existing
        // value ('build.artifact'), and wholeField mode always filters by
        // the field's full current text (there is no separate "just
        // focused, show everything" state distinct from filtering) -- so
        // the field is cleared first to see the complete, unfiltered list.
        await tester.enterText(inputFieldFinder, '');
        await tester.pumpAndSettle();

        expect(
          find.byKey(ReferenceAutocompleteField.optionsListKey),
          findsOneWidget,
          reason: 'an empty field opens a populated overlay',
        );
        expect(find.text(r'${nodes.start.output}'), findsOneWidget);
        expect(find.text(r'${nodes.build.artifact}'), findsOneWidget);
        expect(find.text(r'${pipeline.target_branch}'), findsOneWidget);
        expect(find.text(r'${pipeline.release_tag}'), findsOneWidget);
        // Self excluded (AC-004): `review` never suggests itself.
        expect(find.textContaining(r'${nodes.review.'), findsNothing);
        // Descendant excluded (AC-004): referencing `deploy` from `review`
        // would close a cycle `validate_pipeline_startup` rejects.
        expect(find.textContaining(r'${nodes.deploy.'), findsNothing);
      },
    );

    testWidgets(
      'AC-003: case-insensitive filtering, mouse click, and arrow-keys + '
      'Enter all insert the field-native bare form',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        final fakeEditor = _FakeEditorApiService(_sampleYaml);
        await _pumpEditor(tester, server, fakeEditor);
        await _selectReviewNode(tester);

        final inputFieldFinder = find.ancestor(
          of: find.text('Input'),
          matching: find.byType(TextField),
        );
        await _scrollInPanel(tester, inputFieldFinder);

        // Mouse selection after case-insensitive filtering.
        await tester.enterText(inputFieldFinder, 'BUI');
        await tester.pumpAndSettle();
        expect(find.text(r'${nodes.build.artifact}'), findsOneWidget);
        expect(find.text(r'${nodes.start.output}'), findsNothing);
        expect(find.text(r'${pipeline.target_branch}'), findsNothing);
        expect(find.text(r'${pipeline.release_tag}'), findsNothing);

        await tester.tap(
          find.byKey(
            ReferenceAutocompleteField.optionKey(r'${nodes.build.artifact}'),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(inputFieldFinder).controller!.text,
          'build.artifact',
          reason:
              'a pick writes the field-native <node-id>.<channel> form, '
              r'never the wrapped ${nodes....} literal',
        );

        // Keyboard selection: repeat the filter and select via
        // arrow-down + Enter instead of a tap.
        await tester.enterText(inputFieldFinder, 'BUI');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(inputFieldFinder).controller!.text,
          'build.artifact',
          reason: 'keyboard selection inserts the same bare form as a click',
        );
      },
    );

    testWidgets(
      'AC-004: the edited node never appears among its own suggestions, '
      'empty or filtered',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        final fakeEditor = _FakeEditorApiService(_sampleYaml);
        await _pumpEditor(tester, server, fakeEditor);
        await _selectReviewNode(tester);

        final inputFieldFinder = find.ancestor(
          of: find.text('Input'),
          matching: find.byType(TextField),
        );
        await _scrollInPanel(tester, inputFieldFinder);

        // Empty field: the overlay is populated (proving it is genuinely
        // open, not just empty-and-closed) yet `review` never appears.
        await tester.enterText(inputFieldFinder, '');
        await tester.pumpAndSettle();
        expect(find.text(r'${nodes.start.output}'), findsOneWidget);
        expect(find.text(r'${nodes.build.artifact}'), findsOneWidget);
        expect(find.textContaining(r'${nodes.review.'), findsNothing);

        // A prefix that would otherwise match `review` by substring.
        await tester.enterText(inputFieldFinder, 'rev');
        await tester.pumpAndSettle();
        expect(find.textContaining(r'${nodes.review.'), findsNothing);
        // No other suggestion's display string contains "rev" either, so
        // the filtered list is empty -- proving self-exclusion rather than
        // an accidental match on some other suggestion.
        expect(
          find.byKey(ReferenceAutocompleteField.optionsListKey),
          findsNothing,
        );
        expect(
          tester.widget<TextField>(inputFieldFinder).controller!.text,
          'rev',
          reason: 'a non-matching query never clears the field',
        );
      },
    );

    testWidgets(
      'AC-005: Escape dismisses the overlay without altering the field, and '
      'non-matching free text is preserved through to the saved YAML',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        final fakeEditor = _FakeEditorApiService(_sampleYaml);
        await _pumpEditor(tester, server, fakeEditor);
        await _selectReviewNode(tester);

        final inputFieldFinder = find.ancestor(
          of: find.text('Input'),
          matching: find.byType(TextField),
        );
        await _scrollInPanel(tester, inputFieldFinder);

        await tester.enterText(inputFieldFinder, r'${nodes.b');
        await tester.pumpAndSettle();
        expect(
          find.byKey(ReferenceAutocompleteField.optionsListKey),
          findsOneWidget,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(
          find.byKey(ReferenceAutocompleteField.optionsListKey),
          findsNothing,
        );
        expect(
          tester.widget<TextField>(inputFieldFinder).controller!.text,
          r'${nodes.b',
          reason:
              'Escape dismisses the overlay without clearing, reverting '
              'or coercing the value',
        );

        // Free text matching no suggestion, dropping focus, then saving.
        // Focus is dropped programmatically (rather than tapping another
        // field) so this step does not depend on that field's scroll
        // position within the panel.
        await tester.enterText(inputFieldFinder, 'some/free-form value');
        await tester.pumpAndSettle();
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(inputFieldFinder).controller!.text,
          'some/free-form value',
          reason: 'autocomplete assists; it never restricts or validates',
        );

        await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
        await tester.pumpAndSettle();
        expect(
          fakeEditor.lastWrittenYaml,
          contains('some/free-form value'),
          reason: 'the free-form value reaches the saved YAML unchanged',
        );
      },
    );

    testWidgets(
      'Prompt field (inlineToken mode): a picked reference replaces only '
      'the partial token, leaving surrounding prose byte-identical',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        final fakeEditor = _FakeEditorApiService(_sampleYaml);
        await _pumpEditor(tester, server, fakeEditor);
        await _selectReviewNode(tester);

        final modeSwitchFinder = find.byKey(
          NodePropertyPanel.agentModeSwitchKey,
        );
        await _scrollInPanel(tester, modeSwitchFinder);
        await tester.tap(find.descendant(
          of: modeSwitchFinder,
          matching: find.text('Prompt text'),
        ));
        await tester.pumpAndSettle();

        final promptFinder = find.byKey(NodePropertyPanel.promptFieldKey);
        await _scrollInPanel(tester, promptFinder);
        await tester.tap(promptFinder);
        await tester.pumpAndSettle();

        // A pre-existing two-paragraph prompt with a partial reference token
        // mid-sentence in the second paragraph. Written directly through the
        // field's own controller (rather than `enterText`, which would leave
        // the caret at the very end of the whole string) so the caret sits
        // immediately after the partial token, exactly as it would after a
        // real user finished typing "...Use ${nodes.bu" mid-sentence.
        const before =
            'First paragraph, unrelated to any reference.\n'
            'Second paragraph: Use \${nodes.bu';
        const after = ' for the release.';
        final promptController = tester
            .widget<TextField>(promptFinder)
            .controller!;
        promptController.value = TextEditingValue(
          text: before + after,
          selection: const TextSelection.collapsed(offset: before.length),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(
            ReferenceAutocompleteField.optionKey(r'${nodes.build.artifact}'),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester.widget<TextField>(promptFinder).controller!.text,
          'First paragraph, unrelated to any reference.\n'
          r'Second paragraph: Use ${nodes.build.artifact} for the release.',
          reason:
              'inlineToken mode replaces only the partial token; both '
              'paragraphs, the newline and the trailing sentence are '
              'untouched',
        );
      },
    );

    testWidgets(
      'Additional Context expand modal: a picked reference lands on the '
      'node after Done',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        final fakeEditor = _FakeEditorApiService(_sampleYaml);
        await _pumpEditor(tester, server, fakeEditor);
        await _selectReviewNode(tester);

        final expandFinder = find.byKey(
          NodePropertyPanel.additionalContextExpandKey,
        );
        await _scrollInPanel(tester, expandFinder);
        await tester.tap(expandFinder);
        await tester.pumpAndSettle();

        final modalFieldFinder = find.byKey(
          NodePropertyPanel.additionalContextModalFieldKey,
        );
        expect(modalFieldFinder, findsOneWidget);

        await tester.enterText(modalFieldFinder, r'Use ${nodes.bu');
        await tester.pumpAndSettle();
        expect(
          find.byKey(ReferenceAutocompleteField.optionsListKey),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(
            ReferenceAutocompleteField.optionKey(r'${nodes.build.artifact}'),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(modalFieldFinder).controller!.text,
          r'Use ${nodes.build.artifact}',
        );

        await tester.tap(
          find.byKey(NodePropertyPanel.additionalContextModalAcceptKey),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(NodePropertyPanel.additionalContextModalKey),
          findsNothing,
        );
        final additionalContextFinder = find.byKey(
          NodePropertyPanel.additionalContextFieldKey,
        );
        expect(
          tester.widget<TextField>(additionalContextFinder).controller!.text,
          r'Use ${nodes.build.artifact}',
          reason:
              'accepting the modal commits the picked reference back '
              'into the panel field, and thus onto the node',
        );
      },
    );
  });
}
