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

import '../connection/live_connection.dart';
import '../models/pipeline.dart';
import '../models/pipeline_run.dart';
import 'pipeline_overview_api_service.dart';
import 'pipeline_overview_preferences.dart';

@immutable
class RunningRunView {
  const RunningRunView({
    required this.pipelineId,
    required this.pipelineName,
    required this.pipeline,
    required this.run,
    required this.currentNodeName,
  });

  final String pipelineId;
  final String pipelineName;

  /// Original [Pipeline] for navigation; null when the running run references
  /// a pipeline we do not have full metadata for (e.g. arrived only via
  /// broadcast before the pipelines list refreshed).
  final Pipeline? pipeline;

  final PipelineRun run;

  /// Empty when no node is currently running for this run.
  final String currentNodeName;

  String get shortRunId =>
      run.id.length > 8 ? run.id.substring(run.id.length - 8) : run.id;
}

// REQ-UI-071: a terminal (completed/failed/cancelled) run surfaced through
// the overview's "Recent runs" entry point. Deliberately has no
// current-node field — that concept only applies to a live run.
@immutable
class TerminalRunView {
  const TerminalRunView({
    required this.pipelineId,
    required this.pipelineName,
    required this.pipeline,
    required this.run,
  });

  final String pipelineId;
  final String pipelineName;

  /// Original [Pipeline] for navigation; null when we do not have full
  /// metadata for the pipeline this run belongs to.
  final Pipeline? pipeline;

  final PipelineRun run;

  String get shortRunId =>
      run.id.length > 8 ? run.id.substring(run.id.length - 8) : run.id;
}

class PipelineOverviewController extends ChangeNotifier {
  PipelineOverviewController({
    required this.projectId,
    required PipelineOverviewApiService api,
    PipelineOverviewPreferences? preferences,
  }) : _api = api,
       _preferences = preferences ?? PipelineOverviewPreferences();

  final String projectId;
  final PipelineOverviewApiService _api;
  final PipelineOverviewPreferences _preferences;

  bool _disposed = false;
  bool _isLoading = false;
  String? _error;

  // REQ-UI-086: the pipelines table's filter query. Transient (NOT persisted
  // via PipelineOverviewPreferences) -- unlike sort mode, manual order and
  // the non-invocable toggle, a filter is a momentary narrowing, not a
  // setting a user sets once.
  String _filterQuery = '';

  final Map<String, Pipeline> _pipelinesById = {};
  final Map<String, RunningRunSummary> _runningById = {};

  // REQ-UI-071: terminal runs surfaced through the "Recent runs" section,
  // keyed by run id. Populated at initialize() from listTerminalRuns
  // and kept live via _onRunStateChange (a running run moves here once it
  // reaches a terminal status).
  final Map<String, RunningRunSummary> _terminalById = {};

  // REQ-PLATFORM-075 AC 5: ids of runs a live `run_state_changed` broadcast
  // has already ended. A run list fetched by initialize() can predate that
  // broadcast (a run refused at startup goes queued -> failed within one poll
  // cycle), so a fetched row must never put such a run back to a stale status.
  final Set<String> _liveEndedRunIds = {};

  // REQ-BUG-039: how many history pages each pipeline holds, and which
  // pipelines the server reported more for.
  final Map<String, int> _loadedPages = {};
  final Set<String> _pipelinesWithMore = {};
  bool _isLoadingMore = false;

  LiveConnectionState _connectionState = LiveConnectionState.connected;
  bool _refreshFailed = false;
  // Bumped by every connection change, so a fetch it overtook commits nothing.
  int _generation = 0;
  StreamSubscription<LiveConnectionState>? _connectionSub;

  // Per-run current-node tracking: map of run_id -> (node_name, status). When
  // a node is in a terminal state (succeeded/failed) it stops counting as the
  // "current" node. We display the most recently broadcast running node, or
  // an em dash when none.
  final Map<String, _CurrentNode> _currentNodeByRun = {};

  // Pipeline name lookup, used when constructing running-list rows.
  String _pipelineName(String pipelineId) =>
      _pipelinesById[pipelineId]?.name ?? pipelineId;

  PipelineOverviewState _prefs = PipelineOverviewState.defaults();
  PipelineOverviewState get preferences => _prefs;

  StreamSubscription<RunStateChange>? _runStateSub;
  StreamSubscription<NodeRunStateChange>? _nodeStateSub;

  bool get isLoading => _isLoading;
  LiveConnectionState get connectionState => _connectionState;
  bool get isConnected => _connectionState == LiveConnectionState.connected;

  /// Whether the run lists may lag behind the server: the connection is down,
  /// or they could not be read again after it came back.
  bool get mayBeOutOfDate => !isConnected || _refreshFailed;

  /// Whether the server holds older runs than the loaded ones, for
  /// [pipelineId] or, without one, for any pipeline.
  bool hasMoreTerminalRuns([String? pipelineId]) => pipelineId == null
      ? _pipelinesWithMore.isNotEmpty
      : _pipelinesWithMore.contains(pipelineId);

  bool get isLoadingMore => _isLoadingMore;
  String? get error => _error;

  PipelineSortMode get sortMode => _prefs.sortMode;
  bool get showNonInvocable => _prefs.showNonInvocable;

  // REQ-UI-086: current pipelines-table filter query, see [_filterQuery].
  String get filterQuery => _filterQuery;

  void setFilterQuery(String value) {
    if (value == _filterQuery) return;
    _filterQuery = value;
    notifyListeners();
  }

  /// REQ-UI-082: looks up a pipeline by id regardless of the
  /// show-non-invocable toggle -- unlike [displayedAvailable], which
  /// filters non-invocable pipelines out by default. Callers that resolve a
  /// specific pipeline id (e.g. `WorkbenchPageBodyBuilder` restoring a
  /// `pipelineEditor` page) must not lose a non-invocable pipeline just
  /// because the overview's own display filter would have hidden it.
  Pipeline? pipelineById(String id) => _pipelinesById[id];

  /// REQ-UI-085: every pipeline this controller knows about, regardless of
  /// the show-non-invocable toggle -- the command palette's entity source
  /// (AC-001), which must not lose a pipeline just because the overview's
  /// own display filter would currently hide it. Unlike [displayedAvailable]
  /// this applies no filter or sort ordering.
  List<Pipeline> get allPipelines => _pipelinesById.values.toList();

  /// Available pipelines after filter (hide non-invocable when toggle is off)
  /// and ordering (manual or alphabetical).
  List<Pipeline> get displayedAvailable {
    final filtered = _pipelinesById.values
        .where((p) => _prefs.showNonInvocable || p.userInvocable)
        .where(_matchesFilterQuery);
    return _ordered(filtered);
  }

  // Manual or alphabetical ordering per the persisted sort mode.
  List<Pipeline> _ordered(Iterable<Pipeline> pipelines) {
    if (_prefs.sortMode == PipelineSortMode.alphabetical) {
      final sorted = pipelines.toList()
        ..sort((a, b) =>
            a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      return sorted;
    }

    // Manual mode: preserve persisted order; new ids (not yet in the
    // manualOrder list) sort to the end alphabetically so they always have
    // a deterministic position until the user drags them.
    final orderIndex = <String, int>{
      for (var i = 0; i < _prefs.manualOrder.length; i++)
        _prefs.manualOrder[i]: i,
    };
    final ordered = pipelines.toList()
      ..sort((a, b) {
        final ai = orderIndex[a.id];
        final bi = orderIndex[b.id];
        if (ai != null && bi != null) return ai.compareTo(bi);
        if (ai != null) return -1;
        if (bi != null) return 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    return ordered;
  }

  // REQ-UI-086: matches [_filterQuery] case-insensitively against the
  // pipeline's name and pack label. A null pack label can only match when
  // the query is empty (an empty query matches everything).
  bool _matchesFilterQuery(Pipeline pipeline) {
    final query = _filterQuery.trim().toLowerCase();
    if (query.isEmpty) return true;
    if (pipeline.name.toLowerCase().contains(query)) return true;
    final packLabel = pipeline.packLabel;
    return packLabel != null && packLabel.toLowerCase().contains(query);
  }

  /// REQ-UI-086: the newest run known for [pipelineId] across both the
  /// running and recent-terminal maps, compared on `run.startedAt`. Null
  /// when the pipeline has no known run.
  PipelineRun? lastRunFor(String pipelineId) {
    RunningRunSummary? newest;
    for (final summary in _runningById.values) {
      if (summary.pipelineId != pipelineId) continue;
      if (newest == null ||
          summary.run.startedAt.compareTo(newest.run.startedAt) > 0) {
        newest = summary;
      }
    }
    for (final summary in _terminalById.values) {
      if (summary.pipelineId != pipelineId) continue;
      if (newest == null ||
          summary.run.startedAt.compareTo(newest.run.startedAt) > 0) {
        newest = summary;
      }
    }
    return newest?.run;
  }

  /// REQ-UI-086: the run number a new launch of [pipelineId] would project
  /// to -- `max(run.runNumber)` across both the running and recent-terminal
  /// maps, plus one. Mirrors the server's own
  /// `COALESCE(MAX(run_number), 0) + 1` rule. A run whose `runNumber` is `0`
  /// (the placeholder [_onRunStateChange] synthesises for a broadcast that
  /// arrives before the richer payload) is ignored, so it cannot peg the
  /// projection at 1 ahead of the real next number.
  int projectedRunNumberFor(String pipelineId) {
    var maxRunNumber = 0;
    for (final summary in _runningById.values) {
      if (summary.pipelineId != pipelineId) continue;
      if (summary.run.runNumber == 0) continue;
      if (summary.run.runNumber > maxRunNumber) {
        maxRunNumber = summary.run.runNumber;
      }
    }
    for (final summary in _terminalById.values) {
      if (summary.pipelineId != pipelineId) continue;
      if (summary.run.runNumber == 0) continue;
      if (summary.run.runNumber > maxRunNumber) {
        maxRunNumber = summary.run.runNumber;
      }
    }
    return maxRunNumber + 1;
  }

  /// Running runs sorted newest-first by started_at.
  List<RunningRunView> get runningRuns {
    final views = _runningById.values.map((summary) {
      final node = _currentNodeByRun[summary.run.id];
      return RunningRunView(
        pipelineId: summary.pipelineId,
        pipelineName: _pipelineName(summary.pipelineId),
        pipeline: _pipelinesById[summary.pipelineId],
        run: summary.run,
        currentNodeName: node?.name ?? '',
      );
    }).toList(growable: false);
    final sorted = views.toList()
      ..sort((a, b) => b.run.startedAt.compareTo(a.run.startedAt));
    return sorted;
  }

  // REQ-UI-071: the loaded terminal runs of all pipelines, sorted newest-first.
  List<TerminalRunView> get recentTerminalRuns {
    final views = _terminalById.values.map((summary) {
      return TerminalRunView(
        pipelineId: summary.pipelineId,
        pipelineName: _pipelineName(summary.pipelineId),
        pipeline: _pipelinesById[summary.pipelineId],
        run: summary.run,
      );
    }).toList(growable: false);
    final sorted = views.toList()
      ..sort((a, b) => b.run.startedAt.compareTo(a.run.startedAt));
    return sorted;
  }

  /// Returns `'running'` when a live run for [pipelineId] is tracked;
  /// otherwise returns [fallbackStatus].
  String liveStatusFor(String pipelineId, String fallbackStatus) {
    final hasLiveRun =
        _runningById.values.any((s) => s.pipelineId == pipelineId);
    return hasLiveRun ? 'running' : fallbackStatus;
  }

  Future<void> initialize() async {
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      _prefs = await _preferences.load(projectId);
      // Listen first: the connection can drop while the lists are loading.
      if (_api case final LiveConnectionSource source) {
        _connectionSub ??= source.connectionStates.listen(_onConnectionState);
      }
      _runStateSub ??= _api.runStateChanges.listen(_onRunStateChange);
      _nodeStateSub ??= _api.nodeRunStateChanges.listen(_onNodeRunStateChange);
      await _api.initialize(projectId);
      await _load();

      _isLoading = false;
      notifyListeners();
    } catch (error) {
      _error = error.toString();
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> _load() async {
    final generation = _generation;
    bool overtaken() => _disposed || generation != _generation;

    final pipelines = await _api.listPipelines();
    if (overtaken()) return;
    _pipelinesById
      ..clear()
      ..addEntries(pipelines.map((p) => MapEntry(p.id, p)));

    final running = await _api.listRunningRuns(pipelines);
    if (overtaken()) return;
    _runningById
      ..clear()
      ..addEntries(
        running
            .where((r) => !_liveEndedRunIds.contains(r.run.id))
            .map((r) => MapEntry(r.run.id, r)),
      );

    // REQ-UI-071: terminal runs for the "Recent runs" section.
    final history = await Future.wait(pipelines.map(_fetchHistory));
    if (overtaken()) return;
    _terminalById.removeWhere(
      (runId, _) => !_liveEndedRunIds.contains(runId),
    );
    _pipelinesWithMore.clear();
    for (var i = 0; i < pipelines.length; i++) {
      final id = pipelines[i].id;
      _loadedPages[id] = history[i].pages;
      if (history[i].hasMore) _pipelinesWithMore.add(id);
      _addHistory(history[i].runs);
    }

    // Subscribe per-run for node-level broadcasts on each currently-running
    // run; future runs are subscribed when we observe their state change.
    for (final summary in running) {
      await _api.subscribeRun(summary.run.id);
    }
  }

  // Reads as many pages as the pipeline already shows, so a reconnect neither
  // shortens the list nor leaves a gap in it.
  Future<({List<RunningRunSummary> runs, int pages, bool hasMore})>
  _fetchHistory(Pipeline pipeline) async {
    final wanted = _loadedPages[pipeline.id] ?? 1;
    final runs = <RunningRunSummary>[];
    var pages = 0;
    var hasMore = true;
    while (hasMore && pages < wanted) {
      final page = await _api.listTerminalRuns(pipeline, page: pages);
      runs.addAll(page.runs);
      hasMore = page.hasMore;
      pages++;
    }
    return (runs: runs, pages: pages, hasMore: hasMore);
  }

  void _addHistory(List<RunningRunSummary> runs) {
    for (final summary in runs) {
      if (_liveEndedRunIds.contains(summary.run.id)) continue;
      _terminalById[summary.run.id] = summary;
    }
  }

  /// Loads the next history page of [pipelineId], or of every pipeline that
  /// has one. A failed page stays available to ask for again.
  Future<void> loadMoreTerminalRuns([String? pipelineId]) async {
    if (_isLoadingMore) return;
    final targets = [
      for (final id in _pipelinesWithMore)
        if (pipelineId == null || id == pipelineId) ?_pipelinesById[id],
    ];
    if (targets.isEmpty) return;
    _isLoadingMore = true;
    notifyListeners();
    final generation = _generation;
    try {
      await Future.wait(
        targets.map((pipeline) async {
          final next = _loadedPages[pipeline.id] ?? 1;
          final page = await _api.listTerminalRuns(pipeline, page: next);
          if (_disposed || generation != _generation) return;
          _addHistory(page.runs);
          _loadedPages[pipeline.id] = next + 1;
          if (!page.hasMore) _pipelinesWithMore.remove(pipeline.id);
        }),
      );
    } catch (_) {
      // The control stays, so the user can ask again.
    } finally {
      _isLoadingMore = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _onConnectionState(LiveConnectionState state) {
    if (_disposed) return;
    _generation++;
    if (state == LiveConnectionState.connected) {
      unawaited(_reload());
      return;
    }
    _connectionState = state;
    notifyListeners();
  }

  // Reads every list again after a reconnect. The state turns connected only
  // once that is done, so the lists never look current while they are not.
  Future<void> _reload() async {
    final generation = _generation;
    // The server's rows are the truth for anything missed while away.
    _liveEndedRunIds.clear();
    _currentNodeByRun.clear();
    var failed = false;
    try {
      await _load();
    } catch (_) {
      // Keep the rows on screen; the notice says they may be out of date.
      failed = true;
    }
    if (_disposed || generation != _generation) return;
    _refreshFailed = failed;
    if (!failed) {
      _error = null;
      _isLoading = false;
    }
    _connectionState = LiveConnectionState.connected;
    notifyListeners();
  }

  // bug-006: the shell-level controller only fetches the pipeline list once,
  // in initialize(). Nothing else re-fetches it, so a pipeline registered
  // after startup (e.g. the editor's copy-into-workspace action) stays
  // invisible in the overview until a project switch or app restart. This
  // lets the one action that creates such a file ask for a targeted refresh
  // instead. A failed background refresh keeps the prior list on screen
  // rather than replacing a working overview with an error state.
  Future<void> refreshPipelines() async {
    try {
      final pipelines = await _api.listPipelines();
      if (_disposed) return;
      _pipelinesById
        ..clear()
        ..addEntries(pipelines.map((p) => MapEntry(p.id, p)));
      notifyListeners();
    } catch (_) {
      // Keep the existing list and leave `_error` untouched.
    }
  }

  Future<void> setSortMode(PipelineSortMode mode) async {
    if (mode == _prefs.sortMode) return;
    _prefs = _prefs.copyWith(sortMode: mode);
    await _preferences.save(projectId, _prefs);
    notifyListeners();
  }

  Future<void> reorderManual(int oldIndex, int newIndex) async {
    if (_prefs.sortMode != PipelineSortMode.manual) return;
    final current = displayedAvailable.toList();
    if (oldIndex < newIndex) newIndex -= 1;
    if (oldIndex == newIndex) return;
    if (oldIndex < 0 || oldIndex >= current.length) return;
    if (newIndex < 0 || newIndex >= current.length) return;

    final moved = current.removeAt(oldIndex);
    current.insert(newIndex, moved);

    final newOrder = current.map((p) => p.id).toList(growable: false);
    _prefs = _prefs.copyWith(manualOrder: newOrder);
    await _preferences.save(projectId, _prefs);
    notifyListeners();
  }

  Future<void> toggleShowNonInvocable() async {
    _prefs = _prefs.copyWith(showNonInvocable: !_prefs.showNonInvocable);
    await _preferences.save(projectId, _prefs);
    notifyListeners();
  }

  void _onRunStateChange(RunStateChange event) {
    if (_disposed) return;
    final pipelineId = event.pipelineId;
    final isRunning = event.status == 'queued' ||
        event.status == 'running' ||
        event.status == 'retrying' ||
        event.status == 'paused';
    final isTerminal = isTerminalRunStatus(event.status);
    if (isTerminal) {
      _liveEndedRunIds.add(event.runId);
    } else if (isRunning) {
      _liveEndedRunIds.remove(event.runId);
    }

    if (isRunning) {
      // Broadcast doesn't carry full run metadata; fall back to a minimal
      // PipelineRun derived from the event (its run number included --
      // REQ-UI-099 bug-003). Branch falls back to a placeholder until a
      // richer payload arrives. The start time is the run's recorded one
      // from the frame, never the moment the frame arrived (REQ-BUG-037):
      // an empty start time means unknown.
      final existing = _runningById[event.runId];
      final run = existing?.run ??
          PipelineRun(
            id: event.runId,
            runNumber: event.runNumber,
            branch: '',
            status: event.status,
            startedAt: event.startedAt ?? '',
            endedAt: event.endedAt,
          );
      _runningById[event.runId] = RunningRunSummary(
        pipelineId: pipelineId,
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
      // Only subscribe once per new run.
      if (existing == null) {
        unawaited(_api.subscribeRun(event.runId));
      }
    } else if (isTerminal) {
      // Terminal status: move from the running list into the recent-terminal
      // list (REQ-UI-071) so a run that finishes while the overview is open
      // stays reachable through the "Recent runs" section.
      final existing = _runningById.remove(event.runId);
      _currentNodeByRun.remove(event.runId);
      unawaited(_api.unsubscribeRun(event.runId));

      // The run may already be listed as a recent terminal run (loaded from
      // the server, or ended earlier in this session): its recorded start
      // time is kept rather than replaced (REQ-BUG-037).
      final baseRun = existing?.run ?? _terminalById[event.runId]?.run;
      final terminalRun = PipelineRun(
        id: event.runId,
        runNumber: (baseRun?.runNumber ?? 0) > 0
            ? baseRun!.runNumber
            : event.runNumber,
        branch: baseRun?.branch ?? '',
        status: event.status,
        startedAt: (baseRun?.startedAt.isNotEmpty ?? false)
            ? baseRun!.startedAt
            : event.startedAt ?? '',
        endedAt: event.endedAt ?? baseRun?.endedAt,
      );
      _terminalById[event.runId] = RunningRunSummary(
        pipelineId: pipelineId,
        run: terminalRun,
      );
    } else {
      // Neither a running-like nor a terminal status (e.g. a freshly created
      // run's initial 'pending' broadcast, per bug-001). There isn't enough
      // information yet to classify the run as terminal, so it is left
      // untracked rather than misfiled into the Recent runs section; a later
      // broadcast with a running-like or terminal status will classify it.
      return;
    }
    notifyListeners();
  }

  void _onNodeRunStateChange(NodeRunStateChange event) {
    if (_disposed) return;
    if (event.status == 'running') {
      _currentNodeByRun[event.runId] = _CurrentNode(
        nodeRunId: event.nodeRunId,
        name: event.nodeName,
      );
      notifyListeners();
    } else {
      // Clear current node only if it was the one we were tracking.
      final current = _currentNodeByRun[event.runId];
      if (current != null && current.nodeRunId == event.nodeRunId) {
        _currentNodeByRun.remove(event.runId);
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _runStateSub?.cancel();
    _nodeStateSub?.cancel();
    _connectionSub?.cancel();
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
