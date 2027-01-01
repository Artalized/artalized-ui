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

// REQ-UI-128 AC-004: a run monitor page is named by its run identity label
// so two runs of one pipeline are told apart, falling back to the short run
// id while no live source knows the run's number.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/shell/workbench_page_title.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../integration_test/helpers/fake_running_pipelines_api_service.dart';

const _project = Project(
  id: 'proj-title',
  name: 'Title Project',
  workspacePath: '/tmp/title-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'pipe-title',
  pipelineConfig: '.artalized/pipelines/recipe-check.yaml',
  status: 'registered',
);

const _runSix = PipelineRun(
  id: 'run-title-000006',
  runNumber: 6,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

const _runSeven = PipelineRun(
  id: 'run-title-000007',
  runNumber: 7,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:01:00Z',
);

Future<String> _labelOf(
  WidgetTester tester,
  String runId, {
  RunningPipelinesController? runningPipelines,
}) async {
  late String label;
  final probe = Builder(
    builder: (context) {
      label = resolveRunLabel(context, runId);
      return const SizedBox.shrink();
    },
  );
  await tester.pumpWidget(
    runningPipelines == null
        ? probe
        : ChangeNotifierProvider<RunningPipelinesController>.value(
            value: runningPipelines,
            child: probe,
          ),
  );
  return label;
}

void main() {
  testWidgets('two runs of one pipeline get distinct labels from their number', (
    tester,
  ) async {
    final running = RunningPipelinesController(
      api: FakeRunningPipelinesApiService(
        pipelinesByProject: {
          _project.id: [_pipeline],
        },
        runsByPipeline: {
          _pipeline.id: [_runSix, _runSeven],
        },
      ),
    );
    addTearDown(running.dispose);
    await running.initialize();
    await running.setProjects(const [_project]);

    expect(
      await _labelOf(tester, _runSix.id, runningPipelines: running),
      '#6',
    );
    expect(
      await _labelOf(tester, _runSeven.id, runningPipelines: running),
      '#7',
    );
  });

  testWidgets('a run whose number is unknown shows its short run id', (
    tester,
  ) async {
    expect(await _labelOf(tester, 'run-launched-abcdef12345'), 'def12345');
  });
}
