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

class FakeIncidentsApiService implements IncidentsApiService {
  FakeIncidentsApiService({
    List<Incident>? initialIncidents,
    this.shouldFail = false,
    Map<int, String>? projectByIncidentId,
  }) : _incidents =
            initialIncidents != null ? List.of(initialIncidents) : [],
       _projectByIncidentId = {...?projectByIncidentId};

  final List<Incident> _incidents;
  final bool shouldFail;

  final List<Map<String, Object?>> listRequests = [];
  final List<List<int>> resolveRequests = [];
  final List<String> resolveProjectIds = [];

  // The project that owns an incident; one without an entry is every
  // project's, for the fixtures that have a single project.
  final Map<int, String> _projectByIncidentId;

  final _incidentCreatedController = StreamController<Incident>.broadcast();
  final _incidentsClosedController = StreamController<List<int>>.broadcast();

  // As on the server, the incident is listed before it is announced.
  void emitIncidentCreated(Incident incident, {String? projectId}) {
    _incidents
      ..removeWhere((existing) => existing.id == incident.id)
      ..add(incident);
    if (projectId != null) _projectByIncidentId[incident.id] = projectId;
    _incidentCreatedController.add(incident);
  }

  @override
  Future<void> initialize() async {
    if (shouldFail) throw IncidentsApiException('injected failure');
  }

  @override
  Future<List<Incident>> listIncidents({
    bool? resolved,
    String? pipelineId,
    String? projectId,
  }) async {
    listRequests.add({
      'resolved': resolved,
      'pipeline_id': pipelineId,
      'project_id': projectId,
    });
    return _incidents.where((incident) {
      final owner = _projectByIncidentId[incident.id];
      if (projectId != null && owner != null && owner != projectId) {
        return false;
      }
      if (resolved != null && incident.resolved != resolved) return false;
      if (pipelineId != null && incident.pipelineId != pipelineId) {
        return false;
      }
      return true;
    }).toList(growable: false);
  }

  @override
  Future<List<int>> resolveIncidents(
    List<int> incidentIds, {
    required String projectId,
  }) async {
    resolveRequests.add(incidentIds);
    resolveProjectIds.add(projectId);
    final owned = await listIncidents(resolved: false, projectId: projectId);
    final resolvedIds = [
      for (final incident in owned)
        if (incidentIds.contains(incident.id)) incident.id,
    ];
    _markResolved(resolvedIds);
    return resolvedIds;
  }

  void _markResolved(List<int> incidentIds) {
    for (final (index, incident) in _incidents.indexed) {
      if (incidentIds.contains(incident.id)) {
        _incidents[index] = incident.copyWith(resolved: true);
      }
    }
  }

  // As on the server, the incidents are closed before it is announced.
  void emitIncidentsClosed(List<int> incidentIds) {
    _markResolved(incidentIds);
    _incidentsClosedController.add(incidentIds);
  }

  @override
  Stream<Incident> get incidentCreated => _incidentCreatedController.stream;

  @override
  Stream<List<int>> get incidentsClosed => _incidentsClosedController.stream;

  @override
  void dispose() {
    _incidentCreatedController.close();
    _incidentsClosedController.close();
  }
}
