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

import 'package:flutter/material.dart';

import '../../monitor/pipeline_monitor_controller.dart';
import '../pipeline_monitor_screen.dart';
import 'monitor_detail_sections.dart';
import '../../theme/app_tokens.dart';

// REQ-UI-083 AC-002: the inspector's Incidents tab. Filters
// `controller.incidents` to the selected run and node (the controller's
// [PipelineMonitorController.incidentsForNode] already scopes to both --
// `_incidents` is fetched per selected run, and it filters by node id) and
// reuses `MonitorDetailSections.buildIncidentRow` unchanged: occurrence
// count, resolved/open chip, Resolve action, watchdog note. The existing
// lazy `_loadIncidentsIfNeeded` fetch (triggered from
// `PipelineMonitorController.selectNode`) is left untouched -- this tab adds
// no second fetch, it only reads what is already loaded.
class InspectorIncidentsTab extends StatefulWidget {
  const InspectorIncidentsTab({
    super.key,
    required this.controller,
    required this.nodeId,
  });

  final PipelineMonitorController controller;
  final String nodeId;

  @override
  State<InspectorIncidentsTab> createState() => _InspectorIncidentsTabState();
}

class _InspectorIncidentsTabState extends State<InspectorIncidentsTab> {
  // REQ-SERVER-028: incident ids with an incidents.resolve round-trip in
  // flight, so each row's Resolve button disables (and shows a spinner)
  // while its own request runs.
  final Set<int> _resolvingIncidentIds = {};

  @override
  Widget build(BuildContext context) {
    final incidents = widget.controller.incidentsForNode(widget.nodeId);
    if (incidents.isEmpty) {
      return const Center(
        child: Text('No incidents recorded for this node.'),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        key: PipelineMonitorScreen.incidentSectionKey,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final incident in incidents)
            MonitorDetailSections.buildIncidentRow(
              context,
              incident,
              isResolving: _resolvingIncidentIds.contains(incident.id),
              onResolve: () => _resolveIncident(incident.id),
            ),
        ],
      ),
    );
  }

  // Sends `incidents.resolve` via the controller, keeping the row's button
  // disabled for the duration of the round-trip. On failure the incident
  // stays open and the button simply re-enables.
  Future<void> _resolveIncident(int incidentId) async {
    setState(() => _resolvingIncidentIds.add(incidentId));
    try {
      await widget.controller.resolveIncident(incidentId);
    } catch (_) {
      // Best-effort: incidents are supplementary.
    } finally {
      if (mounted) {
        setState(() => _resolvingIncidentIds.remove(incidentId));
      }
    }
  }
}
