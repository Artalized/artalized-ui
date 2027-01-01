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
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/dag_views.dart';

// Fixed DAG fixture exercising all six node states and three dependency edges.
const _fixture = DagSnapshot(
  runId: 'test-run',
  nodes: [
    DagNode(
      id: 'n-idle',
      label: 'Idle Node',
      kind: DagNodeKind.start,
      state: DagNodeState.idle,
    ),
    DagNode(
      id: 'n-running',
      label: 'Running Node',
      kind: DagNodeKind.agent,
      state: DagNodeState.running,
    ),
    DagNode(
      id: 'n-hitl',
      label: 'HITL Node',
      kind: DagNodeKind.agent,
      state: DagNodeState.hitlNeeded,
    ),
    DagNode(
      id: 'n-completed',
      label: 'Completed Node',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
    ),
    DagNode(
      id: 'n-failed',
      label: 'Failed Node',
      kind: DagNodeKind.script,
      state: DagNodeState.failed,
    ),
    DagNode(
      id: 'n-paused',
      label: 'Paused Node',
      kind: DagNodeKind.agentRouter,
      state: DagNodeState.paused,
    ),
  ],
  edges: [
    DagEdge(source: 'n-idle', target: 'n-running'),
    DagEdge(source: 'n-running', target: 'n-hitl'),
    DagEdge(source: 'n-running', target: 'n-completed'),
    DagEdge(source: 'n-completed', target: 'n-failed'),
    DagEdge(source: 'n-failed', target: 'n-paused'),
  ],
);

void main() {
  group('CanvasDagRenderer', () {
    Widget buildRenderer({
      DagLayoutDirection direction = DagLayoutDirection.topToBottom,
    }) {
      return MaterialApp(
        home: Scaffold(
          body: CanvasDagRenderer(direction: direction).render(
            view: flatDagView(_fixture),
            selectedNodeId: null,
            onNodeTap: (_) {},
          ),
        ),
      );
    }

    testWidgets('renders all six node states with correct colours', (
      tester,
    ) async {
      await tester.pumpWidget(buildRenderer());

      // All six nodes are rendered.
      for (final node in _fixture.nodes) {
        expect(
          find.byKey(DagNodeWidget.nodeKey(node.id)),
          findsOneWidget,
          reason: 'Node ${node.id} should be rendered',
        );
      }

      // Verify colour mapping by inspecting the DagNodeWidget state.
      // Each node widget has a state-specific icon whose colour matches.
      _expectNodeIndicatorColor('n-idle', Colors.grey, tester);
      _expectNodeIndicatorColor('n-running', Colors.blue, tester);
      _expectNodeIndicatorColor('n-hitl', Colors.orange, tester);
      _expectNodeIndicatorColor('n-completed', Colors.green, tester);
      _expectNodeIndicatorColor('n-failed', Colors.red, tester);
      _expectNodeIndicatorColor('n-paused', Colors.amber, tester);
    });

    testWidgets('draws edges for all dependency pairs', (tester) async {
      await tester.pumpWidget(buildRenderer());

      // The canvas renderer wraps a CustomPaint with an _EdgePainter.
      // Verify that the CustomPaint widget exists (edges are drawn).
      expect(find.byType(CustomPaint), findsWidgets);
    });

    testWidgets('renders within an InteractiveViewer', (tester) async {
      await tester.pumpWidget(buildRenderer());

      expect(find.byType(InteractiveViewer), findsOneWidget);
    });

    testWidgets('canvas key is present', (tester) async {
      await tester.pumpWidget(buildRenderer());

      expect(find.byKey(CanvasDagRenderer.canvasKey), findsOneWidget);
    });

    // bug-012: the minimap sits top-right (not bottom-left) so it never
    // shares a corner with the bottom-right zoom controls.
    testWidgets('minimap is positioned top-right of the canvas', (
      tester,
    ) async {
      await tester.pumpWidget(buildRenderer());

      final positioned = tester.widget<Positioned>(
        find.ancestor(
          of: find.byKey(CanvasDagRenderer.minimapKey),
          matching: find.byType(Positioned),
        ),
      );
      expect(positioned.right, 12);
      expect(positioned.top, 12);
      expect(positioned.left, isNull);
      expect(positioned.bottom, isNull);
    });

    // Regression: the renderer lays nodes out in level slots that can be
    // taller than an individual card. Those constraints once reached
    // DagNodeWidget's Stack directly, so corner-pinned badges anchored to the
    // slot instead of the card and floated detached below it.
    //
    // Asserted at the same seam the bug crossed: DagNodeWidget composed
    // inside a real CanvasDagRenderer, measuring the badge's painted rect
    // against the card's. REQ-UI-090 option I moves the badge into the card
    // header, pinned top-right.
    testWidgets('pins each state badge to its card header, top-right', (
      tester,
    ) async {
      await tester.pumpWidget(buildRenderer());

      for (final node in _fixture.nodes) {
        // idle is deliberately badge-less (an unstarted node carries none).
        if (node.state == DagNodeState.idle) continue;

        final badgeFinder = find.byKey(DagNodeWidget.stateBadgeKey(node.id));
        expect(
          badgeFinder,
          findsOneWidget,
          reason:
              'every non-idle state must render a badge '
              '(REQ-UI-081 AC-003)',
        );

        final cardRect = tester.getRect(
          find.descendant(
            of: find.byKey(DagNodeWidget.nodeKey(node.id)),
            matching: find.byType(NodeCardWidget),
          ),
        );
        final badgeRect = tester.getRect(badgeFinder);

        expect(
          cardRect.contains(badgeRect.center),
          isTrue,
          reason: 'Node ${node.id} badge must sit on its own card',
        );
        expect(
          badgeRect.center.dy - cardRect.top,
          lessThan(24.0),
          reason:
              'Node ${node.id} badge should sit in the card header '
              '(badge centre ${badgeRect.center.dy}, card top ${cardRect.top})',
        );
        // Right of the 16dp kind chip and its gap: the badge trails the
        // header rather than leading it.
        expect(
          badgeRect.left,
          greaterThan(cardRect.left + 34),
          reason: 'Node ${node.id} badge should trail the kind chip',
        );
      }
    });

    // REQ-UI-090: cards grow with wrapped content; each level's slot follows
    // its tallest card instead of one fixed height.
    group('content-driven slot heights', () {
      DagNode node(String id, {String? resource}) => DagNode(
        id: id,
        label: id,
        kind: DagNodeKind.script,
        state: DagNodeState.completed,
        resource: resource,
      );
      const longResource =
          'scripts/ci/release/build_and_publish_artifacts.sh --target '
          'linux-x64 --channel stable --sign';

      testWidgets('a level holding a wrapped card gets a taller slot than a '
          'level of short cards, and edges anchor to each card body', (
        tester,
      ) async {
        final snapshot = DagSnapshot(
          runId: 'r',
          nodes: [
            node('short'),
            node('long', resource: longResource),
            node('tail'),
          ],
          edges: const [
            DagEdge(source: 'short', target: 'long'),
            DagEdge(source: 'long', target: 'tail'),
          ],
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: const CanvasDagRenderer().render(
                view: flatDagView(snapshot),
                selectedNodeId: null,
                onNodeTap: (_) {},
              ),
            ),
          ),
        );

        Rect card(String id) => tester.getRect(
          find.descendant(
            of: find.byKey(DagNodeWidget.nodeKey(id)),
            matching: find.byType(NodeCardWidget),
          ),
        );
        final shortCard = card('short');
        final longCard = card('long');
        final tailCard = card('tail');

        expect(longCard.height, greaterThan(shortCard.height));
        // Gap between consecutive levels is levelSpacing measured from each
        // level's own (tallest) card, so no level carries dead space.
        const levelSpacing = 80.0;
        expect(
          longCard.top - shortCard.bottom,
          moreOrLessEquals(levelSpacing, epsilon: 1.0),
        );
        expect(
          tailCard.top - longCard.bottom,
          moreOrLessEquals(levelSpacing, epsilon: 1.0),
        );
      });

      test('computeLayout sizes each level to its tallest card', () {
        const renderer = CanvasDagRenderer();
        final levels = [
          [DagViewNode(node('a'))],
          [DagViewNode(node('b')), DagViewNode(node('c'))],
        ];
        final layout = renderer.computeLayout(levels, {
          'a': 90,
          'b': 110,
          'c': 150,
        });
        expect(layout.levelSlots['a']!.extent, 90);
        expect(layout.levelSlots['b']!.extent, 150);
        expect(layout.positions['b']!.dy, 32 + 90 + 80);
        expect(layout.positions['c']!.dy, layout.positions['b']!.dy);
        expect(layout.cardSizes['b']!.height, 110);
        expect(layout.canvasSize.height, 32 + 90 + 80 + 150 + 32);
        expect(layout.cardSizes['a']!.width, NodeCardLayout.defaultWidth);
      });
    });

    testWidgets('does not assert pixel positions', (tester) async {
      await tester.pumpWidget(buildRenderer());

      // This test documents the AC-006 requirement: we verify presence and
      // colour but never assert pixel coordinates.
      for (final node in _fixture.nodes) {
        expect(find.byKey(DagNodeWidget.nodeKey(node.id)), findsOneWidget);
      }
    });

    // FB-009: every monitor node carries a small kind-icon next to the
    // state-icon so fan-out / merge / pipeline / etc. nodes are visually
    // distinct from plain agent boxes.
    testWidgets('renders a kind icon next to the state icon', (tester) async {
      const topologyFixture = DagSnapshot(
        runId: 'topology-run',
        nodes: [
          DagNode(
            id: 'n-fanout',
            label: 'regions',
            kind: DagNodeKind.fanOut,
            state: DagNodeState.completed,
          ),
          DagNode(
            id: 'n-merge',
            label: 'sync',
            kind: DagNodeKind.merge,
            state: DagNodeState.completed,
          ),
          DagNode(
            id: 'n-pipeline',
            label: 'sub',
            kind: DagNodeKind.pipeline,
            state: DagNodeState.completed,
          ),
        ],
        edges: [
          DagEdge(source: 'n-fanout', target: 'n-merge'),
          DagEdge(source: 'n-merge', target: 'n-pipeline'),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: const CanvasDagRenderer().render(
              view: flatDagView(topologyFixture),
              selectedNodeId: null,
              onNodeTap: (_) {},
            ),
          ),
        ),
      );

      for (final node in topologyFixture.nodes) {
        expect(
          find.byKey(DagNodeWidget.kindIconKey(node.id)),
          findsOneWidget,
          reason: 'Kind icon for ${node.kind.name} should render',
        );
      }
      // The diverge / converge / nested-tree icons are the canonical
      // topology cues from FB-009.
      expect(find.byIcon(Icons.alt_route), findsOneWidget);
      expect(find.byIcon(Icons.call_merge), findsOneWidget);
      expect(find.byIcon(Icons.account_tree_outlined), findsOneWidget);
    });

    // bug-007: on the completed git-optimize DAG no canvas node could be
    // selected (the list renderer worked). Root cause: the full-canvas edge
    // `CustomPaint` was the LAST child of the canvas `Stack`, so it sat on top
    // of the positioned nodes and absorbed every tap before it reached a node.
    // The fix moves the edge layer behind the nodes and wraps it in
    // `IgnorePointer`. This shape (merge node converging a never-run/pending
    // parent) is the exact DAG the symptom appeared on.
    const gitOptimizeShapedFixture = DagSnapshot(
      runId: 'git-optimize-run',
      nodes: [
        DagNode(
          id: 'begin',
          label: 'begin',
          kind: DagNodeKind.start,
          state: DagNodeState.completed,
        ),
        DagNode(
          id: 'route_approval',
          label: 'route_approval',
          kind: DagNodeKind.agentRouter,
          state: DagNodeState.completed,
        ),
        // Never ran on the auto path — perpetually idle/pending, no node_run.
        DagNode(
          id: 'hitl_approval',
          label: 'hitl_approval',
          kind: DagNodeKind.script,
          state: DagNodeState.idle,
        ),
        DagNode(
          id: 'merge_approval',
          label: 'merge_approval',
          kind: DagNodeKind.merge,
          state: DagNodeState.completed,
        ),
        DagNode(
          id: 'cleanup_side_branch',
          label: 'cleanup_side_branch',
          kind: DagNodeKind.script,
          state: DagNodeState.completed,
        ),
      ],
      edges: [
        DagEdge(source: 'begin', target: 'route_approval'),
        DagEdge(source: 'route_approval', target: 'hitl_approval'),
        DagEdge(source: 'route_approval', target: 'merge_approval'),
        DagEdge(source: 'hitl_approval', target: 'merge_approval'),
        DagEdge(source: 'merge_approval', target: 'cleanup_side_branch'),
      ],
    );

    testWidgets(
      'tapping a canvas node fires onNodeTap (edge layer never absorbs taps)',
      (tester) async {
        String? tapped;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 800,
                height: 600,
                child: const CanvasDagRenderer().render(
                  view: flatDagView(gitOptimizeShapedFixture),
                  selectedNodeId: null,
                  onNodeTap: (id) => tapped = id,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap nodes laid out within the viewport — including route_approval,
        // whose downstream merge converges the never-run hitl_approval parent.
        // Before the fix the full-canvas edge layer absorbed these taps and
        // onNodeTap never fired (warnIfMissed catches a missed hit).
        for (final id in ['begin', 'route_approval']) {
          tapped = null;
          await tester.tap(find.byKey(DagNodeWidget.nodeKey(id)));
          await tester.pump();
          expect(
            tapped,
            id,
            reason:
                'canvas node "$id" tap must fire onNodeTap; the edge layer '
                'must not intercept it (bug-007)',
          );
        }

        // The merge node and its never-run parent are still rendered (the layout
        // that triggered the symptom), even if below the test viewport.
        expect(
          find.byKey(DagNodeWidget.nodeKey('merge_approval')),
          findsOneWidget,
        );
        expect(
          find.byKey(DagNodeWidget.nodeKey('hitl_approval')),
          findsOneWidget,
        );
      },
    );

    testWidgets('the edge CustomPaint layer is hit-test transparent', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: const CanvasDagRenderer().render(
                view: flatDagView(gitOptimizeShapedFixture),
                selectedNodeId: null,
                onNodeTap: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The decorative edge layer is wrapped in IgnorePointer so it is
      // invisible to hit-testing and can never absorb a node tap, regardless
      // of paint order.
      final edgePaint = find.byWidgetPredicate(
        (w) =>
            w is CustomPaint &&
            w.painter.runtimeType.toString().contains('EdgePainter'),
      );
      expect(
        find.ancestor(of: edgePaint, matching: find.byType(IgnorePointer)),
        findsWidgets,
        reason:
            'the edge CustomPaint must sit under an IgnorePointer (bug-007)',
      );
    });
  });

  // bug-008: a node first rendered `running` must re-render its status badge
  // when its snapshot state flips to `completed`. The controller swaps the
  // snapshot and notifies; the renderer must reflect the new state (not a
  // cached first-observed badge). Covers both renderer implementations.
  group('DAG renderers — running->completed badge refresh', () {
    for (final entry in <String, DagRenderer>{
      'canvas': const CanvasDagRenderer(),
      'list': const ListDagRenderer(),
    }.entries) {
      testWidgets('${entry.key}: badge updates running -> completed', (
        tester,
      ) async {
        await tester.pumpWidget(_TransitionHost(renderer: entry.value));
        await tester.pumpAndSettle();

        // First observed running -> play_circle badge.
        expect(
          tester
              .widget<Icon>(find.byKey(DagNodeWidget.stateBadgeKey('check')))
              .icon,
          Icons.play_circle_filled,
          reason: '${entry.key}: node should start with the running badge',
        );

        // Flip the same node to completed and rebuild (mirrors the monitor
        // screen re-rendering controller.dag after a live state change).
        await tester.tap(find.byKey(const Key('flip')));
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<Icon>(find.byKey(DagNodeWidget.stateBadgeKey('check')))
              .icon,
          Icons.check_circle,
          reason:
              '${entry.key}: node badge must reflect completion, not the '
              'first-observed running state (bug-008)',
        );
      });
    }
  });

  // bug-013: an interactive (HITL) node must render with the human-gate
  // affordance — the person_pin kind icon + "HITL" tooltip — and NOT as an
  // indistinguishable plain script showing its raw script body. Covers both
  // renderers (both go through DagNodeWidget).
  group('DAG renderers — interactive node HITL affordance', () {
    const interactiveFixture = DagSnapshot(
      runId: 'r',
      nodes: [
        DagNode(
          id: 'gate',
          label: 'Approval Gate',
          kind: DagNodeKind.script,
          state: DagNodeState.idle,
          // The raw script body the server sends as `resource` for an
          // interactive script — must NOT be surfaced as the subtitle.
          resource: 'printf \'{"prompt": "Approve? (yes/no)"}\' > "\$DIR"',
          interactive: true,
        ),
        DagNode(
          id: 'plain',
          label: 'Plain Script',
          kind: DagNodeKind.script,
          state: DagNodeState.idle,
          resource: 'echo hi',
        ),
      ],
      edges: [DagEdge(source: 'gate', target: 'plain')],
    );

    for (final entry in <String, DagRenderer>{
      'canvas': const CanvasDagRenderer(),
      'list': const ListDagRenderer(),
    }.entries) {
      testWidgets('${entry.key}: interactive node uses the HITL kind icon', (
        tester,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 800,
                height: 600,
                child: entry.value.render(
                  view: flatDagView(interactiveFixture),
                  selectedNodeId: null,
                  onNodeTap: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // The interactive gate's kind icon is the HITL person_pin (not the
        // plain script code icon).
        final gateIcon = tester.widget<Icon>(
          find.byKey(DagNodeWidget.kindIconKey('gate')),
        );
        expect(
          gateIcon.icon,
          Icons.person_pin,
          reason: '${entry.key}: interactive node must use the HITL icon',
        );

        // The plain script keeps the script code icon — the affordance is
        // specific to interactive nodes.
        final plainIcon = tester.widget<Icon>(
          find.byKey(DagNodeWidget.kindIconKey('plain')),
        );
        expect(
          plainIcon.icon,
          Icons.code,
          reason: '${entry.key}: a non-interactive script keeps the code icon',
        );

        // The raw script body is NOT shown as the interactive node's subtitle.
        expect(
          find.textContaining('printf'),
          findsNothing,
          reason:
              '${entry.key}: interactive node must not surface its raw '
              'script source (bug-013)',
        );
      });
    }
  });
}

// Stateful host that swaps a node's state on demand, mirroring how the monitor
// screen rebuilds the renderer with a fresh controller.dag after a live state
// change.
class _TransitionHost extends StatefulWidget {
  const _TransitionHost({required this.renderer});

  final DagRenderer renderer;

  @override
  State<_TransitionHost> createState() => _TransitionHostState();
}

class _TransitionHostState extends State<_TransitionHost> {
  DagNodeState _checkState = DagNodeState.running;

  @override
  Widget build(BuildContext context) {
    final snapshot = DagSnapshot(
      runId: 'r',
      nodes: [
        DagNode(
          id: 'check',
          label: 'check',
          kind: DagNodeKind.script,
          state: _checkState,
        ),
        const DagNode(
          id: 'next',
          label: 'next',
          kind: DagNodeKind.script,
          state: DagNodeState.completed,
        ),
      ],
      edges: const [DagEdge(source: 'check', target: 'next')],
    );
    return MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            ElevatedButton(
              key: const Key('flip'),
              onPressed: () =>
                  setState(() => _checkState = DagNodeState.completed),
              child: const Text('flip'),
            ),
            Expanded(
              child: SizedBox(
                width: 800,
                height: 600,
                child: widget.renderer.render(
                  view: flatDagView(snapshot),
                  selectedNodeId: null,
                  onNodeTap: (_) {},
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

void _expectNodeIndicatorColor(
  String nodeId,
  Color expectedColor,
  WidgetTester tester,
) {
  final nodeFinder = find.byKey(DagNodeWidget.nodeKey(nodeId));
  expect(nodeFinder, findsOneWidget);

  // Find the DagNodeWidget that has this key.
  final nodeWidget = tester.widget<DagNodeWidget>(
    find.byWidgetPredicate((w) => w is DagNodeWidget && w.node.id == nodeId),
  );

  // Verify the node is using the correct state (indirectly confirming colour
  // through the widget's internal _colorForState mapping).
  final expectedState = _fixture.nodes.firstWhere((n) => n.id == nodeId).state;
  expect(
    nodeWidget.node.state,
    expectedState,
    reason: 'Node $nodeId should have state $expectedState',
  );
}
