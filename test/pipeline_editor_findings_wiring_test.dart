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

// REQ-UI-084 task-10: registers the review findings panel into the shell's
// WorkbenchBottomPanelController, and wires jump-to-node/jump-to-line.
// Mounts PipelineEditorScreen directly with a bare WorkbenchBottomPanelController
// provider (rather than the full WorkbenchShell) -- enough to exercise the
// registration and callback wiring this task adds, without depending on the
// shell's own bottom-panel chrome or GTK-window integration tests (see
// pipeline_editor_toolbar_test.dart's header comment for why -d linux is
// avoided in this sandbox).
//
// Plain `Provider<WorkbenchBottomPanelController>.value` is used rather than
// `ChangeNotifierProvider` deliberately: `_registerBottomPanelContent` only
// ever does `context.read`, never `context.watch`, so this test's Provider
// need not itself rebuild on `notifyListeners()` -- and having it do so is
// what makes a bare two-widget harness like this one trip Flutter's
// "setState()/markNeedsBuild() called during build" guard the moment the
// newly-mounting editor's `initState` notifies a listening ancestor that
// already finished building this frame. Reactivity for this test's own
// assertions comes from an explicit `ListenableBuilder` instead.
// `Provider.debugCheckInvalidValueType` is cleared because `Provider`'s own
// debug check otherwise flags handing it a `ChangeNotifier` as a likely
// mistake -- a fair warning in general, wrong for this test's specific need.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

const _testProject = Project(
  id: 'proj-1',
  name: 'Test Project',
  workspacePath: '/tmp/test',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'p1',
  pipelineConfig: '.artalized/pipelines/dev.yaml',
  status: 'registered',
);

const _sampleYaml = '''
pipeline:
  id: test-pipeline
  next_node_index: 2

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
    build:
      uuid: build
      name: 'Build #1'
      type: script
      run_lane: main
      script: build.sh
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
  ReviewReport? nextReviewReport;

  @override
  Future<PipelineReadResult> readPipeline(
          String workspace, String pipelineConfig) async =>
      PipelineReadResult(yaml: stored);

  @override
  Future<String?> writePipeline(
      String workspace, String pipelineConfig, String yaml) async {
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
      nextReviewReport;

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

Widget _harness({
  required PipelineEditorApiService editorService,
  required WorkbenchBottomPanelController bottomPanel,
}) {
  return MaterialApp(
    home: Provider<WorkbenchBottomPanelController>.value(
      value: bottomPanel,
      child: PipelineEditorScreen(
        project: _testProject,
        pipeline: _testPipeline,
        pipelineConfig: _testPipeline.pipelineConfig,
        editorService: editorService,
      ),
    ),
  );
}

void main() {
  setUpAll(() {
    Provider.debugCheckInvalidValueType = null;
  });

  group('PipelineEditorScreen findings wiring (REQ-UI-084 AC-003)', () {
    late _FakeEditorApiService editorService;
    late WorkbenchBottomPanelController bottomPanel;

    setUp(() {
      editorService = _FakeEditorApiService(_sampleYaml);
      bottomPanel = WorkbenchBottomPanelController();
    });

    testWidgets('registers the findings panel under the pipeline-editor tab id',
        (tester) async {
      await tester.pumpWidget(_harness(
        editorService: editorService,
        bottomPanel: bottomPanel,
      ));
      await tester.pumpAndSettle();

      final tabId = WorkbenchPage.idFor(
        kind: WorkbenchPageKind.pipelineEditor,
        pipelineId: _testPipeline.id,
      );
      expect(bottomPanel.contentFor(tabId), isNotNull);
    });

    testWidgets('unregisters on dispose', (tester) async {
      await tester.pumpWidget(_harness(
        editorService: editorService,
        bottomPanel: bottomPanel,
      ));
      await tester.pumpAndSettle();

      final tabId = WorkbenchPage.idFor(
        kind: WorkbenchPageKind.pipelineEditor,
        pipelineId: _testPipeline.id,
      );
      expect(bottomPanel.contentFor(tabId), isNotNull);

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pumpAndSettle();

      expect(bottomPanel.contentFor(tabId), isNull);
    });

    testWidgets('jump-to-node from the panel selects the node on the canvas',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      editorService.nextReviewReport = const ReviewReport(
        rootPipeline: '/p.yaml',
        pipelinesVisited: ['/p.yaml'],
        findings: [
          ReviewFinding(
            severity: ReviewSeverity.warning,
            category: 'model_hint',
            message: 'Consider pinning a model',
            path: 'nodes.build',
            nodeId: 'build',
          ),
        ],
        fatalCount: 0,
        warningCount: 1,
        infoCount: 0,
      );
      final tabId = WorkbenchPage.idFor(
        kind: WorkbenchPageKind.pipelineEditor,
        pipelineId: _testPipeline.id,
      );

      // Both halves mount in the SAME tree so tapping the panel's action
      // (below) drives the SAME PipelineEditorScreen State (above) -- the
      // registered builder's callbacks close over that one State.
      await tester.pumpWidget(MaterialApp(
        home: Provider<WorkbenchBottomPanelController>.value(
          value: bottomPanel,
          child: Column(
            children: [
              SizedBox(
                height: 500,
                child: PipelineEditorScreen(
                  project: _testProject,
                  pipeline: _testPipeline,
                  pipelineConfig: _testPipeline.pipelineConfig,
                  editorService: editorService,
                ),
              ),
              Expanded(
                child: ListenableBuilder(
                  listenable: bottomPanel,
                  builder: (context, _) {
                    final content = bottomPanel.contentFor(tabId);
                    return content == null
                        ? const SizedBox()
                        : Builder(builder: content.panes.first.builder);
                  },
                ),
              ),
            ],
          ),
        ),
      ));
      await tester.pumpAndSettle();

      // No selection yet -> no inspector.
      expect(find.byKey(NodePropertyPanel.panelKey), findsNothing);

      // Trigger the review via Save.
      await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
      await tester.pumpAndSettle();

      expect(find.byKey(ReviewFindingsPanel.jumpToNodeKey(0)), findsOneWidget);
      await tester.tap(find.byKey(ReviewFindingsPanel.jumpToNodeKey(0)));
      await tester.pumpAndSettle();

      // The 'build' node (mapKey 'build') is now selected -> the inspector
      // renders for it.
      expect(find.byKey(NodePropertyPanel.panelKey), findsOneWidget);
    });
  });
}
