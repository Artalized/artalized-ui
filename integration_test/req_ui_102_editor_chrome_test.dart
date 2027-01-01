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

import 'dart:async';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

// REQ-UI-102 task-08 integration test (AC-3, AC-8): editor toolbar chrome
// mounted directly under a bare MaterialApp -- the same lightweight harness
// `test/pipeline_editor_toolbar_test.dart` uses, run here on the real Linux
// embedder so the canvas/YAML views actually render.
//
// - TC-003: single primary action (Save vs Run) as the document goes from
//   clean to dirty.
// - TC-008a: the loading skeleton renders while `readPipeline` is pending
//   and is replaced once it resolves, with no spinner shown at all.
// - TC-008b: Add node is visible and works from both the Canvas and the
//   YAML view.

const _testProject = Project(
  id: 'proj-1',
  name: 'Chrome Test Project',
  workspacePath: '/tmp/test-editor-chrome',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _sampleYaml = '''
pipeline:
  id: chrome-test-pipeline
  next_node_index: 1

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
''';

/// Fake editor service whose [readPipeline] response is gated by a
/// [Completer], so a test can hold the editor in its loading state for as
/// long as it needs (TC-008a) before letting it complete.
class _GatedEditorApiService implements PipelineEditorApiService {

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
  _GatedEditorApiService({required this.readGate});

  final Completer<void> readGate;
  String stored = _sampleYaml;
  int writeCount = 0;

  @override
  Future<PipelineReadResult> readPipeline(
    String workspace,
    String pipelineConfig,
  ) async {
    await readGate.future;
    return PipelineReadResult(yaml: stored);
  }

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

Future<void> _pumpScreen(
  WidgetTester tester,
  PipelineEditorApiService editorService,
) async {
  await tester.pumpWidget(MaterialApp(
    home: PipelineEditorScreen(
      project: _testProject,
      pipelineConfig: '.artalized/pipelines/dev.yaml',
      editorService: editorService,
    ),
  ));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('PipelineEditorScreen toolbar chrome (REQ-UI-102 AC-3, AC-8)', () {
    testWidgets(
      'TC-003: Run is primary while clean; Save becomes primary once dirty',
      (tester) async {
        final editor = _GatedEditorApiService(readGate: Completer<void>()..complete());
        await _pumpScreen(tester, editor);
        await tester.pumpAndSettle();

        expect(
          tester.widget<FilledButton>(
              find.byKey(PipelineEditorScreen.runButtonKey)),
          isNotNull,
          reason: 'Run is primary while the document is clean',
        );
        expect(
          tester.widget<OutlinedButton>(
              find.byKey(PipelineEditorScreen.saveButtonKey)),
          isNotNull,
          reason: 'Save is secondary while the document is clean',
        );

        // Dirty the document via Add node.
        await tester.tap(find.byKey(PipelineEditorScreen.addNodeButtonKey));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Script').last);
        await tester.pumpAndSettle();

        expect(
          tester.widget<FilledButton>(
              find.byKey(PipelineEditorScreen.saveButtonKey)),
          isNotNull,
          reason: 'Save is primary once the document is dirty',
        );
        expect(
          tester.widget<OutlinedButton>(
              find.byKey(PipelineEditorScreen.runButtonKey)),
          isNotNull,
          reason: 'Run is secondary once Save becomes primary',
        );
      },
    );

    testWidgets(
      'TC-008a: skeleton renders while loading, no spinner anywhere',
      (tester) async {
        final gate = Completer<void>();
        final editor = _GatedEditorApiService(readGate: gate);
        await _pumpScreen(tester, editor);
        await tester.pump();

        expect(find.byKey(EditorSkeleton.rootKey), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);

        gate.complete();
        await tester.pumpAndSettle();

        expect(find.byKey(EditorSkeleton.rootKey), findsNothing);
        expect(find.byKey(PipelineEditorScreen.canvasViewKey), findsOneWidget);
      },
    );

    testWidgets(
      'TC-008b: Add node is visible and works from both Canvas and YAML views',
      (tester) async {
        final editor = _GatedEditorApiService(readGate: Completer<void>()..complete());
        await _pumpScreen(tester, editor);
        await tester.pumpAndSettle();

        // Canvas view: Add node is enabled.
        expect(find.byKey(PipelineEditorScreen.addNodeButtonKey), findsOneWidget);
        expect(
          tester.widget<IconButton>(
              find.byKey(PipelineEditorScreen.addNodeButtonKey)).onPressed,
          isNotNull,
        );

        // Switch to YAML view; Add node stays visible and enabled (the
        // sample YAML parses cleanly).
        await tester.tap(find.text('YAML'));
        await tester.pumpAndSettle();
        expect(find.byKey(PipelineEditorScreen.yamlViewKey), findsOneWidget);
        expect(find.byKey(PipelineEditorScreen.addNodeButtonKey), findsOneWidget);
        expect(
          tester.widget<IconButton>(
              find.byKey(PipelineEditorScreen.addNodeButtonKey)).onPressed,
          isNotNull,
        );

        // Pressing it from YAML view switches to Canvas (parsing the YAML)
        // and opens the add-node flow.
        await tester.tap(find.byKey(PipelineEditorScreen.addNodeButtonKey));
        await tester.pumpAndSettle();
        expect(find.byKey(PipelineEditorScreen.canvasViewKey), findsOneWidget);
        expect(find.text('Script'), findsWidgets);
      },
    );
  });
}
