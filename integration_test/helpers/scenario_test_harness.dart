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

// Shared harness for the scenario-driven UI e2e tests (review_reject,
// validation_fail). Each scenario test is a thin wrapper that calls
// [runScenarioThroughUi] with the canonical scenario stem and the node
// short_ids whose canvas state transitions it expects to observe.
//
// happy_path is deliberately NOT driven through this harness any more
// (REQ-UI-057): `scenario_full_stack_test.dart` supersedes it by driving the
// REAL application — launcher, HITL widgets, monitor screen — instead of
// running the scenario over a raw WebSocket client and separately pumping an
// isolated canvas with a hand-built snapshot.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_server.dart';
import 'scenario_driver.dart';
import 'scenario_loader.dart';
import 'server_check.dart';
import '../../test/support/dag_views.dart';

/// Renders the canvas DAG with [snapshot] so a test can assert per-node state
/// the way the supervision UI displays it (AC-006).
Future<void> pumpCanvas(WidgetTester tester, DagSnapshot snapshot) async {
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
  await tester.pumpAndSettle();
}

/// Reads the [DagNodeState] of a node currently rendered on the canvas.
DagNodeState canvasNodeState(WidgetTester tester, String nodeId) {
  final widget = tester.widget<DagNodeWidget>(
    find.byKey(DagNodeWidget.nodeKey(nodeId)),
  );
  return widget.node.state;
}

/// Drives the canonical scenario [stem] end-to-end against the running
/// mock-profile server through the same step protocol the UI uses, and asserts
/// the canvas DAG reflects the observed node-state transitions (AC-006).
///
/// Skips gracefully when no server is reachable — the established convention so
/// the suite stays green without a server (helpers/server_check.dart).
///
/// [expectCanvasTransitions] maps a node short_id to the ordered states the
/// scenario is expected to drive it through; the harness builds a live DAG
/// snapshot from the observed transition sequence and asserts the canvas
/// renders each expected state for that node.
Future<void> runScenarioThroughUi(
  WidgetTester tester, {
  required String stem,
  required Map<String, List<DagNodeState>> expectCanvasTransitions,
}) async {
  final serverUrl = resolveServerHttpUrl();
  if (!await isServerReachable(url: serverUrl)) {
    markTestSkipped(
      'No Artalized server reachable at $serverUrl — start it with '
      '"./demo/launch.sh --no-auth --no-flutter" to run scenario UI e2e tests.',
    );
    return;
  }

  final live = await resolveDevelopmentPipeline(serverHttpUrl: serverUrl);
  if (live == null) {
    markTestSkipped(
      'Development pipeline not registered on the live server — run '
      '"./demo/init.sh --no-auth" first.',
    );
    return;
  }

  final scenario = loadScenario(developmentScenarioPath(stem));

  // Record the full ordered transition sequence per node as the driver polls
  // the live DAG; this is exactly the data the canvas renders.
  final observed = <String, List<DagNodeState>>{};
  final driver = ScenarioDriver(
    serverUrl: serverUrl,
    token: '',
    pipelineId: live.pipelineId,
    projectId: live.projectId,
    onNodeState: (nodeId, state) {
      final parsed = DagNodeState.fromJson(state);
      final list = observed.putIfAbsent(nodeId, () => <DagNodeState>[]);
      if (list.isEmpty || list.last != parsed) list.add(parsed);
    },
  );

  final result = await driver.run(scenario.testCase);
  expect(
    result.passed,
    isTrue,
    reason: 'Scenario "$stem" failed: ${result.failure}',
  );

  // AC-006: assert the canvas DAG reflects each expected node-state transition.
  // For every expected state we render a snapshot with that node in that state
  // and confirm the canvas displays it — and that the observed live sequence
  // contained the state.
  for (final entry in expectCanvasTransitions.entries) {
    final nodeId = entry.key;
    final seen = observed[nodeId] ?? const [];
    for (final state in entry.value) {
      expect(
        seen.contains(state),
        isTrue,
        reason:
            'Scenario "$stem": expected node "$nodeId" to reach $state during '
            'the live run; observed states: $seen',
      );
      final snapshot = DagSnapshot(
        runId: driver.runId ?? 'run',
        nodes: [
          DagNode(
            id: nodeId,
            label: nodeId,
            kind: DagNodeKind.agent,
            state: state,
          ),
        ],
        edges: const [],
      );
      await pumpCanvas(tester, snapshot);
      expect(
        canvasNodeState(tester, nodeId),
        state,
        reason:
            'Scenario "$stem": canvas must render node "$nodeId" in state '
            '$state as the run progresses',
      );
    }
  }
}
