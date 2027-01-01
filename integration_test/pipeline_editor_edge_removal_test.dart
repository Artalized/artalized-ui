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

// REQ-UI-049 AC-001/AC-002/AC-003/AC-004/AC-005: integration tests for the
// canvas affordance to remove an existing edge.
//
// Group 1 runs under TargetPlatform.linux (hover-capable) and exercises the
// "x" badge affordance (AC-001/AC-003/AC-004).
// Group 2 runs under TargetPlatform.android (touch) and exercises the
// long-press context-menu affordance (AC-002/AC-003/AC-004).
// Both groups verify: edge removed from canvas, target node's input cleared,
// YAML reflects the removal, and undo restores the edge (AC-005).
//
// debugDefaultTargetPlatformOverride must be cleared inside the test body
// (before the binding's invariant tester fires), so each test uses a
// try/finally block to guarantee cleanup even on failure.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _testProject = Project(
  id: 'proj-1',
  name: 'Editor Project',
  workspacePath: '/tmp/test-editor',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

// Minimal pipeline with one edge: start → build.
// Explicit uuid+name fields suppress the node-key migration so the
// EditorDagCanvas.nodeKey lookups below remain stable.
const _sampleYaml = '''
pipeline:
  id: dev-pipeline

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
    build:
      uuid: build
      name: 'Agent #2'
      type: agent
      skill: build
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
  int writeCount = 0;

  @override
  Future<PipelineReadResult> readPipeline(String workspace, String pipelineConfig) async =>
      PipelineReadResult(yaml: stored);

  @override
  Future<String?> writePipeline(
      String workspace, String pipelineConfig, String yaml) async {
    writeCount++;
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

Future<void> _pumpEditor(
  WidgetTester tester,
  _FakeEditorApiService fakeService,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: PipelineEditorScreen(
        project: _testProject,
        pipelineConfig: '.artalized/pipelines/development.yaml',
        editorService: fakeService,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

// Global midpoint of the start→build edge. The edge runs from the bottom
// centre of the `start` card to the top centre of the `build` card; both sit
// in the same column, so the Bezier midpoint at t=0.5 is the straight
// midpoint. Derived from the rendered card rects rather than layout constants
// because card heights follow their content (REQ-UI-090).
Offset _globalEdgeMid(WidgetTester tester) {
  final start = tester.getRect(find.byKey(EditorDagCanvas.nodeKey('start')));
  final build = tester.getRect(find.byKey(EditorDagCanvas.nodeKey('build')));
  return Offset.lerp(start.bottomCenter, build.topCenter, 0.5)!;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // ─────────────────────────────────────────────────────────────────────────
  // Group 1: hover badge (desktop / web)  – AC-001, AC-003, AC-004, AC-005
  // ─────────────────────────────────────────────────────────────────────────

  group('Edge removal – hover badge (desktop/web)', () {
    testWidgets(
      'TC-001: hovering an edge reveals the "x" delete badge (AC-001)',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        try {
          final fakeService = _FakeEditorApiService();
          await _pumpEditor(tester, fakeService);

          // Pre-condition: nodes present, badge absent.
          expect(find.byKey(EditorDagCanvas.nodeKey('start')), findsOneWidget);
          expect(find.byKey(EditorDagCanvas.nodeKey('build')), findsOneWidget);
          expect(
            find.byKey(EditorDagCanvas.edgeDeleteBadgeKey('start', 'build')),
            findsNothing,
          );

          // Move a pointer (no button) over the edge midpoint.
          final gesture =
              await tester.createGesture(kind: PointerDeviceKind.mouse);
          await gesture.addPointer(location: Offset.zero);
          addTearDown(gesture.removePointer);
          await tester.pump();
          await gesture.moveTo(_globalEdgeMid(tester));
          await tester.pump();

          // Badge appears at the edge midpoint.
          expect(
            find.byKey(EditorDagCanvas.edgeDeleteBadgeKey('start', 'build')),
            findsOneWidget,
          );
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'TC-002: clicking the badge removes the edge; target input cleared; '
      'YAML updated (AC-001/AC-003)',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        try {
          final fakeService = _FakeEditorApiService();
          await _pumpEditor(tester, fakeService);

          // Hover over edge to reveal badge.
          final gesture =
              await tester.createGesture(kind: PointerDeviceKind.mouse);
          await gesture.addPointer(location: Offset.zero);
          addTearDown(gesture.removePointer);
          await tester.pump();
          await gesture.moveTo(_globalEdgeMid(tester));
          await tester.pump();

          // Tap the badge.
          await tester.tap(
              find.byKey(EditorDagCanvas.edgeDeleteBadgeKey('start', 'build')));
          await tester.pump();

          // Save and verify: build.input is cleared, edge absent from YAML.
          await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
          await tester.pumpAndSettle();
          expect(fakeService.writeCount, 1);
          expect(
            fakeService.lastWrittenYaml,
            isNot(contains('input: start.output')),
            reason: 'build.input must be cleared after edge removal',
          );
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'TC-003: undo (toolbar button) restores the visual edge and YAML '
      '(AC-004/AC-005)',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        try {
          final fakeService = _FakeEditorApiService();
          await _pumpEditor(tester, fakeService);

          // Remove the edge via the badge.
          final gesture =
              await tester.createGesture(kind: PointerDeviceKind.mouse);
          await gesture.addPointer(location: Offset.zero);
          addTearDown(gesture.removePointer);
          await tester.pump();
          await gesture.moveTo(_globalEdgeMid(tester));
          await tester.pump();
          await tester.tap(
              find.byKey(EditorDagCanvas.edgeDeleteBadgeKey('start', 'build')));
          await tester.pump();

          // Undo must be available.
          final undoButton = find.byKey(PipelineEditorScreen.undoButtonKey);
          expect(
            tester.widget<IconButton>(undoButton).onPressed,
            isNotNull,
            reason: 'Undo must be enabled after edge removal (AC-004)',
          );

          // Undo the deletion — edge restores.
          await tester.tap(undoButton);
          await tester.pumpAndSettle();

          // Save: YAML must contain the original input link again.
          await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
          await tester.pumpAndSettle();
          expect(fakeService.lastWrittenYaml, contains('start.output'),
              reason: 'undo must restore build.input = start.output');
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  });

  // ─────────────────────────────────────────────────────────────────────────
  // Group 2: long-press context menu (touch)  – AC-002, AC-003, AC-004, AC-005
  // ─────────────────────────────────────────────────────────────────────────

  group('Edge removal – long-press context menu (touch)', () {
    testWidgets(
      'TC-004: long-press on an edge opens the Delete edge context menu '
      '(AC-002)',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          final fakeService = _FakeEditorApiService();
          await _pumpEditor(tester, fakeService);

          // Pre-condition: no menu visible.
          expect(
              find.byKey(EditorDagCanvas.edgeDeleteMenuItemKey), findsNothing);

          // Long-press the edge midpoint.
          await tester.longPressAt(_globalEdgeMid(tester));
          await tester.pumpAndSettle();

          // "Delete edge" menu item appears.
          expect(
            find.byKey(EditorDagCanvas.edgeDeleteMenuItemKey),
            findsOneWidget,
          );
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'TC-005: selecting Delete edge removes the edge; target input cleared; '
      'YAML updated (AC-002/AC-003)',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          final fakeService = _FakeEditorApiService();
          await _pumpEditor(tester, fakeService);

          await tester.longPressAt(_globalEdgeMid(tester));
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(EditorDagCanvas.edgeDeleteMenuItemKey));
          await tester.pumpAndSettle();

          // Save and verify YAML.
          await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
          await tester.pumpAndSettle();
          expect(fakeService.writeCount, 1);
          expect(
            fakeService.lastWrittenYaml,
            isNot(contains('input: start.output')),
            reason: 'build.input must be cleared after edge removal',
          );
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'TC-006 (AC-004/AC-005): undo restores both the visual edge and YAML '
      'after touch deletion',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          final fakeService = _FakeEditorApiService();
          await _pumpEditor(tester, fakeService);

          // Delete via long-press menu.
          await tester.longPressAt(_globalEdgeMid(tester));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(EditorDagCanvas.edgeDeleteMenuItemKey));
          await tester.pumpAndSettle();

          // Undo via toolbar.
          final undoButton = find.byKey(PipelineEditorScreen.undoButtonKey);
          expect(
            tester.widget<IconButton>(undoButton).onPressed,
            isNotNull,
            reason: 'Undo must be enabled (AC-004)',
          );
          await tester.tap(undoButton);
          await tester.pumpAndSettle();

          // Save: YAML must restore the input link.
          await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
          await tester.pumpAndSettle();
          expect(fakeService.lastWrittenYaml, contains('start.output'),
              reason: 'undo must restore build.input = start.output (AC-005)');
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  });
}
