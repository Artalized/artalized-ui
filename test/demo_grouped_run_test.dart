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

// REQ-UI-131: the offline demo serves a run with groups, a nested group and
// skipped nodes, of a pipeline its editor serves too.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/demo/demo_grouped_run.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/grouped_run_monitor.dart';

void main() {
  test('the demo editor serves the pipeline of the grouped run', () async {
    final overview = DemoPipelineOverviewApiService();
    addTearDown(overview.dispose);
    await overview.initialize('demo-project');
    final pipeline = (await overview.listPipelines()).singleWhere(
      (pipeline) => pipeline.id == demoGroupedPipelineId,
    );

    final yaml = (await DemoPipelineEditorApiService().readPipeline(
      '/tmp/demo-project',
      pipeline.pipelineConfig,
    )).yaml;
    expect(
      {
        for (final node in parsePipelineYaml(yaml).state!.nodes)
          node.name: node.group,
      },
      {for (final node in demoGroupedDag.nodes) node.id: node.group},
    );
  });

  testWidgets('the demo run draws its groups and folds its skipped nodes', (
    tester,
  ) async {
    final service = DemoPipelineMonitorApiService();
    addTearDown(service.dispose);
    await service.initialize('demo-project', demoGroupedPipelineId);
    final run = (await service.listRuns()).first;
    expect(run.id, demoGroupedRunId);
    final (controller, _) = await pumpRunMonitor(
      tester,
      await service.getDag(run.id),
    );

    expect(find.byKey(DagGroupWidget.groupKey('Build')), findsOneWidget);
    expect(find.byKey(DagGroupWidget.groupKey('Publish')), findsOneWidget);
    expect(find.byKey(DagNodeWidget.nodeKey('compile')), findsNothing);
    expect(find.byKey(DagNodeWidget.nodeKey('package')), findsOneWidget);
    expect(
      find.byKey(DagSkippedMarkerWidget.markerKey('announce')),
      findsOneWidget,
    );

    controller.toggleGroup('Publish');
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(DagSkippedMarkerWidget.markerKey('sign')),
        matching: find.textContaining('3'),
      ),
      findsOneWidget,
    );
  });
}
