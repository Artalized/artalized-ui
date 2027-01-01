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
import 'package:artalized_ui/src/editor/editor_dag_canvas.dart';
import 'package:artalized_ui/src/editor/pipeline_editor_api_service.dart';
import 'package:artalized_ui/src/editor/pipeline_editor_controller.dart';
import 'package:artalized_ui/src/editor/pipeline_yaml_parser.dart';
import 'package:artalized_ui/src/models/dag_snapshot.dart';
import 'package:artalized_ui/src/models/editor_pipeline.dart';
import 'package:artalized_ui/src/models/review_report.dart';
import 'package:artalized_ui/src/models/stub_run_report.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

const _nodeA = EditorNode(id: 'node-a', type: DagNodeKind.start);
const _nodeB = EditorNode(id: 'node-b', type: DagNodeKind.agent);
const _nodes = [_nodeA, _nodeB];
const _edges = [EditorEdge(source: 'node-a', target: 'node-b')];

// Default no-op handlers used so tests work in editor mode by default.
void _defaultRepoHandler(String id, Offset pos) {}

Widget _buildCanvas({
  List<EditorNode> nodes = _nodes,
  List<EditorEdge> edges = _edges,
  Map<String, Offset>? pinnedPositions,
  void Function(String, Offset)? onNodeRepositioned = _defaultRepoHandler,
  VoidCallback? onResetLayout,
  void Function(String, String)? onLinkRequested,
}) {
  return MaterialApp(
    home: Scaffold(
      body: EditorDagCanvas(
        nodes: nodes,
        edges: edges,
        pinnedPositions: pinnedPositions,
        onNodeRepositioned: onNodeRepositioned,
        onResetLayout: onResetLayout,
        // In editor mode (onLinkRequested non-null) the body-drag and
        // reset-layout affordances are active.
        onLinkRequested: onLinkRequested ?? (_, _) {},
      ),
    ),
  );
}

// Minimal no-op service so controller unit tests can call fromYaml() without
// wiring a real API service. Every method is a no-op, which is sufficient for
// the methods called in these tests (none require real server communication).
class _NoopService extends PipelineEditorApiService {
  @override
  Future<List<BindingCopyTarget>> bindingCopyTargets(
          String workspace, String sourcePipelineConfig) async =>
      const <BindingCopyTarget>[];
  @override
  Future<List<String>> copyBindings(
          String workspace, String sourcePipelineConfig) async =>
      const <String>[];
  @override
  Future<PipelineReadResult> readPipeline(String workspace, String pipelineConfig) async =>
      PipelineReadResult(yaml: '');
  @override
  Future<String?> writePipeline(
          String workspace, String pipelineConfig, String yaml) async {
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
      const WorkspaceBrowseResult(path: '', entries: []);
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

void main() {
  // ---------------------------------------------------------------------------
  // AC-001: new nodes default to auto-layout
  // ---------------------------------------------------------------------------

  group('REQ-UI-018 AC-001 — new nodes default to auto-layout', () {
    test('EditorNode has no pinned position by default', () {
      const state = EditorPipelineState(
        pipelineId: 'p',
        nodes: [_nodeA, _nodeB],
        edges: [],
      );
      expect(state.pinnedPositionFor('node-a'), isNull);
      expect(state.pinnedPositionFor('node-b'), isNull);
    });

    test('YAML without layout block parses to state with null layout', () {
      const yaml = '''
pipeline:
  id: p

  nodes:
    a:
      uuid: node-a
      name: Start
      type: start
      run_lane: main
    b:
      uuid: node-b
      name: Agent
      type: agent
      contract: some-contract
      input: a.output
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue);
      expect(result.state!.layout, isNull);
      expect(result.state!.pinnedPositionFor('node-a'), isNull);
    });
  });

  // ---------------------------------------------------------------------------
  // AC-002: dragging a node pins its position
  // ---------------------------------------------------------------------------

  group('REQ-UI-018 AC-002 — drag-from-body pins a node', () {
    testWidgets('drag handle key is present in editor mode', (tester) async {
      await tester.pumpWidget(_buildCanvas());
      expect(
        find.byKey(EditorDagCanvas.nodeDragHandleKey('node-a')),
        findsOneWidget,
      );
      expect(
        find.byKey(EditorDagCanvas.nodeDragHandleKey('node-b')),
        findsOneWidget,
      );
    });

    testWidgets('drag handle key absent when onNodeRepositioned is null',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EditorDagCanvas(
              nodes: _nodes,
              edges: _edges,
              // No onNodeRepositioned → monitor mode
            ),
          ),
        ),
      );
      expect(
        find.byKey(EditorDagCanvas.nodeDragHandleKey('node-a')),
        findsNothing,
      );
    });

    test('pinNodePosition stores position in layout block', () {
      final state = EditorPipelineState(
        pipelineId: 'p',
        nodes: const [_nodeA, _nodeB],
        edges: const [],
      );
      // Simulate what pinNodePosition does.
      final updated = state.copyWith(
        layout: () =>
            {'node-a': <String, dynamic>{'x': 100.0, 'y': 200.0}},
      );
      expect(
          updated.pinnedPositionFor('node-a'), const Offset(100.0, 200.0));
      expect(updated.pinnedPositionFor('node-b'), isNull);
    });

    testWidgets(
        'drag-from-body gesture fires onNodeRepositioned with new position',
        (tester) async {
      String? capturedNodeId;
      Offset? capturedPos;
      await tester.pumpWidget(
        _buildCanvas(
          onNodeRepositioned: (id, pos) {
            capturedNodeId = id;
            capturedPos = pos;
          },
        ),
      );
      await tester.pumpAndSettle();

      // Locate the drag handle (the SizedBox keyed to the node).
      final handleFinder =
          find.byKey(EditorDagCanvas.nodeDragHandleKey('node-a'));
      expect(handleFinder, findsOneWidget,
          reason: 'Drag handle must be present in editor mode');

      // Use tester.drag which correctly drives the pan gesture recogniser
      // through pointer-down, slop resolution, and pointer-up in a single
      // call. node-a starts at canvas (32, 32); a 60dp downward screen drag
      // at 1x zoom moves it by the same amount minus gesture slop.
      await tester.drag(handleFinder, const Offset(0, 60));
      await tester.pumpAndSettle();

      // onNodeRepositioned must have been called for node-a with a canvas
      // position strictly below the auto-layout origin (dy > 32).
      expect(capturedNodeId, 'node-a',
          reason: 'Repositioned node must be node-a');
      expect(capturedPos, isNotNull,
          reason: 'A canvas-local position must be reported');
      expect(capturedPos!.dy, greaterThan(32.0),
          reason: 'Node must have moved downward from its auto-layout y=32');
    });

    testWidgets(
        'drag starting from out-port does NOT fire onNodeRepositioned (AC-005 guard)',
        (tester) async {
      String? capturedNodeId;
      await tester.pumpWidget(
        _buildCanvas(
          onNodeRepositioned: (id, _) => capturedNodeId = id,
          onLinkRequested: (_, _) {},
        ),
      );

      // Grab the out-port circle — this is a port-origin drag (REQ-UI-016
      // scope). The _pendingLinkSourceId guard in _onBodyPanStart must
      // suppress the body-drag path so onNodeRepositioned is never called.
      final portFinder = find.byKey(EditorDagCanvas.outPortKey('node-a'));
      expect(portFinder, findsOneWidget,
          reason: 'Out-port must be present when onLinkRequested is set');
      final portCenter = tester.getCenter(portFinder);
      // Grab slightly above center to stay inside the hit-testable region
      // (the port circle straddles the card bottom edge).
      final portGrab = portCenter - const Offset(0, 4);

      final gesture = await tester.startGesture(portGrab);
      await gesture.moveTo(portGrab + const Offset(0, 40));
      await tester.pump();
      await gesture.moveTo(portGrab + const Offset(0, 80));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(capturedNodeId, isNull,
          reason:
              'Port-origin drag must not fire onNodeRepositioned (AC-005 guard)');
    });

    testWidgets(
        'node-body drag does not pan the canvas during the initial pre-slop frames (bug-001)',
        (tester) async {
      Offset? capturedPos;
      await tester.pumpWidget(
        _buildCanvas(onNodeRepositioned: (_, pos) => capturedPos = pos),
      );
      await tester.pumpAndSettle();

      final stateObj = tester.state(find.byType(EditorDagCanvas)) as Object;
      // ignore: avoid_dynamic_calls
      final controller = (stateObj as dynamic).transformControllerForTesting
          as TransformationController;
      // Canvas starts at identity — no pan applied yet.
      expect(controller.value.getTranslation().x, 0.0);
      expect(controller.value.getTranslation().y, 0.0);

      final handleFinder =
          find.byKey(EditorDagCanvas.nodeDragHandleKey('node-a'));
      final start = tester.getCenter(handleFinder);

      // Drive the gesture frame-by-frame so the first move events arrive
      // before the pan recognizer crosses touch-slop — the exact window
      // bug-001 left unguarded. Each moveBy is pumped so the canvas-level
      // Listener.onPointerMove observes every intermediate frame.
      final gesture = await tester.startGesture(start);
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(0, 8));
        await tester.pump();
      }
      await gesture.up();
      await tester.pumpAndSettle();

      // The node moved to a new position...
      expect(capturedPos, isNotNull,
          reason: 'Body drag must still reposition the node');
      expect(capturedPos!.dy, greaterThan(32.0),
          reason: 'Node must have moved downward from its auto-layout y=32');
      // ...but the canvas itself never panned, not even on the first frames.
      expect(controller.value.getTranslation().x, 0.0,
          reason: 'Canvas must not pan horizontally during a node-body drag');
      expect(controller.value.getTranslation().y, 0.0,
          reason: 'Canvas must not pan vertically during a node-body drag '
              '(bug-001: pre-slop frames leaked into the canvas pan)');
    });
  });

  // ---------------------------------------------------------------------------
  // AC-002 (zoom/pan): coordinate conversion under non-identity transform
  // ---------------------------------------------------------------------------

  group('REQ-UI-018 AC-002 — drag coordinate conversion under zoom', () {
    testWidgets(
        '2x zoom canvas delta is approximately half the 1x canvas delta for the same screen drag',
        (tester) async {
      // -----------------------------------------------------------------------
      // Step 1: measure canvas delta at identity (1x) zoom.
      // -----------------------------------------------------------------------
      Offset? pos1x;
      await tester.pumpWidget(
        _buildCanvas(onNodeRepositioned: (_, pos) => pos1x = pos),
      );
      await tester.pumpAndSettle();

      final handleFinder =
          find.byKey(EditorDagCanvas.nodeDragHandleKey('node-a'));
      expect(handleFinder, findsOneWidget);

      // Use tester.drag which correctly drives the pan gesture recogniser
      // through pointer-down, slop resolution, and pointer-up.
      await tester.drag(handleFinder, const Offset(0, 60));
      await tester.pumpAndSettle();

      expect(pos1x, isNotNull,
          reason: 'Drag at 1x zoom must fire onNodeRepositioned');
      final delta1x = pos1x!.dy - 32.0; // node-a starts at canvas y = 32
      expect(delta1x, greaterThan(0),
          reason: 'Node must move downward at 1x zoom');

      // -----------------------------------------------------------------------
      // Step 2: measure canvas delta at 2x zoom using the same screen drag.
      // -----------------------------------------------------------------------
      Offset? pos2x;
      await tester.pumpWidget(
        _buildCanvas(onNodeRepositioned: (_, pos) => pos2x = pos),
      );
      await tester.pumpAndSettle();

      // Apply a 2x scale via the internal TransformationController. The canvas
      // wraps the Stack in Transform(matrix: controller.value) in editor mode,
      // so _toCanvasLocal's globalToLocal call must traverse and invert this
      // matrix to produce correct canvas-local coordinates.
      final stateObj =
          tester.state(find.byType(EditorDagCanvas)) as Object;
      // ignore: avoid_dynamic_calls
      final controller =
          (stateObj as dynamic).transformControllerForTesting
              as TransformationController;
      controller.value = Matrix4.diagonal3Values(2.0, 2.0, 1.0);
      await tester.pumpAndSettle();

      // Perform the identical 60dp screen drag at 2x zoom.
      await tester.drag(
          find.byKey(EditorDagCanvas.nodeDragHandleKey('node-a')),
          const Offset(0, 60));
      await tester.pumpAndSettle();

      expect(pos2x, isNotNull,
          reason: 'Drag at 2x zoom must still fire onNodeRepositioned');

      // -----------------------------------------------------------------------
      // Step 3: verify the zoom halves the canvas-local delta.
      //
      // At 2x zoom (scale-from-origin), _toCanvasLocal inverts the matrix via
      // globalToLocal, which divides screen coordinates by 2. The same 60dp
      // screen drag should therefore produce approximately half the canvas
      // delta compared with the 1x case. If _toCanvasLocal mistakenly returned
      // raw screen coordinates, delta2x would equal delta1x (not half), and
      // this assertion would catch that bug.
      // -----------------------------------------------------------------------
      final delta2x = pos2x!.dy - 32.0;
      // REQ-UI-084 AC-001: both committed positions are now snapped
      // independently to the nearest EditorDagCanvas.gridPitch (16px)
      // multiple, so the halving relationship this case checks only holds
      // up to one grid pitch of quantization error on each side (worst
      // case: delta1x rounds up while delta2x rounds down, or vice versa).
      // The tolerance widens from 4.0 to gridPitch + 4.0 for that reason;
      // it still fails the way it always did if _toCanvasLocal stops
      // inverting the zoom transform at all (that produces a delta2x close
      // to delta1x, not close to delta1x / 2).
      expect(
        delta2x,
        closeTo(delta1x / 2.0, EditorDagCanvas.gridPitch + 4.0),
        reason:
            'At 2x zoom the canvas delta must be approximately half the 1x '
            'delta (delta1x=$delta1x, expected delta2x≈${delta1x / 2.0}, '
            'actual delta2x=$delta2x). A mismatch means _toCanvasLocal is '
            'not correctly inverting the zoom transform.',
      );
    });
  });

  // ---------------------------------------------------------------------------
  // AC-003: pinned positions persist in YAML round-trip
  // ---------------------------------------------------------------------------

  group('REQ-UI-018 AC-003 — pinned positions persist in YAML', () {
    const yaml = '''
pipeline:
  id: p
  next_node_index: 2
  layout:
    node-a:
      x: 150
      y: 80
    node-b:
      x: 400
      y: 80

  nodes:
    a:
      uuid: node-a
      name: Start
      type: start
      run_lane: main
    b:
      uuid: node-b
      name: Agent
      type: agent
      contract: some-contract
      input: a.output
''';

    test('parser reads layout block and stores pinned positions', () {
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue);
      final state = result.state!;
      final posA = state.pinnedPositionFor('node-a');
      final posB = state.pinnedPositionFor('node-b');
      expect(posA, const Offset(150, 80));
      expect(posB, const Offset(400, 80));
    });

    test('serializer writes layout block back to YAML', () {
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue);
      final roundTripped = serializePipelineYaml(result.state!);
      expect(roundTripped, contains('layout:'));
      expect(roundTripped, contains('node-a:'));
      expect(roundTripped, contains('x: 150'));
      expect(roundTripped, contains('y: 80'));
      expect(roundTripped, contains('node-b:'));
      expect(roundTripped, contains('x: 400'));
    });

    test('round-trip: parse → serialize → re-parse preserves positions', () {
      final first = parsePipelineYaml(yaml).state!;
      final serialized = serializePipelineYaml(first);
      final second = parsePipelineYaml(serialized).state!;
      expect(second.pinnedPositionFor('node-a'), const Offset(150, 80));
      expect(second.pinnedPositionFor('node-b'), const Offset(400, 80));
    });

    test('serializer omits layout block when no nodes are pinned', () {
      const noLayoutYaml = '''
pipeline:
  id: p

  nodes:
    a:
      uuid: node-a
      name: Start
      type: start
      run_lane: main
''';
      final state = parsePipelineYaml(noLayoutYaml).state!;
      final out = serializePipelineYaml(state);
      expect(out, isNot(contains('layout:')));
    });
  });

  // ---------------------------------------------------------------------------
  // Arch-002: pinnedPositionsMap getter encapsulates layout decoding
  // ---------------------------------------------------------------------------

  group('REQ-UI-018 Arch-002 — pinnedPositionsMap getter', () {
    test('returns null when layout is null', () {
      const state = EditorPipelineState(
        pipelineId: 'p',
        nodes: [_nodeA, _nodeB],
        edges: [],
      );
      expect(state.pinnedPositionsMap, isNull);
    });

    test('returns null when layout is empty map', () {
      final state = EditorPipelineState(
        pipelineId: 'p',
        nodes: const [_nodeA, _nodeB],
        edges: const [],
        layout: const {},
      );
      expect(state.pinnedPositionsMap, isNull);
    });

    test('returns typed map of all pinned nodes', () {
      final state = EditorPipelineState(
        pipelineId: 'p',
        nodes: const [_nodeA, _nodeB],
        edges: const [],
        layout: {
          'node-a': <String, dynamic>{'x': 150.0, 'y': 80.0},
          'node-b': <String, dynamic>{'x': 400.0, 'y': 80.0},
        },
      );
      final map = state.pinnedPositionsMap;
      expect(map, isNotNull);
      expect(map!['node-a'], const Offset(150.0, 80.0));
      expect(map['node-b'], const Offset(400.0, 80.0));
    });

    test('omits entries with malformed layout data', () {
      final state = EditorPipelineState(
        pipelineId: 'p',
        nodes: const [_nodeA, _nodeB],
        edges: const [],
        layout: {
          'node-a': <String, dynamic>{'x': 150.0, 'y': 80.0},
          'node-b': 'corrupt', // not a map — must be skipped
        },
      );
      final map = state.pinnedPositionsMap;
      expect(map, isNotNull);
      expect(map!.length, 1);
      expect(map['node-a'], const Offset(150.0, 80.0));
      expect(map.containsKey('node-b'), isFalse);
    });

    test('produces same result as calling pinnedPositionFor per node', () {
      final layout = {
        'node-a': <String, dynamic>{'x': 50.0, 'y': 120.0},
        'node-b': <String, dynamic>{'x': 320.0, 'y': 120.0},
      };
      final state = EditorPipelineState(
        pipelineId: 'p',
        nodes: const [_nodeA, _nodeB],
        edges: const [],
        layout: layout,
      );
      final map = state.pinnedPositionsMap!;
      for (final key in layout.keys) {
        expect(
          map[key],
          state.pinnedPositionFor(key),
          reason: 'pinnedPositionsMap[$key] must equal pinnedPositionFor($key)',
        );
      }
    });
  });

  // ---------------------------------------------------------------------------
  // AC-004: reset layout clears all pins
  // ---------------------------------------------------------------------------

  group('REQ-UI-018 AC-004 — reset layout clears all pins', () {
    testWidgets('reset layout button absent when onResetLayout is null',
        (tester) async {
      await tester.pumpWidget(_buildCanvas());
      expect(find.byKey(EditorDagCanvas.resetLayoutKey), findsNothing);
    });

    testWidgets('reset layout button visible when onResetLayout is provided',
        (tester) async {
      var resetCalled = false;
      await tester.pumpWidget(
        _buildCanvas(
          pinnedPositions: {'node-a': const Offset(150, 80)},
          onResetLayout: () => resetCalled = true,
        ),
      );
      expect(find.byKey(EditorDagCanvas.resetLayoutKey), findsOneWidget);
      await tester.tap(find.byKey(EditorDagCanvas.resetLayoutKey));
      await tester.pump();
      expect(resetCalled, isTrue);
    });

    test('resetLayout removes layout block from state', () {
      final state = EditorPipelineState(
        pipelineId: 'p',
        nodes: const [_nodeA, _nodeB],
        edges: const [],
        layout: {
          'node-a': <String, dynamic>{'x': 150.0, 'y': 80.0},
        },
      );
      final reset = state.copyWith(layout: () => null);
      expect(reset.layout, isNull);
      expect(reset.pinnedPositionFor('node-a'), isNull);
    });
  });

  // ---------------------------------------------------------------------------
  // AC-005: drag-from-body vs drag-from-port disambiguation
  // ---------------------------------------------------------------------------

  group('REQ-UI-018 AC-005 — gesture origin disambiguation', () {
    testWidgets(
        'drag handle key and out-port key both present (editor mode)',
        (tester) async {
      await tester.pumpWidget(_buildCanvas());
      // Both affordances must be present so the tests can exercise each
      // gesture path independently.
      expect(
        find.byKey(EditorDagCanvas.nodeDragHandleKey('node-a')),
        findsOneWidget,
        reason: 'drag-from-body handle must exist (this req scope)',
      );
      expect(
        find.byKey(EditorDagCanvas.outPortKey('node-a')),
        findsOneWidget,
        reason: 'out-port handle must exist (REQ-UI-016 scope)',
      );
    });
  });

  // ---------------------------------------------------------------------------
  // AC-006: integration round-trip — pin, serialize, re-parse, verify, reset
  // ---------------------------------------------------------------------------

  group('REQ-UI-018 AC-006 — integration round-trip', () {
    test('pin two nodes, serialize, re-parse, verify positions, then reset',
        () {
      // Step 1: create baseline state (auto-layout only).
      const initialState = EditorPipelineState(
        pipelineId: 'round-trip-pipeline',
        nodes: [_nodeA, _nodeB],
        edges: [EditorEdge(source: 'node-a', target: 'node-b')],
      );

      // Step 2: pin two nodes (simulates drag-to-reposition AC-002).
      final pinned = initialState.copyWith(
        layout: () => <String, dynamic>{
          'node-a': <String, dynamic>{'x': 50.0, 'y': 120.0},
          'node-b': <String, dynamic>{'x': 320.0, 'y': 120.0},
        },
      );
      expect(
          pinned.pinnedPositionFor('node-a'), const Offset(50.0, 120.0));
      expect(
          pinned.pinnedPositionFor('node-b'), const Offset(320.0, 120.0));

      // Step 3: serialize (simulates save to YAML).
      final savedYaml = serializePipelineYaml(pinned);
      expect(savedYaml, contains('layout:'));

      // Step 4: re-parse (simulates close + reopen).
      final reloaded = parsePipelineYaml(savedYaml);
      expect(reloaded.isSuccess, isTrue,
          reason: 'Re-parsed YAML must be valid');
      final reloadedState = reloaded.state!;
      expect(
        reloadedState.pinnedPositionFor('node-a'),
        const Offset(50.0, 120.0),
        reason: 'node-a pin must survive the round-trip',
      );
      expect(
        reloadedState.pinnedPositionFor('node-b'),
        const Offset(320.0, 120.0),
        reason: 'node-b pin must survive the round-trip',
      );

      // Step 5: reset layout (simulates "Reset layout" button tap).
      final resetState = reloadedState.copyWith(layout: () => null);
      expect(resetState.layout, isNull,
          reason: 'layout must be null after reset');
      expect(resetState.pinnedPositionFor('node-a'), isNull,
          reason: 'node-a must revert to auto-layout after reset');
      expect(resetState.pinnedPositionFor('node-b'), isNull,
          reason: 'node-b must revert to auto-layout after reset');

      // Step 6: verify the serialized-after-reset YAML contains no layout.
      final cleanYaml = serializePipelineYaml(resetState);
      expect(cleanYaml, isNot(contains('layout:')),
          reason: 'YAML after reset must not contain the layout block');
    });

    test('controller round-trip: pinNodePosition → resetLayout + undo', () {
      final controller = PipelineEditorController(
        service: _NoopService(),
        workspace: 'ws',
      );
      controller.fromYaml('''
pipeline:
  id: p

  nodes:
    a:
      uuid: node-a
      name: Start
      type: start
      run_lane: main
    b:
      uuid: node-b
      name: Agent
      type: agent
      contract: some-contract
      input: a.output
''');

      // Pin node-a.
      controller.pinNodePosition('node-a', const Offset(200.0, 50.0));
      expect(
        controller.state!.pinnedPositionFor('node-a'),
        const Offset(200.0, 50.0),
      );

      // Verify the YAML text contains the layout block.
      expect(controller.yamlText, contains('layout:'));
      expect(controller.yamlText, contains('node-a:'));

      // Pin node-b.
      controller.pinNodePosition('node-b', const Offset(450.0, 50.0));
      expect(
        controller.state!.pinnedPositionFor('node-b'),
        const Offset(450.0, 50.0),
      );

      // Simulate close + reopen: re-parse the controller's YAML.
      final reopened = parsePipelineYaml(controller.yamlText);
      expect(reopened.isSuccess, isTrue);
      expect(
          reopened.state!.pinnedPositionFor('node-a'),
          const Offset(200.0, 50.0));
      expect(
          reopened.state!.pinnedPositionFor('node-b'),
          const Offset(450.0, 50.0));

      // Reset layout.
      controller.resetLayout();
      expect(controller.state!.layout, isNull);
      expect(controller.yamlText, isNot(contains('layout:')));

      // Undo restores the state with node-b pinned.
      controller.undo();
      expect(
          controller.state!.pinnedPositionFor('node-b'),
          const Offset(450.0, 50.0));

      controller.dispose();
    });
  });
}
