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
// REQ-UI-131: a run opened in the monitor, as the group and folding tests pump
// it.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'req_ui_096_fakes.dart';

DagNode groupedNode(String id, DagNodeState state, {String? group}) => DagNode(
  id: id,
  label: id,
  kind: DagNodeKind.script,
  state: state,
  group: group,
);

/// "setup" is done, "delivery" holds "checks", in which `review` waits, and
/// two connected nodes were skipped.
final groupedRun = DagSnapshot(
  runId: 'run-1',
  nodes: [
    groupedNode('install', DagNodeState.completed, group: 'setup'),
    groupedNode('configure', DagNodeState.completed, group: 'setup'),
    groupedNode('probe', DagNodeState.skipped),
    groupedNode('repair', DagNodeState.skipped),
    groupedNode('build', DagNodeState.completed, group: 'delivery'),
    groupedNode('review', DagNodeState.hitlNeeded, group: 'checks'),
  ],
  edges: const [
    DagEdge(source: 'install', target: 'configure'),
    DagEdge(source: 'configure', target: 'probe'),
    DagEdge(source: 'probe', target: 'repair'),
    DagEdge(source: 'repair', target: 'build'),
    DagEdge(source: 'configure', target: 'build'),
    DagEdge(source: 'build', target: 'review'),
  ],
  groups: const {'setup': null, 'delivery': null, 'checks': 'delivery'},
);

/// Opens a monitor on [dag] in a [size] window. A second call in one test
/// replaces the monitor, as opening it again in the same app does.
Future<(PipelineMonitorController, FakeWaitingMonitorService)> pumpRunMonitor(
  WidgetTester tester,
  DagSnapshot dag, {
  FeatureFlags? flags,
  String? initialNodeId,
  String runStatus = 'running',
  Size size = const Size(1600, 1400),
}) async {
  await setSurface(tester, size);
  final service = FakeWaitingMonitorService(
    dag: dag,
    runs: [fixtureRun(status: runStatus)],
  );
  final controller = PipelineMonitorController(
    service: service,
    projectId: 'p',
    pipelineId: 'grouped',
    initialNodeId: initialNodeId,
  );
  addTearDown(controller.dispose);
  await controller.initialize();
  await tester.pumpWidget(
    KeyedSubtree(
      key: ObjectKey(controller),
      child: cockpitHost(controller, service, flags: flags),
    ),
  );
  await tester.pumpAndSettle();
  return (controller, service);
}
