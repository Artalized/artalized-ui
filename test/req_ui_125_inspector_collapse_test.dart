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
import 'package:flutter_test/flutter_test.dart';

import 'support/req_ui_096_fakes.dart';

// REQ-UI-125 AC-004: the controller's session-only inspector-collapsed state.
// The rendered affordances (collapse control, edge bar) are covered by
// integration_test/req_ui_125_test.dart; this pins the state rules they rely on.

Future<PipelineMonitorController> _readyController() async {
  final controller = PipelineMonitorController(
    service: FakeWaitingMonitorService(),
    projectId: 'proj-1',
    pipelineId: 'pipe-1',
  );
  await controller.initialize();
  return controller;
}

void main() {
  test(
    'starts expanded and collapses and expands with a notification',
    () async {
      final controller = await _readyController();
      addTearDown(controller.dispose);
      var notifications = 0;
      controller.addListener(() => notifications++);

      expect(controller.inspectorCollapsed, isFalse);
      controller.collapseInspector();
      expect(controller.inspectorCollapsed, isTrue);
      controller.collapseInspector();
      expect(notifications, 1, reason: 'collapsing twice notifies once');

      controller.expandInspector();
      expect(controller.inspectorCollapsed, isFalse);
      expect(notifications, 2);
    },
  );

  test('selecting another node keeps the inspector collapsed', () async {
    final controller = await _readyController();
    addTearDown(controller.dispose);
    controller.selectNode('build');
    controller.collapseInspector();

    controller.selectNode('lint');

    expect(controller.selectedNodeId, 'lint');
    expect(controller.inspectorCollapsed, isTrue);
  });

  test('clearing the selection ends the collapsed state', () async {
    final controller = await _readyController();
    addTearDown(controller.dispose);
    controller.selectNode('build');
    controller.collapseInspector();

    controller.clearNodeSelection();
    controller.selectNode('build');

    expect(controller.inspectorCollapsed, isFalse);
  });

  test('an answer request re-expands a collapsed inspector', () async {
    final controller = await _readyController();
    addTearDown(controller.dispose);
    controller.selectNode('build');
    controller.collapseInspector();

    controller.requestAnswer(waitingNodeId);

    expect(controller.selectedNodeId, waitingNodeId);
    expect(controller.inspectorCollapsed, isFalse);
  });
}
