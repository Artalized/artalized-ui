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

// REQ-BUG-021 AC-005: the offline demo serves a fan-out run whose interior
// nodes carry per-item executions, and the monitor controller opens one item's
// execution from the demo's own outputs and timing.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/demo/demo_fan_out_run.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the demo fan-out run carries per-item executions on its interior nodes',
      () async {
    final controller = PipelineMonitorController(
      service: DemoPipelineMonitorApiService(),
      projectId: 'demo-project',
      pipelineId: demoFanOutPipelineId,
    );
    await controller.initialize();

    expect(controller.selectedRun?.id, demoFanOutRunId);
    final nodes = {for (final n in controller.dag!.nodes) n.id: n};
    expect(nodes['draft']!.itemRuns, hasLength(3));
    expect(nodes['draft']!.state, DagNodeState.completed);
    // `fix` ran for one item and was skipped for two: it reads completed.
    expect(nodes['fix']!.state, DagNodeState.completed);
    expect(
      nodes['fix']!.itemRuns.map((r) => r.state),
      [DagNodeState.skipped, DagNodeState.completed, DagNodeState.skipped],
    );

    final refused = nodes['check']!.itemRuns[1];
    expect(refused.itemKey, 'by_language/1');
    expect(controller.nodeOutputs[refused.nodeId], isA<ScriptNodeOutput>());
    expect(controller.nodeRunDetails[refused.nodeId]?.startedAt, isNotNull);
    controller.dispose();
  });
}
