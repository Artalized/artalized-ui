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

import '../models/audit_patch.dart';
import '../models/dag_snapshot.dart';
import '../models/dag_view.dart';
import '../models/hitl.dart';
import '../models/hitl_draft.dart';
import '../models/incident.dart';
import '../models/node_output.dart';
import '../models/node_run_detail.dart';
import '../models/node_run_scope.dart';
import '../models/node_usage.dart';
import '../models/pipeline_run.dart';
import '../models/run_audit.dart';
import 'pipeline_audit/standing_deep_verdicts.dart';
import 'pipeline_monitor_api_service.dart';

enum MonitorLoadState { idle, loading, ready, error }

/// REQ-UI-113: one level of drill-down below the top-level pipeline -- the
/// sub-run [scope] (a `variable_scope` string, D-1) a pipeline node opened,
/// with the [label] the breadcrumb shows for it.
@immutable
class MonitorScopeLevel {
  const MonitorScopeLevel({required this.scope, required this.label});

  final String scope;
  final String label;
}

// REQ-UI-131: identifies one graph the monitor can show.
typedef _GraphKey = ({String runId, String? scope});

typedef _CachedDagView = ({
  DagSnapshot snapshot,
  Set<String> openGroups,
  bool showSkipped,
  DagView view,
});

/// REQ-UI-096 AC2/AC3: a request to answer the waiting node [nodeId] -- the
/// node is selected, centred on the canvas, the inspector opened on its
/// Thread tab and the reply input focused. [sequence] tells two requests
/// for the same node apart, so a surface that already acted on one request
/// still acts on the next.
@immutable
class MonitorAnswerRequest {
  const MonitorAnswerRequest({required this.nodeId, required this.sequence});

  final String nodeId;
  final int sequence;
}

// Manages the state for the pipeline monitor screen.
// Follows snapshot-then-subscribe: loads the DAG snapshot for the selected
// run, then keeps the snapshot up to date via WebSocket push notifications.
class PipelineMonitorController extends ChangeNotifier {
  PipelineMonitorController({
    required PipelineMonitorApiService service,
    required String projectId,
    required String pipelineId,
    this.initialRunId,
    this.initialNodeId,
    String? projectName,
    Duration hitlPromptFetchTimeout = const Duration(seconds: 10),
  })  : _service = service,
        _projectId = projectId,
        _projectName = projectName ?? projectId,
        _pipelineId = pipelineId,
        _hitlPromptFetchTimeout = hitlPromptFetchTimeout;

  final PipelineMonitorApiService _service;
  final String _projectId;
  final String _projectName;
  final String _pipelineId;
  final Duration _hitlPromptFetchTimeout;

  /// The registered pipeline this monitor shows (the top-level one even while
  /// drilled into a sub-pipeline).
  String get pipelineId => _pipelineId;

  // When set, [initialize] selects this run instead of [runs.first].
  // Passed by [PipelineMonitorScreen] when navigating from the active-run
  // indicator so the correct run is shown rather than the most-recently
  // indexed one.
  final String? initialRunId;

  // REQ-UI-070: when set, [initialize] selects this node (via [selectNode])
  // immediately after the initial run is selected, so a caller landing here
  // from the cross-run incidents backlog opens directly on the failing node's
  // detail pane instead of the DAG overview. Null for every other entry path.
  final String? initialNodeId;

  StreamSubscription<DagNodeStateChange>? _stateChangesSub;
  StreamSubscription<NodeOutputChunk>? _outputChunksSub;
  StreamSubscription<HitlPendingItem>? _hitlPendingSub;
  StreamSubscription<RunStatusChange>? _runStateChangeSub;
  StreamSubscription<HitlPromptChunk>? _hitlPromptSub;
  StreamSubscription<HitlDraft>? _draftUpdatesSub;
  StreamSubscription<Incident>? _incidentCreatedSub;
  StreamSubscription<RunAuditChange>? _runAuditSub;
  StreamSubscription<String>? _integrationChangedSub;

  MonitorLoadState loadState = MonitorLoadState.idle;
  String? error;

  // REQ-BUG-016: set instead of falling back to another run when the project
  // has no run [initialRunId], for example a run of another project.
  String? get runNotInProjectMessage => _runNotInProjectMessage;
  String? _runNotInProjectMessage;

  List<PipelineRun> runs = const [];
  PipelineRun? selectedRun;
  DagSnapshot? dag;

  String? selectedNodeId;
  Map<String, NodeOutput> nodeOutputs = const {};

  // REQ-UI-125 AC-004: whether the desktop inspector is put away to the edge
  // bar while its node stays selected. Session-only (never persisted); it
  // ends when the selection clears and when an answer request re-opens it.
  bool _inspectorCollapsed = false;
  bool get inspectorCollapsed => _inspectorCollapsed;

  // REQ-UI-113: the drill-down path below the top-level pipeline; empty means
  // the canvas shows the top-level DAG. Every live-event filter compares
  // against [activeScope] by exact equality (D-6).
  List<MonitorScopeLevel> _scopeStack = const [];
  List<MonitorScopeLevel> get scopeStack => _scopeStack;

  // The scope whose nodes the canvas currently shows: the bare run id at the
  // top level, otherwise the innermost opened sub-run's scope.
  String? get activeScope {
    final runId = selectedRun?.id;
    if (_scopeStack.isNotEmpty) {
      return _scopeStack.last.scope;
    }
    return runId;
  }

  // Breadcrumb segments, top level first: [pipeline name, ...opened levels].
  List<String> get breadcrumbLabels =>
      [_pipelineId, ..._scopeStack.map((level) => level.label)];

  bool get isInSubPipeline => _scopeStack.isNotEmpty;

  // REQ-UI-131: the open groups of every run and scope shown so far. The sets
  // are replaced, never changed, so the view cache can compare them by
  // identity. [_shownGraph] names the graph [dag] holds; it differs from the
  // selection while another run or scope is still loading.
  final Map<_GraphKey, Set<String>> _openGroupsByGraph = {};
  _GraphKey? _shownGraph;

  /// The names of the open groups of the graph on screen.
  Set<String> get openGroups => _openGroupsByGraph[_shownGraph] ?? const {};

  /// Opens the group [name], or closes it when it is open.
  void toggleGroup(String name) {
    final graph = _shownGraph;
    if (graph == null) {
      return;
    }
    final open = openGroups;
    _openGroupsByGraph[graph] = open.contains(name)
        ? open.difference({name})
        : {...open, name};
    notifyListeners();
  }

  // Shows [snapshot] as the graph of the active scope. The groups to open are
  // chosen the first time only, so a live run never rearranges itself. A node
  // that stays selected across a run switch is shown in the new run as well.
  void _showLoadedDag(DagSnapshot snapshot) {
    dag = snapshot;
    final graph = (runId: snapshot.runId, scope: activeScope);
    _shownGraph = graph;
    _openGroupsByGraph.putIfAbsent(graph, () => groupsToOpenAtLoad(snapshot));
    final nodeId = selectedNodeId;
    if (nodeId != null) {
      _openGroupsHolding(nodeId);
    }
  }

  // Opens every group that holds [nodeId]. Returns whether one was closed.
  bool _openGroupsHolding(String nodeId) {
    final graph = _shownGraph;
    final snapshot = dag;
    if (graph == null || snapshot == null) {
      return false;
    }
    final holding = groupsHolding(snapshot, nodeId);
    final changed = !openGroups.containsAll(holding);
    if (changed) {
      _openGroupsByGraph[graph] = {...openGroups, ...holding};
    }
    return changed;
  }

  _CachedDagView? _cachedView;

  /// What the monitor draws of [dag], or null before a run is loaded. Returns
  /// the same object until the snapshot, the open groups or [showSkipped]
  /// changes, so a renderer can skip its layout while output streams in.
  DagView? dagViewWith({required bool showSkipped}) {
    final snapshot = dag;
    if (snapshot == null) {
      return null;
    }
    final open = openGroups;
    final cached = _cachedView;
    if (cached != null &&
        identical(cached.snapshot, snapshot) &&
        identical(cached.openGroups, open) &&
        cached.showSkipped == showSkipped) {
      return cached.view;
    }
    final view = buildDagView(
      snapshot,
      openGroups: open,
      showSkipped: showSkipped,
    );
    _cachedView = (
      snapshot: snapshot,
      openGroups: open,
      showSkipped: showSkipped,
      view: view,
    );
    return view;
  }

  // True when the backing service can serve a sub-run's DAG.
  bool get supportsSubPipelineDrillDown => _service is MonitorScopedDagSource;

  // Whether a live event's `variable_scope` belongs to the canvas now shown.
  bool _belongsToActiveScope(String? variableScope) {
    final runId = selectedRun?.id;
    final scope = activeScope;
    if (runId == null || scope == null) {
      return false;
    }
    return belongsToExactScope(variableScope, scope, runId);
  }

  // REQ-BUG-031: the node run id of each node of a drilled-in sub-pipeline,
  // keyed by DAG node id; empty at the top level, where [nodeRunDetails] carries
  // them.
  Map<String, String> _scopedNodeRunIds = const {};

  // REQ-BUG-031: the node run the selected node's skill resolves through. A
  // live transition names it first; otherwise the run's `runs.get` rows do (the
  // run's own node runs at the top level, the sub-run's rows once drilled in).
  // Null for a node that has not run, which has nothing to name.
  String? nodeRunIdFor(DagNode node) =>
      node.nodeRunId ??
      (isInSubPipeline
          ? _scopedNodeRunIds[node.id]
          : nodeRunDetails[node.id]?.nodeRunId);

  // REQ-UI-036: per-node-run runtime detail (status timeline + resolved
  // inputs) keyed by DAG node id. Populated only when the backing service can
  // provide it (WebSocket / demo); empty for lightweight fakes. Refreshed on
  // the same triggers as [nodeOutputs] so a node's timeline and inputs appear
  // as soon as it starts and finalise when it completes.
  Map<String, NodeRunDetail> nodeRunDetails = const {};

  // REQ-PIPELINE-076: the server-computed run-level usage total (`usage_total`
  // on the `runs.get` `run` payload), NEVER re-summed client-side. Null when
  // the server reports nothing (no node reported usage yet) or when the
  // backing service does not mix in [MonitorRunUsageSource].
  NodeUsage? runUsageTotal;

  // REQ-PIPELINE-107: what the latest `runs.get` says about audits -- the
  // recorded per-run audit (null when the run was launched without one) and the
  // identity of each node per sub-run scope. Empty for a service that does not
  // mix in [MonitorRunAuditSource].
  RunAuditSnapshot auditSnapshot = RunAuditSnapshot.empty;
  RunAudit? get runAudit => auditSnapshot.audit;

  // REQ-UI-138: the deep audit verdicts that stand for the pipeline's current
  // node definitions, by node identity; the graph's badges show them.
  Map<String, List<AuditVerdictMark>> _standingDeepVerdicts = const {};
  late final _deepVerdictLoader = StandingDeepVerdictLoader(
    service: _service,
    pipelineId: _pipelineId,
  );
  Timer? _deepAuditPollTimer;

  // REQ-PIPELINE-109: the patches of findings that rest on the selected run,
  // oldest first; empty for a server that makes none.
  List<AuditPatch> runAuditPatches = const [];
  bool _isDisposed = false;
  int _deepVerdictSequence = 0;
  static const _deepAuditPollInterval = Duration(seconds: 10);

  // REQ-SERVER-028: incidents recorded for the selected run, loaded lazily the
  // first time a failed node is selected (see [_loadIncidentsIfNeeded]) so
  // services / mock fixtures that never surface a failure are never asked for
  // incidents. Empty when the backing service does not mix in
  // [MonitorIncidentSource]. Incidents are strictly supplementary: any fetch
  // failure leaves this list empty and must never break the monitor.
  List<Incident> _incidents = const [];
  List<Incident> get incidents => _incidents;

  // One incidents.list per selected run: the response covers every node of
  // the run, so re-selecting another failed node needs no second fetch.
  bool _incidentsFetchIssued = false;

  // Accumulated live output per node while that node is running.
  final Map<String, StringBuffer> _liveOutputBuffers = {};

  // Pending HITL items keyed by nodeId (stable DAG id). Populated by server push.
  final Map<String, HitlPendingItem> hitlPendingItems = {};

  // Accumulated HITL prompt text per node id. Buffer is fed by the
  // hitlPromptChunks stream so the monitor detail pane can show the
  // streamed prompt alongside the inline input area (REQ-UI-044). Nodes are
  // keyed by stable DAG id (matches hitlPendingItems).
  final Map<String, StringBuffer> _hitlPromptBuffers = {};

  // Tracks which node ids have already had `fetchPrompt` issued for this
  // controller lifetime, so re-selecting the same node does not re-request
  // the prompt every time the user clicks the tile.
  final Set<String> _hitlPromptRequested = {};

  // Node ids whose prompt buffer has received its final chunk (`isFinal`). The
  // `hitlPromptChunks` stream is shared across every surface that calls
  // `fetchPrompt` (the monitor pane AND the pushed node-thread screen). When a
  // second fetch for an already-complete prompt begins streaming — e.g. the
  // thread screen re-fetches the open turn — its first chunk resets the buffer
  // instead of appending, so the prompt is replaced rather than doubled
  // (bug-008).
  final Set<String> _hitlPromptComplete = {};

  // Per-node error state for HITL prompt streaming (FB-002). Set when the
  // prompt-chunk subscription emits an error or when the fetch timeout fires
  // without any chunks arriving. The screen reads this via [hitlPromptErrorFor]
  // to render a retry affordance instead of the indefinite "Loading prompt…".
  final Map<String, String> _hitlPromptError = {};

  // Raw error/exception text for the same key, kept separate from the
  // sentence in [_hitlPromptError] so the view can render the sentence with
  // a Details affordance rather than concatenating the raw error into it.
  final Map<String, Object> _hitlPromptErrorDetails = {};

  // Pending timeout timers for in-flight prompt fetches, keyed by nodeId.
  // Cancelled when the first chunk arrives for the node or when a retry is
  // issued. Fires after [_hitlPromptFetchTimeout] without any chunks.
  final Map<String, Timer> _hitlPromptTimeoutTimers = {};

  // Tracks nodes for which at least one draft has been confirmed by the server
  // (REQ-UI-045 AC-004 — Accept button is disabled until a draft exists).
  final Map<String, bool> _hitlDraftPublished = {};

  // Current draft per node id (keyed by stable DAG id). Populated by
  // `hitl.draft` (initial read) and `draft_updated` (live push) events.
  // Cleared when the node leaves the `hitlNeeded` state (AC-006).
  final Map<String, HitlDraft> _currentDrafts = {};

  // Tracks which node ids have already had `fetchDraft` issued. Cleared on
  // state transition so a new HITL run for the same node re-fetches.
  final Set<String> _hitlDraftFetched = {};

  // Tracks nodes for which fetchDraft has completed at least once (with any
  // result). Used to distinguish "server said no draft yet" from "draft
  // endpoint never queried" so the _hasSentMessage fallback only activates
  // for simple HITL gates where the draft endpoint is never invoked.
  final Set<String> _hitlDraftChecked = {};

  // Tracks nodes with a checkHitlDraft call currently in flight, so a
  // concurrent call (e.g. from a rebuild-triggered addPostFrameCallback) does
  // not overwrite _fetchDraftCompleter and silently abandon the first call.
  final Set<String> _hitlDraftCheckInFlight = {};

  // Tracks nodes for which requestDraftFetch has already been issued in this
  // controller lifetime, preventing duplicate fetches on re-selection.
  final Set<String> _hitlDraftFetchRequested = {};

  String liveOutputFor(String nodeId) =>
      _liveOutputBuffers[nodeId]?.toString() ?? '';

  String hitlPromptFor(String nodeId) =>
      _hitlPromptBuffers[nodeId]?.toString() ?? '';

  // Returns the latest error encountered while streaming the HITL prompt for
  // [nodeId], or null if no error has been recorded. The screen uses this to
  // render an error/retry state instead of the loading placeholder (FB-002).
  String? hitlPromptErrorFor(String nodeId) => _hitlPromptError[nodeId];

  Object? hitlPromptErrorDetailsFor(String nodeId) =>
      _hitlPromptErrorDetails[nodeId];

  // Returns the current draft for [nodeId], or null when no draft has been
  // published yet (shows the placeholder panel per AC-003).
  HitlDraft? draftFor(String nodeId) => _currentDrafts[nodeId];

  // The prompt-chunk stream from the underlying service. Exposed so callers
  // that need to react to streamed prompt content (the inline HITL input
  // area, integration tests) can subscribe without reaching into the service.
  Stream<HitlPromptChunk> get hitlPromptChunks => _service.hitlPromptChunks;

  Future<void> initialize() async {
    loadState = MonitorLoadState.loading;
    error = null;
    _runNotInProjectMessage = null;
    notifyListeners();

    try {
      await _service.initialize(_projectId, _pipelineId);
      runs = await _service.listRuns();
      // Subscriptions are set up BEFORE subscribeRun so that server-replayed
      // events (e.g. hitl.pending replay on run-scope subscribe — see
      // server _replay_pending_hitl_items_for_run) land on live listeners.
      // Broadcast streams drop events when no listener is attached at the
      // moment of add(); if subscriptions were set up after _selectRunInternal
      // the replay messages could arrive in the same event-loop tick as
      // runs_subscribed (before the microtask for subscribeRun completion
      // runs) and be silently lost.
      _subscribeToStateChanges();
      _subscribeToOutputChunks();
      _subscribeToHitlPending();
      _subscribeToRunStateChanges();
      _subscribeToHitlPromptChunks();
      _subscribeToDraftUpdates();
      _subscribeToIncidentCreated();
      _subscribeToRunAudit();
      _subscribeToIntegrationChanges();
      final requestedRunId = initialRunId;
      final preferred = requestedRunId == null
          ? runs.firstOrNull
          : await _findRun(requestedRunId);
      if (requestedRunId != null && preferred == null) {
        _runNotInProjectMessage =
            'This run is not part of project "$_projectName". Switch to the '
            'project it belongs to and open it there.';
        error = _runNotInProjectMessage;
        loadState = MonitorLoadState.error;
        notifyListeners();
        return;
      }
      if (preferred != null) {
        runs = _including(preferred, runs);
        await _selectRunInternal(preferred);
        final nodeId = initialNodeId;
        if (nodeId != null) {
          selectNode(nodeId);
        }
      }
      loadState = MonitorLoadState.ready;
    } catch (e) {
      error = e.toString();
      loadState = MonitorLoadState.error;
    }

    notifyListeners();
  }

  Future<PipelineRun?> _findRun(String runId) async {
    final listed = runs.where((run) => run.id == runId).firstOrNull;
    if (listed != null) return listed;
    final service = _service;
    return service is MonitorRunLookupSource
        ? (service as MonitorRunLookupSource).findRun(runId)
        : null;
  }

  // [listed] with [run], which may be older than the page the list holds.
  static List<PipelineRun> _including(PipelineRun run, List<PipelineRun> listed) =>
      listed.any((entry) => entry.id == run.id) ? listed : [...listed, run];

  // bug-010 candidate 4: re-fetches the run list without disturbing the
  // current selection or load state, so a run started elsewhere appears in
  // the selector without recreating the tab. Best-effort: a failure here is
  // silently dropped rather than surfaced as a load error, since the
  // monitor is otherwise working fine.
  Future<void> _refreshRuns() async {
    try {
      final listed = await _service.listRuns();
      final selected = selectedRun;
      runs = selected == null ? listed : _including(selected, listed);
      // REQ-PIPELINE-107 bug-011: the refreshed list holds new objects, so
      // re-resolve the selection by id to keep [selectedRun] one of [runs].
      final currentId = selectedRun?.id;
      for (final run in runs) {
        if (run.id == currentId) {
          selectedRun = run;
        }
      }
      notifyListeners();
    } catch (_) {
      // Best-effort background refresh; the next event retries.
    }
  }

  Future<void> selectRun(PipelineRun run) async {
    if (selectedRun?.id == run.id) {
      return;
    }
    loadState = MonitorLoadState.loading;
    notifyListeners();
    try {
      await _selectRunInternal(run);
      loadState = MonitorLoadState.ready;
    } catch (e) {
      error = e.toString();
      loadState = MonitorLoadState.error;
    }
    notifyListeners();
  }

  void selectNode(String nodeId) {
    // REQ-UI-131: a group closed since the node was selected opens again.
    final openedGroup = _openGroupsHolding(nodeId);
    if (selectedNodeId == nodeId) {
      if (openedGroup) {
        notifyListeners();
      }
      return;
    }
    selectedNodeId = nodeId;
    if (_answerRequest?.nodeId != nodeId) {
      _answerRequest = null;
    }
    _loadNodeOutputsIfNeeded(nodeId);
    _loadIncidentsIfNeeded(nodeId);
    notifyListeners();
  }

  // REQ-SERVER-028: incidents recorded for [nodeId] in the selected run. The
  // server stores the incident's node_id as the stable DAG node id (the same
  // id the snapshot keys nodes by), so a direct match suffices; callers pass
  // the selected DAG node's id. Run-level incidents (null node_id) are not
  // attributed to any node and are excluded here.
  List<Incident> incidentsForNode(String nodeId) => _incidents
      .where((incident) => incident.nodeId == nodeId)
      .toList(growable: false);

  // Sends `incidents.resolve` for [incidentId] and swaps the returned
  // (resolved) incident into [incidents] so the failure-detail pane flips its
  // state chip without a refetch. Throws on service failure so the caller can
  // clear its busy state; a no-op when the service cannot surface incidents.
  Future<void> resolveIncident(int incidentId) async {
    final service = _service;
    if (service is! MonitorIncidentSource) {
      return;
    }
    final resolved =
        await (service as MonitorIncidentSource).resolveIncident(incidentId);
    _incidents = [
      for (final incident in _incidents)
        incident.id == resolved.id ? resolved : incident,
    ];
    notifyListeners();
  }

  // REQ-SERVER-028: lazily fetch the selected run's incidents the first time
  // a FAILED node is selected. Deliberately narrow triggering — a run with no
  // failed node selected never sends `incidents.list` — so the monitor's
  // startup request sequence is unchanged for every existing flow (mock
  // fixtures answer a strict request order). The fetch is fire-and-forget:
  // it is never part of monitor readiness, and a service/mock that never
  // answers (or answers with an error frame) simply leaves the list empty.
  void _loadIncidentsIfNeeded(String nodeId) {
    final service = _service;
    if (service is! MonitorIncidentSource) {
      return;
    }
    final run = selectedRun;
    if (run == null || _incidentsFetchIssued) {
      return;
    }
    if (dag?.stateOf(nodeId) != DagNodeState.failed) {
      return;
    }
    _incidentsFetchIssued = true;
    unawaited(
      _refreshIncidents(service as MonitorIncidentSource, run.id),
    );
  }

  // REQ-UI-091 AC 4: the bottom panel's run-scoped Incidents pane needs the
  // selected run's total incident count regardless of which node (if any) is
  // currently selected -- unlike [_loadIncidentsIfNeeded] above, which stays
  // deliberately narrow (only a failed node selection triggers a fetch) so
  // every pre-existing flow's request sequence is unchanged. Called from the
  // pane's own `initState`; a no-op once the run's one fetch has already
  // been issued.
  void ensureIncidentsLoadedForSelectedRun() {
    final service = _service;
    if (service is! MonitorIncidentSource) {
      return;
    }
    final run = selectedRun;
    if (run == null || _incidentsFetchIssued) {
      return;
    }
    _incidentsFetchIssued = true;
    unawaited(_refreshIncidents(service as MonitorIncidentSource, run.id));
  }

  Future<void> _refreshIncidents(
    MonitorIncidentSource source,
    String runId,
  ) async {
    try {
      final fetched = await source.listIncidents(runId: runId);
      if (selectedRun?.id != runId) {
        return;
      }
      _incidents = fetched;
      notifyListeners();
    } catch (_) {
      // Incidents are supplementary; a fetch failure must never break the
      // monitor. The list stays empty and the pane omits the incident block.
    }
  }

  // REQ-UI-113: the sub-run scopes the pipeline node [nodeId] started (empty
  // before it starts), for the Open sub-pipeline action and branch picker.
  List<String> subRunScopesOf(String nodeId) {
    for (final node in dag?.nodes ?? const <DagNode>[]) {
      if (node.id == nodeId) {
        return node.subRunScopes;
      }
    }
    return const [];
  }

  // REQ-UI-113: steps the canvas into the sub-pipeline the started pipeline
  // node [nodeId] runs. [scope] picks one branch of a fan-out; it defaults to
  // the node's only scope. Does nothing for a node that has not started (no
  // scope to open) or a service that cannot serve a scoped DAG.
  Future<void> openSubPipeline(String nodeId, {String? scope}) async {
    final run = selectedRun;
    final scopes = subRunScopesOf(nodeId);
    final chosen = scope ?? (scopes.length == 1 ? scopes.first : null);
    if (run == null || chosen == null || !scopes.contains(chosen)) {
      return;
    }
    if (!supportsSubPipelineDrillDown) {
      return;
    }
    final label = _labelForNode(nodeId);
    await _loadScope([
      ..._scopeStack,
      MonitorScopeLevel(
        scope: chosen,
        label: scopes.length > 1 ? '$label #${scopes.indexOf(chosen) + 1}' : label,
      ),
    ]);
  }

  // REQ-UI-116: the Agent Watchdog repair runs of the failed node [nodeId],
  // one per recovery attempt (empty when the watchdog never ran for it).
  List<DagRepairRun> repairRunsOf(String nodeId) {
    for (final node in dag?.nodes ?? const <DagNode>[]) {
      if (node.id == nodeId) {
        return node.repairRuns;
      }
    }
    return const [];
  }

  // REQ-UI-116: steps the canvas into the repair run the Agent Watchdog started
  // for the failed node [nodeId]. [scope] picks one attempt; it defaults to the
  // latest. The scope-bar label reads "Agent Watchdog repair, attempt N".
  Future<void> openRepairRun(String nodeId, {String? scope}) async {
    final run = selectedRun;
    final repairs = repairRunsOf(nodeId);
    if (run == null || repairs.isEmpty || !supportsSubPipelineDrillDown) {
      return;
    }
    final chosen = scope == null
        ? repairs.last
        : repairs.where((repair) => repair.scope == scope).firstOrNull;
    if (chosen == null) {
      return;
    }
    final itemSuffix = chosen.itemKey == null ? '' : ' (${chosen.itemKey})';
    await _loadScope([
      ..._scopeStack,
      MonitorScopeLevel(scope: chosen.scope, label: '${chosen.label}$itemSuffix'),
    ]);
  }

  // REQ-UI-113: returns the canvas to breadcrumb level [depth] (0 is the
  // top-level pipeline, 1 the first opened sub-pipeline, ...).
  Future<void> navigateToScopeLevel(int depth) async {
    if (depth < 0 || depth >= _scopeStack.length + 1 ||
        depth == _scopeStack.length) {
      return;
    }
    await _loadScope(_scopeStack.sublist(0, depth));
  }

  String _labelForNode(String nodeId) {
    for (final node in dag?.nodes ?? const <DagNode>[]) {
      if (node.id == nodeId) {
        return node.label;
      }
    }
    return nodeId;
  }

  // Swaps the canvas to the DAG of [target]'s innermost scope. A failed fetch
  // (for example `scope_not_found`) leaves the current level untouched and
  // surfaces the message through [scopeError].
  Future<void> _loadScope(List<MonitorScopeLevel> target) async {
    final run = selectedRun;
    if (run == null) {
      return;
    }
    scopeError = null;
    try {
      final DagSnapshot snapshot;
      if (target.isEmpty) {
        snapshot = await _service.getDag(run.id);
      } else {
        snapshot = await (_service as MonitorScopedDagSource)
            .getScopedDag(run.id, target.last.scope);
      }
      _scopeStack = List.unmodifiable(target);
      _resetScopeBoundState();
      if (target.isEmpty) {
        nodeOutputs = await _service.getNodeOutputs(run.id);
        nodeRunDetails = await _fetchNodeRunDetails(run.id);
        _showLoadedDag(
          _withDeepVerdicts(
            _withUsageFromDetails(_withDerivedSkips(snapshot), nodeRunDetails),
          ),
        );
      } else {
        // `runs.get` outputs and usage are keyed by bare node id and cannot
        // be told apart across scopes, so a sub-pipeline view starts from the
        // scoped snapshot and live scope-matched events only.
        nodeOutputs = const {};
        nodeRunDetails = const {};
        _showLoadedDag(_withDeepVerdicts(_withDerivedSkips(snapshot)));
      }
      _scopedNodeRunIds = target.isEmpty
          ? const {}
          : await _fetchScopedNodeRunIds(run.id, target.last.scope,
              rereadRun: true);
    } catch (e) {
      scopeError = e.toString();
    }
    notifyListeners();
  }

  // REQ-UI-113 AC-003: a pipeline node's urgency badge rolls up the whole
  // subtree beneath it, but live events for deeper scopes are not applied to
  // this canvas. Rather than re-deriving the server's precedence
  // (waiting_for_input > failed > running) client-side, an event for a strict
  // descendant of the shown scope re-reads the current level's `runs.dag` and
  // takes only the roll-up fields from it, leaving live node states alone.
  // Concurrent triggers coalesce into one trailing refresh.
  bool _urgencyRefreshRunning = false;
  bool _urgencyRefreshPending = false;

  void _noteDescendantEvent(String? variableScope) {
    final scope = activeScope;
    if (variableScope == null || scope == null ||
        !variableScope.startsWith('$scope/')) {
      return;
    }
    if (_urgencyRefreshRunning) {
      _urgencyRefreshPending = true;
      return;
    }
    unawaited(_refreshSubtreeUrgency());
  }

  Future<void> _refreshSubtreeUrgency() async {
    _urgencyRefreshRunning = true;
    try {
      do {
        _urgencyRefreshPending = false;
        final run = selectedRun;
        final scopeAtStart = activeScope;
        if (run == null || scopeAtStart == null) {
          break;
        }
        final DagSnapshot fresh;
        if (_scopeStack.isEmpty) {
          fresh = await _service.getDag(run.id);
        } else {
          fresh = await (_service as MonitorScopedDagSource)
              .getScopedDag(run.id, scopeAtStart);
        }
        final current = dag;
        if (activeScope != scopeAtStart || current == null) {
          continue;
        }
        dag = _withRolledUpUrgency(current, fresh);
        notifyListeners();
      } while (_urgencyRefreshPending);
    } catch (_) {
      // A failed refresh keeps the previous badge; the next event retries.
    } finally {
      _urgencyRefreshRunning = false;
    }
  }

  DagSnapshot _withRolledUpUrgency(DagSnapshot current, DagSnapshot fresh) {
    final freshById = {for (final node in fresh.nodes) node.id: node};
    return current.copyWith(
      nodes: [
        for (final node in current.nodes)
          if (node.kind == DagNodeKind.pipeline && freshById[node.id] != null)
            node.copyWith(
              subRunUrgency: freshById[node.id]!.subRunUrgency,
              clearSubRunUrgency: freshById[node.id]!.subRunUrgency == null,
              subRunScopes: freshById[node.id]!.subRunScopes,
              repairRuns: freshById[node.id]!.repairRuns,
            )
          // REQ-UI-116: a repair run of a failed node starts below this level,
          // so the roll-up also refreshes every node's repair-run list.
          else if (freshById[node.id] != null)
            node.copyWith(repairRuns: freshById[node.id]!.repairRuns)
          else
            node,
      ],
    );
  }

  // Message of the last failed scope navigation, null otherwise.
  String? scopeError;

  // State keyed by DAG node id is only meaningful inside the scope it was
  // collected in, so it is dropped whenever the canvas changes scope.
  void _resetScopeBoundState() {
    selectedNodeId = null;
    _inspectorCollapsed = false;
    _resetNodeKeyedState();
  }

  // The node-keyed state shared by a scope change and a run switch, so the two
  // reset exactly the same fields. A run switch keeps the node selection.
  void _resetNodeKeyedState() {
    _answerRequest = null;
    _liveOutputBuffers.clear();
    hitlPendingItems.clear();
    _hitlPromptBuffers.clear();
    _hitlPromptRequested.clear();
    _hitlPromptComplete.clear();
    _hitlPromptError.clear();
    _hitlPromptErrorDetails.clear();
    for (final t in _hitlPromptTimeoutTimers.values) {
      t.cancel();
    }
    _hitlPromptTimeoutTimers.clear();
    _hitlDraftPublished.clear();
    _hitlDraftChecked.clear();
    _hitlDraftCheckInFlight.clear();
    _currentDrafts.clear();
    _hitlDraftFetchRequested.clear();
  }

  void clearNodeSelection() {
    selectedNodeId = null;
    _inspectorCollapsed = false;
    _answerRequest = null;
    notifyListeners();
  }

  /// REQ-UI-125 AC-004: puts the inspector away to its edge bar. The node
  /// stays selected, and selecting another node keeps the inspector away.
  void collapseInspector() {
    if (_inspectorCollapsed) return;
    _inspectorCollapsed = true;
    notifyListeners();
  }

  /// REQ-UI-125 AC-004: brings the collapsed inspector back.
  void expandInspector() {
    if (!_inspectorCollapsed) return;
    _inspectorCollapsed = false;
    notifyListeners();
  }

  // REQ-UI-096 AC2/AC3: held as state rather than fired as a one-shot event.
  // The canvas, the inspector's tab bar and the reply composer each act on it
  // whenever they are (re)built and can act -- the composer typically mounts
  // a frame or more after the request, once the inspector and its Thread tab
  // exist -- so the order in which those surfaces appear no longer decides
  // whether the request lands. Cleared once the reply input has taken focus,
  // or when the selection moves to another node or run.
  MonitorAnswerRequest? _answerRequest;
  int _answerSequence = 0;

  MonitorAnswerRequest? get answerRequest => _answerRequest;

  /// Selects [nodeId] and asks every surface to bring its reply composer
  /// forward: centre the node, open the inspector on Thread, focus the input.
  void requestAnswer(String nodeId) {
    selectNode(nodeId);
    // REQ-UI-125 AC-004: every inspector-targeting action funnels through
    // here, so re-opening a collapsed inspector once covers them all.
    _inspectorCollapsed = false;
    _answerSequence++;
    _answerRequest = MonitorAnswerRequest(
      nodeId: nodeId,
      sequence: _answerSequence,
    );
    notifyListeners();
  }

  /// Called by the reply composer once its input holds focus for [sequence];
  /// the last step of an answer request, so the request ends here.
  void completeAnswerRequest(int sequence) {
    if (_answerRequest?.sequence != sequence) {
      return;
    }
    _answerRequest = null;
  }

  // Returns true while a run is active (running or paused — not yet ended).
  // REQ-SERVER-037: `paused` counts as active so Stop stays available on a
  // paused run (AC 3: "can be cancelled afterwards") and Restart, which only
  // needs no run currently active, stays disabled rather than letting a
  // second run launch over a merely-paused one.
  bool get hasActiveRun =>
      selectedRun?.status == 'running' || selectedRun?.status == 'paused';

  // REQ-UI-083: Stop is only meaningful while the backing service can
  // actually cancel a run AND a run is active. Feature-detects
  // [MonitorRunControlSource] rather than widening the core service
  // interface -- lightweight fakes that never implement it simply report
  // this false, which task-08's Stop control reads to disable itself.
  bool get canStopRun => _service is MonitorRunControlSource && hasActiveRun;

  // REQ-SERVER-037: Pause is available while the service supports run
  // control and the selected run is actually `running` (not merely active --
  // a paused run cannot be paused again).
  bool get canPauseRun =>
      _service is MonitorRunControlSource && selectedRun?.status == 'running';

  // REQ-SERVER-037: mirrors [canPauseRun] for the `paused` status.
  bool get canResumeRun =>
      _service is MonitorRunControlSource && selectedRun?.status == 'paused';

  // REQ-UI-083: Restart re-uses the existing PipelineLauncherScreen trigger
  // path (there is no dedicated wire call), so it only needs no run to
  // currently be active -- unlike [canStopRun] it does not depend on the
  // service implementing any particular capability.
  bool get canRestartRun => !hasActiveRun;

  // REQ-UI-083: surfaces a [cancelSelectedRun] (and, per REQ-SERVER-037,
  // [pauseSelectedRun] / [resumeSelectedRun]) failure to the UI without
  // throwing -- these are best-effort controls, not a critical path, so a
  // failed call should not crash the monitor screen.
  String? runControlError;

  // Sends `runs.cancel` for [selectedRun] when the backing service supports
  // it (see [canStopRun]). A no-op when it does not, or when no run is
  // selected. Does not refetch the DAG on success -- the server's own
  // `node_run_state_changed`/`run_state_changed` pushes, already subscribed
  // via [_stateChangesSub]/[_runStateChangeSub], refresh it.
  Future<void> cancelSelectedRun() async {
    final service = _service;
    final run = selectedRun;
    if (service is! MonitorRunControlSource || run == null) {
      return;
    }
    runControlError = null;
    try {
      await (service as MonitorRunControlSource).cancelRun(run.id);
    } catch (e) {
      runControlError = e.toString();
    }
    notifyListeners();
  }

  // REQ-SERVER-037: sends `runs.pause` for [selectedRun] when the backing
  // service supports it (see [canPauseRun]). Mirrors [cancelSelectedRun]:
  // does not refetch on success, since the server's own `run_state_changed`
  // push refreshes the view.
  Future<void> pauseSelectedRun() async {
    final service = _service;
    final run = selectedRun;
    if (service is! MonitorRunControlSource || run == null) {
      return;
    }
    runControlError = null;
    try {
      await (service as MonitorRunControlSource).pauseRun(run.id);
    } catch (e) {
      runControlError = e.toString();
    }
    notifyListeners();
  }

  // REQ-SERVER-037: mirrors [pauseSelectedRun] for `runs.resume`.
  Future<void> resumeSelectedRun() async {
    final service = _service;
    final run = selectedRun;
    if (service is! MonitorRunControlSource || run == null) {
      return;
    }
    runControlError = null;
    try {
      await (service as MonitorRunControlSource).resumeRun(run.id);
    } catch (e) {
      runControlError = e.toString();
    }
    notifyListeners();
  }

  // Triggers a new pipeline run and refreshes the run list.
  // No-op if a run is already active.
  Future<void> triggerRun() async {
    if (hasActiveRun) {
      return;
    }
    try {
      await _service.triggerRun();
      // Reload the run list so the new run appears in the selector.
      runs = await _service.listRuns();
      if (runs.isNotEmpty) {
        await _selectRunInternal(runs.first);
      }
    } catch (e) {
      error = e.toString();
    }
    notifyListeners();
  }

  // Sends `hitl.get` for the given node. Prompt chunks are delivered via
  // [hitlPromptChunks]; callers subscribe to that stream before calling this.
  Future<void> fetchPrompt(String runId, String nodeRunId) =>
      _service.fetchPrompt(runId, nodeRunId);

  // Sends `hitl.respond.message` with [response] text and waits for server ack.
  // The node stays paused; use [respondToHitlAccept] to finalise.
  Future<void> respondToHitlMessage(
    String runId,
    String nodeRunId,
    String response, {
    int turnIndex = 0,
  }) =>
      _service.respondToHitlMessage(runId, nodeRunId, response, turnIndex: turnIndex);

  // Sends `hitl.respond.accept` and waits for server ack.
  // Resolves the HITL item and resumes downstream nodes.
  Future<void> respondToHitlAccept(String runId, String nodeRunId, {int turnIndex = 0}) =>
      _service.respondToHitlAccept(runId, nodeRunId, turnIndex: turnIndex);

  // Returns true when at least one draft has been confirmed for [nodeId].
  // Used by the Accept button gating (REQ-UI-045 AC-004).
  bool hasDraftFor(String nodeId) => _hitlDraftPublished[nodeId] ?? false;

  // Returns true when fetchDraft has completed at least once for [nodeId]
  // (regardless of the result). Allows the screen to distinguish "server
  // said no draft yet" from "draft endpoint never queried".
  bool hasDraftCheckRespondedFor(String nodeId) =>
      _hitlDraftChecked.contains(nodeId);

  // Issues `node_run.draft.get` for [nodeId] and updates [hasDraftFor] if the
  // server confirms a draft exists. No-op if the pending item or selected run
  // is not yet available. Safe to call multiple times — once [hasDraftFor]
  // is true, subsequent calls skip the network request. Concurrent calls for
  // the same node are deduplicated via [_hitlDraftCheckInFlight] to prevent
  // the shared _fetchDraftCompleter slot from being overwritten.
  Future<void> checkHitlDraft(String nodeId) async {
    if (_hitlDraftPublished[nodeId] == true) {
      return;
    }
    await _fetchDraftInternal(nodeId);
  }

  // Re-fetches draft content regardless of whether a draft was already
  // confirmed. Used after Send to get the latest agent revision.
  Future<void> refreshDraft(String nodeId) async {
    await _fetchDraftInternal(nodeId);
  }

  Future<void> _fetchDraftInternal(String nodeId) async {
    if (_hitlDraftCheckInFlight.contains(nodeId)) {
      return;
    }
    final pending = hitlPendingItems[nodeId];
    final run = selectedRun;
    if (pending == null || run == null) {
      return;
    }
    _hitlDraftCheckInFlight.add(nodeId);
    try {
      await _service.fetchDraft(run.id, pending.nodeRunId);
      _hitlDraftChecked.add(nodeId);
      // Draft arrival is handled by _subscribeToDraftUpdates which sets
      // _hitlDraftPublished and calls notifyListeners once the event lands.
    } catch (e) {
      // Draft check is best-effort; a failure does not block the HITL flow.
    } finally {
      _hitlDraftCheckInFlight.remove(nodeId);
    }
  }

  @override
  void dispose() {
    _stateChangesSub?.cancel();
    _outputChunksSub?.cancel();
    _hitlPendingSub?.cancel();
    _runStateChangeSub?.cancel();
    _hitlPromptSub?.cancel();
    _draftUpdatesSub?.cancel();
    _incidentCreatedSub?.cancel();
    _runAuditSub?.cancel();
    _deepAuditPollTimer?.cancel();
    _isDisposed = true;
    _integrationChangedSub?.cancel();
    for (final t in _hitlPromptTimeoutTimers.values) {
      t.cancel();
    }
    _hitlPromptTimeoutTimers.clear();
    _service.dispose();
    super.dispose();
  }

  // Idempotently requests the HITL prompt for [nodeId] so the monitor
  // detail pane can render it inline. The pending-item map carries the
  // node_run_id, which the server needs to route the prompt chunks. If
  // the item isn't yet known (the broadcast races with node selection),
  // the request is skipped; [_subscribeToHitlPending] re-invokes this once
  // the pending item arrives (FB-001).
  void ensureHitlPromptFetched(String nodeId) {
    final pending = hitlPendingItems[nodeId];
    if (_hitlPromptRequested.contains(nodeId)) {
      return;
    }
    final run = selectedRun;
    if (pending == null || run == null) {
      return;
    }
    _hitlPromptRequested.add(nodeId);
    _armPromptTimeout(nodeId);
    _service.fetchPrompt(run.id, pending.nodeRunId);
  }

  // Idempotently requests the current draft for [nodeId] via
  // `node_run.draft.get`. The response arrives on [_service.draftUpdates] as
  // a `node_run.draft` event.
  // If the server has no draft yet, no event is emitted and the placeholder
  // panel is shown (AC-003). Cleared on node state transition so a new run
  // for the same node re-fetches (AC-006).
  void ensureHitlDraftFetched(String nodeId) {
    if (_hitlDraftFetched.contains(nodeId)) {
      return;
    }
    final pending = hitlPendingItems[nodeId];
    final run = selectedRun;
    if (pending == null || run == null) {
      return;
    }
    _hitlDraftFetched.add(nodeId);
    _service.fetchDraft(run.id, pending.nodeRunId);
  }

  // Clears any recorded prompt error for [nodeId] and re-issues the fetch.
  // Used by the screen's retry affordance after a stream error or timeout
  // (FB-002).
  void retryHitlPromptFetch(String nodeId) {
    _hitlPromptError.remove(nodeId);
    _hitlPromptErrorDetails.remove(nodeId);
    _hitlPromptRequested.remove(nodeId);
    _hitlPromptTimeoutTimers.remove(nodeId)?.cancel();
    notifyListeners();
    ensureHitlPromptFetched(nodeId);
  }

  void _armPromptTimeout(String nodeId) {
    _hitlPromptTimeoutTimers.remove(nodeId)?.cancel();
    _hitlPromptTimeoutTimers[nodeId] = Timer(_hitlPromptFetchTimeout, () {
      _hitlPromptTimeoutTimers.remove(nodeId);
      final buffer = _hitlPromptBuffers[nodeId];
      if (buffer != null && buffer.isNotEmpty) {
        return;
      }
      _hitlPromptError[nodeId] = 'Timed out waiting for the prompt.';
      _hitlPromptErrorDetails.remove(nodeId);
      notifyListeners();
    });
  }

  // Tracks the run id we hold a run-scope subscription for, so a subsequent
  // selectRun unsubscribes the prior one. node_run_state_changed events are
  // only emitted to run-scope subscribers; without this subscription the
  // monitor would freeze at the initial getDag snapshot.
  String? _subscribedRunId;

  Future<void> _selectRunInternal(PipelineRun run) async {
    final priorSubscribedRunId = _subscribedRunId;
    selectedRun = run;
    _scopeStack = const [];

    // Clear all HITL state that is scoped to a single run. Leaving stale entries
    // causes the input area to show for an already-completed HITL node on the
    // new run, and the old node_run_id to be submitted with the new run_id —
    // producing "HITL item not found" errors on Send/Accept.
    _resetNodeKeyedState();
    // REQ-SERVER-028: incidents are scoped to a run; a newly selected run
    // starts empty and re-fetches on its first failed-node selection.
    _incidents = const [];
    _incidentsFetchIssued = false;
    auditSnapshot = RunAuditSnapshot.empty;
    runAuditPatches = const [];

    // bug-013: `getDag` reads nothing `getNodeOutputs`/`getNodeRunDetails`
    // produce, so it no longer waits on their round-trip. `getNodeOutputs`
    // and `getNodeRunDetails` stay sequential to each other, though:
    // `WebSocketPipelineMonitorApiService.getNodeRunDetails` answers from a
    // cache populated by the `runs.get` frame `getNodeOutputs` itself
    // triggers, so running them concurrently would race
    // `getNodeRunDetails` against a cache that is not yet fresh for this
    // run. `unsubscribeRun`/`subscribeRun` below stay strictly sequential:
    // they are sequencing-sensitive against the server's run-scope
    // subscription state and must not be folded in here either.
    final dagFuture = _service.getDag(run.id);
    nodeOutputs = await _service.getNodeOutputs(run.id);
    nodeRunDetails = await _fetchNodeRunDetails(run.id);
    _showLoadedDag(_withDerivedSkips(await dagFuture));
    // REQ-PIPELINE-076: `runs.dag` does not carry usage; seed each node's
    // initial usage/served model from the `runs.get` detail fetched above so
    // the monitor shows a resumed/reselected run's already-accumulated usage
    // immediately, without waiting for the next live transition.
    dag = _withUsageFromDetails(dag!, nodeRunDetails);
    runUsageTotal = await _fetchRunUsageTotal(run.id);
    auditSnapshot = await _fetchRunAudit(run.id);
    dag = _withDeepVerdicts(dag!);
    // REQ-UI-138: not awaited, so the graph never waits for an audit.
    unawaited(refreshDeepVerdicts());
    if (priorSubscribedRunId != null && priorSubscribedRunId != run.id) {
      try {
        await _service.unsubscribeRun(priorSubscribedRunId);
      } catch (_) {
        // Unsubscribe is best-effort: a stale subscription on the server
        // costs nothing (the run id is unique), and a failure here must
        // not prevent the new subscription below.
      }
      _subscribedRunId = null;
    }
    if (_subscribedRunId != run.id) {
      await _service.subscribeRun(run.id);
      _subscribedRunId = run.id;
    }
  }

  void _loadNodeOutputsIfNeeded(String nodeId) {
    if (nodeOutputs.containsKey(nodeId)) {
      return;
    }
    // Outputs were already eagerly loaded when the run was selected; if the
    // key is genuinely absent the node has no recorded output yet.
  }

  void _subscribeToStateChanges() {
    _stateChangesSub = _service.stateChanges.listen((change) {
      final currentDag = dag;
      final runId = selectedRun?.id;
      if (currentDag == null || change.runId != runId) {
        return;
      }
      // REQ-PIPELINE-030 AC-010 / bug-014 / bug-016: the server broadcasts a
      // state change for every node run of the run, including those inside a
      // subpipeline — the thread view, the running/overview "current node"
      // rows and `art run` all address the node run by id and need them. This
      // listener is the one consumer that maps the frame's node id back onto a
      // DAG node (`withNodeState`), and a node id may legitimately appear on
      // both sides of the boundary, so a colliding subpipeline node would
      // repaint the invoking pipeline's node seconds after the correctly
      // filtered `runs.dag` snapshot rendered it. The predicate belongs here,
      // not in the emitter: dropping at the source destroyed information the
      // other consumers cannot recover.
      if (runId != null && !_belongsToActiveScope(change.variableScope)) {
        _noteDescendantEvent(change.variableScope);
        return;
      }
      // REQ-BUG-021: a fan-out interior node has one node run per item, so a
      // transition of one item folds into that node's per-item executions
      // instead of replacing the node's own state with the last item's.
      final itemKey = change.itemKey;
      final itemNodeRunId = change.nodeRunId;
      if (itemKey != null && itemNodeRunId != null) {
        dag = _withDerivedSkips(
          currentDag.withItemRun(
            change.nodeId,
            DagItemRun(
              nodeRunId: itemNodeRunId,
              nodeId: change.storageNodeId ?? itemNodeRunId,
              itemKey: itemKey,
              state: change.state,
              failureReason: change.failureReason,
              elapsedSeconds: change.elapsedSeconds,
            ),
          ),
        );
        if (change.state.isTerminal && !isInSubPipeline) {
          _requestNodeOutputsRefresh(change.runId);
        }
        notifyListeners();
        return;
      }
      dag = _withDerivedSkips(
        currentDag.withNodeState(
          change.nodeId,
          change.state,
          failureReason: change.failureReason,
          exitCode: change.exitCode,
          elapsedSeconds: change.elapsedSeconds,
          nodeRunId: change.nodeRunId,
          attempt: change.attempt,
          maxRetries: change.maxRetries,
          // REQ-PIPELINE-076 AC-004: usage/served model ride the same
          // attempt-scoped transition so a running node's usage ticks up
          // live, without waiting for completion.
          usage: change.usage,
          servedModel: change.servedModel,
          // REQ-PIPELINE-082 AC-004: invocation count/list ride the same
          // attempt-scoped transition as usage, so the "xN" badge and the
          // per-attempt breakdown tick up live too.
          invocationCount: change.invocationCount,
          invocations: change.invocations,
          // REQ-UI-114: the Agent Watchdog attempt counter, replaced by every
          // transition so "attempt N of M" advances live.
          recovery: change.recovery,
        ),
      );
      // When a node completes and has accumulated live output, promote
      // the buffer into nodeOutputs so the structured display renders
      // even after the live session ends.
      if (change.state == DagNodeState.completed) {
        _promoteLiveOutputToNodeOutput(change.nodeId, currentDag);
        // REQ-UI-058: a node that completes without ever streaming a live
        // output_chunk (e.g. a fast script whose stdout the engine only
        // records at exit, never chunked) has no buffer to promote, yet its
        // output IS persisted server-side. Without this, the detail pane
        // shows "produced no output" for a node that genuinely has output,
        // until the next full run reselect happens to re-fetch it.
        // REQ-UI-114 AC-004: a node the Agent Watchdog just recovered carries
        // its `recovered_by_watchdog` marker only in the persisted output, so
        // it is re-fetched even when a live buffer was promoted above --
        // otherwise the card would lose its recovering state without gaining
        // the recovered badge until a reload.
        final wasRecovering = currentDag.nodes
            .any((node) => node.id == change.nodeId && node.isRecovering);
        final needsPersistedOutput =
            !nodeOutputs.containsKey(change.nodeId) || wasRecovering;
        if (needsPersistedOutput && !isInSubPipeline) {
          _requestNodeOutputsRefresh(change.runId);
        }
      }
      // AC-006: when a node leaves the hitlNeeded state (Accept commits, node
      // fails, or new run started), remove its HITL artifacts so that stale
      // `draft_updated` events for the old node_run_id are not applied to a
      // new panel, and so the draft is re-fetched for the next HITL cycle.
      // The prompt buffer and its fetch-tracking state are cleared too so a
      // subsequent pause on the same node (multi-turn) starts from an empty
      // buffer instead of appending the next turn's prompt onto the previous
      // one (bug-008).
      if (change.state != DagNodeState.hitlNeeded) {
        hitlPendingItems.remove(change.nodeId);
        _currentDrafts.remove(change.nodeId);
        _hitlDraftFetched.remove(change.nodeId);
        _hitlPromptBuffers.remove(change.nodeId);
        _hitlPromptRequested.remove(change.nodeId);
        _hitlPromptComplete.remove(change.nodeId);
        _hitlPromptError.remove(change.nodeId);
        _hitlPromptTimeoutTimers.remove(change.nodeId)?.cancel();
      }
      notifyListeners();
    });
  }

  void _subscribeToOutputChunks() {
    _outputChunksSub = _service.outputChunks.listen((chunk) {
      final runId = selectedRun?.id;
      if (chunk.runId != runId) {
        return;
      }
      // REQ-PIPELINE-030 AC-010 / bug-015: the server broadcasts chunks for
      // every node run of the run, including those inside a subpipeline — the
      // frame's `node_id` is the EMITTING node run's short id, and a node id may
      // legitimately appear on both sides of the boundary. This buffer is keyed
      // by DAG node id, so a colliding subpipeline node's stdout would be
      // appended to, and rendered as, the invoking pipeline's node output. Only
      // this pane's own nodes accumulate here; the sub-run's stream is not
      // dropped at the source, so a thread view opened on that node still
      // receives it. `node_thread_controller` is constructed with a DAG NODE
      // id, not a node run id — it resolves its node run from `hitl.history`
      // and matches on that resolved id, which is how a thread on a node that
      // exists only inside a subpipeline keeps its own sub-scoped stream
      // (bug-017).
      if (runId != null && !_belongsToActiveScope(chunk.variableScope)) {
        return;
      }
      // Single source of truth for a terminal/replayed node: once a TERMINAL
      // node's transcript is folded into nodeOutputs (from the same persisted
      // output_chunks by runs.get), the server's run-scope subscribe replay
      // re-emits every persisted chunk as a node.output_chunk frame.
      // Accumulating those into the live buffer would make _buildOutputContent
      // render `transcript + liveOutput`, doubling the whole stream. The
      // persisted transcript already covers them, so drop the replayed chunk —
      // but ONLY when the node is terminal. The invariant that makes this safe:
      // the server folds output_chunks for exactly the node-run statuses
      // `_TERMINAL_NODE_RUN_STATUSES` (completed, failed, cancelled) in
      // server/src/run_monitor.py, and DagNodeState.isTerminal is the exact UI
      // mirror of that set — so a folded nodeOutputs transcript always
      // coincides with an isTerminal DAG node and the drop branch below fires.
      // Cross-layer regression tests pin the two sets equivalent.
      final nodeState = dag?.stateOf(chunk.nodeId);
      final isTerminalNode = nodeState?.isTerminal ?? false;
      if (nodeOutputs.containsKey(chunk.nodeId)) {
        if (isTerminalNode) {
          return;
        }
        // Non-terminal node that nonetheless carries a folded nodeOutputs
        // transcript. With the fold/terminal sets aligned this is not a path
        // the current server drives (it folds only terminal node-runs), but it
        // is kept as defense-in-depth against a future divergence or a partial
        // fold: the node is streaming live, so a stale partial transcript would
        // double against the incoming live buffer. Evict it so the live buffer
        // is the single source of truth while running; completion re-promotes
        // the buffer into nodeOutputs. Without this the pane would render
        // `partialTranscript + liveOutput` and double the partial segment
        // (bug-002).
        nodeOutputs = {...nodeOutputs}..remove(chunk.nodeId);
      }
      _liveOutputBuffers
          .putIfAbsent(chunk.nodeId, StringBuffer.new)
          .write(chunk.content);
      if (selectedNodeId == chunk.nodeId) {
        notifyListeners();
      }
    });
  }

  // Promotes accumulated live output into nodeOutputs so the structured
  // display path fires after node completion. Maps node kind to the
  // appropriate NodeOutput subtype.
  void _promoteLiveOutputToNodeOutput(String nodeId, DagSnapshot dagSnapshot) {
    if (nodeOutputs.containsKey(nodeId)) {
      return;
    }
    final buffer = _liveOutputBuffers[nodeId];
    if (buffer == null || buffer.isEmpty) {
      return;
    }
    final content = buffer.toString();
    DagNodeKind? kind;
    for (final n in dagSnapshot.nodes) {
      if (n.id == nodeId) {
        kind = n.kind;
        break;
      }
    }
    final NodeOutput output = switch (kind) {
      DagNodeKind.script => ScriptNodeOutput(stdout: content, stderr: ''),
      DagNodeKind.agent => AgentNodeOutput(transcript: content),
      DagNodeKind.agentRouter => AgentRouterNodeOutput(branchDecision: content.trim()),
      _ => AgentNodeOutput(transcript: content),
    };
    nodeOutputs = {...nodeOutputs, nodeId: output};
    // The buffer's content now lives in the promoted transcript, which is
    // the single source of truth for the completed node. Clear it so
    // _buildOutputContent does not render `transcript + liveOutput` and
    // double the stream on the live-completion path.
    _liveOutputBuffers.remove(nodeId);
  }

  // Guards against overlapping `getNodeOutputs` calls: the WebSocket service
  // holds a single in-flight completer per request type (see
  // WebSocketPipelineMonitorApiService), so firing a second call before the
  // first resolves would orphan it. Coalesces bursts of near-simultaneous
  // completions (e.g. a fast script chain) into sequential full-run refreshes.
  bool _nodeOutputsRefreshInFlight = false;
  bool _nodeOutputsRefreshPending = false;

  void _requestNodeOutputsRefresh(String runId) {
    if (_nodeOutputsRefreshInFlight) {
      _nodeOutputsRefreshPending = true;
      return;
    }
    _nodeOutputsRefreshInFlight = true;
    _runNodeOutputsRefresh(runId);
  }

  Future<void> _runNodeOutputsRefresh(String runId) async {
    do {
      _nodeOutputsRefreshPending = false;
      // Inside a sub-pipeline the outputs are not re-read (they cannot be told
      // apart across scopes), but an audited run still needs its verdicts.
      final auditOnly = isInSubPipeline;
      if (selectedRun?.id != runId || (auditOnly && runAudit == null)) {
        break;
      }
      try {
        final fresh = await _service.getNodeOutputs(runId);
        final freshDetails = await _fetchNodeRunDetails(runId);
        final freshAudit = await _fetchRunAudit(runId);
        if (selectedRun?.id == runId) {
          if (!auditOnly) {
            nodeOutputs = {...nodeOutputs, ...fresh};
            if (freshDetails.isNotEmpty) {
              nodeRunDetails = {...nodeRunDetails, ...freshDetails};
              final currentDag = dag;
              if (currentDag != null) {
                dag = _withUsageFromDetails(currentDag, freshDetails);
              }
            }
            runUsageTotal = await _fetchRunUsageTotal(runId);
          }
          final scope = activeScope;
          if (isInSubPipeline && scope != null) {
            _scopedNodeRunIds = await _fetchScopedNodeRunIds(runId, scope);
          }
          auditSnapshot = freshAudit;
          final markedDag = dag;
          if (markedDag != null) {
            dag = _withDeepVerdicts(markedDag);
          }
          notifyListeners();
        }
      } catch (_) {
        // Best-effort: a later completion event or a run reselect retries.
        break;
      }
    } while (_nodeOutputsRefreshPending);
    _nodeOutputsRefreshInFlight = false;
  }

  // REQ-UI-036: fetch per-node-run timeline + resolved inputs when the backing
  // service supports it. Lightweight fakes that do not mix in
  // [MonitorNodeRunDetailSource] yield an empty map, and the detail panel
  // simply omits the Resolved Inputs / Status Timeline sub-sections.
  Future<Map<String, String>> _fetchScopedNodeRunIds(
    String runId,
    String scope, {
    bool rereadRun = false,
  }) async {
    final service = _service;
    if (service is MonitorNodeRunDetailSource) {
      try {
        // The node run rows ride the `runs.get` frame the outputs read drives;
        // a drill-down reads it again so a sub-run started since is in it.
        if (rereadRun) {
          await _service.getNodeOutputs(runId);
        }
        return await (service as MonitorNodeRunDetailSource)
            .getScopedNodeRunIds(runId, scope);
      } catch (_) {
        return const {};
      }
    }
    return const {};
  }

  Future<Map<String, NodeRunDetail>> _fetchNodeRunDetails(String runId) async {
    final service = _service;
    if (service is MonitorNodeRunDetailSource) {
      try {
        return await (service as MonitorNodeRunDetailSource)
            .getNodeRunDetails(runId);
      } catch (_) {
        return const {};
      }
    }
    return const {};
  }

  // REQ-SERVER-028 bug-004: merge server-pushed `incident_created` broadcasts
  // for the CURRENTLY SELECTED run into [incidents], so an incident recorded
  // after the run's one-shot `incidents.list` fetch appears without a run
  // re-selection. Pushes for other runs are ignored; a push that lands before
  // the initial fetch is harmless because [_refreshIncidents] replaces the
  // list wholesale. Services that do not surface the push (the mixin default
  // is an empty stream) simply never emit.
  void _subscribeToIncidentCreated() {
    final service = _service;
    if (service is! MonitorIncidentSource) {
      return;
    }
    _incidentCreatedSub =
        (service as MonitorIncidentSource).incidentCreated.listen((incident) {
      if (incident.runId != selectedRun?.id) {
        return;
      }
      final index = _incidents.indexWhere((i) => i.id == incident.id);
      _incidents = index >= 0
          ? [
              for (final existing in _incidents)
                existing.id == incident.id ? incident : existing,
            ]
          : [..._incidents, incident];
      notifyListeners();
    });
  }

  void _subscribeToHitlPending() {
    _hitlPendingSub = _service.hitlPending.listen((item) {
      final runId = selectedRun?.id;
      if (runId == null || item.runId != runId) {
        return;
      }
      // REQ-PIPELINE-030 AC-010 / bug-022: `hitl.pending` is the third
      // node-id-addressed push channel and takes the same predicate as the
      // other two. The server broadcasts a pending item for every node run of
      // the run, a subpipeline's included (a thread opened on a node existing
      // only inside a subpipeline needs its own item), and this map is keyed by
      // DAG node id — so a colliding subpipeline node's pause would badge the
      // invoking pipeline's node as awaiting input, hand the SUB row's
      // node_run_id to the embedded thread as `initialPending`, and route the
      // detail pane's prompt/draft fetches across the boundary.
      if (!_belongsToActiveScope(item.variableScope)) {
        _noteDescendantEvent(item.variableScope);
        return;
      }
      // Record the pending item (keyed by stable DAG id) so the node detail
      // pane can hand the open turn's node_run_id to the embedded thread view.
      // The pane renders the unified thread inline (REQ-UI-050 AC-020); that
      // thread owns the HITL prompt/draft fetches via its own controller. The
      // monitor controller must NOT fetch the prompt here — its `hitl.get`
      // chunks would stream onto the shared stream and append to the embedded
      // thread's history-seeded prompt, doubling the prompt text.
      hitlPendingItems[item.nodeId] = item;
      notifyListeners();
    });
  }

  void _subscribeToHitlPromptChunks() {
    _hitlPromptSub = _service.hitlPromptChunks.listen(
      (chunk) {
        if (chunk.runId != selectedRun?.id) {
          return;
        }
        // Resolve the chunk's node_run_id back to the stable DAG node id so
        // the buffer key matches the one the detail pane reads from.
        String? matchedNodeId;
        for (final entry in hitlPendingItems.entries) {
          if (entry.value.nodeRunId == chunk.nodeRunId) {
            matchedNodeId = entry.key;
            break;
          }
        }
        if (matchedNodeId == null) {
          return;
        }
        final nodeId = matchedNodeId;
        // A chunk arriving after the buffer was completed (`isFinal` seen)
        // belongs to a fresh fetch sequence for the same node — typically the
        // pushed thread screen re-fetching the open turn on the shared stream.
        // Reset the buffer so the new prompt replaces the old one instead of
        // appending a duplicate (bug-008).
        if (_hitlPromptComplete.remove(nodeId)) {
          _hitlPromptBuffers[nodeId] = StringBuffer();
        }
        _hitlPromptBuffers
            .putIfAbsent(nodeId, StringBuffer.new)
            .write(chunk.content);
        if (chunk.isFinal) {
          _hitlPromptComplete.add(nodeId);
        }
        // First chunk arrived — cancel timeout and clear any stale error.
        _hitlPromptTimeoutTimers.remove(nodeId)?.cancel();
        _hitlPromptError.remove(nodeId);
        if (selectedNodeId == nodeId) {
          notifyListeners();
        }
      },
      onError: (Object error, StackTrace _) {
        // FB-002: the prompt-chunk stream is shared across all in-flight
        // requests, so we cannot attribute the failure to a single node from
        // the error alone. Mark every node with an outstanding (un-buffered)
        // request as errored so the retry affordance surfaces in the UI.
        var changed = false;
        for (final nodeId in _hitlPromptRequested) {
          final buffer = _hitlPromptBuffers[nodeId];
          if (buffer != null && buffer.isNotEmpty) {
            continue;
          }
          _hitlPromptTimeoutTimers.remove(nodeId)?.cancel();
          _hitlPromptError[nodeId] = 'Could not load the prompt.';
          _hitlPromptErrorDetails[nodeId] = error;
          changed = true;
        }
        if (changed) {
          notifyListeners();
        }
      },
    );
  }

  void _subscribeToDraftUpdates() {
    _draftUpdatesSub = _service.draftUpdates.listen((draft) {
      // Resolve the draft's node_run_id back to the stable DAG node id so the
      // panel key matches the one _NodeDetailPane reads from.
      String? matchedNodeId;
      for (final entry in hitlPendingItems.entries) {
        if (entry.value.nodeRunId == draft.nodeRunId) {
          matchedNodeId = entry.key;
          break;
        }
      }
      if (matchedNodeId == null) {
        // No active pending item with this node_run_id — the node has already
        // transitioned away (AC-006) or the event arrived before hitl.pending.
        return;
      }
      _currentDrafts[matchedNodeId] = draft;
      _hitlDraftPublished[matchedNodeId] = true;
      if (selectedNodeId == matchedNodeId) {
        notifyListeners();
      }
    });
  }

  void _subscribeToRunStateChanges() {
    _runStateChangeSub = _service.runStateChanges.listen((change) {
      // bug-010 candidate 4: a run triggered elsewhere (another client, or
      // the CLI) is invisible in the selector until the tab is recreated,
      // because `runs` is only ever fetched in `initialize()` and after
      // `triggerRun()`. A status broadcast for a run this controller does
      // not yet know about is evidence one exists, so refresh the list.
      if (!runs.any((r) => r.id == change.runId)) {
        unawaited(_refreshRuns());
      }
      final current = selectedRun;
      if (current == null || change.runId != current.id) {
        return;
      }
      // REQ-UI-023 FB-009: propagate `failureReason` from the broadcast so
      // the monitor view's failure banner can render the engine's exact
      // error text the instant a run transitions to `failed`. The server
      // includes the field on every broadcast (NULL when not failed); we
      // preserve `current.failureReason` only when the change carries no
      // value (defensive — should not happen with the FB-009 server).
      final updated = PipelineRun(
        id: current.id,
        runNumber: current.runNumber,
        branch: current.branch,
        status: change.status,
        startedAt: current.startedAt,
        endedAt: current.endedAt,
        failureReason: change.failureReason ?? current.failureReason,
        failureKind: change.failureKind ?? current.failureKind,
        endStatus: change.endStatus ?? current.endStatus,
        endMessage: change.endMessage ?? current.endMessage,
        // REQ-UI-064: the triggering binding profile never changes over a
        // run's lifetime and the status-change broadcast carries no such
        // field, so it is always carried forward from the current value.
        bindingProfile: current.bindingProfile,
        // REQ-PIPELINE-108: the replay link is fixed at run creation.
        replayOf: current.replayOf,
        replayComparisonId: current.replayComparisonId,
      );
      selectedRun = updated;
      runs = [
        for (final r in runs) r.id == updated.id ? updated : r,
      ];
      // REQ-UI-058 bug-009: the run just reached (or left) a terminal status;
      // re-derive skipped so a run that completes while the monitor is open
      // repaints its un-taken branches as skipped without needing a reselect.
      final currentDag = dag;
      if (currentDag != null) {
        dag = _withDerivedSkips(currentDag);
      }
      notifyListeners();
      // REQ-PIPELINE-107: the audit starts once the run is terminal, so read
      // the run once more to learn its first audit state.
      if (isTerminalRunStatus(change.status) && runAudit != null) {
        _requestNodeOutputsRefresh(updated.id);
      }
      // REQ-UI-138: a finished run may have brought a new node definition.
      if (isTerminalRunStatus(change.status)) {
        unawaited(refreshDeepVerdicts());
      }
    });
  }

  // REQ-PIPELINE-107: a `run_audit_changed` push for the selected run updates
  // the progress shown at once and re-reads the run for the verdicts it
  // carries. Pushes for other runs are ignored.
  void _subscribeToRunAudit() {
    final service = _service;
    if (service is! MonitorRunAuditSource) {
      return;
    }
    _runAuditSub = (service as MonitorRunAuditSource).runAuditChanges.listen(
      (change) {
        final current = selectedRun;
        if (current == null || change.runId != current.id) {
          return;
        }
        final audit = auditSnapshot.audit;
        if (audit != null) {
          auditSnapshot = RunAuditSnapshot(
            audit: audit.copyWith(
              status: change.status,
              done: change.done,
              total: change.total,
            ),
            identitiesByScope: auditSnapshot.identitiesByScope,
          );
          notifyListeners();
        }
        _requestNodeOutputsRefresh(current.id);
      },
    );
  }

  // REQ-PIPELINE-123: the server decides a recovered node's patch integration
  // after its run has ended, so the link arrives by push; re-read the run's
  // node outputs for the selected run so it appears without a manual reload.
  void _subscribeToIntegrationChanges() {
    final service = _service;
    if (service is! MonitorIntegrationSource) {
      return;
    }
    _integrationChangedSub =
        (service as MonitorIntegrationSource).integrationChangedRunIds.listen(
      (changedRunId) {
        final current = selectedRun;
        if (current != null && changedRunId == current.id) {
          _requestNodeOutputsRefresh(current.id);
        }
      },
    );
  }

  Future<RunAuditSnapshot> _fetchRunAudit(String runId) async {
    final service = _service;
    if (service is MonitorRunAuditSource) {
      try {
        return await (service as MonitorRunAuditSource).getRunAudit(runId);
      } catch (_) {
        return RunAuditSnapshot.empty;
      }
    }
    return RunAuditSnapshot.empty;
  }

  // REQ-UI-138: re-reads the deep audit verdicts behind the graph's badges, and
  // keeps doing so while a deep audit of this pipeline runs. Best-effort: on a
  // failure the badges stay as they are.
  Future<void> refreshDeepVerdicts() async {
    final sequence = ++_deepVerdictSequence;
    _deepAuditPollTimer?.cancel();
    final Map<String, List<AuditVerdictMark>> standing;
    try {
      standing = await _deepVerdictLoader.load();
    } catch (_) {
      return;
    }
    if (_isDisposed || sequence != _deepVerdictSequence) {
      return;
    }
    final hadVerdicts = _standingDeepVerdicts.isNotEmpty;
    _standingDeepVerdicts = standing;
    final currentDag = dag;
    if (currentDag != null && (hadVerdicts || standing.isNotEmpty)) {
      dag = _withDeepVerdicts(currentDag);
      notifyListeners();
    }
    await _refreshRunAuditPatches();
    if (_isDisposed || sequence != _deepVerdictSequence) {
      return;
    }
    if (_deepVerdictLoader.hasActiveAudit ||
        runAuditPatches.any((patch) => patch.status.isActive)) {
      _deepAuditPollTimer = Timer(
        _deepAuditPollInterval,
        () => unawaited(refreshDeepVerdicts()),
      );
    }
  }

  // REQ-PIPELINE-109: re-reads the patches whose finding rests on the selected
  // run. Best-effort: on a failure the list stays as it is, and a server
  // without the call has none.
  Future<void> _refreshRunAuditPatches() async {
    final service = _service;
    final runId = selectedRun?.id;
    if (service is! MonitorAuditPatchSource ||
        runId == null ||
        !_deepVerdictLoader.hasListedAudits) {
      return;
    }
    final List<AuditPatch> patches;
    try {
      patches =
          await (service as MonitorAuditPatchSource).listAuditPatches(
            runId: runId,
          ) ??
          const [];
    } catch (_) {
      return;
    }
    if (_isDisposed || selectedRun?.id != runId) {
      return;
    }
    if (patches.isNotEmpty || runAuditPatches.isNotEmpty) {
      runAuditPatches = patches;
      notifyListeners();
    }
  }

  // REQ-UI-138: stamps each node of the scope on screen with the deep audit
  // verdicts that stand for its current definition. A node without any ends up
  // with none, so a changed definition never leaves a stale badge.
  DagSnapshot _withDeepVerdicts(DagSnapshot snapshot) {
    final scope = activeScope;
    if (scope == null) {
      return snapshot;
    }
    var changed = false;
    final nodes = snapshot.nodes.map((node) {
      final identity = auditSnapshot.identityFor(scope, node.id);
      final marks =
          _standingDeepVerdicts[identity] ?? const <AuditVerdictMark>[];
      if (marks.isEmpty && node.auditVerdicts.isEmpty) {
        return node;
      }
      changed = true;
      return node.copyWith(auditVerdicts: marks);
    }).toList(growable: false);
    if (!changed) {
      return snapshot;
    }
    return snapshot.copyWith(nodes: nodes);
  }

  // REQ-UI-023 FB-009: returns true when the selected run has reached the
  // terminal `failed` status. The monitor screen renders a failure banner
  // (driven by [selectedRun.failureReason]) when this is true so users can
  // distinguish a failed run from a not-yet-started one.
  bool get hasFailedRun => selectedRun?.status == 'failed';

  // REQ-PIPELINE-112: true when the selected run ended `incomplete` -- every
  // node ran, but the pipeline's declared deciding node reported that the work
  // did not meet its bar. Distinct from [hasFailedRun]: nothing errored. The
  // monitor renders its own banner naming the node and reason.
  bool get hasIncompleteRun => selectedRun?.status == 'incomplete';

  // Run statuses that mean the run has ended: no further node will start. Once
  // a run is terminal, any node still without a node_runs row (state `idle`)
  // was never executed and never will be — its branch was not taken (a
  // converge-form merge resolved via a sibling, or a route decision picked
  // another channel). See REQ-UI-058 bug-009.
  static const _terminalRunStatuses = {
    'completed',
    'failed',
    'cancelled',
    'incomplete',
  };

  bool get _isRunTerminal =>
      _terminalRunStatuses.contains(selectedRun?.status);

  // REQ-UI-058 bug-009: derive the client-side `skipped` display state. The
  // engine has no `skipped` node-run status by design (absence of a row means
  // "not executed", pipeline/src/identity.py) — so once the run is terminal we
  // reinterpret every never-executed (`idle`) node as `skipped`, giving the
  // monitor a distinct grayed-out rendering instead of a misleading permanent
  // "pending". A no-op while the run is still active (idle nodes there are
  // genuinely not-yet-reached) and idempotent (only `idle` → `skipped`).
  // REQ-PIPELINE-076: seed each DAG node's usage/served model from the
  // `runs.get` node-run details fetched alongside the snapshot. `runs.dag`
  // itself carries neither field (they are `runs.get`/live-frame only), so
  // without this a freshly selected or reselected run would show no usage
  // until its next live transition, even though the server already recorded
  // it. A node absent from [details] is left alone (its DagNode default of
  // [NodeUsage.empty] / null already applies).
  DagSnapshot _withUsageFromDetails(
    DagSnapshot snapshot,
    Map<String, NodeRunDetail> details,
  ) {
    if (details.isEmpty) {
      return snapshot;
    }
    final nodes = snapshot.nodes.map((node) {
      final detail = details[node.id];
      if (detail == null) {
        return node;
      }
      return node.copyWith(
        usage: detail.usage,
        servedModel: detail.servedModel,
        // REQ-PIPELINE-082 AC-004: seed the invocation count/list from
        // `runs.get` the same way usage is seeded -- `runs.dag` carries
        // neither.
        invocationCount: detail.invocationCount,
        invocations: detail.invocations,
      );
    }).toList(growable: false);
    return snapshot.copyWith(nodes: nodes);
  }

  // REQ-PIPELINE-076: fetches the server-computed run-level usage total when
  // the backing service supports it. Lightweight fakes that do not mix in
  // [MonitorRunUsageSource] yield null, and the run header simply omits the
  // total badge.
  Future<NodeUsage?> _fetchRunUsageTotal(String runId) async {
    final service = _service;
    if (service is MonitorRunUsageSource) {
      try {
        return await (service as MonitorRunUsageSource).getRunUsageTotal(runId);
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  // REQ-PLATFORM-075 AC 4: a run the engine refused at startup validation
  // started no node, so none of its nodes was skipped either: they stay
  // `idle` ("not started") rather than reading as evaluated and passed over.
  // The guard is the classification plus every node still being idle, so a
  // node that did run is never affected.
  bool _isStartupRefusal(DagSnapshot snapshot) =>
      selectedRun?.failureKind == 'configuration_error' &&
      snapshot.nodes.every((node) => node.state == DagNodeState.idle);

  DagSnapshot _withDerivedSkips(DagSnapshot snapshot) {
    if (!_isRunTerminal || _isStartupRefusal(snapshot)) {
      return snapshot;
    }
    var changed = false;
    final nodes = snapshot.nodes.map((node) {
      if (node.state == DagNodeState.idle) {
        changed = true;
        return node.copyWith(state: DagNodeState.skipped);
      }
      return node;
    }).toList(growable: false);
    if (!changed) {
      return snapshot;
    }
    return snapshot.copyWith(nodes: nodes);
  }
}
