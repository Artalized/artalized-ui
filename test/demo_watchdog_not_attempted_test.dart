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

// REQ-UI-115 AC-006: the offline demo carries one node per not-attempted
// reason the demo pipelines can produce -- an environmental class and a run
// budget cap reached before the first attempt -- so the run monitor's marker
// is reachable without a live server.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the demo run has an environmental-class node and a budget-cap node, '
      'each with its not-attempted reason', () async {
    final service = DemoPipelineMonitorApiService();
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'demo-project',
      pipelineId: 'demo-pipeline',
    );
    await controller.initialize();

    final failedIds = {
      for (final node in controller.dag!.nodes)
        if (node.state == DagNodeState.failed) node.id,
    };
    expect(failedIds, containsAll(['push_release', 'publish_docs']));

    for (final (nodeId, reason) in [
      ('push_release', WatchdogNotAttempted.reasonEnvironmentalClass),
      ('publish_docs', WatchdogNotAttempted.reasonBudgetCap),
    ]) {
      controller.selectNode(nodeId);
      await Future<void>.delayed(Duration.zero);

      final incident = controller.incidentsForNode(nodeId).single;
      expect(incident.watchdogNotAttempted?.reason, reason, reason: nodeId);
      expect(incident.attempts, 0, reason: nodeId);
      expect(incident.attemptedRecoveryNote, isNull, reason: nodeId);
    }

    controller.dispose();
    service.dispose();
  });
}
