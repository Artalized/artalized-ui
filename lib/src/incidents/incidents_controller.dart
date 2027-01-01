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

import '../models/incident.dart';
import '../models/pipeline.dart';
import '../pipelines/pipeline_api_service.dart';
import 'incident_group.dart';
import 'incidents_api_service.dart';

// REQ-UI-070: drives the cross-run/cross-pipeline incidents backlog view --
// the workbench's incidents surfaces and `IncidentsScreen` share ONE
// instance of this controller (constructed by the workbench shell, passed
// through on navigation) so there is a single
// WebSocket connection and a single `incidents.list` fetch per project
// session, and the badge count can never drift from what the open view shows.
class IncidentsController extends ChangeNotifier {
  IncidentsController({
    required IncidentsApiService api,
    required PipelineApiService pipelineApi,
    required this.projectId,
  })  : _api = api,
        _pipelineApi = pipelineApi;

  final IncidentsApiService _api;
  final PipelineApiService _pipelineApi;
  final String projectId;

  bool _disposed = false;
  bool _isLoading = false;
  String? _error;

  // The selected project's incident set as last fetched -- REQ-UI-070's
  // resolved-during-breakdown decision is no client-side pagination, so the
  // `resolved` / pipeline filters below are applied client-side against this
  // one fetch rather than re-querying the server per filter change.
  List<Incident> _all = const [];

  final Map<String, Pipeline> _pipelinesById = {};

  StreamSubscription<Incident>? _incidentCreatedSub;
  StreamSubscription<List<int>>? _incidentsClosedSub;

  // The list request in flight, and whether the answer it gets is already
  // known to be out of date.
  Future<void>? _refreshing;
  bool _refreshAgain = false;

  // AC-002: default is open-only.
  bool _includeResolved = false;
  // AC-002: null means "all pipelines".
  String? _pipelineFilter;

  bool get isLoading => _isLoading;
  String? get error => _error;
  bool get includeResolved => _includeResolved;
  String? get pipelineFilter => _pipelineFilter;

  // Every pipeline id present in the fetched incident set, for the filter
  // dropdown's option list -- not every pipeline of the project, so the
  // dropdown never offers a pipeline with no incidents to filter to.
  List<String> get pipelineIdsWithIncidents {
    final ids = _all.map((i) => i.openPipelineId).toSet().toList(growable: false);
    ids.sort((a, b) => pipelineName(a).toLowerCase().compareTo(
          pipelineName(b).toLowerCase(),
        ));
    return ids;
  }

  // The name for an [Incident.openPipelineId]. A pipeline that is no longer
  // listed goes by the id its config declared, which reads better than its
  // registry id.
  String pipelineName(String pipelineId) =>
      _pipelinesById[pipelineId]?.name ??
      _all
          .where((incident) => incident.openPipelineId == pipelineId)
          .firstOrNull
          ?.pipelineId ??
      pipelineId;

  // AC-001: the rows of the backlog, filtered by [includeResolved] /
  // [pipelineFilter], ordered last-occurred descending.
  List<IncidentGroup> get groups => IncidentGroup.of(
    _all.where(
      (incident) =>
          (_includeResolved || !incident.resolved) && _passesFilter(incident),
    ),
  );

  bool _passesFilter(Incident incident) =>
      _pipelineFilter == null || incident.openPipelineId == _pipelineFilter;

  // The open incidents Clear all closes: those of the filtered pipeline.
  Iterable<Incident> get _clearable =>
      _all.where((incident) => !incident.resolved && _passesFilter(incident));

  // The open rows Clear all closes, and the ids of the incidents behind them.
  int get clearableCount => IncidentGroup.of(_clearable).length;
  List<int> get clearableIds => [
    for (final incident in _clearable) incident.id,
  ];

  // AC-002: the open row count for the nav entry's badge -- always
  // computed against the full set, independent of the current filter state,
  // so the badge reflects reality even while the view itself is filtered.
  int get openCount => IncidentGroup.of(_all.where((i) => !i.resolved)).length;

  Future<void> initialize() async {
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      await _api.initialize();
      _incidentCreatedSub = _api.incidentCreated.listen(_onIncidentCreated);
      _incidentsClosedSub = _api.incidentsClosed.listen(_markResolved);

      final pipelines = await _pipelineApi.listPipelines(projectId);
      _pipelinesById
        ..clear()
        ..addEntries(pipelines.map((p) => MapEntry(p.id, p)));

      await refresh();

      _isLoading = false;
      notifyListeners();
    } catch (e) {
      _error = e.toString();
      _isLoading = false;
      notifyListeners();
    }
  }

  // Reads the project's incidents again; a call while a read is in flight
  // joins it, as the service holds one list request at a time.
  Future<void> refresh() => _refreshing ??= _readIncidents().whenComplete(() {
    // A block body: returning the cleared future would await itself.
    _refreshing = null;
  });

  Future<void> _readIncidents() async {
    do {
      _refreshAgain = false;
      final incidents = await _api.listIncidents(projectId: projectId);
      if (_disposed) return;
      _all = incidents;
      _error = null;
      notifyListeners();
    } while (_refreshAgain);
  }

  void setIncludeResolved(bool value) {
    if (_includeResolved == value) return;
    _includeResolved = value;
    notifyListeners();
  }

  // Pass null to clear the filter (all pipelines).
  void setPipelineFilter(String? pipelineId) {
    if (_pipelineFilter == pipelineId) return;
    _pipelineFilter = pipelineId;
    notifyListeners();
  }

  // Closes the incidents the user agreed to clear. They are named, so one that
  // arrives while the user is still being asked stays open.
  Future<void> clear(List<int> incidentIds) async {
    final resolvedIds = await _api.resolveIncidents(
      incidentIds,
      projectId: projectId,
    );
    _markResolved(resolvedIds);
  }

  // An incident id is unique on the server, so ids of another project match
  // nothing here.
  void _markResolved(List<int> incidentIds) {
    if (_disposed) return;
    if (_refreshing != null) _refreshAgain = true;
    final resolvedIds = incidentIds.toSet();
    _all = [
      for (final incident in _all)
        resolvedIds.contains(incident.id)
            ? incident.copyWith(resolved: true)
            : incident,
    ];
    notifyListeners();
  }

  // AC-004 / REQ-BUG-016: `incident_created` goes to every connection and does
  // not say which project its run belongs to, so the push is not merged itself:
  // the project's list is read again, and holds the incident if it is ours.
  void _onIncidentCreated(Incident _) {
    if (_disposed) return;
    if (_refreshing != null) {
      _refreshAgain = true;
      return;
    }
    // A failed read keeps the last list; the next push or a retry reads again.
    refresh().ignore();
  }

  @override
  void dispose() {
    _disposed = true;
    _incidentCreatedSub?.cancel();
    _incidentsClosedSub?.cancel();
    _api.dispose();
    super.dispose();
  }
}
