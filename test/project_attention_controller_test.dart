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

const _pipelineA = Pipeline(
  id: 'pipe-a',
  pipelineConfig: 'a.yaml',
  status: 'registered',
);
const _pipelineB = Pipeline(
  id: 'pipe-b',
  pipelineConfig: 'b.yaml',
  status: 'registered',
);

PipelineRun _run(String id, String status) => PipelineRun(
  id: id,
  runNumber: 1,
  branch: 'main',
  status: status,
  startedAt: '2026-01-01T00:00:00Z',
);

void main() {
  late FakeRunningPipelinesApiService api;
  late ProjectAttentionController attention;
  final projectA = _project('proj-a');
  final projectB = _project('proj-b');

  Future<void> start({List<PipelineRun> runsOfB = const []}) async {
    api = FakeRunningPipelinesApiService(
      pipelinesByProject: {
        projectA.id: [_pipelineA],
        projectB.id: [_pipelineB],
      },
      runsByPipeline: {_pipelineB.id: runsOfB},
    );
    attention = ProjectAttentionController(
      runningPipelines: RunningPipelinesController(api: api),
    )..setActiveProject(projectA.id);
    await attention.setProjects([projectA, projectB]);
    await pumpEventQueue();
  }

  tearDown(() => attention.dispose());

  test('counts running runs of a non-active project', () async {
    await start(runsOfB: [_run('run-b1', 'running')]);

    expect(attention.attentionFor(projectB.id).running, 1);
    expect(attention.attentionFor(projectA.id).running, 0);
    expect(attention.otherProjectsNeedAttention, isFalse);
  });

  test('a run that starts later shows up without a project switch', () async {
    await start();

    api.emitRunState(
      const RunStateChange(
        runId: 'run-b2',
        pipelineId: 'pipe-b',
        status: 'running',
        projectId: 'proj-b',
        runNumber: 2,
      ),
    );
    await pumpEventQueue();

    expect(attention.attentionFor(projectB.id).running, 1);
  });

  test(
    'a waiting run moves from running to waiting and flags attention',
    () async {
      await start(runsOfB: [_run('run-b1', 'running')]);

      api.emitNodeRunState(
        const NodeRunStateChange(
          runId: 'run-b1',
          nodeRunId: 'nr-1',
          nodeId: 'gate',
          nodeName: 'Gate',
          status: 'hitl_needed',
        ),
      );
      await pumpEventQueue();

      final counts = attention.attentionFor(projectB.id);
      expect(counts.waiting, 1);
      expect(counts.running, 0);
      expect(attention.otherProjectsNeedAttention, isTrue);
    },
  );

  test('a failed run counts until the project becomes active', () async {
    await start(runsOfB: [_run('run-b1', 'running')]);

    api.emitRunState(
      const RunStateChange(
        runId: 'run-b1',
        pipelineId: 'pipe-b',
        status: 'failed',
        projectId: 'proj-b',
        runNumber: 1,
      ),
    );
    await pumpEventQueue();

    expect(attention.attentionFor(projectB.id).failed, 1);
    expect(attention.otherProjectsNeedAttention, isTrue);

    attention.setActiveProject(projectB.id);

    expect(attention.attentionFor(projectB.id).failed, 0);
    expect(attention.otherProjectsNeedAttention, isFalse);
  });

  test('a failure in the active project is seen and never counted', () async {
    await start();

    api.emitRunState(
      const RunStateChange(
        runId: 'run-a1',
        pipelineId: 'pipe-a',
        status: 'failed',
        projectId: 'proj-a',
        runNumber: 1,
      ),
    );
    await pumpEventQueue();

    expect(attention.attentionFor(projectA.id).failed, 0);
  });

  test('completed and cancelled runs are not failures', () async {
    await start();

    for (final status in ['completed', 'cancelled']) {
      api.emitRunState(
        RunStateChange(
          runId: 'run-$status',
          pipelineId: 'pipe-b',
          status: status,
          projectId: 'proj-b',
          runNumber: 1,
        ),
      );
    }
    await pumpEventQueue();

    expect(attention.attentionFor(projectB.id).failed, 0);
  });

  test(
    'a project switched away from counts failures again',
    () async {
      await start();
      attention.setActiveProject(projectB.id);
      attention.setActiveProject(projectA.id);

      api.emitRunState(
        const RunStateChange(
          runId: 'run-b9',
          pipelineId: 'pipe-b',
          status: 'failed',
          projectId: 'proj-b',
          runNumber: 9,
        ),
      );
      await pumpEventQueue();

      expect(attention.attentionFor(projectB.id).failed, 1);
    },
  );
}
