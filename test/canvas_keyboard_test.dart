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

// REQ-UI-097 AC-001/AC-005/AC-009: the run monitor and editor canvases are
// keyboard- and screen-reader accessible -- nodes take focus in laid-out DAG
// order, show the focus ring, activate on Enter or Space and carry a
// `<name>, <kind>, <state>` label; zoom keys act only on the focused canvas
// and never inside a text field; canvas controls have a 28 px hit box.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/widgets/canvas_node_focus.dart';
import 'package:artalized_ui/src/widgets/focus_ring.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/dag_views.dart';

const _monitorSnapshot = DagSnapshot(
  runId: 'run-keyboard',
  nodes: [
    DagNode(
      id: 'start',
      label: 'Start here',
      kind: DagNodeKind.start,
      state: DagNodeState.completed,
    ),
    DagNode(
      id: 'left',
      label: 'Left branch',
      kind: DagNodeKind.agent,
      state: DagNodeState.running,
    ),
    DagNode(
      id: 'right',
      label: 'Right branch',
      kind: DagNodeKind.script,
      state: DagNodeState.idle,
    ),
    DagNode(
      id: 'merge',
      label: 'Merge point',
      kind: DagNodeKind.merge,
      state: DagNodeState.hitlNeeded,
    ),
  ],
  edges: [
    DagEdge(source: 'start', target: 'left'),
    DagEdge(source: 'start', target: 'right'),
    DagEdge(source: 'left', target: 'merge'),
    DagEdge(source: 'right', target: 'merge'),
  ],
);

const _editorNodes = [
  EditorNode(id: 'a', type: DagNodeKind.agent, name: 'Alpha'),
  EditorNode(id: 'b', type: DagNodeKind.script, name: 'Beta'),
];
const _editorEdges = [EditorEdge(source: 'a', target: 'b')];

Future<void> _pumpMonitor(
  WidgetTester tester, {
  ValueChanged<String>? onNodeTap,
  Widget? beside,
}) async {
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            ?beside,
            Expanded(
              child: const CanvasDagRenderer().render(
                view: flatDagView(_monitorSnapshot),
                selectedNodeId: null,
                onNodeTap: onNodeTap ?? (_) {},
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpEditor(
  WidgetTester tester, {
  ValueChanged<String>? onNodeTap,
  ValueChanged<String>? onDeleteNode,
  Map<String, DagNodeState>? nodeStates,
}) async {
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: EditorDagCanvas(
          nodes: _editorNodes,
          edges: _editorEdges,
          onNodeTap: onNodeTap,
          onDeleteNode: onDeleteNode,
          onLinkRequested: (_, _) {},
          nodeStates: nodeStates,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

// The node id (the node widget key suffix) the primary focus sits in.
String? _focusedNodeId(WidgetTester tester, String keyPrefix) {
  final focusContext = FocusManager.instance.primaryFocus?.context;
  if (focusContext == null) return null;
  String? found;
  focusContext.visitAncestorElements((ancestor) {
    final key = ancestor.widget.key;
    if (key is ValueKey<String> && key.value.startsWith(keyPrefix)) {
      found = key.value.substring(keyPrefix.length);
      return false;
    }
    return true;
  });
  return found;
}

Future<void> _press(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool control = false,
  bool meta = false,
}) async {
  if (control) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (meta) await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  await tester.sendKeyEvent(key);
  if (meta) await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  if (control) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

Offset _canvasPadding(WidgetTester tester, Key canvasKey) =>
    tester.getTopLeft(find.byKey(canvasKey)) + const Offset(4, 4);

double _scaleOf(WidgetTester tester) {
  final viewer = tester.widget<InteractiveViewer>(
    find.byType(InteractiveViewer),
  );
  return viewer.transformationController!.value.entry(0, 0);
}

// Every label in the live semantics tree.
Set<String> _semanticLabels(WidgetTester tester) {
  final labels = <String>{};
  void visit(SemanticsNode node) {
    labels.add(node.getSemanticsData().label);
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  visit(
    tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!,
  );
  return labels;
}

void main() {
  group('run monitor canvas nodes', () {
    testWidgets('Tab visits nodes in laid-out DAG order, layer by layer', (
      tester,
    ) async {
      await _pumpMonitor(tester);

      final visited = <String?>[];
      for (var step = 0; step < 4; step++) {
        await _press(tester, LogicalKeyboardKey.tab);
        visited.add(_focusedNodeId(tester, 'dag-node-'));
      }

      expect(visited, ['start', 'left', 'right', 'merge']);
    });

    testWidgets('a focused node shows the 2 px focus ring', (tester) async {
      await _pumpMonitor(tester);

      await _press(tester, LogicalKeyboardKey.tab);

      final ring = find.descendant(
        of: find.byKey(DagNodeWidget.nodeKey('start')),
        matching: find.byKey(FocusRing.activeKey),
      );
      expect(ring, findsOneWidget);
      final decoration =
          tester.widget<DecoratedBox>(ring).decoration as BoxDecoration;
      final border = decoration.border! as Border;
      expect(border.top.width, 2);
      expect(border.top.color, tester.element(ring).tokens.colors.focusRing);
    });

    testWidgets('Enter and Space select the focused node like a tap', (
      tester,
    ) async {
      final selected = <String>[];
      await _pumpMonitor(tester, onNodeTap: selected.add);

      await _press(tester, LogicalKeyboardKey.tab);
      await _press(tester, LogicalKeyboardKey.enter);
      await _press(tester, LogicalKeyboardKey.tab);
      await _press(tester, LogicalKeyboardKey.space);

      expect(selected, ['start', 'left']);
    });

    testWidgets('a node exposes a name, kind and state semantic label', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pumpMonitor(tester);

      expect(
        _semanticLabels(tester),
        containsAll(<String>[
          'Start here, Start, Succeeded',
          'Left branch, Agent, Running',
          'Right branch, Script, Pending',
          'Merge point, Merge, Waiting for you',
        ]),
      );
      handle.dispose();
    });
  });

  group('editor canvas nodes', () {
    testWidgets('Tab, the focus ring and Enter select a node', (tester) async {
      final selected = <String>[];
      await _pumpEditor(tester, onNodeTap: selected.add);

      await _press(tester, LogicalKeyboardKey.tab);
      final focusable = find.ancestor(
        of: find.byKey(EditorDagCanvas.nodeKey('a')),
        matching: find.byType(CanvasNodeFocusable),
      );
      expect(
        find.descendant(
          of: focusable,
          matching: find.byKey(FocusRing.activeKey),
        ),
        findsOneWidget,
        reason: 'the first node takes focus and shows the ring',
      );

      await _press(tester, LogicalKeyboardKey.enter);

      expect(selected, ['a']);
    });

    testWidgets('a node exposes name, kind and runtime state', (tester) async {
      final handle = tester.ensureSemantics();
      await _pumpEditor(tester, nodeStates: const {'a': DagNodeState.running});

      // The editor card keeps its child semantics (the delete button), so
      // the node label leads a merged label rather than standing alone.
      final labels = _semanticLabels(tester);
      expect(
        labels.any((label) => label.startsWith('Alpha, Agent, Running')),
        isTrue,
      );
      expect(labels.any((label) => label.startsWith('Beta, Script')), isTrue);
      handle.dispose();
    });
  });

  group('canvas zoom keys', () {
    testWidgets('Ctrl+= zooms the focused canvas', (tester) async {
      await _pumpMonitor(tester);
      await tester.tapAt(_canvasPadding(tester, CanvasDagRenderer.canvasKey));
      await tester.pump();
      final before = _scaleOf(tester);

      await _press(tester, LogicalKeyboardKey.equal, control: true);

      expect(_scaleOf(tester), greaterThan(before));
    });

    testWidgets('zoom keys do nothing while the canvas has no focus', (
      tester,
    ) async {
      await _pumpMonitor(tester);
      final before = _scaleOf(tester);

      await _press(tester, LogicalKeyboardKey.equal, control: true);

      expect(_scaleOf(tester), before);
    });

    testWidgets('zoom keys never fire inside a text field', (tester) async {
      await _pumpMonitor(tester, beside: const TextField(key: Key('field')));
      await tester.tapAt(_canvasPadding(tester, CanvasDagRenderer.canvasKey));
      await tester.pump();
      final before = _scaleOf(tester);
      await tester.tap(find.byKey(const Key('field')));
      await tester.pump();

      await _press(tester, LogicalKeyboardKey.equal, control: true);

      expect(_scaleOf(tester), before);
    });

    testWidgets('Cmd works on macOS and Ctrl does not', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await _pumpMonitor(tester);
      await tester.tapAt(_canvasPadding(tester, CanvasDagRenderer.canvasKey));
      await tester.pump();
      final before = _scaleOf(tester);

      await _press(tester, LogicalKeyboardKey.equal, control: true);
      expect(_scaleOf(tester), before);

      await _press(tester, LogicalKeyboardKey.equal, meta: true);
      expect(_scaleOf(tester), greaterThan(before));
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('the editor canvas zooms with Ctrl+= when focused', (
      tester,
    ) async {
      await _pumpEditor(tester);
      await tester.tapAt(_canvasPadding(tester, EditorDagCanvas.canvasKey));
      await tester.pump();
      expect(find.text('100%'), findsOneWidget);

      await _press(tester, LogicalKeyboardKey.equal, control: true);

      expect(find.text('115%'), findsOneWidget);
    });
  });

  group('editor quick-add chord', () {
    Future<void> pumpQuickAddCanvas(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EditorDagCanvas(
              nodes: _editorNodes,
              edges: _editorEdges,
              selectedNodeId: 'a',
              onQuickAddNode: (_, _) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('Ctrl+Enter opens the menu only while the canvas has focus', (
      tester,
    ) async {
      await pumpQuickAddCanvas(tester);
      final menuItem = find.byKey(
        EditorDagCanvas.quickAddMenuItemKey(DagNodeKind.script),
      );

      await _press(tester, LogicalKeyboardKey.enter, control: true);
      expect(menuItem, findsNothing, reason: 'no focus on the canvas');

      await tester.tapAt(_canvasPadding(tester, EditorDagCanvas.canvasKey));
      await tester.pump();
      await _press(tester, LogicalKeyboardKey.enter, control: true);
      expect(menuItem, findsOneWidget);
    });
  });

  group('canvas control hit boxes', () {
    Size sizeOfControl(WidgetTester tester, IconData icon) => tester.getSize(
      find.ancestor(of: find.byIcon(icon), matching: find.byType(InkWell)),
    );

    testWidgets('monitor zoom controls are at least 28 px', (tester) async {
      await _pumpMonitor(tester);

      for (final icon in [Icons.add, Icons.remove, Icons.fit_screen]) {
        final size = sizeOfControl(tester, icon);
        expect(size.width, greaterThanOrEqualTo(CanvasHitBox.minimum));
        expect(size.height, greaterThanOrEqualTo(CanvasHitBox.minimum));
      }
    });

    testWidgets('editor zoom controls and delete button are at least 28 px', (
      tester,
    ) async {
      await _pumpEditor(tester, onDeleteNode: (_) {});

      for (final icon in [Icons.add, Icons.remove]) {
        final size = sizeOfControl(tester, icon);
        expect(size.width, greaterThanOrEqualTo(CanvasHitBox.minimum));
        expect(size.height, greaterThanOrEqualTo(CanvasHitBox.minimum));
      }
      final delete = tester.getSize(
        find.byKey(EditorDagCanvas.deleteNodeKey('a')),
      );
      expect(delete.width, greaterThanOrEqualTo(CanvasHitBox.minimum));
      expect(delete.height, greaterThanOrEqualTo(CanvasHitBox.minimum));
    });
  });
}
