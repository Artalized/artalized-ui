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

// REQ-UI-089 AC-002 (behavioural half), re-scoped by REQ-BUG-013 AC-007:
// `RunningPipelinesController.runEvents` classifies the same run/node
// broadcasts the controller already consumes into finished/failed/
// waitingForYou toast events, without opening a second subscription. `started`
// no longer exists: a run entering `running` never raises a toast, launched
// here or elsewhere. `completed` raises `finished` only when the run is in
// the injected [LaunchedRunsRegistry]; `cancelled` never raises anything;
// `failed` always raises `failed`. This file extends
// `running_pipelines_controller_test.dart`'s own fake-API harness rather than
// duplicating it.

import 'dart:async';

import 'package:artalized_ui/src/models/dag_snapshot.dart';
import 'package:artalized_ui/src/models/pipeline.dart';
import 'package:artalized_ui/src/models/pipeline_run.dart';
import 'package:artalized_ui/src/models/project.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_api_service.dart'
    show NodeRunStateChange, RunStateChange;
import 'package:artalized_ui/src/running/launched_runs_registry.dart';
import 'package:artalized_ui/src/running/running_pipelines_api_service.dart';
import 'package:artalized_ui/src/running/running_pipelines_controller.dart';
import 'package:artalized_ui/src/widgets/run_event_toast.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RunningPipelinesController run events (REQ-UI-089 AC-002)', () {
    test(
      'a broadcast during the initial catch-up seed emits nothing',
      () async {
        final api = _FakeApi(
          pipelinesByProject: {
            'proj-alpha': const [_alphaPipeline],
          },
          runsByPipeline: {
            'alpha-pipeline': const [_alphaRun],
          },
        );
        final controller = RunningPipelinesController(api: api);
        final events = <RunEventNotification>[];
        controller.runEvents.listen(events.add);

        await controller.setProjects(const [_alphaProject]);
        await _flushBackgroundSeed();

        // The catch-up seed itself (the already-running `_alphaRun` picked up
        // by `listRunsForPipeline`) must not raise a toast.
        expect(events, isEmpty);
      },
    );

    test(
      'a run entering running after the seed emits nothing',
      () async {
        final api = _FakeApi(pipelinesByProject: {'proj-alpha': const []});
        final controller = RunningPipelinesController(api: api);
        final events = <RunEventNotification>[];
        controller.runEvents.listen(events.add);

        await controller.setProjects(const [_alphaProject]);
        await _flushBackgroundSeed();

        api.emitRunState(
          const RunStateChange(
            runId: 'run-new',
            pipelineId: 'alpha-pipeline',
            status: 'running',
            projectId: 'proj-alpha',
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(events, isEmpty);

        api.emitRunState(
          const RunStateChange(
            runId: 'run-new',
            pipelineId: 'alpha-pipeline',
            status: 'retrying',
            projectId: 'proj-alpha',
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(events, isEmpty);
      },
    );

    test('a run transitioning to completed without being launched from this '
        'client emits nothing', () async {
      final api = _FakeApi(
        pipelinesByProject: {
          'proj-alpha': const [_alphaPipeline],
        },
        runsByPipeline: {
          'alpha-pipeline': const [_alphaRun],
        },
      );
      final controller = RunningPipelinesController(
        api: api,
        launchedRuns: LaunchedRunsRegistry(),
      );
      final events = <RunEventNotification>[];
      controller.runEvents.listen(events.add);

      await controller.setProjects(const [_alphaProject]);
      await _flushBackgroundSeed();

      api.emitRunState(
        const RunStateChange(
          runId: 'run-alpha-1',
          pipelineId: 'alpha-pipeline',
          status: 'completed',
          projectId: 'proj-alpha',
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(events, isEmpty);
    });

    test('a registered (launched-here) run transitioning to completed emits '
        'finished exactly once and forgets the run id', () async {
      final api = _FakeApi(
        pipelinesByProject: {
          'proj-alpha': const [_alphaPipeline],
        },
        runsByPipeline: {
          'alpha-pipeline': const [_alphaRun],
        },
      );
      final launchedRuns = LaunchedRunsRegistry()..record('run-alpha-1');
      final controller = RunningPipelinesController(
        api: api,
        launchedRuns: launchedRuns,
      );
      final events = <RunEventNotification>[];
      controller.runEvents.listen(events.add);

      await controller.setProjects(const [_alphaProject]);
      await _flushBackgroundSeed();

      api.emitRunState(
        const RunStateChange(
          runId: 'run-alpha-1',
          pipelineId: 'alpha-pipeline',
          status: 'completed',
          projectId: 'proj-alpha',
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(events, hasLength(1));
      expect(events.single.kind, RunEventKind.finished);
      expect(launchedRuns.contains('run-alpha-1'), isFalse);
    });

    test('a run transitioning to failed emits failed regardless of who '
        'launched it', () async {
      final api = _FakeApi(
        pipelinesByProject: {
          'proj-alpha': const [_alphaPipeline],
        },
        runsByPipeline: {
          'alpha-pipeline': const [_alphaRun],
        },
      );
      final controller = RunningPipelinesController(
        api: api,
        launchedRuns: LaunchedRunsRegistry(),
      );
      final events = <RunEventNotification>[];
      controller.runEvents.listen(events.add);

      await controller.setProjects(const [_alphaProject]);
      await _flushBackgroundSeed();

      api.emitRunState(
        const RunStateChange(
          runId: 'run-alpha-1',
          pipelineId: 'alpha-pipeline',
          status: 'failed',
          projectId: 'proj-alpha',
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(events, hasLength(1));
      expect(events.single.kind, RunEventKind.failed);
    });

    test('a run transitioning to cancelled emits nothing', () async {
      final api = _FakeApi(
        pipelinesByProject: {
          'proj-alpha': const [_alphaPipeline],
        },
        runsByPipeline: {
          'alpha-pipeline': const [_alphaRun],
        },
      );
      final launchedRuns = LaunchedRunsRegistry()..record('run-alpha-1');
      final controller = RunningPipelinesController(
        api: api,
        launchedRuns: launchedRuns,
      );
      final events = <RunEventNotification>[];
      controller.runEvents.listen(events.add);

      await controller.setProjects(const [_alphaProject]);
      await _flushBackgroundSeed();

      api.emitRunState(
        const RunStateChange(
          runId: 'run-alpha-1',
          pipelineId: 'alpha-pipeline',
          status: 'cancelled',
          projectId: 'proj-alpha',
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(events, isEmpty);
    });

    test('a node newly entering hitl_needed emits waitingForYou once; a '
        'repeated broadcast for the same node emits nothing', () async {
      final api = _FakeApi(
        pipelinesByProject: {
          'proj-alpha': const [_alphaPipeline],
        },
        runsByPipeline: {
          'alpha-pipeline': const [_alphaRun],
        },
      );
      final controller = RunningPipelinesController(api: api);
      final events = <RunEventNotification>[];
      controller.runEvents.listen(events.add);

      await controller.setProjects(const [_alphaProject]);
      await _flushBackgroundSeed();

      const nodeEvent = NodeRunStateChange(
        runId: 'run-alpha-1',
        nodeRunId: 'nr-1',
        nodeId: 'approve',
        nodeName: 'Approve release',
        status: 'hitl_needed',
      );
      api.emitNodeRunState(nodeEvent);
      await Future<void>.delayed(Duration.zero);
      expect(events, hasLength(1));
      expect(events.single.kind, RunEventKind.waitingForYou);

      // The HITL poller re-broadcasts pending items roughly every second --
      // the identical broadcast repeated must not produce a second toast.
      api.emitNodeRunState(nodeEvent);
      await Future<void>.delayed(Duration.zero);
      expect(events, hasLength(1));
    });
  });
}

/// See `running_pipelines_controller_test.dart` for why 8 zero-delay flushes
/// are needed to drain the controller's fire-and-forget seed chain.
Future<void> _flushBackgroundSeed() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

const _alphaProject = Project(
  id: 'proj-alpha',
  name: 'Alpha',
  workspacePath: '/tmp/alpha',
  createdAt: '2026-04-27T00:00:00Z',
  updatedAt: '2026-04-27T00:00:00Z',
  status: 'idle',
);
const _alphaPipeline = Pipeline(
  id: 'alpha-pipeline',
  pipelineConfig: 'alpha-pipeline.yaml',
  status: 'registered',
);
const _alphaRun = PipelineRun(
  id: 'run-alpha-1',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-04-27T00:00:00Z',
);

class _FakeApi implements RunningPipelinesApiService {
  _FakeApi({
    Map<String, List<Pipeline>>? pipelinesByProject,
    Map<String, List<PipelineRun>>? runsByPipeline,
  }) : pipelinesByProject = pipelinesByProject != null
           ? Map.of(pipelinesByProject)
           : <String, List<Pipeline>>{},
       runsByPipeline = runsByPipeline ?? const {};

  final Map<String, List<Pipeline>> pipelinesByProject;
  final Map<String, List<PipelineRun>> runsByPipeline;

  final _runStateController = StreamController<RunStateChange>.broadcast();
  final _nodeStateController = StreamController<NodeRunStateChange>.broadcast();

  void emitRunState(RunStateChange event) => _runStateController.add(event);
  void emitNodeRunState(NodeRunStateChange event) =>
      _nodeStateController.add(event);

  @override
  Future<void> initialize() async {}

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
    if (!_runStateController.isClosed) _runStateController.close();
    if (!_nodeStateController.isClosed) _nodeStateController.close();
  }
}
