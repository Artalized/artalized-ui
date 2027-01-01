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


import '../models/incident.dart';

/// The same failure of the same step, over every run it happened in.
///
/// The server keeps one incident per run, so a step that fails the same way in
/// ten runs is ten incidents; the backlog shows them as one row.
class IncidentGroup {
  IncidentGroup._(this.incidents);

  /// Newest occurrence first, never empty.
  final List<Incident> incidents;

  /// The incident the row shows and opens.
  Incident get newest => incidents.first;

  int get runCount =>
      incidents.map((incident) => incident.rootRunId).toSet().length;

  int get occurrenceCount => incidents.fold(
    0,
    (total, incident) => total + incident.occurrenceCount,
  );

  static final _attemptSuffix = RegExp(r'#attempt\d+');

  /// Groups [incidents], ordered by their newest occurrence, newest first. An
  /// open and a resolved incident never share a group.
  static List<IncidentGroup> of(Iterable<Incident> incidents) {
    final newestFirst = incidents.toList()
      ..sort((a, b) => b.lastOccurredAt.compareTo(a.lastOccurredAt));
    final groups = <Object, List<Incident>>{};
    for (final incident in newestFirst) {
      final subRunScope = incident.runId
          .substring(incident.rootRunId.length)
          .replaceAll(_attemptSuffix, '');
      final key = (
        incident.openPipelineId,
        subRunScope,
        incident.nodeId,
        incident.failureReason,
        incident.resolved,
      );
      groups.putIfAbsent(key, () => []).add(incident);
    }
    return [for (final group in groups.values) IncidentGroup._(group)];
  }
}
