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

const _parallelCount = 10;

final _fanOut = DagSnapshot(
  runId: 'r',
  nodes: [
    const DagNode(
      id: 'source',
      label: 'Source',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
    ),
    for (var i = 0; i < _parallelCount; i++)
      DagNode(
        id: 'branch-$i',
        label: 'Branch $i',
        kind: DagNodeKind.script,
        state: DagNodeState.hitlNeeded,
        interactive: true,
      ),
  ],
  edges: [
    for (var i = 0; i < _parallelCount; i++)
      DagEdge(source: 'source', target: 'branch-$i'),
  ],
);

void main() {
  for (final paneWidth in <double>[360, 800, 1200]) {
    testWidgets(
      'parallel nodes wrap instead of overflowing a $paneWidth px pane',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = Size(paneWidth, 4000);
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: const ListDagRenderer().render(
                view: flatDagView(_fanOut),
                selectedNodeId: null,
                onNodeTap: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        for (var i = 0; i < _parallelCount; i++) {
          final rect = tester.getRect(
            find.byKey(DagNodeWidget.nodeKey('branch-$i')),
          );
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(paneWidth));
        }
      },
    );
  }
}
