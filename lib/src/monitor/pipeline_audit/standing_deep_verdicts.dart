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

import '../../models/deep_audit.dart';
import '../../models/pipeline_audit.dart';
import '../../models/run_audit.dart';
import '../pipeline_monitor_api_service.dart';
import 'deep_audit_store.dart';

/// The deep verdicts that stand for each node now, keyed by node identity.
///
/// A verdict stands while the definition it judged is the node's current one,
/// which the pipeline audit [audit] tells. Per scope the newest audit wins; an
/// `unauditable` verdict judged nothing, so it only stands when no audit of
/// that definition reached a verdict. A server that lists the deep audits
/// applies the same rules itself.
Map<String, List<AuditVerdictMark>> standingDeepVerdicts(
  PipelineAudit audit,
  Iterable<DeepAudit> deepAudits,
) {
  final newestFirst = deepAudits.toList()
    ..sort((a, b) => (b.createdAt ?? '').compareTo(a.createdAt ?? ''));
  final standing = <String, List<AuditVerdictMark>>{};
  for (final node in audit.nodes) {
    final definitionHash = node.currentDefinitionHash;
    if (definitionHash == null) continue;
    final byScope = <AuditScope, AuditVerdictMark>{};
    for (final deepAudit in newestFirst) {
      final judgedCurrent = deepAudit.nodes.any(
        (planned) =>
            planned.nodeIdentity == node.nodeIdentity &&
            planned.definitionHash == definitionHash,
      );
      if (!judgedCurrent) continue;
      for (final verdict in deepAudit.verdictsOf(node.nodeIdentity)) {
        final mark = verdict.verdict.mark;
        final known = byScope[mark.scope];
        final replacesUnjudged =
            known?.verdict == AuditVerdictKind.unauditable &&
            mark.verdict != AuditVerdictKind.unauditable;
        if (known == null || replacesUnjudged) byScope[mark.scope] = mark;
      }
    }
    if (byScope.isNotEmpty) {
      standing[node.nodeIdentity] = byScope.values.toList();
    }
  }
  return standing;
}

/// Reads the standing verdicts of one pipeline for the run monitor's graph.
///
/// The server lists them. For an older server that cannot, they are worked out
/// from the deep audits this device knows.
class StandingDeepVerdictLoader {
  StandingDeepVerdictLoader({
    required this.service,
    required this.pipelineId,
    this.store = const DeepAuditStore(),
  });

  final Object service;
  final String pipelineId;
  final DeepAuditStore store;

  /// An ended audit no longer changes, so it is read once.
  final Map<String, DeepAudit> _ended = {};

  /// Whether the last [load] saw a deep audit that has not ended yet.
  bool get hasActiveAudit => _hasActiveAudit;
  bool _hasActiveAudit = false;

  /// REQ-PIPELINE-109: whether the last [load] had the server list a deep
  /// audit. Without one no run can have patches, so nobody asks for them.
  bool get hasListedAudits => _hasListedAudits;
  bool _hasListedAudits = false;

  Future<Map<String, List<AuditVerdictMark>>> load() async {
    final deepSource = service;
    _hasActiveAudit = false;
    _hasListedAudits = false;
    if (deepSource is! MonitorDeepAuditSource) return const {};
    final listed = await deepSource.listDeepAudits();
    if (listed == null) return _loadKnown(deepSource);
    _hasListedAudits = listed.audits.isNotEmpty;
    _hasActiveAudit = listed.audits.any((audit) => audit.status.isActive);
    return listed.standingVerdicts;
  }

  Future<Map<String, List<AuditVerdictMark>>> _loadKnown(
    MonitorDeepAuditSource deepSource,
  ) async {
    final auditSource = service;
    if (auditSource is! MonitorPipelineAuditSource) return const {};
    final deepAudits = <DeepAudit>[];
    for (final id in await store.load(pipelineId)) {
      final deepAudit = _ended[id] ?? await _read(deepSource, id);
      if (deepAudit == null) continue;
      if (deepAudit.hasEnded) _ended[id] = deepAudit;
      _hasActiveAudit = _hasActiveAudit || deepAudit.isActive;
      if (deepAudit.verdicts.isNotEmpty) deepAudits.add(deepAudit);
    }
    if (deepAudits.isEmpty) return const {};
    return standingDeepVerdicts(
      await auditSource.getPipelineAudit(),
      deepAudits,
    );
  }

  Future<DeepAudit?> _read(MonitorDeepAuditSource source, String id) async {
    try {
      return await source.getDeepAudit(id);
    } on PipelineMonitorApiException {
      // The server no longer has it, or does not serve deep audits.
      return null;
    }
  }
}
