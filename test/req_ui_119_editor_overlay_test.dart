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

import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/widgets/overlay_marker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

// REQ-UI-119: the editor shows which node configuration the project overlay
// supplies, shows the overlay's refusal in the findings panel on open (no save),
// and never bakes overlay values into the pipeline file it writes.

const _overlayFile = '.artalized/overlays/reference/example-project-overlay.yaml';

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

const _authoredYaml = '''
pipeline:
  id: test-pipeline
  next_node_index: 2

  nodes:
    start:
      uuid: 5b0f2a3e-7c41-4d58-9a36-1e8d2c4f6b07
      name: 'Start #1'
      type: start
      run_lane: main
    step:
      uuid: c3e19d72-5a84-4b6f-8d20-7f1a9e3b5c14
      name: 'Agent #2'
      type: agent
      contract: example-analyse
      input: start.output
''';

Map<String, NodeOverlay> _wireOverlays() {
  final fixture = jsonDecode(
    File('integration_test/fixtures/overlay_wire.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  return NodeOverlay.parseByNode(
    (fixture['pipeline_read_ok'] as Map<String, dynamic>)['node_overlays'],
  );
}

const _refusal = ReviewReport(
  rootPipeline: '.artalized/pipelines/dev.yaml',
  pipelinesVisited: ['.artalized/pipelines/dev.yaml'],
  findings: [
    ReviewFinding(
      severity: ReviewSeverity.fatal,
      category: 'parse-error',
      message:
          "Project overlay $_overlayFile entry 'nodes.ghost.tools' names an "
          'unknown node',
      path: 'dev',
    ),
  ],
  fatalCount: 1,
  warningCount: 0,
  infoCount: 0,
);

class _FakeEditorApiService implements PipelineEditorApiService {
  _FakeEditorApiService({this.overlays = const {}, this.report});

  final Map<String, NodeOverlay> overlays;
  final ReviewReport? report;
  String stored = _authoredYaml;
  int writeCount = 0;

  @override
  Future<PipelineReadResult> readPipeline(
          String workspace, String pipelineConfig) async =>
      PipelineReadResult(yaml: stored, nodeOverlays: overlays);

  @override
  Future<String?> writePipeline(
      String workspace, String pipelineConfig, String yaml) async {
    stored = yaml;
    writeCount++;
    return null;
  }

  @override
  Future<ReviewReport?> reviewPipeline(
          String workspace, String pipelineConfig) async =>
      report;

  @override
  Future<List<BindingCopyTarget>> bindingCopyTargets(
          String workspace, String sourcePipelineConfig) async =>
      const [];

  @override
  Future<List<String>> copyBindings(
          String workspace, String sourcePipelineConfig) async =>
      const [];

  @override
  Future<StubRunReport?> stubRunPipeline(
          String workspace, String pipelineConfig) async =>
      null;

  @override
  Future<PipelineValidationResult> validatePipeline(
          String workspace, String pipelineConfig, String yaml) async =>
      const PipelineValidationResult(valid: true);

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

PipelineEditorController _controller(_FakeEditorApiService service) =>
    PipelineEditorController(
      service: service,
      workspace: '/tmp/test',
      pipelineConfig: '.artalized/pipelines/dev.yaml',
    );

void main() {
  setUpAll(() {
    Provider.debugCheckInvalidValueType = null;
  });

  group('PipelineEditorController overlay markers', () {
    test('exposes the marker of an overlay-changed node and none for others', () async {
      final controller = _controller(_FakeEditorApiService(overlays: _wireOverlays()));
      addTearDown(controller.dispose);

      await controller.initialize();

      expect(controller.overlayFor('step')!.file, _overlayFile);
      expect(controller.overlayFor('start'), isNull);
    });

    test('a pipeline with no overlay has no markers', () async {
      final controller = _controller(_FakeEditorApiService());
      addTearDown(controller.dispose);

      await controller.initialize();

      expect(controller.overlayFor('step'), isNull);
    });

    test('saving after an edit writes no overlay value and no marker data', () async {
      final service = _FakeEditorApiService(overlays: _wireOverlays());
      final controller = _controller(service);
      addTearDown(controller.dispose);
      await controller.initialize();

      controller.updateNodeName('c3e19d72-5a84-4b6f-8d20-7f1a9e3b5c14', 'Renamed agent');
      await controller.save();

      expect(service.writeCount, 1);
      final written = service.stored;
      expect(written, contains('Renamed agent'));
      for (final overlayValue in ['Grep', 'reference-tools', 'mcp_servers', 'tools', 'overlay']) {
        expect(written, isNot(contains(overlayValue)), reason: overlayValue);
      }
      final step = controller.state!.nodes.firstWhere((n) => n.mapKey == 'step');
      expect(step.toString(), isNot(contains('Grep')));
      expect(controller.overlayFor('step'), isNotNull,
          reason: 'the marker survives the save as display data');
    });
  });

  group('PipelineEditorScreen overlay surfaces', () {
    final tabId = WorkbenchPage.idFor(
      kind: WorkbenchPageKind.pipelineEditor,
      pipelineId: _testPipeline.id,
    );

    // The editor and its registered findings pane mount in one tree so the
    // pane's callbacks drive the same editor State.
    Future<void> mount(WidgetTester tester, _FakeEditorApiService service) async {
      await tester.binding.setSurfaceSize(const Size(1200, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final bottomPanel = WorkbenchBottomPanelController();
      await tester.pumpWidget(MaterialApp(
        home: Provider<WorkbenchBottomPanelController>.value(
          value: bottomPanel,
          child: Column(
            children: [
              SizedBox(
                height: 700,
                child: PipelineEditorScreen(
                  project: _testProject,
                  pipeline: _testPipeline,
                  pipelineConfig: _testPipeline.pipelineConfig,
                  editorService: service,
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
    }

    testWidgets('the findings panel shows the overlay refusal on open, with no save',
        (tester) async {
      final service = _FakeEditorApiService(report: _refusal);

      await mount(tester, service);

      expect(service.writeCount, 0);
      expect(find.textContaining(_overlayFile, findRichText: true), findsWidgets);
      expect(find.textContaining('nodes.ghost.tools', findRichText: true), findsWidgets);
    });

    testWidgets('selecting an overlay-changed node shows the marker; an unmarked node shows none',
        (tester) async {
      const report = ReviewReport(
        rootPipeline: '.artalized/pipelines/dev.yaml',
        pipelinesVisited: ['.artalized/pipelines/dev.yaml'],
        findings: [
          ReviewFinding(
            severity: ReviewSeverity.warning,
            category: 'model_hint',
            message: 'Consider pinning a model',
            path: 'nodes.step',
            nodeId: 'step',
          ),
          ReviewFinding(
            severity: ReviewSeverity.warning,
            category: 'model_hint',
            message: 'Another hint',
            path: 'nodes.start',
            nodeId: 'start',
          ),
        ],
        fatalCount: 0,
        warningCount: 2,
        infoCount: 0,
      );
      await mount(tester, _FakeEditorApiService(overlays: _wireOverlays(), report: report));
      expect(find.byKey(NodePropertyPanel.panelKey), findsNothing);

      await tester.tap(find.byKey(ReviewFindingsPanel.jumpToNodeKey(0)));
      await tester.pumpAndSettle();

      expect(find.byKey(NodePropertyPanel.panelKey), findsOneWidget);
      expect(find.byKey(OverlayMarker.markerKey), findsOneWidget);
      expect(find.byKey(OverlayMarker.effectiveKey('tools')), findsOneWidget);

      await tester.tap(find.byKey(ReviewFindingsPanel.jumpToNodeKey(1)));
      await tester.pumpAndSettle();

      expect(find.byKey(NodePropertyPanel.panelKey), findsOneWidget);
      expect(find.byKey(OverlayMarker.markerKey), findsNothing);
    });
  });
}
