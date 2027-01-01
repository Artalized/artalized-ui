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

// REQ-PIPELINE-123 AC-009: the offline demo lists the patch-integration
// reference pipeline and serves a completed run whose recovered node links to
// its integration run, so the link is reachable without a server.

const _integrationPipelineId = 'demo-example-watchdog-integration';
const _integratePipelineId = 'demo-example-watchdog-integrate';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('the demo lists the integration pipeline and its helper pipeline', () async {
    final overview = DemoPipelineOverviewApiService();
    addTearDown(overview.dispose);
    await overview.initialize('demo-project');
    final pipelines = await overview.listPipelines();

    expect(
      pipelines.map((pipeline) => pipeline.id),
      containsAll(<String>[_integrationPipelineId, _integratePipelineId]),
    );
    final integration = pipelines.singleWhere(
      (pipeline) => pipeline.id == _integrationPipelineId,
    );
    expect(integration.pack, 'artalized/reference');
    expect(
      integration.pipelineConfig,
      'reference:pipelines/example-watchdog-integration.yaml',
    );
    await Future<void>.delayed(const Duration(milliseconds: 250));
  });

  test('the overview history makes both runs reachable from the table', () async {
    final overview = DemoPipelineOverviewApiService();
    addTearDown(overview.dispose);
    await overview.initialize('demo-project');
    final pipelines = await overview.listPipelines();
    final recent = [
      for (final pipeline in pipelines)
        ...(await overview.listTerminalRuns(pipeline)).runs,
    ];

    final runsByPipeline = {
      for (final summary in recent) summary.pipelineId: summary.run,
    };
    expect(runsByPipeline[_integrationPipelineId]?.status, 'completed');
    expect(runsByPipeline[_integratePipelineId]?.status, 'completed');
    await Future<void>.delayed(const Duration(milliseconds: 250));
  });

  testWidgets('the detail card of the recovered node shows the link', (
    tester,
  ) async {
    final controller = PipelineMonitorController(
      service: DemoPipelineMonitorApiService(),
      projectId: 'demo-project',
      pipelineId: _integrationPipelineId,
    );
    await controller.initialize();
    expect(controller.selectedRun?.status, 'completed');
    final deploy = controller.dag!.nodes.singleWhere((n) => n.id == 'deploy');
    final output = controller.nodeOutputs['deploy'];
    expect(output?.recoveredByWatchdog, isTrue);
    expect(output?.integration?.status, NodeIntegration.started);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildThemeFromTokens(AppTokens.dark, Brightness.dark),
        home: Scaffold(
          body: Builder(
            builder: (context) => SingleChildScrollView(
              child: MonitorDetailSections.buildCompletionHeader(
                context,
                deploy,
                output,
                outputFollows: true,
              ),
            ),
          ),
        ),
      ),
    );
    expect(
      find.byKey(PipelineMonitorScreen.integrationLinkKey),
      findsOneWidget,
    );
    expect(find.textContaining('Patch integration: run demo-run'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  test('the integration run the link names is served by the demo', () async {
    final service = DemoPipelineMonitorApiService();
    await service.initialize('demo-project', _integratePipelineId);
    final runs = await service.listRuns();

    expect(runs.map((run) => run.id), contains('demo-run-wdint002'));
    final dag = await service.getDag('demo-run-wdint002');
    expect(dag.nodes.map((node) => node.id), ['begin', 'integrate']);
  });
}
