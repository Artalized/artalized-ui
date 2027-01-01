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
import 'package:shared_preferences/shared_preferences.dart';

// REQ-UI-114 AC-008: the offline demo carries a run of the Agent Watchdog
// reference example caught mid-recovery, so the recovering card is reachable
// without a server.

const _watchdogPipelineId = 'demo-example-agent-watchdog';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('the demo lists the watchdog run among the running runs', () async {
    final overview = DemoPipelineOverviewApiService();
    addTearDown(overview.dispose);
    await overview.initialize('demo-project');
    final pipelines = await overview.listPipelines();
    final running = await overview.listRunningRuns(pipelines);
    expect(running.map((r) => r.pipelineId), contains(_watchdogPipelineId));
    await Future<void>.delayed(const Duration(milliseconds: 250));
  });

  testWidgets('the demo watchdog run shows a recovering node with its marker',
      (tester) async {
    final controller = PipelineMonitorController(
      service: DemoPipelineMonitorApiService(),
      projectId: 'demo-project',
      pipelineId: _watchdogPipelineId,
    );
    await controller.initialize();
    expect(controller.selectedRun?.status, 'running');
    final deploy = controller.dag!.nodes.singleWhere((n) => n.id == 'deploy');
    expect(deploy.state, DagNodeState.recovering);
    expect(deploy.failureReason, isNotEmpty);
    expect(
      deploy.recovery,
      const NodeRecovery(attempt: 1, maxAttempts: 2, binding: 'skill'),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: buildThemeFromTokens(AppTokens.dark, Brightness.dark),
        home: Scaffold(body: Center(child: DagNodeWidget(node: deploy))),
      ),
    );
    expect(
      find.descendant(
        of: find.byKey(DagNodeWidget.watchdogRecoveringMarkerKey('deploy')),
        matching: find.text('attempt 1 of 2'),
      ),
      findsOneWidget,
    );
    expect(find.text('Recovering'), findsOneWidget);
    expect(find.text('Running'), findsNothing);
    await tester.pump(const Duration(seconds: 3));
  });
}
