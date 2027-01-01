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

// Guards the offline demo's REQ-SERVER-028 surface (bug-009): the monitor
// controller only selects a run from the demo service's run list, so the list
// must serve the seeded run — otherwise the DAG, the failed Deploy node, and
// its Incidents block are unreachable in `flutter run -t lib/main_demo.dart`.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('demo monitor lists the seeded run that keys all monitor fixtures',
      () async {
    final service = DemoPipelineMonitorApiService();

    final runs = await service.listRuns();
    expect(runs, isNotEmpty,
        reason: 'an empty run list leaves the offline demo monitor on '
            '"No DAG data available." with every fixture unreachable');

    // The listed run must be the one the DAG fixture (and thereby node
    // outputs, details, incidents, and the streaming feed) is keyed to, and
    // the one the overview's running-run row navigates to.
    final dag = await service.getDag(runs.first.id);
    expect(dag.runId, runs.first.id);

    final overview = DemoPipelineOverviewApiService();
    await overview.initialize('demo-project');
    final overviewRuns =
        await overview.listRunningRuns(await overview.listPipelines());
    final demoPipelineRun = overviewRuns.singleWhere(
      (summary) => summary.pipelineId == 'demo-pipeline',
    );
    expect(demoPipelineRun.run.id, runs.first.id,
        reason: 'entry from the overview running-run row must select the '
            'same seeded run as entry from the pipeline tile');

    service.dispose();
    overview.dispose();
  });

  test('controller reaches the seeded failed node and its incidents end to '
      'end', () async {
    final service = DemoPipelineMonitorApiService();
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'demo-project',
      pipelineId: 'demo-pipeline',
    );

    await controller.initialize();

    expect(controller.loadState, MonitorLoadState.ready);
    expect(controller.selectedRun, isNotNull);
    final dag = controller.dag;
    expect(dag, isNotNull, reason: 'the selected run must render a DAG');

    final failedNode =
        dag!.nodes.firstWhere((node) => node.state == DagNodeState.failed);
    expect(failedNode.id, 'deploy');

    // Selecting the failed node triggers the lazy incidents fetch.
    controller.selectNode(failedNode.id);
    await Future<void>.delayed(Duration.zero);

    final incidents = controller.incidentsForNode(failedNode.id);
    expect(incidents, hasLength(2));
    expect(
      incidents.where((incident) => !incident.resolved).single.occurrenceCount,
      3,
    );

    // The Resolve action flips the open incident in place.
    final open = incidents.firstWhere((incident) => !incident.resolved);
    await controller.resolveIncident(open.id);
    expect(
      controller
          .incidentsForNode(failedNode.id)
          .every((incident) => incident.resolved),
      isTrue,
    );

    controller.dispose();
    service.dispose();
  });
}
