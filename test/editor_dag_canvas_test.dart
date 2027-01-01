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
import 'package:artalized_ui/src/tooltips/app_tooltips.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

// REQ-UI-081: EditorNodeStyle.forKind now takes the shared NodeKindPalette
// (previously a locally-hard-coded colour table), so tests resolve it once
// here rather than importing AppTokens.dark/.light directly.
const _palette = NodeKindPalette.dark;

// Fixture: one node of each DagNodeKind with edges forming a chain. The
// chain length tracks DagNodeKind so adding a new kind (FB-009 added
// fanOut/merge/pipeline) updates the fixture without leaving stale entries.
const _nodes = [
  EditorNode(id: 'n-start', type: DagNodeKind.start),
  EditorNode(id: 'n-watch', type: DagNodeKind.watch),
  EditorNode(id: 'n-workflow', type: DagNodeKind.agent),
  EditorNode(id: 'n-script', type: DagNodeKind.script),
  EditorNode(id: 'n-logic', type: DagNodeKind.agentRouter),
  EditorNode(id: 'n-hitl', type: DagNodeKind.hitl),
  EditorNode(id: 'n-fanout', type: DagNodeKind.fanOut),
  EditorNode(id: 'n-merge', type: DagNodeKind.merge),
  EditorNode(id: 'n-pipeline', type: DagNodeKind.pipeline),
  EditorNode(id: 'n-review', type: DagNodeKind.review),
];

const _edges = [
  EditorEdge(source: 'n-start', target: 'n-watch'),
  EditorEdge(source: 'n-watch', target: 'n-workflow'),
  EditorEdge(source: 'n-workflow', target: 'n-script'),
  EditorEdge(source: 'n-script', target: 'n-logic'),
  EditorEdge(source: 'n-logic', target: 'n-hitl'),
  EditorEdge(source: 'n-hitl', target: 'n-fanout'),
  EditorEdge(source: 'n-fanout', target: 'n-merge'),
  EditorEdge(source: 'n-merge', target: 'n-pipeline'),
  EditorEdge(source: 'n-pipeline', target: 'n-review'),
];

Widget _buildCanvas({
  List<EditorNode> nodes = _nodes,
  List<EditorEdge> edges = _edges,
  String? selectedNodeId,
  ValueChanged<String>? onNodeTap,
  VoidCallback? onTapEmptyCanvas,
  ValueChanged<String>? onDeleteNode,
  ValueChanged<DagNodeKind>? onAddNode,
  void Function(String, DagNodeKind)? onQuickAddNode,
  void Function(String)? onNodeHistory,
  void Function(String, String)? onLinkRequested,
  Map<String, DagNodeState>? nodeStates,
  Map<String, Offset>? pinnedPositions,
}) {
  return MaterialApp(
    home: Scaffold(
      body: EditorDagCanvas(
        nodes: nodes,
        edges: edges,
        selectedNodeId: selectedNodeId,
        onNodeTap: onNodeTap,
        onTapEmptyCanvas: onTapEmptyCanvas,
        onDeleteNode: onDeleteNode,
        onAddNode: onAddNode,
        onQuickAddNode: onQuickAddNode,
        onNodeHistory: onNodeHistory,
        onLinkRequested: onLinkRequested,
        nodeStates: nodeStates,
        pinnedPositions: pinnedPositions,
      ),
    ),
  );
}

// Issues a synthetic right-click (secondary mouse button) tap at [globalPos].
// `tester.tap` does not accept a `buttons` parameter, so we drive the
// gesture pipeline manually with a mouse-kind pointer.
Future<void> _secondaryTapAt(WidgetTester tester, Offset globalPos) async {
  final TestGesture gesture = await tester.startGesture(
    globalPos,
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await tester.pump(kPressTimeout);
  await gesture.up();
}

void main() {
  group('EditorDagCanvas', () {
    testWidgets('renders one widget per node with correct keys', (
      tester,
    ) async {
      await tester.pumpWidget(_buildCanvas());

      for (final node in _nodes) {
        expect(
          find.byKey(EditorDagCanvas.nodeKey(node.id)),
          findsOneWidget,
          reason: 'Node ${node.id} should be rendered',
        );
      }
    });

    testWidgets(
      'each node card exposes its short id via line1Key for external drivers',
      (tester) async {
        await tester.pumpWidget(_buildCanvas());

        for (final node in _nodes) {
          expect(
            find.byKey(NodeCardWidget.line1Key(node.id)),
            findsOneWidget,
            reason:
                'Node ${node.id}: NodeCardWidget must receive nodeId so a '
                'driver can read the rendered short-id label back by key '
                '(REQ-UI-059) instead of matching the first Text descendant, '
                'which is now the kind-label chip',
          );
        }
      },
    );

    testWidgets('each node type has distinct colour and icon (AC-002)', (
      tester,
    ) async {
      await tester.pumpWidget(_buildCanvas());

      for (final kind in DagNodeKind.values) {
        final style = EditorNodeStyle.forKind(kind, _palette);
        // At least one Icon with the type-specific icon data exists.
        expect(
          find.byIcon(style.icon),
          findsWidgets,
          reason: 'Icon for ${kind.name} should be rendered',
        );
      }

      // REQ-UI-090 option I: every kind has its own distinct colour.
      final colours = {
        for (final k in DagNodeKind.values)
          EditorNodeStyle.forKind(k, _palette).color,
      };
      expect(
        colours.length,
        DagNodeKind.values.length,
        reason: 'each of the eleven node kinds must be a distinct colour',
      );
      for (final k in DagNodeKind.values) {
        expect(EditorNodeStyle.forKind(k, _palette).color, _palette.forKind(k));
      }
    });

    testWidgets('REQ-UI-090: interactive:true script/agent node renders in '
        'the hitl kind colour on the editor canvas, mirroring the monitor '
        'canvas (bug-013 parity)', (tester) async {
      const interactiveNode = EditorNode(
        id: 'n-interactive-script',
        type: DagNodeKind.script,
        interactive: true,
      );
      await tester.pumpWidget(_buildCanvas(nodes: const [interactiveNode]));

      final card = tester.widget<NodeCardWidget>(
        find.byKey(EditorDagCanvas.nodeKey('n-interactive-script')),
      );
      expect(
        card.accentColor,
        _palette.hitl,
        reason:
            'interactive:true overrides the declared type (script) to '
            'the hitl kind colour, exactly as DagNodeWidget does on '
            'the monitor canvas',
      );
    });

    testWidgets(
      'REQ-UI-055 AC-004: each kind icon carries the canvas kind tooltip',
      (tester) async {
        await tester.pumpWidget(_buildCanvas());

        // Every node's kind icon is wired to a real Tooltip widget carrying
        // the exact AppTooltips.canvas.kindTooltip message for its kind — not
        // just a matching string in the tooltip table, which would pass even
        // if the icon were never wrapped in a Tooltip at all.
        for (final kind in DagNodeKind.values) {
          expect(
            find.byTooltip(AppTooltips.canvas.kindTooltip(kind)),
            findsWidgets,
            reason:
                'The ${kind.name} kind icon should carry its kindTooltip message',
          );
        }
      },
    );

    test('the script kind tooltip describes a deterministic step', () {
      expect(
        AppTooltips.canvas.kindTooltip(DagNodeKind.script),
        contains('deterministic'),
      );
    });

    testWidgets('type label is rendered for each node', (tester) async {
      await tester.pumpWidget(_buildCanvas());

      // REQ-UI-035: unnamed nodes fall back to '<Type> #<index>' on Line 1.
      for (final kind in DagNodeKind.values) {
        final style = EditorNodeStyle.forKind(kind, _palette);
        final expectedLabel = '${style.label} #1';
        expect(
          find.text(expectedLabel),
          findsWidgets,
          reason: 'Label "$expectedLabel" should appear',
        );
      }
    });

    testWidgets('canvas key is present', (tester) async {
      await tester.pumpWidget(_buildCanvas());

      expect(find.byKey(EditorDagCanvas.canvasKey), findsOneWidget);
    });

    testWidgets('InteractiveViewer wraps the canvas', (tester) async {
      await tester.pumpWidget(_buildCanvas());

      expect(find.byType(InteractiveViewer), findsOneWidget);
    });

    testWidgets('edges drawn via CustomPaint', (tester) async {
      await tester.pumpWidget(_buildCanvas());

      expect(find.byType(CustomPaint), findsWidgets);
    });

    testWidgets('tapping a node fires onNodeTap callback', (tester) async {
      String? tappedId;
      await tester.pumpWidget(_buildCanvas(onNodeTap: (id) => tappedId = id));

      await tester.tap(find.byKey(EditorDagCanvas.nodeKey('n-workflow')));
      await tester.pump();

      expect(tappedId, 'n-workflow');
    });

    testWidgets('selected node passes its kind accentColor through unchanged; '
        'NodeCardWidget (not this widget) paints the selection ring', (
      tester,
    ) async {
      await tester.pumpWidget(_buildCanvas(selectedNodeId: 'n-start'));

      // REQ-UI-035: the nodeKey now lives on NodeCardWidget.
      final card = tester.widget<NodeCardWidget>(
        find.byKey(EditorDagCanvas.nodeKey('n-start')),
      );
      expect(card.isSelected, isTrue);
      // The kind colour still drives the outline; selection is NodeCardWidget's
      // separate accent ring (see node_card_widget_test.dart).
      expect(
        card.accentColor,
        EditorNodeStyle.forKind(DagNodeKind.start, _palette).color,
      );
      expect(card.accentColor, _palette.start);
    });

    testWidgets('delete button shown when onDeleteNode provided', (
      tester,
    ) async {
      await tester.pumpWidget(_buildCanvas(onDeleteNode: (_) {}));

      expect(
        find.byKey(EditorDagCanvas.deleteNodeKey('n-start')),
        findsOneWidget,
      );
    });

    testWidgets('delete button hidden when onDeleteNode is null', (
      tester,
    ) async {
      await tester.pumpWidget(_buildCanvas());

      expect(
        find.byKey(EditorDagCanvas.deleteNodeKey('n-start')),
        findsNothing,
      );
    });

    testWidgets(
      'runtime status dot overlay rendered when nodeStates provided',
      (tester) async {
        await tester.pumpWidget(
          _buildCanvas(nodeStates: {'n-start': DagNodeState.running}),
        );

        // The status dot is a 12x12 Container with a circle shape.
        final dots = tester.widgetList<Container>(find.byType(Container)).where(
          (c) {
            final dec = c.decoration;
            if (dec is! BoxDecoration) return false;
            return dec.shape == BoxShape.circle;
          },
        );
        expect(
          dots,
          isNotEmpty,
          reason: 'Status dot overlay should be rendered',
        );
      },
    );

    testWidgets('no status dot when nodeStates is null', (tester) async {
      await tester.pumpWidget(_buildCanvas());

      final dots = tester.widgetList<Container>(find.byType(Container)).where((
        c,
      ) {
        final dec = c.decoration;
        if (dec is! BoxDecoration) return false;
        return dec.shape == BoxShape.circle;
      });
      expect(dots, isEmpty, reason: 'No status dots without nodeStates');
    });

    // TC-005: canvas renders name on tiles; falls back to uuid when name absent.
    testWidgets('TC-005: node with name shows name on tile text', (
      tester,
    ) async {
      const namedNode = EditorNode(
        id: 'abc-uuid',
        type: DagNodeKind.agent,
        name: 'My Workflow',
      );
      await tester.pumpWidget(_buildCanvas(nodes: [namedNode], edges: []));

      expect(
        find.text('My Workflow'),
        findsOneWidget,
        reason: 'Node tile should display the friendly name',
      );
    });

    testWidgets('TC-005: node without name falls back to type index on tile', (
      tester,
    ) async {
      const unnamedNode = EditorNode(
        id: 'fallback-uuid',
        type: DagNodeKind.start,
      );
      await tester.pumpWidget(_buildCanvas(nodes: [unnamedNode], edges: []));

      // REQ-UI-035 AC-002: fallback is '<Type> #<index>', not uuid.
      expect(
        find.text('Start #1'),
        findsOneWidget,
        reason:
            'Node tile should display type+index fallback when name is absent',
      );
    });
  });

  // REQ-UI-017: right-click canvas context menu for node creation.
  group('EditorDagCanvas right-click context menu (REQ-UI-017)', () {
    // Returns a point on the canvas that is not occupied by any node tile.
    // Picks the vertical gap between the first two nodes (which is empty
    // canvas) and a horizontal position within the viewport.
    Offset emptyCanvasPoint(WidgetTester tester) {
      final first = tester.getRect(
        find.byKey(EditorDagCanvas.nodeKey('n-start')),
      );
      final second = tester.getRect(
        find.byKey(EditorDagCanvas.nodeKey('n-watch')),
      );
      return Offset(first.center.dx, (first.bottom + second.top) / 2);
    }

    testWidgets(
      'AC-001: secondary tap outside topological bounding box opens menu',
      (tester) async {
        // Regression: previously the secondary-tap GestureDetector wrapped the
        // natural-size SizedBox, so right-clicking in the visually empty area
        // beyond the topological bounding box (e.g., the right side of the
        // viewport for a single-column DAG) was a no-op.
        DagNodeKind? captured;
        await tester.pumpWidget(_buildCanvas(onAddNode: (k) => captured = k));

        // 6-node chain → natural canvas width is 2 * 32 + 240 = 304 px.
        // Pick (500, 100): well to the right of the layout, well within the
        // 800x600 default test viewport.
        await _secondaryTapAt(tester, const Offset(500, 100));
        await tester.pumpAndSettle();

        expect(
          find.byKey(EditorDagCanvas.contextMenuItemKey(DagNodeKind.start)),
          findsOneWidget,
          reason:
              'Right-click in visually empty viewport space outside the '
              'topological bounding box must open the menu (AC-001).',
        );
        expect(captured, isNull);
      },
    );

    testWidgets('AC-001: secondary tap inside topological bounds opens menu', (
      tester,
    ) async {
      DagNodeKind? captured;
      await tester.pumpWidget(_buildCanvas(onAddNode: (k) => captured = k));

      await _secondaryTapAt(tester, emptyCanvasPoint(tester));
      await tester.pumpAndSettle();

      // The menu is visible: the Start label appears once outside any
      // node tile (node tiles also render their labels, so Start is found
      // both on the canvas and in the menu).
      expect(
        find.byKey(EditorDagCanvas.contextMenuItemKey(DagNodeKind.start)),
        findsOneWidget,
      );
      expect(
        captured,
        isNull,
        reason: 'onAddNode must not fire until a menu item is selected',
      );
    });

    testWidgets(
      'AC-002: menu lists every creatable DagNodeKind with its EditorNodeStyle icon',
      (tester) async {
        await tester.pumpWidget(_buildCanvas(onAddNode: (_) {}));

        await _secondaryTapAt(tester, emptyCanvasPoint(tester));
        await tester.pumpAndSettle();

        for (final kind in creatableDagNodeKinds) {
          final style = EditorNodeStyle.forKind(kind, _palette);
          expect(
            find.byKey(EditorDagCanvas.contextMenuItemKey(kind)),
            findsOneWidget,
            reason: 'Menu must include an entry for ${kind.name}',
          );
          // Each menu item must render the canvas's existing icon.
          final iconInItem = find.descendant(
            of: find.byKey(EditorDagCanvas.contextMenuItemKey(kind)),
            matching: find.byIcon(style.icon),
          );
          expect(
            iconInItem,
            findsOneWidget,
            reason: 'Menu entry for ${kind.name} must use ${style.icon}',
          );
        }
      },
    );

    // REQ-UI-033 AC-001: `hitl` was collapsed into `script`/`agent` +
    // `interactive: true` (REQ-PIPELINE-027) — the new-node menu must never
    // offer it again, even though `DagNodeKind.hitl` remains a valid kind for
    // rendering legacy runs/pipelines.
    testWidgets('REQ-UI-033 AC-001: menu excludes hitl', (tester) async {
      await tester.pumpWidget(_buildCanvas(onAddNode: (_) {}));

      await _secondaryTapAt(tester, emptyCanvasPoint(tester));
      await tester.pumpAndSettle();

      expect(
        find.byKey(EditorDagCanvas.contextMenuItemKey(DagNodeKind.hitl)),
        findsNothing,
        reason:
            'hitl must never be offered as a creatable node kind (collapsed '
            'into interactive: true)',
      );
    });

    testWidgets('AC-003: tapping a menu entry fires onAddNode with the kind', (
      tester,
    ) async {
      DagNodeKind? captured;
      await tester.pumpWidget(_buildCanvas(onAddNode: (k) => captured = k));

      await _secondaryTapAt(tester, emptyCanvasPoint(tester));
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(EditorDagCanvas.contextMenuItemKey(DagNodeKind.agent)),
      );
      await tester.pumpAndSettle();

      expect(captured, DagNodeKind.agent);
    });

    testWidgets('AC-005: secondary tap on an existing node does not open menu', (
      tester,
    ) async {
      DagNodeKind? captured;
      await tester.pumpWidget(_buildCanvas(onAddNode: (k) => captured = k));

      final nodeRect = tester.getRect(
        find.byKey(EditorDagCanvas.nodeKey('n-workflow')),
      );
      await _secondaryTapAt(tester, nodeRect.center);
      await tester.pumpAndSettle();

      for (final kind in DagNodeKind.values) {
        expect(
          find.byKey(EditorDagCanvas.contextMenuItemKey(kind)),
          findsNothing,
          reason:
              'No context menu should appear when right-clicking a node (${kind.name})',
        );
      }
      expect(captured, isNull);
    });

    testWidgets('onAddNode unset → secondary tap is a no-op (no menu opens)', (
      tester,
    ) async {
      await tester.pumpWidget(_buildCanvas());

      await _secondaryTapAt(tester, emptyCanvasPoint(tester));
      await tester.pumpAndSettle();

      expect(
        find.byKey(EditorDagCanvas.contextMenuItemKey(DagNodeKind.start)),
        findsNothing,
      );
    });
  });

  // REQ-UI-038: connected quick-add menu opened from a node (right-click /
  // Ctrl+Enter on the focused node). The canvas only reports the (source, kind)
  // pair; the connected-node semantics live in the controller.
  group('EditorDagCanvas node history menu (REQ-SERVER-039)', () {
    testWidgets('right-click offers Node history and reports the node id', (
      tester,
    ) async {
      String? captured;
      await tester.pumpWidget(_buildCanvas(onNodeHistory: (id) => captured = id));

      final nodeRect = tester.getRect(
        find.byKey(EditorDagCanvas.nodeKey('n-workflow')),
      );
      await _secondaryTapAt(tester, nodeRect.center);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(EditorDagCanvas.nodeHistoryMenuItemKey));
      await tester.pumpAndSettle();

      expect(captured, 'n-workflow');
    });

    testWidgets('without onNodeHistory the menu has no history entry', (
      tester,
    ) async {
      await tester.pumpWidget(_buildCanvas(onQuickAddNode: (_, _) {}));

      final nodeRect = tester.getRect(
        find.byKey(EditorDagCanvas.nodeKey('n-workflow')),
      );
      await _secondaryTapAt(tester, nodeRect.center);
      await tester.pumpAndSettle();

      expect(find.byKey(EditorDagCanvas.nodeHistoryMenuItemKey), findsNothing);
    });
  });

  group('EditorDagCanvas quick-add (REQ-UI-038)', () {
    testWidgets('AC-001: right-click on a node opens the quick-add menu', (
      tester,
    ) async {
      await tester.pumpWidget(_buildCanvas(onQuickAddNode: (_, _) {}));

      final nodeRect = tester.getRect(
        find.byKey(EditorDagCanvas.nodeKey('n-workflow')),
      );
      await _secondaryTapAt(tester, nodeRect.center);
      await tester.pumpAndSettle();

      // Menu lists every creatable kind, in the fixed order, and never hitl.
      for (final kind in creatableDagNodeKinds) {
        expect(
          find.byKey(EditorDagCanvas.quickAddMenuItemKey(kind)),
          findsOneWidget,
          reason: 'quick-add menu must include ${kind.name}',
        );
      }
      expect(
        find.byKey(EditorDagCanvas.quickAddMenuItemKey(DagNodeKind.hitl)),
        findsNothing,
      );
    });

    testWidgets(
      'AC-001/003: selecting a kind fires onQuickAddNode with the source id',
      (tester) async {
        String? capturedSource;
        DagNodeKind? capturedKind;
        await tester.pumpWidget(
          _buildCanvas(
            onQuickAddNode: (source, kind) {
              capturedSource = source;
              capturedKind = kind;
            },
          ),
        );

        final nodeRect = tester.getRect(
          find.byKey(EditorDagCanvas.nodeKey('n-watch')),
        );
        await _secondaryTapAt(tester, nodeRect.center);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(EditorDagCanvas.quickAddMenuItemKey(DagNodeKind.script)),
        );
        await tester.pumpAndSettle();

        expect(capturedSource, 'n-watch');
        expect(capturedKind, DagNodeKind.script);
      },
    );

    testWidgets('menu items follow the fixed AC-001 order', (tester) async {
      await tester.pumpWidget(_buildCanvas(onQuickAddNode: (_, _) {}));

      final nodeRect = tester.getRect(
        find.byKey(EditorDagCanvas.nodeKey('n-start')),
      );
      await _secondaryTapAt(tester, nodeRect.center);
      await tester.pumpAndSettle();

      // Vertical order of the rendered items matches creatableDagNodeKinds.
      final tops = [
        for (final kind in creatableDagNodeKinds)
          tester
              .getRect(find.byKey(EditorDagCanvas.quickAddMenuItemKey(kind)))
              .top,
      ];
      final sorted = [...tops]..sort();
      expect(
        tops,
        sorted,
        reason: 'quick-add items render top-to-bottom in AC-001 order',
      );
    });

    testWidgets(
      'onQuickAddNode unset → node right-click opens no quick-add menu',
      (tester) async {
        await tester.pumpWidget(_buildCanvas());

        final nodeRect = tester.getRect(
          find.byKey(EditorDagCanvas.nodeKey('n-workflow')),
        );
        await _secondaryTapAt(tester, nodeRect.center);
        await tester.pumpAndSettle();

        for (final kind in DagNodeKind.values) {
          expect(
            find.byKey(EditorDagCanvas.quickAddMenuItemKey(kind)),
            findsNothing,
          );
        }
      },
    );

    testWidgets(
      'AC-006: Ctrl+Enter on the focused node opens the same menu without '
      'the drag-to-link callback wired',
      (tester) async {
        // Deliberately NOT wiring onLinkRequested: the keyboard quick-add path is
        // gated only on onQuickAddNode, independent of the drag-to-link feature.
        await tester.pumpWidget(
          _buildCanvas(selectedNodeId: 'n-workflow', onQuickAddNode: (_, _) {}),
        );
        await tester.pumpAndSettle();
        // REQ-UI-097 AC-005: the chord is bound on the canvas's own focus
        // subtree, so the canvas holds focus first (as it does after a click).
        await tester.tapAt(
          tester.getTopLeft(find.byKey(EditorDagCanvas.canvasKey)) +
              const Offset(4, 4),
        );
        await tester.pump();

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        expect(
          find.byKey(EditorDagCanvas.quickAddMenuItemKey(DagNodeKind.script)),
          findsOneWidget,
          reason:
              'Ctrl+Enter on the selected node opens the quick-add menu '
              'even when onLinkRequested is unset',
        );
      },
    );

    testWidgets('AC-006: Ctrl+Enter with no selection does not open a menu', (
      tester,
    ) async {
      await tester.pumpWidget(_buildCanvas(onQuickAddNode: (_, _) {}));
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      expect(
        find.byKey(EditorDagCanvas.quickAddMenuItemKey(DagNodeKind.script)),
        findsNothing,
      );
    });
  });

  // REQ-UI-038 AC-002a: the auto-layout must stay coherent when nodes have
  // been pinned by dragging — an unpinned node (e.g. a fresh quick-add)
  // renders below every parent's effective position and never overlaps an
  // already-placed card.
  group('EditorDagCanvas pinned-aware auto-layout (REQ-UI-038)', () {
    const parentChild = [
      EditorNode(id: 'a', type: DagNodeKind.start),
      EditorNode(id: 'b', type: DagNodeKind.script),
    ];
    const parentChildEdges = [EditorEdge(source: 'a', target: 'b')];

    testWidgets('unpinned child renders below a parent pinned beneath its '
        'auto-layout level', (tester) async {
      await tester.pumpWidget(
        _buildCanvas(
          nodes: parentChild,
          edges: parentChildEdges,
          pinnedPositions: {'a': const Offset(100, 300)},
        ),
      );

      final parentRect = tester.getRect(
        find.byKey(EditorDagCanvas.nodeKey('a')),
      );
      final childRect = tester.getRect(
        find.byKey(EditorDagCanvas.nodeKey('b')),
      );
      expect(
        childRect.top,
        greaterThan(parentRect.bottom),
        reason:
            'downstream node must render below its pinned parent, '
            'not at the stale auto-layout level above it',
      );
    });

    testWidgets(
      'unpinned node advances to a free slot when a pinned card occupies '
      'its auto-layout position',
      (tester) async {
        // `c` is pinned exactly where `b` (level 1, slot 0) would land.
        // Level heights follow the measured card content (REQ-UI-090), so
        // read that slot from an unpinned layout rather than hard-coding it.
        // The canvas sits at the viewport origin with an identity
        // transform, so the global rect equals canvas coordinates.
        await tester.pumpWidget(
          _buildCanvas(nodes: parentChild, edges: parentChildEdges),
        );
        final autoSlot = tester.getTopLeft(
          find.byKey(EditorDagCanvas.nodeKey('b')),
        );

        await tester.pumpWidget(
          _buildCanvas(
            nodes: const [
              ...parentChild,
              EditorNode(id: 'c', type: DagNodeKind.script),
            ],
            edges: parentChildEdges,
            pinnedPositions: {'c': autoSlot},
          ),
        );

        final placedRect = tester.getRect(
          find.byKey(EditorDagCanvas.nodeKey('b')),
        );
        final pinnedRect = tester.getRect(
          find.byKey(EditorDagCanvas.nodeKey('c')),
        );
        expect(
          placedRect.overlaps(pinnedRect),
          isFalse,
          reason: 'auto-layout must not place a node on top of a pinned card',
        );
        // Same level band — only the horizontal slot advanced.
        expect(placedRect.top, moreOrLessEquals(pinnedRect.top, epsilon: 1.0));
      },
    );

    testWidgets('quick-add flow: node created below a pinned source does not '
        'overlap any existing card', (tester) async {
      // Simulates the post-quick-add state: source `a` pinned low on the
      // canvas, existing child `b`, and the fresh quick-added node `d` —
      // both unpinned children of `a`. Both must render below `a` and
      // apart from each other.
      await tester.pumpWidget(
        _buildCanvas(
          nodes: const [
            ...parentChild,
            EditorNode(id: 'd', type: DagNodeKind.script),
          ],
          edges: const [
            ...parentChildEdges,
            EditorEdge(source: 'a', target: 'd'),
          ],
          pinnedPositions: {'a': const Offset(100, 300)},
        ),
      );

      final sourceRect = tester.getRect(
        find.byKey(EditorDagCanvas.nodeKey('a')),
      );
      final siblingRect = tester.getRect(
        find.byKey(EditorDagCanvas.nodeKey('b')),
      );
      final addedRect = tester.getRect(
        find.byKey(EditorDagCanvas.nodeKey('d')),
      );
      expect(addedRect.top, greaterThan(sourceRect.bottom));
      expect(siblingRect.top, greaterThan(sourceRect.bottom));
      expect(addedRect.overlaps(siblingRect), isFalse);
      expect(addedRect.overlaps(sourceRect), isFalse);
    });
  });

  // REQ-UI-016: drag-to-link gesture. The canvas only reports gestures —
  // validation lives in the controller. These tests cover the UI surface:
  // out-port, tentative-edge painter, hover-eligible decoration, drop /
  // empty-canvas / drop-on-source semantics.
  group('EditorDagCanvas drag-to-link (REQ-UI-016)', () {
    testWidgets(
      'AC-001: out-port renders for every node when onLinkRequested set',
      (tester) async {
        await tester.pumpWidget(_buildCanvas(onLinkRequested: (_, _) {}));

        for (final node in _nodes) {
          expect(
            find.byKey(EditorDagCanvas.outPortKey(node.id)),
            findsOneWidget,
            reason: 'Out-port should render for ${node.id}',
          );
        }
      },
    );

    testWidgets('out-port hidden when onLinkRequested is null', (tester) async {
      await tester.pumpWidget(_buildCanvas());

      expect(find.byKey(EditorDagCanvas.outPortKey('n-start')), findsNothing);
    });

    testWidgets(
      'AC-001: drag from out-port to target body fires onLinkRequested',
      (tester) async {
        String? capturedSource;
        String? capturedTarget;
        await tester.pumpWidget(
          _buildCanvas(
            onLinkRequested: (s, t) {
              capturedSource = s;
              capturedTarget = t;
            },
          ),
        );

        final portCenter = tester.getCenter(
          find.byKey(EditorDagCanvas.outPortKey('n-start')),
        );
        final targetCenter = tester.getCenter(
          find.byKey(EditorDagCanvas.nodeKey('n-script')),
        );

        // The out-port circle straddles the card's bottom edge; only its upper
        // half (inside the node bounds) is hit-testable. getCenter() lands
        // exactly on the boundary, which RenderStack rejects — grab a few px
        // above center so the pointer-down lands inside the hittable region.
        final portGrab = portCenter - const Offset(0, 4);
        final gesture = await tester.startGesture(portGrab);
        // Two-step move so onPanUpdate fires at least once.
        await gesture.moveTo(
          Offset(
            (portCenter.dx + targetCenter.dx) / 2,
            (portCenter.dy + targetCenter.dy) / 2,
          ),
        );
        await tester.pump();
        await gesture.moveTo(targetCenter);
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();

        expect(capturedSource, 'n-start');
        expect(capturedTarget, 'n-script');
      },
    );

    testWidgets(
      'AC-002: tentative edge painter is present during drag, gone after',
      (tester) async {
        await tester.pumpWidget(_buildCanvas(onLinkRequested: (_, _) {}));

        final portCenter = tester.getCenter(
          find.byKey(EditorDagCanvas.outPortKey('n-start')),
        );
        final targetCenter = tester.getCenter(
          find.byKey(EditorDagCanvas.nodeKey('n-script')),
        );

        // Before drag: no tentative painter.
        expect(
          find.byKey(EditorDagCanvas.tentativeEdgePainterKey),
          findsNothing,
        );

        // Grab the hit-testable upper half of the out-port (its center lands on
        // the card's bottom edge, which RenderStack rejects).
        final portGrab = portCenter - const Offset(0, 4);
        final gesture = await tester.startGesture(portGrab);
        await gesture.moveTo(
          Offset(
            (portCenter.dx + targetCenter.dx) / 2,
            (portCenter.dy + targetCenter.dy) / 2,
          ),
        );
        await tester.pump();

        // Mid-drag: tentative painter present.
        expect(
          find.byKey(EditorDagCanvas.tentativeEdgePainterKey),
          findsOneWidget,
        );

        await gesture.up();
        await tester.pumpAndSettle();

        // After drop: tentative painter cleared.
        expect(
          find.byKey(EditorDagCanvas.tentativeEdgePainterKey),
          findsNothing,
        );
      },
    );

    testWidgets(
      'AC-002: hover-eligible marker appears on target when cursor is over it',
      (tester) async {
        await tester.pumpWidget(_buildCanvas(onLinkRequested: (_, _) {}));

        final portCenter = tester.getCenter(
          find.byKey(EditorDagCanvas.outPortKey('n-start')),
        );
        final targetCenter = tester.getCenter(
          find.byKey(EditorDagCanvas.nodeKey('n-script')),
        );

        // First moveTo crosses the pan slop and triggers onPanStart (which
        // reports the initial position). Only subsequent moves drive
        // onPanUpdate, so the hover marker requires at least two moves.
        // Grab the hit-testable upper half of the out-port (its center lands on
        // the card's bottom edge, which RenderStack rejects).
        final portGrab = portCenter - const Offset(0, 4);
        final gesture = await tester.startGesture(portGrab);
        await gesture.moveTo(portCenter + const Offset(0, 30));
        await tester.pump();
        await gesture.moveTo(targetCenter);
        await tester.pump();

        expect(
          find.byKey(EditorDagCanvas.hoverTargetKey('n-script')),
          findsOneWidget,
          reason: 'Cursor over n-script body should mark it as hover target.',
        );

        // Move off the target into empty canvas (well beyond any node tile).
        await gesture.moveTo(const Offset(2000, 2000));
        await tester.pump();

        expect(
          find.byKey(EditorDagCanvas.hoverTargetKey('n-script')),
          findsNothing,
          reason: 'Leaving the target body should clear the hover marker.',
        );

        await gesture.up();
        await tester.pumpAndSettle();
      },
    );

    testWidgets('hover marker excludes the source node', (tester) async {
      await tester.pumpWidget(_buildCanvas(onLinkRequested: (_, _) {}));

      final portCenter = tester.getCenter(
        find.byKey(EditorDagCanvas.outPortKey('n-start')),
      );
      final sourceBodyCenter = tester.getCenter(
        find.byKey(EditorDagCanvas.nodeKey('n-start')),
      );

      final gesture = await tester.startGesture(portCenter);
      // Two moves: first to cross pan-slop (triggers onPanStart), second
      // to land on the source body (triggers onPanUpdate where the
      // exclusion logic runs).
      await gesture.moveTo(portCenter + const Offset(20, 0));
      await tester.pump();
      await gesture.moveTo(sourceBodyCenter);
      await tester.pump();

      expect(
        find.byKey(EditorDagCanvas.hoverTargetKey('n-start')),
        findsNothing,
        reason:
            'Cursor over the source body must not mark the source as a target.',
      );

      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('AC-004: drop on empty canvas does not fire onLinkRequested', (
      tester,
    ) async {
      var calls = 0;
      await tester.pumpWidget(_buildCanvas(onLinkRequested: (_, _) => calls++));

      final portCenter = tester.getCenter(
        find.byKey(EditorDagCanvas.outPortKey('n-start')),
      );

      final gesture = await tester.startGesture(portCenter);
      // Move far outside any node body — anywhere with no node positions.
      await gesture.moveTo(const Offset(2000, 2000));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(calls, 0);
      expect(find.byKey(EditorDagCanvas.tentativeEdgePainterKey), findsNothing);
    });

    testWidgets('drop on the source node itself is a no-op', (tester) async {
      var calls = 0;
      await tester.pumpWidget(_buildCanvas(onLinkRequested: (_, _) => calls++));

      final portCenter = tester.getCenter(
        find.byKey(EditorDagCanvas.outPortKey('n-start')),
      );
      final sourceBody = tester.getCenter(
        find.byKey(EditorDagCanvas.nodeKey('n-start')),
      );

      final gesture = await tester.startGesture(portCenter);
      await gesture.moveTo(sourceBody);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(
        calls,
        0,
        reason: 'Dropping on the source must not fire onLinkRequested.',
      );
    });

    // REQ-UI-029 AC-002: start nodes are pipeline entry points and cannot
    // receive incoming edges — they must not act as hover targets.
    testWidgets(
      'REQ-UI-029 AC-002: dragging edge over a start node shows no hover target',
      (tester) async {
        // Pipeline with a watch node before the start so we can drag from a
        // different out-port toward the start node body.
        const nodes = [
          EditorNode(id: 's', type: DagNodeKind.start),
          EditorNode(id: 'w', type: DagNodeKind.watch),
          EditorNode(id: 'wf', type: DagNodeKind.agent),
        ];
        const edges = [
          EditorEdge(source: 's', target: 'w'),
          EditorEdge(source: 'w', target: 'wf'),
        ];
        await tester.pumpWidget(
          _buildCanvas(nodes: nodes, edges: edges, onLinkRequested: (_, _) {}),
        );

        // Drag from the watch out-port toward the start node body. Because the
        // start node sits above watch in the layout (level 0 vs level 1), the
        // drag goes upward. We only need to cross pan slop and land over the
        // start tile — not reach it precisely.
        final watchPort = tester.getCenter(
          find.byKey(EditorDagCanvas.outPortKey('w')),
        );
        final startBody = tester.getCenter(
          find.byKey(EditorDagCanvas.nodeKey('s')),
        );

        final gesture = await tester.startGesture(watchPort);
        // First move crosses pan-slop threshold.
        await gesture.moveTo(watchPort + const Offset(0, -20));
        await tester.pump();
        // Second move lands on the start node body.
        await gesture.moveTo(startBody);
        await tester.pump();

        expect(
          find.byKey(EditorDagCanvas.hoverTargetKey('s')),
          findsNothing,
          reason:
              'REQ-UI-029 AC-002: start node must never be shown as a drop target.',
        );

        await gesture.up();
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'REQ-UI-029 AC-002: dropping edge on a start node does not fire onLinkRequested',
      (tester) async {
        const nodes = [
          EditorNode(id: 's', type: DagNodeKind.start),
          EditorNode(id: 'w', type: DagNodeKind.watch),
          EditorNode(id: 'wf', type: DagNodeKind.agent),
        ];
        const edges = [
          EditorEdge(source: 's', target: 'w'),
          EditorEdge(source: 'w', target: 'wf'),
        ];
        var calls = 0;
        await tester.pumpWidget(
          _buildCanvas(
            nodes: nodes,
            edges: edges,
            onLinkRequested: (_, _) => calls++,
          ),
        );

        final watchPort = tester.getCenter(
          find.byKey(EditorDagCanvas.outPortKey('w')),
        );
        final startBody = tester.getCenter(
          find.byKey(EditorDagCanvas.nodeKey('s')),
        );

        final gesture = await tester.startGesture(watchPort);
        await gesture.moveTo(watchPort + const Offset(0, -20));
        await tester.pump();
        await gesture.moveTo(startBody);
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();

        expect(
          calls,
          0,
          reason:
              'REQ-UI-029 AC-002: dropping on a start node must not fire onLinkRequested.',
        );
      },
    );
  });

  // REQ-UI-021: primary tap on empty canvas deselects the active node.
  group('EditorDagCanvas tap-to-deselect (REQ-UI-021)', () {
    // Picks the vertical gap between the first two nodes — guaranteed empty
    // canvas space that lies inside the topological bounding box.
    Offset emptyCanvasPoint(WidgetTester tester) {
      final first = tester.getRect(
        find.byKey(EditorDagCanvas.nodeKey('n-start')),
      );
      final second = tester.getRect(
        find.byKey(EditorDagCanvas.nodeKey('n-watch')),
      );
      return Offset(first.center.dx, (first.bottom + second.top) / 2);
    }

    testWidgets('AC-001: primary tap on empty canvas fires onTapEmptyCanvas', (
      tester,
    ) async {
      var calls = 0;
      await tester.pumpWidget(_buildCanvas(onTapEmptyCanvas: () => calls++));

      await tester.tapAt(emptyCanvasPoint(tester));
      await tester.pump();

      expect(calls, 1);
    });

    testWidgets(
      'AC-002: primary tap on a node fires onNodeTap, not onTapEmptyCanvas',
      (tester) async {
        var emptyCalls = 0;
        String? tappedId;
        await tester.pumpWidget(
          _buildCanvas(
            onNodeTap: (id) => tappedId = id,
            onTapEmptyCanvas: () => emptyCalls++,
          ),
        );

        await tester.tap(find.byKey(EditorDagCanvas.nodeKey('n-workflow')));
        await tester.pump();

        expect(tappedId, 'n-workflow');
        expect(
          emptyCalls,
          0,
          reason:
              'A tap claimed by a per-node detector must not also deselect.',
        );
      },
    );

    testWidgets('AC-001: tap in viewport empty space outside the topological '
        'bounding box still fires onTapEmptyCanvas', (tester) async {
      var calls = 0;
      await tester.pumpWidget(_buildCanvas(onTapEmptyCanvas: () => calls++));

      // Same logic as the right-click bounding-box regression test: tap
      // well to the right of the natural canvas width but inside the
      // 800x600 default test viewport.
      await tester.tapAt(const Offset(500, 100));
      await tester.pump();

      expect(calls, 1);
    });

    testWidgets('AC-001: no callback fires when onTapEmptyCanvas is null '
        '(no GestureDetector regression)', (tester) async {
      // Building the canvas without onTapEmptyCanvas and tapping empty
      // space must not throw — the GestureDetector simply has a null
      // onTap callback.
      await tester.pumpWidget(_buildCanvas());

      await tester.tapAt(emptyCanvasPoint(tester));
      await tester.pump();

      // No expectation other than the absence of an exception; if the
      // GestureDetector tried to invoke a null callback the test would
      // already have failed.
    });

    // Editor-mode coverage: with onLinkRequested set, the canvas wraps the
    // InteractiveViewer with the editor-mode Listener and disables
    // InteractiveViewer.panEnabled. The InteractiveViewer's scale recognizer
    // still participates in the arena and can starve a plain onTap when the
    // pointer jitters between down and up — the realistic case for a mouse
    // click. These tests exercise that path and guard against regression.
    Future<void> jitteryTapAt(WidgetTester tester, Offset point) async {
      final TestGesture gesture = await tester.startGesture(point);
      await tester.pump();
      await gesture.moveBy(const Offset(2, 1));
      await tester.pump();
      await gesture.moveBy(const Offset(-1, 1));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    testWidgets('AC-001 editor mode: jittery tap on empty canvas fires '
        'onTapEmptyCanvas (regression: InteractiveViewer scale recognizer '
        'must not starve the deselect)', (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        _buildCanvas(
          onTapEmptyCanvas: () => calls++,
          onLinkRequested: (_, _) {},
        ),
      );

      await jitteryTapAt(tester, emptyCanvasPoint(tester));

      expect(
        calls,
        1,
        reason:
            'Empty-canvas tap must deselect in editor mode even when '
            'the click has natural sub-slop pointer jitter.',
      );
    });

    testWidgets(
      'AC-002 editor mode: jittery tap on a node fires onNodeTap, not '
      'onTapEmptyCanvas',
      (tester) async {
        var emptyCalls = 0;
        String? tappedId;
        await tester.pumpWidget(
          _buildCanvas(
            onNodeTap: (id) => tappedId = id,
            onTapEmptyCanvas: () => emptyCalls++,
            onLinkRequested: (_, _) {},
          ),
        );

        await jitteryTapAt(
          tester,
          tester.getCenter(find.byKey(EditorDagCanvas.nodeKey('n-workflow'))),
        );

        expect(tappedId, 'n-workflow');
        expect(
          emptyCalls,
          0,
          reason:
              'A jittery tap claimed by a per-node detector must not '
              'also fire onTapEmptyCanvas.',
        );
      },
    );

    testWidgets('AC-001 editor mode: pan (slop-exceeding drag) does not fire '
        'onTapEmptyCanvas', (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        _buildCanvas(
          onTapEmptyCanvas: () => calls++,
          onLinkRequested: (_, _) {},
        ),
      );

      final TestGesture gesture = await tester.startGesture(
        emptyCanvasPoint(tester),
      );
      await tester.pump();
      await gesture.moveBy(const Offset(50, 50));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(
        calls,
        0,
        reason:
            'A canvas pan (movement above touch slop) must not be '
            'interpreted as a deselect tap.',
      );
    });
  });

  // REQ-UI-023 AC-003: structural sanity for labelled multi-edge rendering.
  // Edge labels and dashed strokes are drawn directly on the [CustomPaint]
  // canvas (not as widgets), so this group asserts the inputs make it to
  // the canvas without exception; rendered visuals are exercised end-to-end
  // by the integration test.
  group('EditorDagCanvas labelled edges', () {
    testWidgets(
      'renders multi-output script topology with labelled and dashed edges',
      (tester) async {
        const nodes = [
          EditorNode(id: 'src', type: DagNodeKind.script),
          EditorNode(id: 'ok', type: DagNodeKind.agent),
          EditorNode(id: 'ko', type: DagNodeKind.agent),
        ];
        const edges = [
          EditorEdge(source: 'src', target: 'ok', outputChannel: 'validated'),
          EditorEdge(
            source: 'src',
            target: 'ko',
            outputChannel: 'failed',
            isDefault: true,
          ),
        ];
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: EditorDagCanvas(nodes: nodes, edges: edges),
            ),
          ),
        );
        // Canvas mounted and all three nodes are positioned without error.
        expect(find.byKey(EditorDagCanvas.canvasKey), findsOneWidget);
        for (final node in nodes) {
          expect(find.byKey(EditorDagCanvas.nodeKey(node.id)), findsOneWidget);
        }
      },
    );

    testWidgets(
      'renders implicit single edge for nodes without outputs (AC-003 regression)',
      (tester) async {
        // Source has no outputs; the edge between it and the target carries
        // a null channel so the canvas falls back to the unlabelled
        // single-edge rendering as today.
        const nodes = [
          EditorNode(id: 'src', type: DagNodeKind.agent),
          EditorNode(id: 'tgt', type: DagNodeKind.agent),
        ];
        const edges = [EditorEdge(source: 'src', target: 'tgt')];
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: EditorDagCanvas(nodes: nodes, edges: edges),
            ),
          ),
        );
        expect(find.byKey(EditorDagCanvas.canvasKey), findsOneWidget);
        // Both nodes rendered; no exception thrown during paint.
        expect(find.byKey(EditorDagCanvas.nodeKey('src')), findsOneWidget);
        expect(find.byKey(EditorDagCanvas.nodeKey('tgt')), findsOneWidget);
      },
    );

    // REQ-UI-023 feedback Bug #2: changing only the edge's [outputChannel]
    // (e.g., the user edits the Outputs section in the property panel) must
    // invalidate the canvas memo so labels and dashed treatment refresh
    // immediately. Before the fix, the memo hash ignored these fields so the
    // canvas kept painting stale state until something else forced a rebuild.
    testWidgets(
      'canvas memo invalidates when edge outputChannel changes (Bug #2)',
      (tester) async {
        const nodes = [
          EditorNode(id: 'src', type: DagNodeKind.script),
          EditorNode(id: 'tgt', type: DagNodeKind.agent),
        ];
        Widget host(List<EditorEdge> edges) => MaterialApp(
          home: Scaffold(
            body: EditorDagCanvas(nodes: nodes, edges: edges),
          ),
        );
        await tester.pumpWidget(
          host(const [
            EditorEdge(source: 'src', target: 'tgt', outputChannel: 'old'),
          ]),
        );
        final firstPaint = tester.widget<CustomPaint>(
          find
              .descendant(
                of: find.byKey(EditorDagCanvas.canvasKey),
                matching: find.byType(CustomPaint),
              )
              .first,
        );
        // Re-pump with a different outputChannel — the canvas must adopt
        // the new painter instance instead of reusing the memoised one.
        await tester.pumpWidget(
          host(const [
            EditorEdge(source: 'src', target: 'tgt', outputChannel: 'new'),
          ]),
        );
        final secondPaint = tester.widget<CustomPaint>(
          find
              .descendant(
                of: find.byKey(EditorDagCanvas.canvasKey),
                matching: find.byType(CustomPaint),
              )
              .first,
        );
        expect(
          identical(firstPaint.painter, secondPaint.painter),
          isFalse,
          reason:
              'Painter must be rebuilt when outputChannel changes; otherwise labels go stale',
        );
      },
    );

    // REQ-UI-023 feedback Bug #2 (companion): the same invariant must hold
    // for the [isDefault] flag — flipping a channel from declared-output to
    // outputs.default (or vice versa) changes the stroke from solid to dashed.
    testWidgets('canvas memo invalidates when edge isDefault flips (Bug #2)', (
      tester,
    ) async {
      const nodes = [
        EditorNode(id: 'src', type: DagNodeKind.script),
        EditorNode(id: 'tgt', type: DagNodeKind.agent),
      ];
      Widget host(List<EditorEdge> edges) => MaterialApp(
        home: Scaffold(
          body: EditorDagCanvas(nodes: nodes, edges: edges),
        ),
      );
      await tester.pumpWidget(
        host(const [
          EditorEdge(source: 'src', target: 'tgt', outputChannel: 'fallback'),
        ]),
      );
      final firstPaint = tester.widget<CustomPaint>(
        find
            .descendant(
              of: find.byKey(EditorDagCanvas.canvasKey),
              matching: find.byType(CustomPaint),
            )
            .first,
      );
      await tester.pumpWidget(
        host(const [
          EditorEdge(
            source: 'src',
            target: 'tgt',
            outputChannel: 'fallback',
            isDefault: true,
          ),
        ]),
      );
      final secondPaint = tester.widget<CustomPaint>(
        find
            .descendant(
              of: find.byKey(EditorDagCanvas.canvasKey),
              matching: find.byType(CustomPaint),
            )
            .first,
      );
      expect(
        identical(firstPaint.painter, secondPaint.painter),
        isFalse,
        reason:
            'Painter must be rebuilt when isDefault flips; otherwise dashed stroke is missing',
      );
    });

    group('gated-icon badge (REQ-UI-042)', () {
      const gatedNodes = [
        EditorNode(
          id: 'n-gated',
          type: DagNodeKind.script,
          when: 'config.enabled',
        ),
        EditorNode(id: 'n-plain', type: DagNodeKind.script),
      ];
      const gatedEdges = [EditorEdge(source: 'n-gated', target: 'n-plain')];

      testWidgets('badge shown only on nodes with a `when` gate', (
        tester,
      ) async {
        await tester.pumpWidget(
          _buildCanvas(nodes: gatedNodes, edges: gatedEdges),
        );

        expect(
          find.byKey(EditorDagCanvas.gatedBadgeKey('n-gated')),
          findsOneWidget,
          reason: 'AC-003: gated node renders a badge',
        );
        expect(
          find.byKey(EditorDagCanvas.gatedBadgeKey('n-plain')),
          findsNothing,
          reason: 'AC-003: ungated node renders no badge',
        );
      });

      testWidgets('gate badge does not collide with the delete affordance', (
        tester,
      ) async {
        // The delete button (top-right) and the gate badge (top-left) must
        // occupy distinct corners so they never overlap.
        await tester.pumpWidget(
          _buildCanvas(
            nodes: gatedNodes,
            edges: gatedEdges,
            onDeleteNode: (_) {},
          ),
        );

        final badge = tester.getTopLeft(
          find.byKey(EditorDagCanvas.gatedBadgeKey('n-gated')),
        );
        final delete = tester.getTopLeft(
          find.byKey(EditorDagCanvas.deleteNodeKey('n-gated')),
        );
        expect(
          badge.dx,
          lessThan(delete.dx),
          reason: 'badge sits left of the delete button',
        );
      });
    });
  });

  // AC-004: dynamic fan-out nodes render a secondary cue distinguishing them
  // from static fan-out without opening the property panel.
  group('dynamic fan-out canvas cue', () {
    testWidgets(
      'cue renders for dynamic:true and is absent for dynamic:false',
      (tester) async {
        await tester.pumpWidget(
          _buildCanvas(
            nodes: const [
              EditorNode(id: 'n-start', type: DagNodeKind.start),
              EditorNode(
                id: 'n-dyn',
                type: DagNodeKind.fanOut,
                isDynamic: true,
              ),
              EditorNode(
                id: 'n-static',
                type: DagNodeKind.fanOut,
                items: ['a', 'b'],
              ),
            ],
            edges: const [
              EditorEdge(source: 'n-start', target: 'n-dyn'),
              EditorEdge(source: 'n-start', target: 'n-static'),
            ],
          ),
        );
        await tester.pump();

        expect(
          find.byKey(EditorDagCanvas.dynamicFanOutBadgeKey('n-dyn')),
          findsOneWidget,
        );
        expect(
          find.byKey(EditorDagCanvas.dynamicFanOutBadgeKey('n-static')),
          findsNothing,
        );
      },
    );

    testWidgets('non-fan-out nodes never carry the cue', (tester) async {
      await tester.pumpWidget(
        _buildCanvas(
          nodes: const [
            EditorNode(id: 'n-start', type: DagNodeKind.start),
            EditorNode(id: 'n-merge', type: DagNodeKind.merge),
          ],
          edges: const [EditorEdge(source: 'n-start', target: 'n-merge')],
        ),
      );
      await tester.pump();

      expect(
        find.byKey(EditorDagCanvas.dynamicFanOutBadgeKey('n-merge')),
        findsNothing,
      );
    });
  });

  // REQ-EXTENSION-026: retry badge cue.
  group('retry canvas cue', () {
    testWidgets('badge renders only on nodes with a retry block',
        (tester) async {
      await tester.pumpWidget(_buildCanvas(
        nodes: const [
          EditorNode(id: 'n-start', type: DagNodeKind.start),
          EditorNode(
            id: 'n-decide',
            type: DagNodeKind.agent,
            retry: {'max_attempts': 2, 'from': 'n-start'},
          ),
          EditorNode(id: 'n-plain', type: DagNodeKind.agent),
        ],
        edges: const [
          EditorEdge(source: 'n-start', target: 'n-decide'),
          EditorEdge(source: 'n-start', target: 'n-plain'),
        ],
      ));
      await tester.pump();

      expect(
        find.byKey(EditorDagCanvas.retryBadgeKey('n-decide')),
        findsOneWidget,
      );
      expect(
        find.byKey(EditorDagCanvas.retryBadgeKey('n-plain')),
        findsNothing,
      );
    });
  });

  group('REQ-UI-084 AC-001: grid and minimap (editor mode)', () {
    testWidgets('dot grid painter renders below the edge painter', (
      tester,
    ) async {
      await tester.pumpWidget(_buildCanvas(onLinkRequested: (_, _) {}));
      await tester.pump();

      expect(find.byKey(EditorDagCanvas.gridPainterKey), findsOneWidget);
    });

    testWidgets('minimap renders with its viewport indicator', (tester) async {
      await tester.pumpWidget(_buildCanvas(onLinkRequested: (_, _) {}));
      await tester.pump();

      expect(find.byKey(EditorDagCanvas.minimapKey), findsOneWidget);
      expect(find.byKey(EditorDagCanvas.minimapViewportKey), findsOneWidget);
    });

    // bug-012: the minimap sits top-right (not bottom-left) so it never
    // shares a corner with the bottom-right zoom controls.
    testWidgets('minimap is positioned top-right of the canvas', (
      tester,
    ) async {
      await tester.pumpWidget(_buildCanvas(onLinkRequested: (_, _) {}));
      await tester.pump();

      final positioned = tester
          .widget<Positioned>(
            find.ancestor(
              of: find.byKey(EditorDagCanvas.minimapKey),
              matching: find.byType(Positioned),
            ),
          );
      expect(positioned.right, 12);
      expect(positioned.top, 12);
      expect(positioned.left, isNull);
      expect(positioned.bottom, isNull);
    });

    testWidgets(
      'grid and minimap are absent in monitor mode (no onLinkRequested)',
      (tester) async {
        await tester.pumpWidget(_buildCanvas());
        await tester.pump();

        expect(find.byKey(EditorDagCanvas.gridPainterKey), findsNothing);
        expect(find.byKey(EditorDagCanvas.minimapKey), findsNothing);
      },
    );
  });
}
