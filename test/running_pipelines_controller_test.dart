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
import 'package:artalized_ui/src/models/project.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_api_service.dart'
    show NodeRunStateChange, RunStateChange;
import 'package:artalized_ui/src/running/running_pipelines_api_service.dart';
import 'package:artalized_ui/src/running/running_pipelines_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RunningPipelinesController', () {
    test('setProjects subscribes per-project and seeds initial running runs',
        () async {
      final api = _FakeApi(
        pipelinesByProject: {
          'proj-alpha': const [_alphaPipeline],
          'proj-beta': const [_betaPipeline],
        },
        runsByPipeline: {
          'alpha-pipeline': const [_alphaRun],
          'beta-pipeline': const [_betaRun],
        },
      );
      final controller = RunningPipelinesController(api: api);

      await controller.setProjects(const [_alphaProject, _betaProject]);
      await _flushBackgroundSeed();

      expect(api.subscribedProjects, {'proj-alpha', 'proj-beta'});
      expect(api.subscribedRuns, containsAll(['run-alpha-1', 'run-beta-2']));
      expect(controller.runningRuns, hasLength(2));
      // Pipeline metadata resolved on initial seed → no placeholder.
      expect(
        controller.runningRuns.map((r) => r.pipelineName).toSet(),
        {'alpha-pipeline', 'beta-pipeline'},
      );
      expect(
        controller.runningRuns.every((r) => r.pipelineKnown),
        isTrue,
      );
    });

    test('seeds a project with one project-wide runs.list and no '
        'list_pipelines', () async {
      final api = _FakeApi(
        pipelinesByProject: {
          'proj-alpha': const [_alphaPipeline],
          'proj-beta': const [_betaPipeline],
        },
        runsByPipeline: {
          'alpha-pipeline': const [_alphaRun],
          'beta-pipeline': const [_betaRun],
        },
      );
      final controller = RunningPipelinesController(api: api);

      await controller.setProjects(const [_alphaProject, _betaProject]);
      await _flushBackgroundSeed();

      expect(api.listRunsForProjectCalls, 2);
      expect(api.listPipelinesCalls, 0);
      expect(api.listRunsForPipelineCalls, 0);
      expect(
        controller.runningRuns.map((r) => r.pipelineName).toSet(),
        {'alpha-pipeline', 'beta-pipeline'},
      );
      expect(controller.hasLoadedRuns('proj-alpha'), isTrue);

      // A live run of a pipeline the seed already named needs no lookup, and
      // still lands as a row.
      api.emitRunState(const RunStateChange(
        runId: 'run-alpha-2',
        pipelineId: 'alpha-pipeline',
        status: 'running',
        projectId: 'proj-alpha',
      ));
      await _flushBackgroundSeed();
      expect(controller.runningRuns, hasLength(3));
      expect(api.listPipelinesCalls, 0);
    });

    test('falls back to list_pipelines and one runs.list per pipeline when the '
        'server predates the project-wide form', () async {
      final api = _FakeApi(
        pipelinesByProject: {'proj-alpha': const [_alphaPipeline]},
        runsByPipeline: {'alpha-pipeline': const [_alphaRun]},
        projectWideListing: false,
      );
      final controller = RunningPipelinesController(api: api);

      await controller.setProjects(const [_alphaProject]);
      await _flushBackgroundSeed();

      expect(api.listRunsForProjectCalls, 1);
      expect(api.listPipelinesCalls, 1);
      expect(api.listRunsForPipelineCalls, 1);
      final row = controller.runningRuns.single;
      expect(row.runId, 'run-alpha-1');
      expect(row.pipelineName, 'alpha-pipeline');
      expect(controller.hasLoadedRuns('proj-alpha'), isTrue);
    });

    test('runningRuns sorts newest-first by started_at across projects',
        () async {
      final api = _FakeApi(
        pipelinesByProject: {
          'proj-alpha': const [_alphaPipeline],
          'proj-beta': const [_betaPipeline],
        },
        runsByPipeline: {
          'alpha-pipeline': const [
            PipelineRun(
              id: 'run-old',
              runNumber: 1,
              branch: 'main',
              status: 'running',
              startedAt: '2026-04-27T00:00:00Z',
            ),
            PipelineRun(
              id: 'run-newest',
              runNumber: 2,
              branch: 'main',
              status: 'running',
              startedAt: '2026-04-27T00:02:00Z',
            ),
          ],
          'beta-pipeline': const [
            PipelineRun(
              id: 'run-mid',
              runNumber: 1,
              branch: 'main',
              status: 'running',
              startedAt: '2026-04-27T00:01:00Z',
            ),
          ],
        },
      );
      final controller = RunningPipelinesController(api: api);
      await controller.setProjects(const [_alphaProject, _betaProject]);
      await _flushBackgroundSeed();

      expect(
        controller.runningRuns.map((r) => r.runId).toList(),
        ['run-newest', 'run-mid', 'run-old'],
      );
    });

    test('run_state_changed broadcast adds a row even when pipeline metadata '
        'has not yet landed; placeholder resolves once listPipelines responds',
        () async {
      // Server starts with no pipelines — the broadcast arrives before
      // metadata.
      final api = _FakeApi(
        pipelinesByProject: {'proj-alpha': const []},
      );
      final controller = RunningPipelinesController(api: api);
      await controller.setProjects(const [_alphaProject]);
      await _flushBackgroundSeed();
      expect(controller.runningRuns, isEmpty);

      // Stage the metadata reply for when the controller refreshes (the
      // pipeline-metadata refresh debouncer treats per-project refreshes as
      // single-flight, so we clear the in-flight bookkeeping by giving the
      // first pass time to settle before re-arming).
      api.pipelinesByProject['proj-alpha'] = const [_alphaPipeline];

      api.emitRunState(const RunStateChange(
        runId: 'run-alpha-1',
        pipelineId: 'alpha-pipeline',
        status: 'running',
        projectId: 'proj-alpha',
      ));
      await Future<void>.delayed(Duration.zero);

      expect(controller.runningRuns, hasLength(1));
      // Allow the auto-triggered listPipelines refresh to complete.
      await _flushBackgroundSeed();

      final row = controller.runningRuns.single;
      expect(row.pipelineName, 'alpha-pipeline');
      expect(row.pipelineKnown, isTrue);
    });

    test('row shows Loading… placeholder while metadata is missing', () async {
      // listPipelines never resolves — the row should still render with the
      // placeholder name from the moment the broadcast arrives.
      final api = _FakeApi(
        pipelinesByProject: {'proj-alpha': const []},
        listPipelinesNeverCompletesFor: {'proj-alpha'},
      );
      final controller = RunningPipelinesController(api: api);
      await controller.setProjects(const [_alphaProject]);

      // setProjects' initial listPipelines hangs forever — the call will
      // remain pending. Pump the event queue to give the controller a chance
      // to wire its broadcast subscriptions.
      await Future<void>.delayed(Duration.zero);

      api.emitRunState(const RunStateChange(
        runId: 'run-alpha-1',
        pipelineId: 'alpha-pipeline',
        status: 'running',
        projectId: 'proj-alpha',
      ));
      await Future<void>.delayed(Duration.zero);

      expect(controller.runningRuns, hasLength(1));
      final row = controller.runningRuns.single;
      expect(row.pipelineName, pipelineNamePlaceholder);
      expect(row.pipelineKnown, isFalse);
    });

    test('terminal run_state_changed removes the row and unsubscribes', () async {
      final api = _FakeApi(
        pipelinesByProject: {'proj-alpha': const [_alphaPipeline]},
        runsByPipeline: {'alpha-pipeline': const [_alphaRun]},
      );
      final controller = RunningPipelinesController(api: api);
      await controller.setProjects(const [_alphaProject]);
      await _flushBackgroundSeed();
      expect(controller.runningRuns, hasLength(1));

      api.emitRunState(const RunStateChange(
        runId: 'run-alpha-1',
        pipelineId: 'alpha-pipeline',
        status: 'completed',
        projectId: 'proj-alpha',
      ));
      await Future<void>.delayed(Duration.zero);

      expect(controller.runningRuns, isEmpty);
      expect(api.unsubscribedRuns, contains('run-alpha-1'));
    });

    test(
        'REQ-BUG-037: a terminal frame for a run first seen ended records the '
        'frame\'s start and end times, and a repeated terminal frame keeps '
        'the recorded start', () async {
      final api = _FakeApi(
        pipelinesByProject: {'proj-alpha': const [_alphaPipeline]},
      );
      final controller = RunningPipelinesController(api: api);
      await controller.setProjects(const [_alphaProject]);
      await _flushBackgroundSeed();

      api.emitRunState(const RunStateChange(
        runId: 'run-old',
        pipelineId: 'alpha-pipeline',
        status: 'failed',
        projectId: 'proj-alpha',
        startedAt: '2026-01-02T10:00:00Z',
        endedAt: '2026-01-02T10:07:00Z',
      ));
      await Future<void>.delayed(Duration.zero);

      var ended = controller.endedRuns.single.run;
      expect(ended.startedAt, '2026-01-02T10:00:00Z');
      expect(ended.endedAt, '2026-01-02T10:07:00Z');

      // The same run reported again without times keeps what was recorded.
      api.emitRunState(const RunStateChange(
        runId: 'run-old',
        pipelineId: 'alpha-pipeline',
        status: 'failed',
        projectId: 'proj-alpha',
      ));
      await Future<void>.delayed(Duration.zero);

      ended = controller.endedRuns.single.run;
      expect(ended.startedAt, '2026-01-02T10:00:00Z');
      expect(ended.endedAt, '2026-01-02T10:07:00Z');
    });

    test(
        'REQ-BUG-037: a terminal frame for a running run keeps that run\'s '
        'recorded start time and takes the frame\'s end time', () async {
      final api = _FakeApi(
        pipelinesByProject: {'proj-alpha': const [_alphaPipeline]},
        runsByPipeline: {'alpha-pipeline': const [_alphaRun]},
      );
      final controller = RunningPipelinesController(api: api);
      await controller.setProjects(const [_alphaProject]);
      await _flushBackgroundSeed();

      api.emitRunState(const RunStateChange(
        runId: 'run-alpha-1',
        pipelineId: 'alpha-pipeline',
        status: 'completed',
        projectId: 'proj-alpha',
        startedAt: '2026-04-27T00:00:00Z',
        endedAt: '2026-04-27T00:03:00Z',
      ));
      await Future<void>.delayed(Duration.zero);

      final ended = controller.endedRuns.single.run;
      expect(ended.startedAt, _alphaRun.startedAt);
      expect(ended.endedAt, '2026-04-27T00:03:00Z');
    });

    test(
        'RunStateChange.fromJson reads the recorded started_at and ended_at '
        '(REQ-BUG-037)', () {
      final withTimes = RunStateChange.fromJson(const {
        'run_id': 'r',
        'pipeline_id': 'p',
        'status': 'completed',
        'started_at': '2026-01-02T10:00:00Z',
        'ended_at': '2026-01-02T10:07:00Z',
      });
      expect(withTimes.startedAt, '2026-01-02T10:00:00Z');
      expect(withTimes.endedAt, '2026-01-02T10:07:00Z');

      final withoutTimes = RunStateChange.fromJson(const {
        'run_id': 'r',
        'pipeline_id': 'p',
        'status': 'completed',
      });
      expect(withoutTimes.startedAt, isNull);
      expect(withoutTimes.endedAt, isNull);
    });

    test('node_run_state_changed running broadcast sets current node name; '
        'succeeded broadcast clears it', () async {
      final api = _FakeApi(
        pipelinesByProject: {'proj-alpha': const [_alphaPipeline]},
        runsByPipeline: {'alpha-pipeline': const [_alphaRun]},
      );
      final controller = RunningPipelinesController(api: api);
      await controller.setProjects(const [_alphaProject]);
      await _flushBackgroundSeed();
      expect(controller.runningRuns.single.currentNodeName, '');

      api.emitNodeRunState(const NodeRunStateChange(
        runId: 'run-alpha-1',
        nodeRunId: 'nr-1',
        nodeId: 'build',
        nodeName: 'Build the thing',
        status: 'running',
      ));
      await Future<void>.delayed(Duration.zero);
      expect(controller.runningRuns.single.currentNodeName, 'Build the thing');

      api.emitNodeRunState(const NodeRunStateChange(
        runId: 'run-alpha-1',
        nodeRunId: 'nr-1',
        nodeId: 'build',
        nodeName: 'Build the thing',
        status: 'succeeded',
      ));
      await Future<void>.delayed(Duration.zero);
      expect(controller.runningRuns.single.currentNodeName, '');
    });

    test('broadcasts for projects outside the loaded set are ignored',
        () async {
      final api = _FakeApi(
        pipelinesByProject: {'proj-alpha': const [_alphaPipeline]},
      );
      final controller = RunningPipelinesController(api: api);
      await controller.setProjects(const [_alphaProject]);
      await _flushBackgroundSeed();
      expect(api.subscribedProjects, {'proj-alpha'});

      // Stray broadcast for an unloaded project.
      api.emitRunState(const RunStateChange(
        runId: 'run-foreign',
        pipelineId: 'foreign-pipeline',
        status: 'running',
        projectId: 'proj-unloaded',
      ));
      await Future<void>.delayed(Duration.zero);
      expect(controller.runningRuns, isEmpty);

      // Broadcasts for a loaded project DO produce a row.
      api.emitRunState(const RunStateChange(
        runId: 'run-alpha-1',
        pipelineId: 'alpha-pipeline',
        status: 'running',
        projectId: 'proj-alpha',
      ));
      await Future<void>.delayed(Duration.zero);
      expect(controller.runningRuns, hasLength(1));
    });

    test('removing a project from the loaded set unsubscribes and drops '
        'its rows', () async {
      final api = _FakeApi(
        pipelinesByProject: {
          'proj-alpha': const [_alphaPipeline],
          'proj-beta': const [_betaPipeline],
        },
        runsByPipeline: {
          'alpha-pipeline': const [_alphaRun],
          'beta-pipeline': const [_betaRun],
        },
      );
      final controller = RunningPipelinesController(api: api);
      await controller.setProjects(const [_alphaProject, _betaProject]);
      await _flushBackgroundSeed();
      expect(controller.runningRuns, hasLength(2));

      await controller.setProjects(const [_alphaProject]);
      await _flushBackgroundSeed();
      expect(controller.runningRuns, hasLength(1));
      expect(controller.runningRuns.single.projectId, 'proj-alpha');
      expect(api.unsubscribedProjects, {'proj-beta'});
      expect(api.unsubscribedRuns, contains('run-beta-2'));
    });

    test('pipelineForRow synthesizes a stand-in pipeline when metadata is '
        'unknown, so navigation still works', () async {
      final api = _FakeApi(
        pipelinesByProject: {'proj-alpha': const []},
        listPipelinesNeverCompletesFor: {'proj-alpha'},
      );
      final controller = RunningPipelinesController(api: api);
      await controller.setProjects(const [_alphaProject]);

      api.emitRunState(const RunStateChange(
        runId: 'run-x',
        pipelineId: 'unknown-pipeline',
        status: 'running',
        projectId: 'proj-alpha',
      ));
      await Future<void>.delayed(Duration.zero);

      final row = controller.runningRuns.single;
      final stand = controller.pipelineForRow(row);
      expect(stand.id, 'unknown-pipeline');
      expect(stand.pipelineConfig, 'unknown-pipeline.yaml');
      // REQ-UI-104 bug-003: nothing reported the pipeline as launchable.
      expect(stand.userInvocable, isFalse);
      expect(controller.projectForRow(row)?.id, 'proj-alpha');
    });

    group('REQ-UI-099 bug-004: endedRuns', () {
      Future<(RunningPipelinesController, _FakeApi)> seeded() async {
        final api = _FakeApi(
          pipelinesByProject: {
            'proj-alpha': const [_alphaPipeline],
            'proj-beta': const [_betaPipeline],
          },
          runsByPipeline: {
            'alpha-pipeline': const [_alphaRun],
            'beta-pipeline': const [_betaRun],
          },
        );
        final controller = RunningPipelinesController(api: api);
        await controller.setProjects(const [_alphaProject, _betaProject]);
        await _flushBackgroundSeed();
        return (controller, api);
      }

      RunStateChange stateOf(String runId, String status) => RunStateChange(
        runId: runId,
        pipelineId: 'alpha-pipeline',
        status: status,
        projectId: 'proj-alpha',
      );

      test('a live run reaching a terminal status moves to endedRuns with '
          'its final status, number and start time', () async {
        final (controller, api) = await seeded();
        expect(controller.endedRuns, isEmpty);

        api.emitRunState(const RunStateChange(
          runId: 'run-alpha-1',
          pipelineId: 'alpha-pipeline',
          status: 'failed',
          projectId: 'proj-alpha',
          endedAt: '2026-04-27T00:09:00Z',
        ));
        await Future<void>.delayed(Duration.zero);

        expect(controller.runningRuns.map((r) => r.runId), [_betaRun.id]);
        final ended = controller.endedRuns.single;
        expect(ended.runId, _alphaRun.id);
        expect(ended.pipelineName, 'alpha-pipeline');
        expect(ended.run.status, 'failed');
        expect(ended.run.runNumber, _alphaRun.runNumber);
        expect(ended.run.startedAt, _alphaRun.startedAt);
        expect(ended.run.endedAt, '2026-04-27T00:09:00Z');
      });

      test('a non-terminal, non-running status records nothing', () async {
        final (controller, api) = await seeded();
        api.emitRunState(stateOf('run-new', 'pending'));
        await Future<void>.delayed(Duration.zero);
        expect(controller.endedRuns, isEmpty);
      });

      test('a run that turns running again leaves endedRuns', () async {
        final (controller, api) = await seeded();
        api.emitRunState(stateOf(_alphaRun.id, 'completed'));
        await Future<void>.delayed(Duration.zero);
        expect(controller.endedRuns, hasLength(1));

        api.emitRunState(stateOf(_alphaRun.id, 'running'));
        await Future<void>.delayed(Duration.zero);
        expect(controller.endedRuns, isEmpty);
        expect(
          controller.runningRuns.map((r) => r.runId),
          contains(_alphaRun.id),
        );
      });

      test('ended runs of a project that is unloaded are dropped', () async {
        final (controller, api) = await seeded();
        api.emitRunState(stateOf(_alphaRun.id, 'cancelled'));
        await Future<void>.delayed(Duration.zero);
        expect(controller.endedRuns, hasLength(1));

        await controller.setProjects(const [_betaProject]);
        expect(controller.endedRuns, isEmpty);
      });

      test('keeps at most the 20 most recently ended runs', () async {
        final (controller, api) = await seeded();
        for (var i = 0; i < 25; i++) {
          api.emitRunState(stateOf('run-burst-$i', 'completed'));
        }
        await Future<void>.delayed(Duration.zero);
        final ids = controller.endedRuns.map((r) => r.runId).toSet();
        expect(ids, hasLength(20));
        expect(ids, isNot(contains('run-burst-0')));
        expect(ids, contains('run-burst-24'));
      });
    });

    group('REQ-UI-099 bug-005: displayStatusFor', () {
      test('reads hitl_needed only while the live run has a node on a gate',
          () async {
        final api = _FakeApi(
          pipelinesByProject: {'proj-alpha': const [_alphaPipeline]},
          runsByPipeline: {'alpha-pipeline': const [_alphaRun]},
        );
        final controller = RunningPipelinesController(api: api);
        await controller.setProjects(const [_alphaProject]);
        await _flushBackgroundSeed();
        expect(controller.displayStatusFor(_alphaRun), 'running');

        NodeRunStateChange gate(String status) => NodeRunStateChange(
          runId: _alphaRun.id,
          nodeRunId: 'nr-gate',
          nodeId: 'gate',
          nodeName: 'Gate',
          status: status,
        );
        api.emitNodeRunState(gate('hitl_needed'));
        await Future<void>.delayed(Duration.zero);
        expect(controller.displayStatusFor(_alphaRun), 'hitl_needed');

        api.emitNodeRunState(gate('succeeded'));
        await Future<void>.delayed(Duration.zero);
        expect(controller.displayStatusFor(_alphaRun), 'running');

        // A run the controller does not hold keeps its own status.
        const finished = PipelineRun(
          id: 'run-done',
          runNumber: 9,
          branch: 'main',
          status: 'completed',
          startedAt: '2026-04-27T00:00:00Z',
        );
        expect(controller.displayStatusFor(finished), 'completed');
      });
    });
  });
}

/// The controller schedules its initial seeding (listPipelines +
/// listRunsForPipeline + per-run subscribeRun) as a fire-and-forget chain so
/// that broadcasts arriving during the seed window are not dropped. Each
/// step yields once between awaits, so a handful of microtask flushes is
/// sufficient to drain the chain.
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
const _betaProject = Project(
  id: 'proj-beta',
  name: 'Beta',
  workspacePath: '/tmp/beta',
  createdAt: '2026-04-27T00:00:00Z',
  updatedAt: '2026-04-27T00:00:00Z',
  status: 'idle',
);
const _alphaPipeline = Pipeline(
  id: 'alpha-pipeline',
  pipelineConfig: 'alpha-pipeline.yaml',
  status: 'registered',
);
const _betaPipeline = Pipeline(
  id: 'beta-pipeline',
  pipelineConfig: 'beta-pipeline.yaml',
  status: 'registered',
);
const _alphaRun = PipelineRun(
  id: 'run-alpha-1',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-04-27T00:00:00Z',
);
const _betaRun = PipelineRun(
  id: 'run-beta-2',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-04-27T00:01:00Z',
);

class _FakeApi implements RunningPipelinesApiService {
  _FakeApi({
    Map<String, List<Pipeline>>? pipelinesByProject,
    Map<String, List<PipelineRun>>? runsByPipeline,
    Set<String>? listPipelinesNeverCompletesFor,
    Map<String, DagSnapshot>? dagsByRun,
    Set<String>? dagFailsForRuns,
    this.projectWideListing = true,
  })  : pipelinesByProject = pipelinesByProject != null
            ? Map.of(pipelinesByProject)
            : <String, List<Pipeline>>{},
        runsByPipeline = runsByPipeline ?? const {},
        _hangPipelinesFor = listPipelinesNeverCompletesFor ?? const {},
        _dagsByRun = dagsByRun ?? const {},
        _dagFailsForRuns = dagFailsForRuns ?? const {};

  final Map<String, List<Pipeline>> pipelinesByProject;
  final Map<String, List<PipelineRun>> runsByPipeline;
  final Set<String> _hangPipelinesFor;
  final Map<String, DagSnapshot> _dagsByRun;
  final Set<String> _dagFailsForRuns;

  /// Whether the fake answers a project-wide `runs.list`; false models a
  /// server that predates it.
  final bool projectWideListing;
  int listPipelinesCalls = 0;
  int listRunsForPipelineCalls = 0;
  int listRunsForProjectCalls = 0;

  final Set<String> subscribedProjects = {};
  final Set<String> unsubscribedProjects = {};
  final Set<String> subscribedRuns = {};
  final Set<String> unsubscribedRuns = {};

  final _runStateController = StreamController<RunStateChange>.broadcast();
  final _nodeStateController =
      StreamController<NodeRunStateChange>.broadcast();

  void emitRunState(RunStateChange event) => _runStateController.add(event);
  void emitNodeRunState(NodeRunStateChange event) =>
      _nodeStateController.add(event);

  @override
  Future<void> initialize() async {}

  @override
  Future<void> subscribeProject(String projectId) async {
    subscribedProjects.add(projectId);
  }

  @override
  Future<void> unsubscribeProject(String projectId) async {
    subscribedProjects.remove(projectId);
    unsubscribedProjects.add(projectId);
  }

  @override
  Future<List<Pipeline>> listPipelines(String projectId) async {
    listPipelinesCalls++;
    if (_hangPipelinesFor.contains(projectId)) {
      return Completer<List<Pipeline>>().future; // never completes
    }
    return List.of(pipelinesByProject[projectId] ?? const []);
  }

  @override
  Future<List<PipelineRun>> listRunsForPipeline(
    String projectId,
    String pipelineId,
  ) async {
    listRunsForPipelineCalls++;
    return List.of(runsByPipeline[pipelineId] ?? const []);
  }

  @override
  Future<List<ProjectRun>> listRunsForProject(
    String projectId, {
    required List<String> statuses,
  }) async {
    listRunsForProjectCalls++;
    if (!projectWideListing) throw ProjectRunListingUnsupported();
    return [
      for (final pipeline in pipelinesByProject[projectId] ?? const <Pipeline>[])
        for (final run in runsByPipeline[pipeline.id] ?? const <PipelineRun>[])
          if (statuses.contains(run.status))
            ProjectRun(
              run: run,
              pipelineId: pipeline.id,
              pipelineName: pipeline.name,
            ),
    ];
  }

  @override
  Future<DagSnapshot> getDag(String runId, String projectId) async {
    if (_dagFailsForRuns.contains(runId)) {
      throw StateError('getDag failed for $runId');
    }
    final dag = _dagsByRun[runId];
    if (dag != null) return dag;
    return DagSnapshot(runId: runId, nodes: const [], edges: const []);
  }

  @override
  Future<void> subscribeRun(String runId) async {
    subscribedRuns.add(runId);
  }

  @override
  Future<void> unsubscribeRun(String runId) async {
    unsubscribedRuns.add(runId);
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
