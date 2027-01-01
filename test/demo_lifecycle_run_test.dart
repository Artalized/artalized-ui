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

// REQ-BUG-041: the offline demo serves a lifecycle run whose graph holds every
// kind of edge, the same graph the `runs.dag` fixture carries.

import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/demo/demo_lifecycle_run.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the demo lifecycle run shows its conditional edges and retry loop',
      () async {
    final controller = PipelineMonitorController(
      service: DemoPipelineMonitorApiService(),
      projectId: 'demo-project',
      pipelineId: demoLifecyclePipelineId,
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    expect(controller.selectedRun?.id, demoLifecycleRunId);
    final file = File('integration_test/fixtures/run_edge_kinds_wire.json');
    final reply =
        (jsonDecode(file.readAsStringSync()) as Map)['runs_dag'] as Map;
    final wire = DagSnapshot.fromJson(reply['dag'] as Map<String, dynamic>);
    Set<Object> edgesOf(DagSnapshot dag) => {
      for (final e in dag.edges)
        (e.source, e.target, e.kind, e.when, e.maxAttempts),
    };
    expect(edgesOf(controller.dag!), edgesOf(wire));
    expect(
      {for (final e in controller.dag!.edges) e.kind},
      DagEdgeKind.values.toSet(),
    );
  });
}
