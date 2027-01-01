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

// REQ-UI-093 task-02: `RunningPipelinesController`'s completed-of-total node
// progress tracking. See that task's Rationale for why the DAG (not
// `runs.list`/broadcasts) is the sole source of a run's total node count,
// and why completion is counted by DAG short id rather than `nodeRunId`.

import 'dart:async';

import 'package:artalized_ui/src/models/dag_snapshot.dart';
import 'package:artalized_ui/src/models/pipeline.dart';
import 'package:artalized_ui/src/models/pipeline_run.dart';
import 'package:artalized_ui/src/models/project.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_api_service.dart'
    show NodeRunStateChange, RunStateChange;
import 'package:artalized_ui/src/running/running_pipelines_api_service.dart';
import 'package:artalized_ui/src/running/running_pipelines_controller.dart';
import 'package:flutter_test/flutter_test.dart';

const _project = Project(
  id: 'proj-progress',
  name: 'Progress Project',
  workspacePath: '/tmp/progress-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'pipe-progress',
  pipelineConfig: '.artalized/pipelines/progress.yaml',
  status: 'registered',
);

const _run = PipelineRun(
  id: 'run-progress-1',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

/// Runs a handful of microtask flushes -- long enough for the controller's
/// fire-and-forget seed chain (listPipelines -> listRunsForPipeline ->
/// subscribeRun -> getDag) to fully drain.
Future<void> _flush() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

class _FakeApi implements RunningPipelinesApiService {
  _FakeApi({
    Map<String, List<Pipeline>> pipelinesByProject = const {},
    Map<String, List<PipelineRun>> runsByPipeline = const {},
    Map<String, DagSnapshot> dagsByRun = const {},
    Set<String> dagFailsForRuns = const {},
  })  : _pipelinesByProject = pipelinesByProject,
        _runsByPipeline = runsByPipeline,
        _dagsByRun = Map.of(dagsByRun),
        _dagFailsForRuns = dagFailsForRuns;

  final Map<String, List<Pipeline>> _pipelinesByProject;
  final Map<String, List<PipelineRun>> _runsByPipeline;
  final Map<String, DagSnapshot> _dagsByRun;
  final Set<String> _dagFailsForRuns;

  int dagCallCount = 0;

  final _runStateController = StreamController<RunStateChange>.broadcast();
  final _nodeStateController =
      StreamController<NodeRunStateChange>.broadcast();

  void emitNodeRunState(NodeRunStateChange event) =>
      _nodeStateController.add(event);

  void setDag(String runId, DagSnapshot dag) => _dagsByRun[runId] = dag;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> subscribeProject(String projectId) async {}

  @override
  Future<void> unsubscribeProject(String projectId) async {}

  @override
  Future<List<Pipeline>> listPipelines(String projectId) async =>
      List.of(_pipelinesByProject[projectId] ?? const []);

  @override
  Future<List<PipelineRun>> listRunsForPipeline(
    String projectId,
    String pipelineId,
  ) async => List.of(_runsByPipeline[pipelineId] ?? const []);

  @override
  Future<void> subscribeRun(String runId) async {}

  @override
  Future<void> unsubscribeRun(String runId) async {}

  @override
  Future<List<ProjectRun>> listRunsForProject(
    String projectId, {
    required List<String> statuses,
  }) async => throw ProjectRunListingUnsupported();

  @override
  Future<DagSnapshot> getDag(String runId, String projectId) async {
    dagCallCount++;
    if (_dagFailsForRuns.contains(runId)) {
      throw StateError('getDag failed for $runId');
    }
    return _dagsByRun[runId] ??
        DagSnapshot(runId: runId, nodes: const [], edges: const []);
  }

  @override
  Stream<RunStateChange> get runStateChanges => _runStateController.stream;

  @override
  Stream<NodeRunStateChange> get nodeRunStateChanges =>
      _nodeStateController.stream;

  @override
  void dispose() {
    if (!_runStateController.isClosed) _runStateController.close();
    if (!_nodeStateController.isClosed) _nodeStateController.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RunningPipelinesController node progress (REQ-UI-093 AC-002)', () {
    test('total comes from the DAG and completed seeds from its run_state',
        () async {
      final api = _FakeApi(
        pipelinesByProject: {
          _project.id: const [_pipeline],
        },
        runsByPipeline: {
          _pipeline.id: const [_run],
        },
        dagsByRun: {
          _run.id: DagSnapshot(
            runId: _run.id,
            nodes: [
              DagNode(
                id: 'a',
                label: 'A',
                kind: DagNodeKind.script,
                state: DagNodeState.completed,
              ),
              DagNode(
                id: 'b',
                label: 'B',
                kind: DagNodeKind.script,
                state: DagNodeState.running,
              ),
              DagNode(
                id: 'c',
                label: 'C',
                kind: DagNodeKind.script,
                state: DagNodeState.idle,
              ),
            ],
            edges: [],
          ),
        },
      );
      final controller = RunningPipelinesController(api: api);

      await controller.setProjects(const [_project]);
      await _flush();

      final row = controller.runningRuns.single;
      expect(row.totalNodeCount, 3);
      expect(row.completedNodeCount, 1);
    });

    test('a retried node (fresh node_run_id, same short id) counts once',
        () async {
      final api = _FakeApi(
        pipelinesByProject: {
          _project.id: const [_pipeline],
        },
        runsByPipeline: {
          _pipeline.id: const [_run],
        },
        dagsByRun: {
          _run.id: DagSnapshot(runId: _run.id, nodes: [], edges: []),
        },
      );
      final controller = RunningPipelinesController(api: api);

      await controller.setProjects(const [_project]);
      await _flush();

      api.emitNodeRunState(
        NodeRunStateChange(
          runId: _run.id,
          nodeRunId: 'nr-1',
          nodeId: 'node-a',
          nodeShortId: 'a',
          nodeName: 'A',
          status: 'completed',
        ),
      );
      // A retry: same short id, a fresh node_run_id.
      api.emitNodeRunState(
        NodeRunStateChange(
          runId: _run.id,
          nodeRunId: 'nr-2',
          nodeId: 'node-a',
          nodeShortId: 'a',
          nodeName: 'A',
          status: 'completed',
        ),
      );
      await _flush();

      expect(controller.runningRuns.single.completedNodeCount, 1);
    });

    test('completed rises as node_run_state_changed events arrive',
        () async {
      final api = _FakeApi(
        pipelinesByProject: {
          _project.id: const [_pipeline],
        },
        runsByPipeline: {
          _pipeline.id: const [_run],
        },
        dagsByRun: {
          _run.id: DagSnapshot(runId: _run.id, nodes: [], edges: []),
        },
      );
      final controller = RunningPipelinesController(api: api);

      await controller.setProjects(const [_project]);
      await _flush();

      expect(controller.runningRuns.single.completedNodeCount, 0);

      api.emitNodeRunState(
        NodeRunStateChange(
          runId: _run.id,
          nodeRunId: 'nr-a',
          nodeId: 'node-a',
          nodeShortId: 'a',
          nodeName: 'A',
          status: 'completed',
        ),
      );
      await _flush();
      expect(controller.runningRuns.single.completedNodeCount, 1);

      api.emitNodeRunState(
        NodeRunStateChange(
          runId: _run.id,
          nodeRunId: 'nr-b',
          nodeId: 'node-b',
          nodeShortId: 'b',
          nodeName: 'B',
          status: 'succeeded',
        ),
      );
      await _flush();
      expect(controller.runningRuns.single.completedNodeCount, 2);
    });

    test('total stays null when getDag throws', () async {
      final api = _FakeApi(
        pipelinesByProject: {
          _project.id: const [_pipeline],
        },
        runsByPipeline: {
          _pipeline.id: const [_run],
        },
        dagFailsForRuns: {_run.id},
      );
      final controller = RunningPipelinesController(api: api);

      await controller.setProjects(const [_project]);
      await _flush();

      final row = controller.runningRuns.single;
      expect(row.totalNodeCount, isNull);
      expect(row.completedNodeCount, 0);
      // Never retried in a loop -- exactly one attempt for the run's
      // lifetime.
      expect(api.dagCallCount, 1);
    });

    test('the node-progress cache is evicted when the run terminates',
        () async {
      final api = _FakeApi(
        pipelinesByProject: {
          _project.id: const [_pipeline],
        },
        runsByPipeline: {
          _pipeline.id: const [_run],
        },
        dagsByRun: {
          _run.id: DagSnapshot(
            runId: _run.id,
            nodes: [
              DagNode(
                id: 'a',
                label: 'A',
                kind: DagNodeKind.script,
                state: DagNodeState.completed,
              ),
            ],
            edges: [],
          ),
        },
      );
      final controller = RunningPipelinesController(api: api);

      await controller.setProjects(const [_project]);
      await _flush();
      expect(controller.runningRuns.single.totalNodeCount, 1);

      // Simulate the run terminating via a run_state_changed broadcast.
      api._runStateController.add(
        RunStateChange(
          runId: _run.id,
          pipelineId: _pipeline.id,
          status: 'completed',
          projectId: _project.id,
        ),
      );
      await _flush();

      expect(controller.runningRuns, isEmpty);

      // Re-seeding the same run id from scratch must re-fetch the DAG --
      // proof the cache was actually evicted, not merely hidden by the row
      // filter above.
      final callsBefore = api.dagCallCount;
      api._runStateController.add(
        RunStateChange(
          runId: _run.id,
          pipelineId: _pipeline.id,
          status: 'running',
          projectId: _project.id,
        ),
      );
      await _flush();
      expect(api.dagCallCount, greaterThan(callsBefore));
    });
  });
}
