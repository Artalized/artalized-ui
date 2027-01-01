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

// REQ-UI-096 AC2/AC3: an answer request centres the waiting node in the
// canvas viewport. The fixture is wide enough that the far-right node starts
// outside a 600 px viewport, so "centred" cannot pass by accident.

const _wideDag = DagSnapshot(
  runId: 'run-1',
  nodes: [
    DagNode(id: 'root', label: 'Root', kind: DagNodeKind.start, state: DagNodeState.completed),
    DagNode(id: 'a', label: 'A', kind: DagNodeKind.agent, state: DagNodeState.completed),
    DagNode(id: 'b', label: 'B', kind: DagNodeKind.agent, state: DagNodeState.completed),
    DagNode(id: 'c', label: 'C', kind: DagNodeKind.agent, state: DagNodeState.completed),
    DagNode(id: 'd', label: 'D', kind: DagNodeKind.agent, state: DagNodeState.completed),
    DagNode(id: 'wait', label: 'Waiting gate', kind: DagNodeKind.hitl, state: DagNodeState.hitlNeeded),
  ],
  edges: [
    DagEdge(source: 'root', target: 'a'),
    DagEdge(source: 'root', target: 'b'),
    DagEdge(source: 'root', target: 'c'),
    DagEdge(source: 'root', target: 'd'),
    DagEdge(source: 'root', target: 'wait'),
  ],
);

Widget _host({DagCenterRequest? request}) => MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 600,
            height: 400,
            child: const CanvasDagRenderer().render(
              view: flatDagView(_wideDag),
              selectedNodeId: 'wait',
              onNodeTap: (_) {},
              centerRequest: request,
            ),
          ),
        ),
      ),
    );

void main() {
  testWidgets('a centre request brings the requested node to the viewport '
      'centre', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_host());
    await tester.pumpAndSettle();

    final viewport = tester.getRect(find.byKey(CanvasDagRenderer.canvasKey).first);
    expect(viewport, isNotNull);
    final viewportCenter = tester.getCenter(find.byType(InteractiveViewer));

    final before = tester.getCenter(find.byKey(DagNodeWidget.nodeKey('wait')));
    expect((before - viewportCenter).distance, greaterThan(100),
        reason: 'fixture must start with the node away from the centre');

    await tester.pumpWidget(
      _host(request: const DagCenterRequest(nodeId: 'wait', sequence: 1)),
    );
    await tester.pumpAndSettle();

    final after = tester.getCenter(find.byKey(DagNodeWidget.nodeKey('wait')));
    expect((after - viewportCenter).distance, lessThan(2.0));
  });

  testWidgets('the same request is applied once; a new sequence re-centres '
      'after the user pans away', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _host(request: const DagCenterRequest(nodeId: 'wait', sequence: 1)),
    );
    await tester.pumpAndSettle();
    final viewportCenter = tester.getCenter(find.byType(InteractiveViewer));

    // REQ-UI-126: the far-right node is centred past the pan margin, so the
    // pan bound only lets the user drag back inside (rightwards).
    await tester.drag(find.byType(InteractiveViewer), const Offset(150, 0));
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      _host(request: const DagCenterRequest(nodeId: 'wait', sequence: 1)),
    );
    await tester.pumpAndSettle();
    final panned = tester.getCenter(find.byKey(DagNodeWidget.nodeKey('wait')));
    expect((panned - viewportCenter).distance, greaterThan(50),
        reason: 'an already-applied request must not fight the user pan');

    await tester.pumpWidget(
      _host(request: const DagCenterRequest(nodeId: 'wait', sequence: 2)),
    );
    await tester.pumpAndSettle();
    final recentred = tester.getCenter(find.byKey(DagNodeWidget.nodeKey('wait')));
    expect((recentred - viewportCenter).distance, lessThan(2.0));
  });

  test('centerNodeTransform maps the node centre onto the viewport centre', () {
    final matrix = centerNodeTransform(
      nodeCenter: const Offset(900, 300),
      viewportSize: const Size(600, 400),
      scale: 0.5,
    );
    final mapped = MatrixUtils.transformPoint(matrix, const Offset(900, 300));
    expect(mapped.dx, closeTo(300, 0.001));
    expect(mapped.dy, closeTo(200, 0.001));
  });
}
