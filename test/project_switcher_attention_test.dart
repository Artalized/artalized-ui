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

import 'package:artalized_ui/src/models/pipeline.dart';
import 'package:artalized_ui/src/models/pipeline_run.dart';
import 'package:artalized_ui/src/models/project.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_api_service.dart'
    show NodeRunStateChange, RunStateChange;
import 'package:artalized_ui/src/running/project_attention_controller.dart';
import 'package:artalized_ui/src/running/running_pipelines_controller.dart';
import 'package:artalized_ui/src/shell/project_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../integration_test/helpers/fake_running_pipelines_api_service.dart';

Project _project(String id) => Project(
  id: id,
  name: 'Project $id',
  workspacePath: '/tmp/$id',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipelineB = Pipeline(
  id: 'pipe-b',
  pipelineConfig: 'b.yaml',
  status: 'registered',
);

const _runB = PipelineRun(
  id: 'run-b',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

void main() {
  final projectA = _project('proj-a');
  final projectB = _project('proj-b');
  late FakeRunningPipelinesApiService api;
  late ProjectAttentionController attention;

  setUp(() async {
    api = FakeRunningPipelinesApiService(
      pipelinesByProject: {
        projectB.id: [_pipelineB],
      },
      runsByPipeline: {
        _pipelineB.id: [_runB],
      },
    );
    attention = ProjectAttentionController(
      runningPipelines: RunningPipelinesController(api: api),
    )..setActiveProject(projectA.id);
    await attention.setProjects([projectA, projectB]);
    await Future<void>.delayed(Duration.zero);
  });

  tearDown(() => attention.dispose());

  Future<void> pumpMenu(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PopupMenuButton<ProjectMenuAction>(
            key: const Key('trigger'),
            itemBuilder: (_) => buildProjectMenuEntries(
              projects: [projectA, projectB],
              currentProjectId: projectA.id,
              itemKey: (id) => Key('item-$id'),
              attention: attention,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('trigger')));
    await tester.pumpAndSettle();
  }

  testWidgets('shows only the non-zero counts of a listed project', (
    tester,
  ) async {
    await pumpMenu(tester);

    expect(find.byKey(ProjectMenu.runningCountKey('proj-b')), findsOneWidget);
    expect(find.byKey(ProjectMenu.waitingCountKey('proj-b')), findsNothing);
    expect(find.byKey(ProjectMenu.failedCountKey('proj-b')), findsNothing);
    expect(find.byKey(ProjectMenu.runningCountKey('proj-a')), findsNothing);
  });

  testWidgets('shows waiting and failed counts after the runs change', (
    tester,
  ) async {
    api.emitNodeRunState(
      const NodeRunStateChange(
        runId: 'run-b',
        nodeRunId: 'nr-1',
        nodeId: 'gate',
        nodeName: 'Gate',
        status: 'hitl_needed',
      ),
    );
    api.emitRunState(
      const RunStateChange(
        runId: 'run-b2',
        pipelineId: 'pipe-b',
        status: 'failed',
        projectId: 'proj-b',
        runNumber: 2,
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));

    await pumpMenu(tester);

    expect(find.byKey(ProjectMenu.waitingCountKey('proj-b')), findsOneWidget);
    expect(find.byKey(ProjectMenu.failedCountKey('proj-b')), findsOneWidget);
    expect(find.byKey(ProjectMenu.runningCountKey('proj-b')), findsNothing);
  });

  testWidgets('shows no counts without an attention controller', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PopupMenuButton<ProjectMenuAction>(
            key: const Key('trigger'),
            itemBuilder: (_) => buildProjectMenuEntries(
              projects: [projectA, projectB],
              currentProjectId: projectA.id,
              itemKey: (id) => Key('item-$id'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('trigger')));
    await tester.pumpAndSettle();

    expect(find.byKey(ProjectMenu.runningCountKey('proj-b')), findsNothing);
  });
}
