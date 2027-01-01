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

// REQ-UI-084 AC-004: the toolbar's segmented Canvas/YAML switch, the
// labelled Save button, and the Ctrl/Cmd+S shortcut. Headless widget tests
// (not `-d linux` integration) -- this sandbox's GTK Linux embedder
// currently crashes any real windowed app that mounts CanvasMinimap
// (REQ-UI-084 task-05's rationale documents this pre-existing, unrelated
// limitation), so the toolbar behaviour here is verified the same way
// app_tooltips_widget_test.dart already verifies other editor toolbar
// controls: mounting PipelineEditorScreen directly under plain
// `flutter test`.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/shell/resizable_splitter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

const _sampleYaml = '''
pipeline:
  id: test-pipeline
  next_node_index: 1

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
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

void main() {
  group('PipelineEditorScreen toolbar (REQ-UI-084 AC-004)', () {
    late _FakeEditorApiService editorService;

    setUp(() {
      editorService = _FakeEditorApiService(_sampleYaml);
    });

    Future<void> pumpScreen(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        home: PipelineEditorScreen(
          project: _testProject,
          pipelineConfig: '.artalized/pipelines/dev.yaml',
          editorService: editorService,
        ),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('renders a segmented Canvas/YAML control', (tester) async {
      await pumpScreen(tester);

      final toggle = find.byKey(PipelineEditorScreen.toggleKey);
      expect(toggle, findsOneWidget);
      expect(tester.widget(toggle).runtimeType.toString(),
          startsWith('SegmentedButton<'));
      expect(find.text('Canvas'), findsOneWidget);
      expect(find.text('YAML'), findsOneWidget);
    });

    testWidgets('selecting YAML then re-tapping it is a no-op', (tester) async {
      await pumpScreen(tester);

      await tester.tap(find.text('YAML'));
      await tester.pumpAndSettle();
      expect(find.byKey(PipelineEditorScreen.yamlViewKey), findsOneWidget);

      // Re-tapping the already-selected segment must not toggle back.
      await tester.tap(find.text('YAML'));
      await tester.pumpAndSettle();
      expect(find.byKey(PipelineEditorScreen.yamlViewKey), findsOneWidget);

      await tester.tap(find.text('Canvas'));
      await tester.pumpAndSettle();
      expect(find.byKey(PipelineEditorScreen.canvasViewKey), findsOneWidget);
    });

    // REQ-UI-102 AC-3 supersedes this AC-004 assertion: the toolbar shows
    // only one primary (FilledButton) action at a time -- Run while the
    // document is clean (as it is immediately after load here), Save once
    // it is dirty -- rather than two competing labelled filled actions.
    testWidgets('Save and Run are both labelled, with Run primary while clean',
        (tester) async {
      await pumpScreen(tester);

      expect(find.byKey(PipelineEditorScreen.saveButtonKey), findsOneWidget);
      expect(find.byKey(PipelineEditorScreen.runButtonKey), findsOneWidget);
      expect(find.text('Save'), findsOneWidget);
      expect(find.text('Run'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(
            find.byKey(PipelineEditorScreen.runButtonKey)),
        isNotNull,
        reason: 'Run is the primary action while the document is clean',
      );
      expect(
        tester.widget<OutlinedButton>(
            find.byKey(PipelineEditorScreen.saveButtonKey)),
        isNotNull,
        reason: 'Save is secondary while the document is clean',
      );
    });

    testWidgets('Ctrl+S saves the pipeline', (tester) async {
      // REQ-UI-085 moved the editor's Ctrl/Cmd+S binding out of a local
      // Shortcuts/Actions pair and into the shell-wide
      // ShortcutActionRegistry (`_shortcutActions()`'s `editor.save` entry,
      // dispatched only while this screen's own page is the one the
      // workbench shows). A bare `pumpScreen` mount -- with no
      // WorkbenchPageController/WorkbenchShortcutScope ancestor --
      // deliberately makes `syncSurfaceShortcuts` a no-op (see that
      // function's `ProviderNotFoundException` feature-detect), so this
      // test provides the minimal real ancestor chain instead of
      // hand-rolling a duplicate key-handling path.
      final pageId = WorkbenchPage.idFor(kind: WorkbenchPageKind.pipelineEditor);
      final pageController = WorkbenchPageController(
        projectId: _testProject.id,
        preferences: WorkbenchPreferences(),
        restored: WorkbenchLocation.page(
          WorkbenchPage(
            id: pageId,
            kind: WorkbenchPageKind.pipelineEditor,
            title: 'dev.yaml',
          ),
        ),
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<WorkbenchPageController>.value(
              value: pageController,
            ),
          ],
          child: MaterialApp(
            home: WorkbenchShortcutScope(
              child: PipelineEditorScreen(
                project: _testProject,
                pipelineConfig: '.artalized/pipelines/dev.yaml',
                editorService: editorService,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(editorService.writeCount, 0);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      expect(editorService.writeCount, 1);
    });
  });

  group('PipelineEditorScreen inspector resize (REQ-UI-084 AC-004)', () {
    late _FakeEditorApiService editorService;

    setUp(() {
      editorService = _FakeEditorApiService(_sampleYaml);
    });

    testWidgets(
        'splitter renders next to the inspector, inverted, at the current width',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: PipelineEditorScreen(
          project: _testProject,
          pipelineConfig: '.artalized/pipelines/dev.yaml',
          editorService: editorService,
        ),
      ));
      await tester.pumpAndSettle();

      // REQ-UI-092 makes the right panel a permanent, pipeline-level surface
      // (its Test cases tab is not per-node), so the panel and its splitter
      // are present before any selection -- a panel that could only be
      // resized while a node happened to be selected would strand its width.
      // The node-properties body inside it still waits for a selection.
      expect(
        find.byKey(PipelineEditorScreen.inspectorSplitterKey),
        findsOneWidget,
      );
      expect(find.byKey(EditorRightPanel.panelKey), findsOneWidget);
      expect(find.byKey(NodePropertyPanel.panelKey), findsNothing);

      await tester.tap(find.byKey(EditorDagCanvas.nodeKey('start')));
      await tester.pumpAndSettle();

      final splitterFinder = find.byKey(PipelineEditorScreen.inspectorSplitterKey);
      expect(splitterFinder, findsOneWidget);
      final splitter = tester.widget<ResizableSplitter>(splitterFinder);
      // invert: true is what a right-hand inspector needs -- dragging the
      // handle left (negative dx) must grow the panel. Exercised end to
      // end by resizable_splitter_test.dart; this asserts the screen wires
      // the shared widget with the correct axis/invert/extent, not a second
      // copy of that widget's own drag arithmetic.
      expect(splitter.invert, isTrue);
      expect(splitter.axis, Axis.horizontal);
      expect(splitter.minExtent, 240.0);
      expect(splitter.maxExtent, 560.0);

      final panelWidth =
          tester.getSize(find.byKey(EditorRightPanel.panelKey)).width;
      expect(splitter.extent, panelWidth);

      // The splitter sits immediately left of the inspector, contiguous
      // (no gap, no overlap).
      final splitterRight = tester.getTopRight(splitterFinder).dx;
      final panelLeft =
          tester.getTopLeft(find.byKey(EditorRightPanel.panelKey)).dx;
      expect(splitterRight, closeTo(panelLeft, 0.5));
    });

    testWidgets(
        'dragging the splitter left grows the inspector (invert: true)',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: PipelineEditorScreen(
          project: _testProject,
          pipelineConfig: '.artalized/pipelines/dev.yaml',
          editorService: editorService,
        ),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(EditorDagCanvas.nodeKey('start')));
      await tester.pumpAndSettle();

      final before =
          tester.getSize(find.byKey(NodePropertyPanel.panelKey)).width;

      await tester.drag(
        find.byKey(PipelineEditorScreen.inspectorSplitterKey),
        const Offset(-40, 0),
      );
      await tester.pumpAndSettle();

      final after =
          tester.getSize(find.byKey(NodePropertyPanel.panelKey)).width;
      expect(after, greaterThan(before));
    });
  });
}
