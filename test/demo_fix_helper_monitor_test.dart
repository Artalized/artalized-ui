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
import 'package:artalized_ui/src/demo/demo_editor_errors.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// The offline demo seeds one rejected run of the Editor Fix Helper so its
// monitor is reachable and shows that a pipeline that is not user-invocable
// offers no Run/Restart, only a hint pointing at the editor's error banner.

const _project = Project(
  id: 'demo-project',
  name: 'Demo Project',
  workspacePath: '/tmp/demo',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('the demo lists the helper as not user-invocable with an ended run',
      () async {
    final overview = DemoPipelineOverviewApiService();
    addTearDown(overview.dispose);
    await overview.initialize('demo-project');
    final pipelines = await overview.listPipelines();
    final helper = pipelines.singleWhere((p) => p.id == demoFixHelperPipelineId);
    expect(helper.userInvocable, isFalse);
    final lastRuns = [
      for (final pipeline in pipelines)
        ...(await overview.listTerminalRuns(pipeline)).runs,
    ];
    expect(lastRuns.map((r) => r.pipelineId), contains(demoFixHelperPipelineId));
    await Future<void>.delayed(const Duration(milliseconds: 250));
  });

  testWidgets('the demo fix helper monitor offers no Restart on its ended run',
      (tester) async {
    const helper = Pipeline(
      id: demoFixHelperPipelineId,
      pipelineConfig: demoFixHelperPipelineConfig,
      status: 'registered',
      userInvocable: false,
    );
    final controller = PipelineMonitorController(
      service: DemoPipelineMonitorApiService(),
      projectId: 'demo-project',
      pipelineId: demoFixHelperPipelineId,
    );
    await controller.initialize();
    expect(controller.selectedRun?.status, 'cancelled');
    expect(controller.dag?.nodes.map((n) => n.id), contains('gate'));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MonitorRunControls(
            controller: controller,
            project: _project,
            pipeline: helper,
          ),
        ),
      ),
    );

    expect(find.byKey(MonitorRunControls.restartKey), findsNothing);
    expect(find.byKey(MonitorRunControls.runKey), findsNothing);
    expect(find.byKey(MonitorRunControls.notInvocableHintKey), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });
}
