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

import 'package:artalized_ui/artalized_ui.dart';

/// In-memory fake of [RunningPipelinesApiService] for integration tests.
///
/// Tests construct a fixture via the constructor and then drive broadcasts
/// with [emitRunState] / [emitNodeRunState]; the fake records subscription
/// activity (`subscribedProjects`, `unsubscribedProjects`, `subscribedRuns`)
/// for assertions about the wire-side contract.
class FakeRunningPipelinesApiService implements RunningPipelinesApiService {
  FakeRunningPipelinesApiService({
    Map<String, List<Pipeline>>? pipelinesByProject,
    Map<String, List<PipelineRun>>? runsByPipeline,
    Map<String, DagSnapshot>? dagsByRun,
  })  : _pipelinesByProject = pipelinesByProject != null
            ? Map.of(pipelinesByProject)
            : <String, List<Pipeline>>{},
        _runsByPipeline = runsByPipeline != null
            ? Map.of(runsByPipeline)
            : <String, List<PipelineRun>>{},
        _dagsByRun = dagsByRun != null
            ? Map.of(dagsByRun)
            : <String, DagSnapshot>{};

  final Map<String, List<Pipeline>> _pipelinesByProject;
  final Map<String, List<PipelineRun>> _runsByPipeline;
  final Map<String, DagSnapshot> _dagsByRun;

  /// Replaces the DAG snapshot the next `getDag(runId, ...)` resolves with.
  /// Absent runs fall back to an empty (zero-node) snapshot, never a thrown
  /// error, so existing fixtures that do not care about node progress keep
  /// passing unchanged.
  void setDagForRun(String runId, DagSnapshot dag) {
    _dagsByRun[runId] = dag;
  }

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

  /// Replaces the stored pipeline metadata for [projectId]. The next
  /// `list_pipelines` reply uses the new value; existing rows whose
  /// pipeline metadata previously was empty will resolve their placeholder
  /// once the controller refreshes.
  void setPipelinesForProject(String projectId, List<Pipeline> pipelines) {
    _pipelinesByProject[projectId] = pipelines;
  }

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
  Future<List<Pipeline>> listPipelines(String projectId) async =>
      List.of(_pipelinesByProject[projectId] ?? const []);

  @override
  Future<List<PipelineRun>> listRunsForPipeline(
    String projectId,
    String pipelineId,
  ) async =>
      List.of(_runsByPipeline[pipelineId] ?? const []);

  @override
  Future<List<ProjectRun>> listRunsForProject(
    String projectId, {
    required List<String> statuses,
  }) async => throw ProjectRunListingUnsupported();

  @override
  Future<DagSnapshot> getDag(String runId, String projectId) async =>
      _dagsByRun[runId] ??
      DagSnapshot(runId: runId, nodes: const [], edges: const []);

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
