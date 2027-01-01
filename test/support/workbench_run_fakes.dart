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

import 'dart:async';

import 'package:artalized_ui/src/models/dag_snapshot.dart';
import 'package:artalized_ui/src/models/pipeline.dart';
import 'package:artalized_ui/src/models/pipeline_run.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_api_service.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_controller.dart';
import 'package:artalized_ui/src/running/running_pipelines_api_service.dart';
import 'package:artalized_ui/src/running/running_pipelines_controller.dart';
import 'package:artalized_ui/src/models/project.dart';

/// Shared run-list fixtures for the workbench widget tests (sidebar, Runs
/// tab): fake API services plus a seeded pair of controllers holding two live
/// runs (one waiting for input) and three terminal runs across two pipelines.
Pipeline fixturePipeline(String id) => Pipeline(
  id: id,
  pipelineConfig: '$id.yaml',
  status: 'registered',
  userInvocable: true,
);

PipelineRun fixtureRun(
  String id,
  int runNumber,
  String status,
  String startedAt,
) => PipelineRun(
  id: id,
  runNumber: runNumber,
  branch: 'main',
  status: status,
  startedAt: startedAt,
  endedAt: status == 'running' ? null : startedAt,
);

class SeededRunControllers {
  SeededRunControllers(this.running, this.overview, this.runningApi);

  final RunningPipelinesController running;
  final PipelineOverviewController overview;
  final FakeRunningApi runningApi;
}

/// Live: run-hitl (alpha #1, waiting on node Approval), run-plain (beta #2).
/// Terminal: run-done (alpha #3 completed), run-bad (beta #4 failed),
/// run-stop (alpha #5 cancelled). Start times ascend with the run numbers.
Future<SeededRunControllers> seedRunControllers(
  Project project,
  Future<void> Function() settle,
) async {
  final runningApi = FakeRunningApi(
    pipelinesByProject: {
      project.id: [fixturePipeline('alpha'), fixturePipeline('beta')],
    },
    runsByPipeline: {
      'alpha': [fixtureRun('run-hitl', 1, 'running', '2026-01-01T00:01:00Z')],
      'beta': [fixtureRun('run-plain', 2, 'running', '2026-01-01T00:02:00Z')],
    },
  );
  final running = RunningPipelinesController(api: runningApi);
  await running.setProjects([project]);
  await settle();
  runningApi.emitNodeRunState(
    const NodeRunStateChange(
      runId: 'run-hitl',
      nodeRunId: 'node-run-1',
      nodeId: 'node-1',
      nodeName: 'Approval',
      status: 'hitl_needed',
    ),
  );
  await settle();
  final overview = PipelineOverviewController(
    projectId: project.id,
    api: FakeOverviewApi(
      pipelines: [fixturePipeline('alpha'), fixturePipeline('beta')],
      terminal: [
        RunningRunSummary(
          pipelineId: 'alpha',
          run: fixtureRun('run-done', 3, 'completed', '2026-01-01T00:03:00Z'),
        ),
        RunningRunSummary(
          pipelineId: 'beta',
          run: fixtureRun('run-bad', 4, 'failed', '2026-01-01T00:04:00Z'),
        ),
        RunningRunSummary(
          pipelineId: 'alpha',
          run: fixtureRun('run-stop', 5, 'cancelled', '2026-01-01T00:05:00Z'),
        ),
      ],
    ),
  );
  await overview.initialize();
  return SeededRunControllers(running, overview, runningApi);
}

class FakeRunningApi implements RunningPipelinesApiService {
  FakeRunningApi({
    Map<String, List<Pipeline>>? pipelinesByProject,
    Map<String, List<PipelineRun>>? runsByPipeline,
  }) : pipelinesByProject = pipelinesByProject ?? const {},
       runsByPipeline = runsByPipeline ?? const {};

  final Map<String, List<Pipeline>> pipelinesByProject;
  final Map<String, List<PipelineRun>> runsByPipeline;

  final _runStateController = StreamController<RunStateChange>.broadcast();
  final _nodeStateController = StreamController<NodeRunStateChange>.broadcast();

  void emitRunState(RunStateChange event) => _runStateController.add(event);

  void emitNodeRunState(NodeRunStateChange event) =>
      _nodeStateController.add(event);

  /// When set, [initialize] throws it, as a real service does when the
  /// server cannot be reached.
  Object? initializeError;

  @override
  Future<void> initialize() async {
    final error = initializeError;
    if (error != null) throw error;
  }

  @override
  Future<void> subscribeProject(String projectId) async {}

  @override
  Future<void> unsubscribeProject(String projectId) async {}

  @override
  Future<List<Pipeline>> listPipelines(String projectId) async =>
      List.of(pipelinesByProject[projectId] ?? const []);

  @override
  Future<List<PipelineRun>> listRunsForPipeline(
    String projectId,
    String pipelineId,
  ) async => List.of(runsByPipeline[pipelineId] ?? const []);

  @override
  Future<List<ProjectRun>> listRunsForProject(
    String projectId, {
    required List<String> statuses,
  }) async => throw ProjectRunListingUnsupported();

  @override
  Future<DagSnapshot> getDag(String runId, String projectId) async =>
      throw UnimplementedError('not exercised by this test');

  @override
  Future<void> subscribeRun(String runId) async {}

  @override
  Future<void> unsubscribeRun(String runId) async {}

  @override
  Stream<RunStateChange> get runStateChanges => _runStateController.stream;

  @override
  Stream<NodeRunStateChange> get nodeRunStateChanges =>
      _nodeStateController.stream;

  @override
  void dispose() {
    _runStateController.close();
    _nodeStateController.close();
  }
}

class FakeOverviewApi implements PipelineOverviewApiService {
  FakeOverviewApi({this.pipelines = const [], this.terminal = const []});

  final List<Pipeline> pipelines;
  final List<RunningRunSummary> terminal;

  final _runStateController = StreamController<RunStateChange>.broadcast();
  final _nodeStateController = StreamController<NodeRunStateChange>.broadcast();

  void emitRunState(RunStateChange event) => _runStateController.add(event);

  @override
  Future<void> initialize(String projectId) async {}

  @override
  Future<List<Pipeline>> listPipelines() async => pipelines;

  @override
  Future<List<RunningRunSummary>> listRunningRuns(List<Pipeline> _) async =>
      const [];

  @override
  Future<TerminalRunsPage> listTerminalRuns(
    Pipeline pipeline, {
    int page = 0,
  }) async => TerminalRunsPage([
    for (final summary in terminal)
      if (summary.pipelineId == pipeline.id) summary,
  ]);

  @override
  Future<void> subscribeRun(String runId) async {}

  @override
  Future<void> unsubscribeRun(String runId) async {}

  @override
  Stream<RunStateChange> get runStateChanges => _runStateController.stream;

  @override
  Stream<NodeRunStateChange> get nodeRunStateChanges =>
      _nodeStateController.stream;

  @override
  void dispose() {
    _runStateController.close();
    _nodeStateController.close();
  }
}
