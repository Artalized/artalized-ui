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

import 'package:flutter/foundation.dart';

import '../copy/status_labels.dart' show hitlNeededRunStatus;
import '../connection/live_connection.dart';
import '../models/dag_snapshot.dart';
import '../models/pipeline.dart';
import '../models/pipeline_run.dart';
import '../models/project.dart';
import '../pipelines/pipeline_overview_api_service.dart'
    show NodeRunStateChange, RunStateChange, RunningRunSummary;
import '../widgets/run_event_toast.dart';
import 'launched_runs_registry.dart';
import 'running_pipelines_api_service.dart';

/// Placeholder pipeline name shown when a `run_state_changed` broadcast
/// arrives before the corresponding pipeline metadata has been loaded.
const String pipelineNamePlaceholder = 'Loading…';

// REQ-UI-099 bug-004: how many runs [RunningPipelinesController.endedRuns]
// keeps -- the same 20-run depth `PipelineOverviewController` keeps per
// pipeline, applied across the whole loaded set since this list is only a
// hand-off for runs this session watched end, never a history source.
const _maxEndedRuns = 20;

/// REQ-UI-099 bug-004: a run this controller watched reach a terminal
/// status, with the final status the broadcast carried. Lets a surface that
/// listed the run while it was live keep listing it once it ends, without
/// depending on a second controller's subscription having seen the same
/// transition.
@immutable
class EndedRunRow {
  const EndedRunRow({
    required this.runId,
    required this.projectId,
    required this.pipelineId,
    required this.pipelineName,
    required this.run,
  });

  final String runId;
  final String projectId;
  final String pipelineId;
  final String pipelineName;

  /// The run with its terminal status and `endedAt` set.
  final PipelineRun run;
}

/// REQ-UI-122: a run of [projectId] this controller watched fail (any
/// terminal status other than `completed` and `cancelled`). Carries the
/// project because [RunEventNotification] does not, so a consumer that
/// subscribes several projects can attribute the failure.
@immutable
class ProjectRunFailure {
  const ProjectRunFailure({required this.projectId, required this.runId});

  final String projectId;
  final String runId;
}

class RunningPipelinesController extends ChangeNotifier {
  RunningPipelinesController({
    required RunningPipelinesApiService api,
    LaunchedRunsRegistry? launchedRuns,
  }) : _api = api,
       _launchedRuns = launchedRuns;

  final RunningPipelinesApiService _api;

  // REQ-BUG-013 AC-007: null in a construction path that has not been
  // updated to inject it yet (treated as "nothing was launched from this
  // client", so a `completed` run never emits `finished` until wired up).
  final LaunchedRunsRegistry? _launchedRuns;

  bool _disposed = false;
  bool _initialized = false;

  // Set when [initialize] could not reach the server, so the runs surfaces
  // show an error with a retry instead of a loading skeleton that never ends.
  Object? _initializationError;

  // The project set of the latest [setProjects] call, replayed by [retry].
  List<Project> _requestedProjects = const [];

  // Loaded projects keyed by id. Re-derived from each [setProjects] call;
  // drives subscription diffing and also the "loaded set" filter (AC-009).
  final Map<String, Project> _projectsById = {};

  // Pipeline metadata across all loaded projects.
  final Map<String, Pipeline> _pipelinesById = {};

  // Pipeline names learned from the run rows of a project-wide `runs.list`,
  // which carry them, so seeding a project needs no `list_pipelines`. The full
  // [Pipeline] in [_pipelinesById] still wins once something loads it.
  final Map<String, String> _pipelineNamesById = {};

  // pipelineId -> projectId; used to route monitor navigation and to know
  // which project to re-list metadata for when a broadcast surfaces an
  // unknown pipelineId.
  final Map<String, String> _projectIdByPipelineId = {};

  // runId -> running summary (drives the displayed rows).
  final Map<String, RunningRunSummary> _runningById = {};

  // REQ-UI-099 bug-004: runId -> the run's terminal record, in the order
  // the terminal broadcasts arrived (oldest first, so trimming drops the
  // front). A run that turns running again leaves this map.
  final Map<String, ({String projectId, RunningRunSummary summary})>
  _endedById = {};

  // runId -> projectId (so terminated rows can still be cleaned without
  // depending on summary state).
  final Map<String, String> _projectIdByRunId = {};

  // Per-run current-node tracking. A node only counts as "current" while in
  // the running state; succeeded/failed transitions clear it.
  final Map<String, _CurrentNode> _currentNodeByRun = {};

  // REQ-UI-082: per-run tracking of nodes whose last observed status is
  // `hitl_needed` (storage nodeId -> its DAG short id and display name), so
  // the workbench's "waiting for you" aggregate can be derived from this
  // controller's existing subscription rather than opening a second one. A
  // node is removed on any subsequent non-`hitl_needed` status and on run
  // termination (see [_onRunStateChange]'s non-running branch and
  // [setProjects]'s removed-project cleanup).
  //
  // The map is keyed by the storage node id (stable per node run across
  // re-runs) while the value carries the short id navigation needs -- keying
  // by short id instead would be indistinguishable here but would drop the
  // storage id the lifecycle bookkeeping matches on (bug-001).
  final Map<String, Map<String, HitlNeededNode>> _hitlNeededNodesByRun = {};

  // REQ-UI-093 AC-002: per-run node-progress tracking for the compact run
  // card. `_totalNodeCountByRun` is filled once, from the run's DAG
  // snapshot, the first time a run becomes visible; a failed/slow fetch
  // leaves the run absent from this map rather than throwing (mirrors
  // `_seedProjectInBackground`'s swallow-and-continue precedent), and
  // `runningRuns` reports `totalNodeCount: null` for that case.
  //
  // `_completedShortIdsByRun` is keyed by DAG short id, NOT `nodeRunId`: a
  // retry produces a fresh `node_run_id` for the same node
  // (`pipeline_overview_api_service.dart` bug-001), which would otherwise
  // double-count. Seeded from the DAG snapshot's own per-node `run_state`
  // so nodes already complete before this controller subscribed are counted
  // immediately, then grown from `node_run_state_changed` broadcasts.
  final Map<String, int> _totalNodeCountByRun = {};
  final Map<String, Set<String>> _completedShortIdsByRun = {};

  // Tracks pipelineIds we have asked the server to re-list metadata for in
  // response to an unknown id, to avoid spamming list_pipelines.
  final Set<String> _refreshInFlightProjects = {};

  StreamSubscription<RunStateChange>? _runStateSub;
  StreamSubscription<NodeRunStateChange>? _nodeStateSub;
  StreamSubscription<LiveConnectionState>? _connectionSub;

  // REQ-BUG-039: the connection, and the running rows a re-read after a
  // reconnect has not yet found on the server.
  LiveConnectionState _connectionState = LiveConnectionState.connected;
  bool _refreshFailed = false;
  int _generation = 0;
  final Set<String> _unconfirmedRunIds = {};

  // REQ-UI-089 AC-002, re-scoped by REQ-BUG-013 AC-007: finished/failed/
  // waiting-for-you events, derived from the same run/node broadcasts above
  // rather than a second subscription. `_projectSeeded` gates emission until
  // a project's initial catch-up fetch (`_seedRunningRunsForProject`) has
  // resolved, so opening the app never raises a toast per already-running
  // run. The resolved policy (2026-09-26): no `started` toast at all; a
  // `finished` toast only for a run THIS client launched (see
  // [LaunchedRunsRegistry]); no toast on `cancelled`; `failed` always
  // toasts, regardless of who launched the run.
  final _runEventsController =
      StreamController<RunEventNotification>.broadcast();
  final Map<String, bool> _projectSeeded = {};
  // Projects whose running runs were fetched successfully. Unlike
  // [_projectSeeded], a failed fetch does not count.
  final Set<String> _runsLoadedProjectIds = {};
  int _runEventSeq = 0;

  /// Finished/failed/waiting-for-you notifications (REQ-UI-089 AC-002,
  /// re-scoped by REQ-BUG-013 AC-007 -- no more `started`). Presentation and
  /// on-screen-run suppression are the shell's job; this controller only
  /// classifies and de-duplicates.
  Stream<RunEventNotification> get runEvents => _runEventsController.stream;

  // REQ-UI-122: failures observed live, per project, independent of the
  // toast gating above (a failure is counted whether or not the project's
  // initial seed has resolved).
  final _runFailuresController =
      StreamController<ProjectRunFailure>.broadcast();

  /// Every run failure this controller observes, with its project.
  Stream<ProjectRunFailure> get runFailures => _runFailuresController.stream;

  bool get isInitialized => _initialized;
  LiveConnectionState get connectionState => _connectionState;
  bool get isConnected => _connectionState == LiveConnectionState.connected;

  /// Whether the run lists may lag behind the server: the connection is down,
  /// or they could not be read again after it came back.
  bool get mayBeOutOfDate => !isConnected || _refreshFailed;

  /// Whether [projectId]'s running runs have been fetched, so that an empty
  /// [runningRuns] means there are none rather than "not known yet".
  bool hasLoadedRuns(String projectId) =>
      _runsLoadedProjectIds.contains(projectId);

  /// The error from the last failed [initialize], or null when it has not
  /// failed since the last attempt.
  Object? get initializationError => _initializationError;

  /// Sorted newest-first by `started_at` (ISO-8601 strings sort
  /// lexicographically, which matches chronological order for UTC timestamps).
  List<RunningPipelineRow> get runningRuns {
    final rows = <RunningPipelineRow>[];
    for (final summary in _runningById.values) {
      final projectId =
          _projectIdByRunId[summary.run.id] ??
          _findProjectIdForPipeline(summary.pipelineId);
      if (projectId == null) continue; // run for an unloaded project — skip.
      final project = _projectsById[projectId];
      if (project == null) continue; // project was unloaded after broadcast.
      final pipelineName = _pipelineNameFor(summary.pipelineId);
      final currentNode = _currentNodeByRun[summary.run.id];
      rows.add(
        RunningPipelineRow(
          runId: summary.run.id,
          projectId: projectId,
          projectName: project.name,
          pipelineId: summary.pipelineId,
          pipelineName: pipelineName ?? pipelineNamePlaceholder,
          pipelineKnown: pipelineName != null,
          run: summary.run,
          currentNodeName: currentNode?.name ?? '',
          hitlNeededNodes: List<HitlNeededNode>.unmodifiable(
            _hitlNeededNodesByRun[summary.run.id]?.values ??
                const <HitlNeededNode>[],
          ),
          completedNodeCount:
              _completedShortIdsByRun[summary.run.id]?.length ?? 0,
          totalNodeCount: _totalNodeCountByRun[summary.run.id],
        ),
      );
    }
    rows.sort((a, b) => b.run.startedAt.compareTo(a.run.startedAt));
    return rows;
  }

  /// REQ-UI-099 bug-004: runs this controller watched end, newest first.
  /// [runningRuns] drops a run the moment it reaches a terminal status; a
  /// consumer listing every run (the Runs page) merges these back in so the
  /// run stays listed under its final status instead of vanishing.
  List<EndedRunRow> get endedRuns {
    final rows = <EndedRunRow>[];
    for (final MapEntry(key: runId, value: ended) in _endedById.entries) {
      final project = _projectsById[ended.projectId];
      if (project == null) continue;
      final pipelineId = ended.summary.pipelineId;
      rows.add(
        EndedRunRow(
          runId: runId,
          projectId: ended.projectId,
          pipelineId: pipelineId,
          pipelineName: _pipelineNameFor(pipelineId) ?? pipelineNamePlaceholder,
          run: ended.summary.run,
        ),
      );
    }
    rows.sort((a, b) => b.run.startedAt.compareTo(a.run.startedAt));
    return rows;
  }

  /// REQ-UI-099 bug-005: the status a run list shows for [run] -- the same
  /// rule as [RunningPipelineRow.displayStatus]: "Waiting for you" while the
  /// run is live with a node paused on a human gate, otherwise the run's own
  /// status. Lets a surface that sources its run from elsewhere (the
  /// Pipelines table's Last run column) render the same status the sidebar,
  /// Needs you and the Runs page do for that run.
  String displayStatusFor(PipelineRun run) {
    final waiting =
        _runningById.containsKey(run.id) &&
        (_hitlNeededNodesByRun[run.id]?.isNotEmpty ?? false);
    return waiting ? hitlNeededRunStatus : run.status;
  }

  /// Looks up the navigable [Pipeline] for a row, or synthesizes a minimal
  /// [Pipeline.standIn] when metadata has not yet landed (so navigation
  /// still works). The stand-in is not user-invocable, so it never offers
  /// Run/Restart on the strength of a guessed flag.
  ///
  /// The synthesized [Pipeline.pipelineConfig] is fabricated from the
  /// pipelineId and is **not** a real workspace-relative path. Today the
  /// only consumer is `PipelineMonitorScreen`, which navigates by
  /// `Pipeline.id` alone; downstream callers must not treat this stand-in's
  /// `pipelineConfig` as a real path. If a future caller needs the real
  /// config, switch the navigation contract to take `pipelineId` directly
  /// and let the destination screen resolve metadata.
  Pipeline pipelineForRow(RunningPipelineRow row) {
    final known = _pipelinesById[row.pipelineId];
    if (known != null) return known;
    return Pipeline.standIn(id: row.pipelineId, status: row.run.status);
  }

  /// Re-attempt the connection after [initialize] failed, then load the
  /// project set requested before the failure.
  Future<void> retry() => setProjects(_requestedProjects);

  Project? projectForRow(RunningPipelineRow row) =>
      _projectsById[row.projectId];

  Future<void> initialize() async {
    if (_initialized) return;
    if (_initializationError != null) {
      _initializationError = null;
      notifyListeners();
    }
    try {
      await _api.initialize();
    } catch (error) {
      if (_disposed) return;
      _initializationError = error;
      notifyListeners();
      return;
    }
    if (_disposed) return;
    _runStateSub = _api.runStateChanges.listen(_onRunStateChange);
    _nodeStateSub = _api.nodeRunStateChanges.listen(_onNodeRunStateChange);
    if (_api case final LiveConnectionSource source) {
      _connectionSub = source.connectionStates.listen(_onConnectionState);
    }
    _initialized = true;
  }

  /// Reconcile the loaded-projects set: open subscriptions for newly added
  /// projects (and pre-fetch their pipeline metadata + currently running
  /// runs), close subscriptions for projects no longer in the set.
  Future<void> setProjects(List<Project> projects) async {
    if (_disposed) return;
    _requestedProjects = List.unmodifiable(projects);
    if (!_initialized) {
      await initialize();
      if (!_initialized) return;
    }

    final newIds = projects.map((p) => p.id).toSet();
    final added = projects
        .where((p) => !_projectsById.containsKey(p.id))
        .toList(growable: false);
    final removed = _projectsById.keys
        .where((id) => !newIds.contains(id))
        .toList(growable: false);

    _projectsById
      ..clear()
      ..addEntries(projects.map((p) => MapEntry(p.id, p)));

    for (final projectId in removed) {
      await _api.unsubscribeProject(projectId);
      // Drop pipelines & runs that belonged to the removed project so they
      // do not linger in the running list (AC-009).
      final removedPipelineIds = _projectIdByPipelineId.entries
          .where((e) => e.value == projectId)
          .map((e) => e.key)
          .toList(growable: false);
      for (final pipelineId in removedPipelineIds) {
        _projectIdByPipelineId.remove(pipelineId);
        _pipelinesById.remove(pipelineId);
        _pipelineNamesById.remove(pipelineId);
      }
      final runIdsToDrop = _projectIdByRunId.entries
          .where((e) => e.value == projectId)
          .map((e) => e.key)
          .toList(growable: false);
      for (final runId in runIdsToDrop) {
        _forgetRun(runId);
        await _api.unsubscribeRun(runId);
      }
      _endedById.removeWhere((_, ended) => ended.projectId == projectId);
      _projectSeeded.remove(projectId);
      _runsLoadedProjectIds.remove(projectId);
    }

    for (final project in added) {
      await _api.subscribeProject(project.id);
      _projectSeeded[project.id] = false;
      // Metadata + initial-state seeding runs in the background so that
      // setProjects returns quickly and broadcasts that arrive in the
      // meantime are not dropped. Each step notifies listeners as state
      // lands so the UI can render placeholders → real names progressively.
      unawaited(_seedProjectInBackground(project.id));
    }

    notifyListeners();
  }

  void _onConnectionState(LiveConnectionState state) {
    if (_disposed) return;
    _generation++;
    if (state == LiveConnectionState.connected) {
      unawaited(_reseed());
      return;
    }
    _connectionState = state;
    notifyListeners();
  }

  // Reads every loaded project's active runs again after a reconnect.
  Future<void> _reseed() async {
    final generation = _generation;
    final results = await Future.wait(
      _projectsById.keys.toList().map(_reseedProject),
    );
    if (_disposed || generation != _generation) return;
    _refreshFailed = results.contains(false);
    _connectionState = LiveConnectionState.connected;
    notifyListeners();
  }

  Future<bool> _reseedProject(String projectId) async {
    final tracked = [
      for (final MapEntry(key: runId, value: owner) in _projectIdByRunId.entries)
        if (owner == projectId && _runningById.containsKey(runId)) runId,
    ];
    _unconfirmedRunIds.addAll(tracked);
    // Re-read node totals too: nodes may have finished while away.
    tracked.forEach(_totalNodeCountByRun.remove);
    // No toasts for what is only being caught up on.
    _projectSeeded[projectId] = false;
    if (!await _seedProjectInBackground(projectId)) return false;
    // What the server no longer lists as active ended while away.
    for (final runId in tracked) {
      if (!_unconfirmedRunIds.remove(runId)) continue;
      _forgetRun(runId);
      unawaited(_api.unsubscribeRun(runId));
    }
    return true;
  }

  void _forgetRun(String runId) {
    _runningById.remove(runId);
    _projectIdByRunId.remove(runId);
    _currentNodeByRun.remove(runId);
    _hitlNeededNodesByRun.remove(runId);
    _totalNodeCountByRun.remove(runId);
    _completedShortIdsByRun.remove(runId);
  }

  /// Returns whether the project's active runs could be read.
  Future<bool> _seedProjectInBackground(String projectId) async {
    try {
      final seededInOneRequest = await _seedActiveRunsForProject(projectId);
      if (!seededInOneRequest) {
        await _refreshPipelinesForProject(projectId);
        _safeNotify();
        await _seedRunningRunsForProject(projectId);
      }
      _runsLoadedProjectIds.add(projectId);
      _safeNotify();
      return true;
    } catch (_) {
      // Transient failures (e.g., WS dropped mid-handshake) are ignored —
      // the next reconnect, setProjects call or broadcast will retry.
      return false;
    } finally {
      // Mark the project seeded even on failure: leaving it unseeded would
      // permanently suppress its run-event toasts rather than degrade once.
      _projectSeeded[projectId] = true;
    }
  }

  Future<void> _refreshPipelinesForProject(String projectId) async {
    if (_refreshInFlightProjects.contains(projectId)) return;
    _refreshInFlightProjects.add(projectId);
    try {
      final pipelines = await _api.listPipelines(projectId);
      // The Pipeline model does not currently carry workspace_path on the
      // wire, so we associate every pipeline returned for this project_id
      // with the requesting project. The server is authoritative.
      for (final pipeline in pipelines) {
        _pipelinesById[pipeline.id] = pipeline;
        _projectIdByPipelineId[pipeline.id] = projectId;
      }
    } finally {
      _refreshInFlightProjects.remove(projectId);
    }
  }

  /// Seeds [projectId]'s active runs with one project-wide `runs.list`, whose
  /// rows carry their pipeline's id and name. Returns false, having seeded
  /// nothing, when the server predates that form and the caller must fall back
  /// to [_seedRunningRunsForProject].
  Future<bool> _seedActiveRunsForProject(String projectId) async {
    final List<ProjectRun> projectRuns;
    try {
      projectRuns = await _api.listRunsForProject(
        projectId,
        statuses: _activeRunStatuses,
      );
    } on ProjectRunListingUnsupported {
      return false;
    }
    for (final projectRun in projectRuns) {
      final pipelineName = projectRun.pipelineName;
      if (pipelineName != null) {
        _pipelineNamesById[projectRun.pipelineId] = pipelineName;
      }
      _projectIdByPipelineId[projectRun.pipelineId] ??= projectId;
      await _seedRunningRun(projectId, projectRun.pipelineId, projectRun.run);
    }
    return true;
  }

  Future<void> _seedRunningRunsForProject(String projectId) async {
    // Fallback for a server without the project-wide `runs.list`: for each
    // known pipeline of this project, fetch runs.list and add the running
    // ones to our row map.
    final pipelineIds = _projectIdByPipelineId.entries
        .where((e) => e.value == projectId)
        .map((e) => e.key)
        .toList(growable: false);
    for (final pipelineId in pipelineIds) {
      final runs = await _api.listRunsForPipeline(projectId, pipelineId);
      for (final run in runs) {
        await _seedRunningRun(projectId, pipelineId, run);
      }
    }
  }

  /// Adds [run] to the running rows when it is running. Subscribes per run so
  /// node-state broadcasts flow without needing run_state_changed first.
  Future<void> _seedRunningRun(
    String projectId,
    String pipelineId,
    PipelineRun run,
  ) async {
    if (!_isRunningStatus(run.status)) return;
    // REQ-PLATFORM-075 AC 5: this read can predate the run's end (a run
    // refused at startup goes queued -> failed within one poll cycle).
    // A run the live feed already ended keeps its terminal status.
    if (_endedById.containsKey(run.id)) return;
    _unconfirmedRunIds.remove(run.id);
    _runningById[run.id] = RunningRunSummary(pipelineId: pipelineId, run: run);
    _projectIdByRunId[run.id] = projectId;
    await _api.subscribeRun(run.id);
    unawaited(_seedRunDag(run.id, projectId));
  }

  /// Fetches [runId]'s DAG snapshot once and seeds
  /// [_totalNodeCountByRun]/[_completedShortIdsByRun] from it. Never throws:
  /// a failed or slow fetch simply leaves the run's total unknown (the
  /// running list must never break because of it), and is never retried in
  /// a loop.
  Future<void> _seedRunDag(String runId, String projectId) async {
    if (_disposed || _totalNodeCountByRun.containsKey(runId)) return;
    try {
      final dag = await _api.getDag(runId, projectId);
      if (_disposed) return;
      _totalNodeCountByRun[runId] = dag.nodes.length;
      final completed = _completedShortIdsByRun.putIfAbsent(
        runId,
        () => <String>{},
      );
      for (final node in dag.nodes) {
        if (node.state == DagNodeState.completed) {
          completed.add(node.id);
        }
      }
      _safeNotify();
    } catch (_) {
      // Total stays unknown; see the doc comment above.
    }
  }

  // The server run statuses a project-wide seed asks for: those of
  // [_isRunningStatus] that are run statuses at all (`queued` and `retrying`
  // belong to pipeline records, which the server would refuse here).
  static const _activeRunStatuses = ['running', 'paused'];

  String? _pipelineNameFor(String pipelineId) =>
      _pipelinesById[pipelineId]?.name ?? _pipelineNamesById[pipelineId];

  // REQ-SERVER-037: a `paused` run stays in the Active-runs list (it is
  // supervised, not ended) so its Pause action can flip back to Resume.
  bool _isRunningStatus(String status) =>
      status == 'queued' ||
      status == 'running' ||
      status == 'retrying' ||
      status == 'paused';

  String? _findProjectIdForPipeline(String pipelineId) =>
      _projectIdByPipelineId[pipelineId];

  void _onRunStateChange(RunStateChange event) {
    if (_disposed) return;
    // The server contract carries project_id on every run_state_changed
    // broadcast. Defensive-skip if missing (no way to authorize the run
    // against the loaded set without it).
    final projectId = event.projectId;
    if (projectId == null) return;
    // Authorization scope — only project ids in the loaded set produce rows.
    if (!_projectsById.containsKey(projectId)) return;

    _unconfirmedRunIds.remove(event.runId);
    if (_isRunningStatus(event.status)) {
      _endedById.remove(event.runId);
      final existing = _runningById[event.runId];
      final run =
          existing?.run ??
          PipelineRun(
            id: event.runId,
            runNumber: event.runNumber,
            branch: '',
            status: event.status,
            startedAt: event.startedAt ?? '',
            endedAt: event.endedAt,
          );
      _runningById[event.runId] = RunningRunSummary(
        pipelineId: event.pipelineId,
        run: PipelineRun(
          id: run.id,
          runNumber: run.runNumber > 0 ? run.runNumber : event.runNumber,
          branch: run.branch,
          status: event.status,
          startedAt:
              run.startedAt.isNotEmpty ? run.startedAt : event.startedAt ?? '',
          endedAt: run.endedAt ?? event.endedAt,
        ),
      );
      _projectIdByRunId[event.runId] = projectId;
      // Track the pipeline -> project mapping even before metadata lands so
      // the row can be associated with its project for navigation purposes.
      _projectIdByPipelineId[event.pipelineId] ??= projectId;

      if (existing == null) {
        unawaited(_api.subscribeRun(event.runId));
        unawaited(_seedRunDag(event.runId, projectId));
      }

      // If this is a pipelineId we don't have metadata for yet, refresh the
      // owning project's pipeline list so the placeholder resolves to a real
      // name as soon as the server replies.
      if (_pipelineNameFor(event.pipelineId) == null) {
        unawaited(
          _refreshPipelinesForProject(projectId).then((_) => _safeNotify()),
        );
      }
    } else {
      // A run already in the ended record keeps its recorded start time too
      // (REQ-BUG-037), so a repeated terminal frame never rewrites it.
      final endedRun =
          _runningById.remove(event.runId)?.run ??
          _endedById[event.runId]?.summary.run;
      final runNumber = (endedRun?.runNumber ?? 0) > 0
          ? endedRun!.runNumber
          : event.runNumber;
      _projectIdByRunId.remove(event.runId);
      _currentNodeByRun.remove(event.runId);
      _hitlNeededNodesByRun.remove(event.runId);
      _totalNodeCountByRun.remove(event.runId);
      _completedShortIdsByRun.remove(event.runId);
      unawaited(_api.unsubscribeRun(event.runId));
      if (isTerminalRunStatus(event.status)) {
        _recordEndedRun(event, projectId, endedRun, runNumber);
      }

      if (event.status != 'completed' &&
          event.status != 'cancelled' &&
          isTerminalRunStatus(event.status) &&
          !_runFailuresController.isClosed) {
        _runFailuresController.add(
          ProjectRunFailure(projectId: projectId, runId: event.runId),
        );
      }

      // REQ-BUG-013 AC-007: resolved toast policy --
      //  - `completed` emits `finished` ONLY when this client launched the
      //    run (the launched-run registry says so); a run someone else
      //    started, or that was already running before this client opened,
      //    finishes silently.
      //  - `cancelled` never emits a toast at all.
      //  - `failed` (and any other error terminal) always emits `failed`,
      //    regardless of who launched the run -- a failure is everyone's
      //    business.
      if (_projectSeeded[projectId] ?? false) {
        if (event.status == 'completed') {
          if (_launchedRuns?.contains(event.runId) == true) {
            _launchedRuns!.forget(event.runId);
            _emitRunEvent(
              RunEventKind.finished,
              runId: event.runId,
              pipelineId: event.pipelineId,
              runNumber: runNumber,
            );
          }
        } else if (event.status != 'cancelled' &&
            isTerminalRunStatus(event.status)) {
          _emitRunEvent(
            RunEventKind.failed,
            runId: event.runId,
            pipelineId: event.pipelineId,
            runNumber: runNumber,
          );
        }
      }
    }
    notifyListeners();
  }

  // REQ-UI-099 bug-004: keeps the terminal record [endedRuns] serves. A run
  // first seen through its terminal broadcast has no live record to carry
  // its start time from, so it takes the recorded times the frame carries
  // (REQ-BUG-037); an empty start time means the frame carried none.
  void _recordEndedRun(
    RunStateChange event,
    String projectId,
    PipelineRun? endedRun,
    int runNumber,
  ) {
    _endedById.remove(event.runId);
    _endedById[event.runId] = (
      projectId: projectId,
      summary: RunningRunSummary(
        pipelineId: event.pipelineId,
        run: PipelineRun(
          id: event.runId,
          runNumber: runNumber,
          branch: endedRun?.branch ?? '',
          status: event.status,
          startedAt: (endedRun?.startedAt.isNotEmpty ?? false)
              ? endedRun!.startedAt
              : event.startedAt ?? '',
          endedAt: event.endedAt ?? endedRun?.endedAt,
        ),
      ),
    );
    while (_endedById.length > _maxEndedRuns) {
      _endedById.remove(_endedById.keys.first);
    }
  }

  void _onNodeRunStateChange(NodeRunStateChange event) {
    if (_disposed) return;
    // Only honor the broadcast if we know which project the run belongs to
    // (filtering stray broadcasts for unloaded projects).
    if (!_projectIdByRunId.containsKey(event.runId)) return;

    var changed = false;

    // REQ-UI-093 AC-002: count by DAG short id, not `nodeRunId` -- a retry
    // issues a fresh `node_run_id` for the same short id and would
    // otherwise double-count (pipeline_overview_api_service.dart bug-001).
    // Mirrors `DagNodeState`'s success vocabulary rather than inventing a
    // second one: the wire has been observed to use both `completed` (run
    // status vocabulary) and `succeeded` (node status vocabulary) for a
    // node's terminal-success status.
    if (event.status == 'completed' || event.status == 'succeeded') {
      final completed = _completedShortIdsByRun.putIfAbsent(
        event.runId,
        () => <String>{},
      );
      if (completed.add(event.nodeShortId)) {
        changed = true;
      }
    }

    if (event.status == 'running') {
      _currentNodeByRun[event.runId] = _CurrentNode(
        nodeRunId: event.nodeRunId,
        name: event.nodeName,
      );
      changed = true;
    } else {
      final current = _currentNodeByRun[event.runId];
      if (current != null && current.nodeRunId == event.nodeRunId) {
        _currentNodeByRun.remove(event.runId);
        changed = true;
      }
    }

    // REQ-UI-082: track hitl_needed independently of the "current running
    // node" bookkeeping above — a node can be the current node when it
    // enters hitl_needed (see the `else` branch clearing it) but the
    // waiting-for-you set has its own lifecycle, keyed by nodeId rather than
    // nodeRunId, so re-runs of the same node id do not leak stale entries.
    if (event.status == 'hitl_needed') {
      final nodes = _hitlNeededNodesByRun.putIfAbsent(
        event.runId,
        () => <String, HitlNeededNode>{},
      );
      final waiting = HitlNeededNode(
        shortId: event.nodeShortId,
        name: event.nodeName,
      );
      if (nodes[event.nodeId] != waiting) {
        nodes[event.nodeId] = waiting;
        changed = true;
        // De-dupe on the storage node id, not per broadcast: the HITL
        // poller re-broadcasts pending items roughly every second, and the
        // `nodes[event.nodeId] != waiting` guard above already absorbs
        // that repeat (bug already hit once in the CLI's own HITL poller).
        final projectId = _projectIdByRunId[event.runId];
        if (projectId != null && (_projectSeeded[projectId] ?? false)) {
          _emitRunEvent(
            RunEventKind.waitingForYou,
            runId: event.runId,
            pipelineId: _runningById[event.runId]?.pipelineId ?? '',
            runNumber: _runningById[event.runId]?.run.runNumber ?? 0,
          );
        }
      }
    } else {
      final nodes = _hitlNeededNodesByRun[event.runId];
      if (nodes != null && nodes.remove(event.nodeId) != null) {
        if (nodes.isEmpty) _hitlNeededNodesByRun.remove(event.runId);
        changed = true;
      }
    }

    if (changed) notifyListeners();
  }

  void _safeNotify() {
    if (_disposed) return;
    notifyListeners();
  }

  /// Emits one [RunEventNotification] on [runEvents]. `id` is unique per
  /// toast (not per run) so a run that raises more than one event over its
  /// lifetime (e.g. started, then later failed) produces distinct toasts.
  void _emitRunEvent(
    RunEventKind kind, {
    required String runId,
    required String pipelineId,
    required int runNumber,
  }) {
    if (_disposed) return;
    _runEventSeq += 1;
    _runEventsController.add(
      RunEventNotification(
        id: '$runId-${kind.name}-$_runEventSeq',
        kind: kind,
        runId: runId,
        pipelineId: pipelineId,
        pipelineName: _pipelineNameFor(pipelineId) ?? pipelineNamePlaceholder,
        runLabel: runIdentityLabel(runNumber: runNumber, runId: runId),
      ),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _runStateSub?.cancel();
    _nodeStateSub?.cancel();
    _connectionSub?.cancel();
    _runEventsController.close();
    _runFailuresController.close();
    _totalNodeCountByRun.clear();
    _completedShortIdsByRun.clear();
    _api.dispose();
    super.dispose();
  }
}

@immutable
class _CurrentNode {
  const _CurrentNode({required this.nodeRunId, required this.name});

  final String nodeRunId;
  final String name;
}
