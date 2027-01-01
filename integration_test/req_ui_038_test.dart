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
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

// REQ-UI-038: end-to-end coverage of connected right-click / keyboard quick-add
// for downstream nodes, driven through the real PipelineEditorScreen (AC-007).
//
// The branch-aware attachment rules (logic primary-branch, fan-out after-merge)
// are unit-tested exhaustively in test/pipeline_editor_controller_test.dart and
// the menu/keyboard mechanics in test/editor_dag_canvas_test.dart; this file is
// the integration cross-check that the screen wires the canvas quick-add menu
// to PipelineEditorController.addConnectedNode and the whole stack behaves.

const _testProject = Project(
  id: 'proj-1',
  name: 'REQ-UI-038 Project',
  workspacePath: '/tmp/test-req-ui-038',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'pipe-1',
  pipelineConfig: '.artalized/pipelines/req-ui-038.yaml',
  status: 'registered',
);

// Plain source: `start` already fans out to `build`, so a quick-add on `start`
// must leave `build` untouched (AC-003 siblings, no splicing).
const _plainYaml = '''
pipeline:
  id: req-ui-038-plain
  next_node_index: 2
  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      branch: main
    build:
      uuid: build
      name: 'Workflow #2'
      type: agent
      contract: build
      input: start.output
''';

// Logic source with two declared branches (`approved` first).
const _logicYaml = '''
pipeline:
  id: req-ui-038-logic
  next_node_index: 4
  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      branch: main
    gate:
      uuid: gate
      name: 'Agent router #2'
      type: agent_router
      contract: example-gate
      input:
        upstream_output: "\${nodes.start.output}"
    approved:
      uuid: approved
      name: 'Script #3'
      type: script
      script: echo approved
      input:
        routed_output: "\${nodes.gate.approved}"
    rejected:
      uuid: rejected
      name: 'Script #4'
      type: script
      script: echo rejected
      input:
        routed_output: "\${nodes.gate.rejected}"
''';

// Pinned source: `start` was dragged low on the canvas (layout block), below
// its own auto-layout level. A quick-add on it must still land below the
// pinned position and in free space (bug-003 / bug-004 regression coverage).
const _pinnedYaml = '''
pipeline:
  id: req-ui-038-pinned
  next_node_index: 2
  layout:
    start:
      x: 100
      y: 300

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      branch: main
    build:
      uuid: build
      name: 'Workflow #2'
      type: agent
      contract: build
      input: start.output
''';

// Fan-out feeding a merge; a quick-add on the fan-out node attaches after
// `sync` (the merge), sibling to the fan-out at the parent level (AC-005).
const _fanOutYaml = '''
pipeline:
  id: req-ui-038-fanout
  next_node_index: 4
  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      branch: main
    regions:
      uuid: regions
      name: 'Fan-out #2'
      type: fan-out
      items:
        - alpha
        - beta
      input:
        upstream_output: "\${nodes.start.output}"
    sync:
      uuid: sync
      name: 'Merge #3'
      type: merge
      input:
        upstream_output: "\${nodes.regions.output}"
    report:
      uuid: report
      name: 'Script #4'
      type: script
      script: echo done
      input:
        upstream_output: "\${nodes.sync.output}"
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

Widget _app(_FakeEditorApiService editor, String serverUrl) => ArtalizedApp(
      runningPipelinesApiServiceFactory: () =>
          FakeRunningPipelinesApiService(),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      authClient: FakeAuthClient(),
      initialServerUrl: serverUrl,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService:
          FakeProjectApiService(initialProjects: [_testProject]),
      pipelineApiService:
          FakePipelineApiService(initialPipelines: [_testPipeline]),
      pipelineOverviewApiServiceFactory: () =>
          FakePipelineOverviewApiService(initialPipelines: [_testPipeline]),
      editorApiService: editor,
    );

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

// Synthetic right-click at [globalPos].
Future<void> _secondaryTapAt(WidgetTester tester, Offset globalPos) async {
  final gesture = await tester.startGesture(
    globalPos,
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await tester.pump(kPressTimeout);
  await gesture.up();
}

int _occurrences(String haystack, String needle) =>
    needle.allMatches(haystack).length;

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

  Future<_FakeEditorApiService> boot(WidgetTester tester, String yaml) async {
    final editor = _FakeEditorApiService(yaml);
    final server = await MockServer.start();
    server.respondTo('/health', _okHealth);
    addTearDown(server.stop);
    await tester.pumpWidget(_app(editor, server.url));
    await tester.pumpAndSettle();
    await _navigateToEditor(tester);
    return editor;
  }

  group('REQ-UI-038 quick-add', () {
    testWidgets(
      'AC-001/002/003: right-click a node, pick a type, create a connected '
      'sibling and auto-select it',
      (tester) async {
        final editor = await boot(tester, _plainYaml);

        // Right-click the `start` node.
        final startRect =
            tester.getRect(find.byKey(EditorDagCanvas.nodeKey('start')));
        await _secondaryTapAt(tester, startRect.center);
        await tester.pumpAndSettle();

        // AC-001: menu lists creatable kinds and never hitl.
        expect(
          find.byKey(EditorDagCanvas.quickAddMenuItemKey(DagNodeKind.script)),
          findsOneWidget,
        );
        expect(
          find.byKey(EditorDagCanvas.quickAddMenuItemKey(DagNodeKind.hitl)),
          findsNothing,
        );

        // Select `script`.
        await tester.tap(
          find.byKey(EditorDagCanvas.quickAddMenuItemKey(DagNodeKind.script)),
        );
        await tester.pumpAndSettle();

        // AC-002: the new node exists on the canvas and is auto-selected, so
        // the property panel is open on it.
        expect(
          find.byKey(EditorDagCanvas.nodeKey('new_node_3')),
          findsOneWidget,
        );
        expect(find.byKey(NodePropertyPanel.panelKey), findsOneWidget);

        // AC-003: save and inspect the YAML. `build` still consumes
        // `start.output` and the new node adds a second consumer — the source
        // now has two sibling downstream edges, none spliced.
        await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
        await tester.pumpAndSettle();
        final yaml = editor.lastWrittenYaml!;
        expect(_occurrences(yaml, r'${nodes.start.output}'), 2,
            reason: 'existing `build` edge preserved + new sibling edge');
        expect(yaml, contains('new_node_3'));
      },
    );

    testWidgets(
      'AC-002/007: the quick-added node is placed one level downstream of '
      'its source (below it in the top-to-bottom auto-layout)',
      (tester) async {
        await boot(tester, _plainYaml);

        final startRect =
            tester.getRect(find.byKey(EditorDagCanvas.nodeKey('start')));
        // `build` is the source's existing downstream child (one level below).
        final buildRect =
            tester.getRect(find.byKey(EditorDagCanvas.nodeKey('build')));

        await _secondaryTapAt(tester, startRect.center);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(EditorDagCanvas.quickAddMenuItemKey(DagNodeKind.script)),
        );
        await tester.pumpAndSettle();

        final newRect =
            tester.getRect(find.byKey(EditorDagCanvas.nodeKey('new_node_3')));
        // Downstream = strictly below the source, no overlap with it.
        expect(newRect.top, greaterThan(startRect.bottom),
            reason: 'quick-added node renders below its source');
        // One level down: same vertical band as the source's existing child.
        expect(newRect.top, moreOrLessEquals(buildRect.top, epsilon: 1.0),
            reason: 'lands one level directly downstream of the source, '
                'level-aligned with its existing child');
      },
    );

    testWidgets(
      'AC-002a: quick-add on a pinned source lands below its rendered '
      'position and does not overlap existing cards',
      (tester) async {
        await boot(tester, _pinnedYaml);

        final startRect =
            tester.getRect(find.byKey(EditorDagCanvas.nodeKey('start')));
        await _secondaryTapAt(tester, startRect.center);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(EditorDagCanvas.quickAddMenuItemKey(DagNodeKind.script)),
        );
        await tester.pumpAndSettle();

        final newRect =
            tester.getRect(find.byKey(EditorDagCanvas.nodeKey('new_node_3')));
        final buildRect =
            tester.getRect(find.byKey(EditorDagCanvas.nodeKey('build')));
        // bug-003: below the source's RENDERED (pinned) position, not the
        // stale auto-layout level above it.
        expect(newRect.top, greaterThan(startRect.bottom),
            reason: 'quick-added node renders below its pinned source');
        // bug-004: placed in free space — no overlap with any existing card.
        expect(newRect.overlaps(buildRect), isFalse,
            reason: 'quick-added node must not overlap the existing child');
        expect(newRect.overlaps(startRect), isFalse,
            reason: 'quick-added node must not overlap its source');
      },
    );

    testWidgets('AC-006: Ctrl+Enter on the focused node opens the same menu',
        (tester) async {
      await boot(tester, _plainYaml);

      // Focus `build` by tapping it, then fire the keyboard chord.
      await tester.tap(find.byKey(EditorDagCanvas.nodeKey('build')));
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      expect(
        find.byKey(EditorDagCanvas.quickAddMenuItemKey(DagNodeKind.script)),
        findsOneWidget,
      );
    });

    testWidgets('AC-004: logic source attaches to its first-declared branch',
        (tester) async {
      final editor = await boot(tester, _logicYaml);

      final gateRect =
          tester.getRect(find.byKey(EditorDagCanvas.nodeKey('gate')));
      await _secondaryTapAt(tester, gateRect.center);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(EditorDagCanvas.quickAddMenuItemKey(DagNodeKind.script)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
      await tester.pumpAndSettle();
      final yaml = editor.lastWrittenYaml!;
      // `approved` and the new node both consume the gate's primary branch.
      expect(_occurrences(yaml, r'${nodes.gate.approved}'), 2,
          reason: 'quick-add attaches to the first-declared logic branch');
    });

    testWidgets('AC-005: fan-out source attaches after the merge',
        (tester) async {
      final editor = await boot(tester, _fanOutYaml);

      final fanOutRect =
          tester.getRect(find.byKey(EditorDagCanvas.nodeKey('regions')));
      await _secondaryTapAt(tester, fanOutRect.center);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(EditorDagCanvas.quickAddMenuItemKey(DagNodeKind.script)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
      await tester.pumpAndSettle();
      final yaml = editor.lastWrittenYaml!;
      // `report` and the new node both consume the merge output: the quick-add
      // landed after the merge, not on the fan-out itself.
      expect(_occurrences(yaml, r'${nodes.sync.output}'), 2,
          reason: 'right-click on the fan-out adds a post-merge sibling');
    });
  });
}
