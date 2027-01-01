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

import 'package:artalized_ui/src/incidents/incidents_api_service.dart';
import 'package:artalized_ui/src/incidents/incidents_controller.dart';
import 'package:artalized_ui/src/models/dag_snapshot.dart';
import 'package:artalized_ui/src/models/incident.dart';
import 'package:artalized_ui/src/models/pipeline.dart';
import 'package:artalized_ui/src/models/pipeline_run.dart';
import 'package:artalized_ui/src/models/project.dart';
import 'package:artalized_ui/src/pipelines/pipeline_api_service.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_api_service.dart'
    show NodeRunStateChange, RunStateChange;
import 'package:artalized_ui/src/running/running_pipelines_api_service.dart';
import 'package:artalized_ui/src/running/running_pipelines_controller.dart';
import 'package:artalized_ui/src/shell/workbench_activity_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

const _project = Project(
  id: 'proj-1',
  name: 'Alpha',
  workspacePath: '/tmp/alpha',
  createdAt: '2026-04-27T00:00:00Z',
  updatedAt: '2026-04-27T00:00:00Z',
  status: 'idle',
);
// `Pipeline.name` is derived from `pipelineConfig`'s filename, not a
// constructor field — this config yields the name asserted below.
const _pipeline = Pipeline(
  id: 'pipeline-1',
  pipelineConfig: 'build-deploy.yaml',
  status: 'registered',
);

void main() {
  group('WorkbenchActivityController', () {
    late _FakeRunningPipelinesApi runningApi;
    late RunningPipelinesController runningPipelines;
    late _FakeIncidentsApi incidentsApi;
    late IncidentsController incidents;
    late _FakeThreadUnreadSource threadUnread;
    late WorkbenchActivityController activity;

    setUp(() async {
      runningApi = _FakeRunningPipelinesApi(
        pipelinesByProject: {
          'proj-1': const [_pipeline],
        },
      );
      runningPipelines = RunningPipelinesController(api: runningApi);
      await runningPipelines.setProjects(const [_project]);
      await _flush();

      incidentsApi = _FakeIncidentsApi();
      incidents = IncidentsController(
        api: incidentsApi,
        pipelineApi: _FakePipelineApi(),
        projectId: 'proj-1',
      );
      await incidents.initialize();

      threadUnread = _FakeThreadUnreadSource();

      activity = WorkbenchActivityController(
        runningPipelines: runningPipelines,
        incidents: incidents,
        threadUnread: threadUnread,
      );
    });

    tearDown(() {
      activity.dispose();
      incidents.dispose();
      runningPipelines.dispose();
    });

    test('zero cases: every aggregate starts empty', () {
      expect(activity.activeRunCount, 0);
      expect(activity.openIncidentCount, 0);
      expect(activity.unreadThreadCount, 0);
      expect(activity.waitingForYouCount, 0);
      expect(activity.waitingForYouItems, isEmpty);
    });

    test('activeRunCount moves with RunningPipelinesController', () async {
      runningApi.emitRunState(
        const RunStateChange(
          runId: 'run-1',
          pipelineId: 'pipeline-1',
          status: 'running',
          projectId: 'proj-1',
        ),
      );
      await _flush();
      expect(activity.activeRunCount, 1);

      runningApi.emitRunState(
        const RunStateChange(
          runId: 'run-1',
          pipelineId: 'pipeline-1',
          status: 'completed',
          projectId: 'proj-1',
        ),
      );
      await _flush();
      expect(activity.activeRunCount, 0);
    });

    test('openIncidentCount moves with a live incident_created push', () async {
      incidentsApi.emitCreated(
        const Incident(
          id: 1,
          runId: 'run-1',
          pipelineId: 'pipeline-1',
          failureReason: 'boom',
          severity: 'error',
          resolved: false,
          occurrenceCount: 1,
          createdAt: '2026-04-27T00:00:00Z',
          lastOccurredAt: '2026-04-27T00:00:00Z',
        ),
      );
      await _flush();
      expect(activity.openIncidentCount, 1);

      incidentsApi.emitCreated(
        const Incident(
          id: 2,
          runId: 'run-1',
          pipelineId: 'pipeline-1',
          failureReason: 'already handled',
          severity: 'warning',
          resolved: true,
          occurrenceCount: 1,
          createdAt: '2026-04-27T00:00:00Z',
          lastOccurredAt: '2026-04-27T00:00:00Z',
        ),
      );
      await _flush();
      // A resolved incident does not count toward the open aggregate.
      expect(activity.openIncidentCount, 1);
    });

    test('unreadThreadCount delegates to the injected source', () {
      threadUnread.setCount(3);
      expect(activity.unreadThreadCount, 3);
    });

    test('declares the tracked run set to the thread source whenever the '
        'running-run set changes, carrying project + pipeline ids', () async {
      expect(threadUnread.trackedCalls.last, isEmpty);

      runningApi.emitRunState(
        const RunStateChange(
          runId: 'run-1',
          pipelineId: 'pipeline-1',
          status: 'running',
          projectId: 'proj-1',
        ),
      );
      await _flush();
      expect(threadUnread.trackedCalls.last, {
        (runId: 'run-1', projectId: 'proj-1', pipelineId: 'pipeline-1'),
      });
    });

    test('waitingForYouItems set-and-clear: hitl_needed adds an item, a '
        'later status clears it', () async {
      runningApi.emitRunState(
        const RunStateChange(
          runId: 'run-1',
          pipelineId: 'pipeline-1',
          status: 'running',
          projectId: 'proj-1',
        ),
      );
      await _flush();

      runningApi.emitNodeRunState(
        const NodeRunStateChange(
          runId: 'run-1',
          nodeRunId: 'nr-1',
          nodeId: 'approve',
          nodeName: 'Approve deploy',
          status: 'hitl_needed',
        ),
      );
      await _flush();

      expect(activity.waitingForYouCount, 1);
      expect(activity.waitingForYouItems, [
        const WorkbenchWaitingItem(
          runId: 'run-1',
          pipelineName: 'build-deploy',
          nodeId: 'approve',
          nodeName: 'Approve deploy',
        ),
      ]);

      runningApi.emitNodeRunState(
        const NodeRunStateChange(
          runId: 'run-1',
          nodeRunId: 'nr-1',
          nodeId: 'approve',
          nodeName: 'Approve deploy',
          status: 'succeeded',
        ),
      );
      await _flush();

      expect(activity.waitingForYouCount, 0);
      expect(activity.waitingForYouItems, isEmpty);
    });

    test('bug-001: a waiting item carries the DAG short id for navigation, '
        'not the display name', () async {
      runningApi.emitRunState(
        const RunStateChange(
          runId: 'run-1',
          pipelineId: 'pipeline-1',
          status: 'running',
          projectId: 'proj-1',
        ),
      );
      await _flush();

      // The real wire shape: `node_id` is the engine's storage id, `short_id`
      // is what the DAG and `hitl.pending` key by, and `node_name` is a
      // human label. All three differ, which is the case that exposed the
      // sidebar navigating by name.
      runningApi.emitNodeRunState(
        NodeRunStateChange.fromJson(const {
          'run_id': 'run-1',
          'node_run_id': 'nr-9',
          'node_id': '8f1c0c1e-0000-4000-8000-000000000001',
          'short_id': 'ask_destination',
          'node_name': 'Gathering trip destination',
          'status': 'hitl_needed',
        }),
      );
      await _flush();

      expect(activity.waitingForYouItems, [
        const WorkbenchWaitingItem(
          runId: 'run-1',
          pipelineName: 'build-deploy',
          nodeId: 'ask_destination',
          nodeName: 'Gathering trip destination',
        ),
      ]);

      // Clearing still matches on the storage id the set-branch keyed by.
      runningApi.emitNodeRunState(
        NodeRunStateChange.fromJson(const {
          'run_id': 'run-1',
          'node_run_id': 'nr-9',
          'node_id': '8f1c0c1e-0000-4000-8000-000000000001',
          'short_id': 'ask_destination',
          'node_name': 'Gathering trip destination',
          'status': 'succeeded',
        }),
      );
      await _flush();
      expect(activity.waitingForYouItems, isEmpty);
    });

    test('waitingForYouItems clears when the run terminates while still '
        'waiting', () async {
      runningApi.emitRunState(
        const RunStateChange(
          runId: 'run-1',
          pipelineId: 'pipeline-1',
          status: 'running',
          projectId: 'proj-1',
        ),
      );
      await _flush();
      runningApi.emitNodeRunState(
        const NodeRunStateChange(
          runId: 'run-1',
          nodeRunId: 'nr-1',
          nodeId: 'approve',
          nodeName: 'Approve deploy',
          status: 'hitl_needed',
        ),
      );
      await _flush();
      expect(activity.waitingForYouCount, 1);

      runningApi.emitRunState(
        const RunStateChange(
          runId: 'run-1',
          pipelineId: 'pipeline-1',
          status: 'cancelled',
          projectId: 'proj-1',
        ),
      );
      await _flush();

      expect(activity.waitingForYouCount, 0);
    });

    test(
      'dispose stops relaying changes from the composed controllers',
      () async {
        // A throwaway instance, disposed separately from the shared `activity`
        // torn down in tearDown -- disposing a ChangeNotifier twice throws.
        final disposable = WorkbenchActivityController(
          runningPipelines: runningPipelines,
          incidents: incidents,
          threadUnread: threadUnread,
        );
        disposable.dispose();

        // A change to a composed controller after dispose must not throw --
        // the relay listeners were detached.
        threadUnread.setCount(9);
        expect(threadUnread.unreadThreadCount, 9);
      },
    );

    test('REQ-BUG-013 SHELL-12: waitingForYouItems is oldest-run-first, not '
        'insertion order', () async {
      // run-old starts first (older recorded startedAt); run-new starts second and
      // must still render AFTER run-old, matching the sidebar's Runs section
      // ordering rule rather than `runningRuns`' own newest-first contract.
      runningApi.emitRunState(
        const RunStateChange(
          runId: 'run-old',
          pipelineId: 'pipeline-1',
          status: 'running',
          projectId: 'proj-1',
          startedAt: '2026-01-01T00:00:00Z',
        ),
      );
      await _flush();
      runningApi.emitRunState(
        const RunStateChange(
          runId: 'run-new',
          pipelineId: 'pipeline-1',
          status: 'running',
          projectId: 'proj-1',
          startedAt: '2026-01-01T00:05:00Z',
        ),
      );
      await _flush();

      runningApi.emitNodeRunState(
        const NodeRunStateChange(
          runId: 'run-new',
          nodeRunId: 'nr-new',
          nodeId: 'approve',
          nodeName: 'Approve deploy',
          status: 'hitl_needed',
        ),
      );
      runningApi.emitNodeRunState(
        const NodeRunStateChange(
          runId: 'run-old',
          nodeRunId: 'nr-old',
          nodeId: 'approve',
          nodeName: 'Approve deploy',
          status: 'hitl_needed',
        ),
      );
      await _flush();

      expect(
        activity.waitingForYouItems.map((i) => i.runId).toList(),
        ['run-old', 'run-new'],
      );
    });
  });
}

Future<void> _flush() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

class _FakeRunningPipelinesApi implements RunningPipelinesApiService {
  _FakeRunningPipelinesApi({Map<String, List<Pipeline>>? pipelinesByProject})
    : pipelinesByProject = pipelinesByProject ?? const {};

  final Map<String, List<Pipeline>> pipelinesByProject;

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
  ) async => const [];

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

class _FakeIncidentsApi implements IncidentsApiService {
  final _createdController = StreamController<Incident>.broadcast();

  final List<Incident> _stored = [];

  // The server stores an incident before it announces it, and the controller
  // reads the project's list again on every announcement.
  void emitCreated(Incident incident) {
    _stored.add(incident);
    _createdController.add(incident);
  }

  @override
  Future<void> initialize() async {}

  @override
  Future<List<Incident>> listIncidents({
    bool? resolved,
    String? pipelineId,
    String? projectId,
  }) async => List.of(_stored);

  @override
  Future<List<int>> resolveIncidents(
    List<int> incidentIds, {
    required String projectId,
  }) => throw UnimplementedError();

  @override
  Stream<List<int>> get incidentsClosed => const Stream.empty();

  @override
  Stream<Incident> get incidentCreated => _createdController.stream;

  @override
  void dispose() {
    if (!_createdController.isClosed) _createdController.close();
  }
}

class _FakePipelineApi implements PipelineApiService {
  @override
  Future<List<Pipeline>> listPipelines(String projectId) async => const [];
}

class _FakeThreadUnreadSource extends ChangeNotifier
    implements WorkbenchThreadUnreadSource {
  int _unreadThreadCount = 0;

  @override
  int get unreadThreadCount => _unreadThreadCount;

  void setCount(int value) {
    _unreadThreadCount = value;
    notifyListeners();
  }

  final List<Set<WorkbenchTrackedRun>> trackedCalls = [
    <WorkbenchTrackedRun>{},
  ];

  @override
  List<WorkbenchRunThread> get threads => const [];

  @override
  bool get isLoaded => true;

  @override
  Future<void> refresh() async {}

  @override
  void markThreadRead(String runId, String threadKey) {}

  @override
  void trackRuns(Iterable<WorkbenchTrackedRun> runs) {
    trackedCalls.add(runs.toSet());
  }
}
