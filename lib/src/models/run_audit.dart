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

import 'package:flutter/foundation.dart';

import 'pipeline_audit.dart' show stripAttemptSuffix;

// REQ-PIPELINE-107: the per-run audit as the server serves it -- the `audit`
// block of `runs.get` and the full verdict entries of `node_history.get`. Field
// names follow doc/server-websocket-api.md ("Run audit verdicts"). A token kind
// nobody reported is null, never zero.
//
// REQ-UI-138: the server no longer starts a per-run audit; these shapes keep
// the recorded ones readable. A deep audit's verdicts use the same verdict entry.

// What a verdict judges. The wire names are the server's scope vocabulary
// (artalized_pipeline.audit_model.SCOPES).
enum AuditScope {
  intent('intent', 'Intent'),
  correctness('correctness', 'Correctness'),
  efficiency('efficiency', 'Efficiency'),
  fit('fit', 'Fit'),
  robustness('robustness', 'Robustness');

  const AuditScope(this.wireName, this.label);

  final String wireName;
  final String label;

  static AuditScope? fromWireName(String? name) {
    for (final scope in AuditScope.values) {
      if (scope.wireName == name) return scope;
    }
    return null;
  }
}

enum AuditVerdictKind {
  pass('pass'),
  finding('finding'),
  unauditable('unauditable'),
  cached('cached');

  const AuditVerdictKind(this.wireName);

  final String wireName;

  String get label => switch (this) {
    AuditVerdictKind.pass => 'Pass',
    AuditVerdictKind.finding => 'Finding',
    AuditVerdictKind.unauditable => 'Unauditable',
    AuditVerdictKind.cached => 'Cached',
  };

  static AuditVerdictKind? fromWireName(String? name) {
    for (final kind in AuditVerdictKind.values) {
      if (kind.wireName == name) return kind;
    }
    return null;
  }
}

enum AuditSeverity {
  info('info'),
  warn('warn'),
  fail('fail');

  const AuditSeverity(this.wireName);

  final String wireName;

  String get label => switch (this) {
    AuditSeverity.info => 'Info',
    AuditSeverity.warn => 'Warn',
    AuditSeverity.fail => 'Fail',
  };

  static AuditSeverity? fromWireName(String? name) {
    for (final severity in AuditSeverity.values) {
      if (severity.wireName == name) return severity;
    }
    return null;
  }
}

// The audit lifecycle: `pending` covers both "the run has not ended yet" and
// "queued"; `unavailable` means the audit could not start (see
// [RunAudit.statusReason]).
enum RunAuditStatus {
  pending('pending'),
  running('running'),
  completed('completed'),
  failed('failed'),
  unavailable('unavailable');

  const RunAuditStatus(this.wireName);

  final String wireName;

  static RunAuditStatus fromWireName(String? name) {
    for (final status in RunAuditStatus.values) {
      if (status.wireName == name) return status;
    }
    return RunAuditStatus.pending;
  }
}

// What a DAG node's badge shows, ordered worst first: a failing finding, a
// warning, an info finding, an unauditable execution, then a clean one (a
// pass, or a cached verdict that reused a pass). A cached verdict that reused a
// finding badges as that finding.
enum AuditBadgeLevel { fail, warn, info, unauditable, clean }

// The audit's own measured token cost of one execution, or of the whole audit.
// One auditor session judges every scope of an execution, so a cost is never a
// single verdict's.
@immutable
class AuditTokens {
  const AuditTokens({
    this.input,
    this.output,
    this.cacheCreation,
    this.cacheRead,
    this.thinking,
    this.total,
  });

  final int? input;
  final int? output;
  final int? cacheCreation;
  final int? cacheRead;
  final int? thinking;
  final int? total;

  bool get hasAnyFigure => total != null;

  static AuditTokens? tryParse(Object? raw) {
    if (raw is! Map) return null;
    int? figure(String key) => (raw[key] as num?)?.toInt();
    return AuditTokens(
      input: figure('input'),
      output: figure('output'),
      cacheCreation: figure('cache_creation'),
      cacheRead: figure('cache_read'),
      thinking: figure('thinking'),
      total: figure('total'),
    );
  }
}

// Whether a verdict is a finding: judged on this run, or a `cached` verdict
// that reused an earlier execution's finding (still a finding, just not judged
// again).
bool _isFinding(AuditVerdictKind verdict, AuditVerdictKind? cachedVerdict) =>
    verdict == AuditVerdictKind.finding ||
    (verdict == AuditVerdictKind.cached &&
        cachedVerdict == AuditVerdictKind.finding);

// The compact `{scope, verdict, severity, cached_verdict}` entry of a
// `runs.get` node run.
@immutable
class AuditVerdictMark {
  const AuditVerdictMark({
    required this.scope,
    required this.verdict,
    this.severity,
    this.cachedVerdict,
  });

  final AuditScope scope;
  final AuditVerdictKind verdict;
  final AuditSeverity? severity;
  // On a `cached` verdict, the verdict it reused (pass or finding).
  final AuditVerdictKind? cachedVerdict;

  bool get isFinding => _isFinding(verdict, cachedVerdict);

  AuditBadgeLevel get level {
    if (isFinding) {
      return switch (severity) {
        AuditSeverity.fail => AuditBadgeLevel.fail,
        AuditSeverity.warn => AuditBadgeLevel.warn,
        _ => AuditBadgeLevel.info,
      };
    }
    if (verdict == AuditVerdictKind.unauditable) {
      return AuditBadgeLevel.unauditable;
    }
    return AuditBadgeLevel.clean;
  }

  static AuditVerdictMark? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final scope = AuditScope.fromWireName(raw['scope'] as String?);
    final verdict = AuditVerdictKind.fromWireName(raw['verdict'] as String?);
    if (scope == null || verdict == null) return null;
    return AuditVerdictMark(
      scope: scope,
      verdict: verdict,
      severity: AuditSeverity.fromWireName(raw['severity'] as String?),
      cachedVerdict: AuditVerdictKind.fromWireName(
        raw['cached_verdict'] as String?,
      ),
    );
  }

  // The badge level a node shows: the worst of its marks, or null when it
  // has none (the node was never audited).
  static AuditBadgeLevel? worstLevel(Iterable<AuditVerdictMark> marks) {
    AuditBadgeLevel? worst;
    for (final mark in marks) {
      final level = mark.level;
      if (worst == null || level.index < worst.index) worst = level;
    }
    return worst;
  }
}

// One full verdict (`runs.get` audit.verdicts, `node_history.get`
// audit_verdicts).
@immutable
class AuditVerdict {
  const AuditVerdict({
    required this.nodeRunId,
    required this.nodeId,
    required this.shortId,
    required this.subRunDepth,
    required this.scope,
    required this.scopeVersion,
    required this.verdict,
    required this.reason,
    this.severity,
    this.origin,
    this.handbookRule,
    this.proposal,
    this.evidence = const [],
    this.cachedFromNodeRunId,
    this.cachedVerdict,
  });

  final String nodeRunId;
  final String nodeId;
  final String shortId;
  final int subRunDepth;
  final AuditScope scope;
  final int scopeVersion;
  final AuditVerdictKind verdict;
  final AuditSeverity? severity;
  final String reason;
  final String? origin;
  final String? handbookRule;
  // Fit findings only: advice for the pipeline generator. The audit never
  // edits a pipeline.
  final String? proposal;
  final List<Map<String, dynamic>> evidence;
  final String? cachedFromNodeRunId;
  // On a `cached` verdict, the verdict it reused (pass or finding).
  final AuditVerdictKind? cachedVerdict;

  AuditVerdictMark get mark => AuditVerdictMark(
    scope: scope,
    verdict: verdict,
    severity: severity,
    cachedVerdict: cachedVerdict,
  );

  bool get isFinding => _isFinding(verdict, cachedVerdict);

  bool get isCachedFinding => isFinding && verdict == AuditVerdictKind.cached;

  // "Finding", or "Finding (cached)" for a finding reused from an earlier
  // execution.
  String get verdictLabel =>
      verdict == AuditVerdictKind.cached && cachedVerdict != null
      ? '${cachedVerdict!.label} (cached)'
      : verdict.label;

  // Short label for a node row: the alias when the server sent one.
  String get nodeLabel => shortId.isNotEmpty ? shortId : nodeId;

  static AuditVerdict? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final scope = AuditScope.fromWireName(raw['scope'] as String?);
    final verdict = AuditVerdictKind.fromWireName(raw['verdict'] as String?);
    final nodeRunId = raw['node_run_id'] as String?;
    if (scope == null || verdict == null || nodeRunId == null) return null;
    final rawEvidence = raw['evidence'];
    return AuditVerdict(
      nodeRunId: nodeRunId,
      nodeId: (raw['node_id'] as String?) ?? '',
      shortId: (raw['short_id'] as String?) ?? '',
      subRunDepth: (raw['sub_run_depth'] as num?)?.toInt() ?? 0,
      scope: scope,
      scopeVersion: (raw['scope_version'] as num?)?.toInt() ?? 0,
      verdict: verdict,
      severity: AuditSeverity.fromWireName(raw['severity'] as String?),
      reason: (raw['reason'] as String?) ?? '',
      origin: raw['origin'] as String?,
      handbookRule: raw['handbook_rule'] as String?,
      proposal: raw['proposal'] as String?,
      evidence: [
        if (rawEvidence is List)
          for (final entry in rawEvidence)
            if (entry is Map<String, dynamic>) entry,
      ],
      cachedFromNodeRunId: raw['cached_from_node_run_id'] as String?,
      cachedVerdict: AuditVerdictKind.fromWireName(
        raw['cached_verdict'] as String?,
      ),
    );
  }

  static List<AuditVerdict> parseList(Object? raw) => [
    if (raw is List)
      for (final entry in raw) ?AuditVerdict.tryParse(entry),
  ];
}

// The `audit` block of a `runs.get` run.
@immutable
class RunAudit {
  const RunAudit({
    required this.scopes,
    required this.status,
    this.agentSample,
    this.statusReason,
    this.auditRunId,
    this.done = 0,
    this.total = 0,
    this.tokenCost = const AuditTokens(),
    this.verdicts = const [],
  });

  final List<AuditScope> scopes;
  final int? agentSample;
  final RunAuditStatus status;
  final String? statusReason;
  final String? auditRunId;
  final int done;
  final int total;
  final AuditTokens tokenCost;
  final List<AuditVerdict> verdicts;

  // Findings judged on this run plus findings reused from the cache: a repeat
  // run whose verdicts all came from the cache still reports them.
  int get findingCount => verdicts.where((v) => v.isFinding).length;

  int get cachedFindingCount => verdicts.where((v) => v.isCachedFinding).length;

  bool get isSettled =>
      status == RunAuditStatus.completed ||
      status == RunAuditStatus.failed ||
      status == RunAuditStatus.unavailable;

  RunAudit copyWith({RunAuditStatus? status, int? done, int? total}) {
    return RunAudit(
      scopes: scopes,
      agentSample: agentSample,
      status: status ?? this.status,
      statusReason: statusReason,
      auditRunId: auditRunId,
      done: done ?? this.done,
      total: total ?? this.total,
      tokenCost: tokenCost,
      verdicts: verdicts,
    );
  }

  // Null when the run carries no audit option (the block is `null`).
  static RunAudit? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final progress = raw['progress'];
    return RunAudit(
      scopes: [
        if (raw['scopes'] is List)
          for (final name in raw['scopes'] as List)
            ?AuditScope.fromWireName(name as String?),
      ],
      agentSample: (raw['agent_sample'] as num?)?.toInt(),
      status: RunAuditStatus.fromWireName(raw['status'] as String?),
      statusReason: raw['status_reason'] as String?,
      auditRunId: raw['audit_run_id'] as String?,
      done: progress is Map ? (progress['done'] as num?)?.toInt() ?? 0 : 0,
      total: progress is Map ? (progress['total'] as num?)?.toInt() ?? 0 : 0,
      tokenCost: AuditTokens.tryParse(raw['token_cost']) ?? const AuditTokens(),
      verdicts: AuditVerdict.parseList(raw['verdicts']),
    );
  }
}

// The `run_audit_changed` push: the audit's status and progress only; the
// verdicts are re-read with `runs.get`.
@immutable
class RunAuditChange {
  const RunAuditChange({
    required this.runId,
    required this.status,
    required this.done,
    required this.total,
  });

  final String runId;
  final RunAuditStatus status;
  final int done;
  final int total;

  static RunAuditChange? tryParse(Map<String, dynamic> message) {
    final runId = message['run_id'] as String?;
    final audit = message['audit'];
    if (runId == null || audit is! Map) return null;
    final progress = audit['progress'];
    return RunAuditChange(
      runId: runId,
      status: RunAuditStatus.fromWireName(audit['status'] as String?),
      done: progress is Map ? (progress['done'] as num?)?.toInt() ?? 0 : 0,
      total: progress is Map ? (progress['total'] as num?)?.toInt() ?? 0 : 0,
    );
  }
}

// What one `runs.get` frame says about audits: the recorded per-run audit, and
// the identity each node run is audited under. Identities are indexed by the
// sub-run scope the node run belongs to (the bare run id for the invoking
// pipeline, `<run>/<key>` inside a sub-run) and then by every id the DAG may key
// the node under.
@immutable
class RunAuditSnapshot {
  const RunAuditSnapshot({this.audit, this.identitiesByScope = const {}});

  static const empty = RunAuditSnapshot();

  final RunAudit? audit;
  final Map<String, Map<String, String>> identitiesByScope;

  // The node identity (`<pack>:<pipeline>/<node>`) of [nodeId] in [scope]. A
  // node that has not run yet takes the prefix its scope's other nodes share;
  // null when no node of the scope ran.
  String? identityFor(String scope, String nodeId) {
    final identities = identitiesByScope[scope];
    final known = identities?[nodeId];
    if (known != null || identities == null || identities.isEmpty) return known;
    final sibling = identities.values.first;
    return '${sibling.substring(0, sibling.lastIndexOf('/') + 1)}$nodeId';
  }

  // Parses a `runs.get` `run` payload.
  static RunAuditSnapshot fromRunPayload(Map<String, dynamic> run) {
    final runId = run['id'] as String?;
    final identitiesByScope = <String, Map<String, String>>{};
    final nodeRuns = run['node_runs'];
    if (nodeRuns is List) {
      for (final entry in nodeRuns) {
        if (entry is! Map<String, dynamic>) continue;
        final identity = entry['node_identity'];
        if (identity is! String || !identity.contains('/')) continue;
        final byNode = identitiesByScope.putIfAbsent(
          _scopeOf(entry, runId),
          () => {},
        );
        for (final key in [entry['short_id'], entry['node_id']]) {
          if (key is String && key.isNotEmpty) {
            byNode[key] = stripAttemptSuffix(identity);
          }
        }
      }
    }
    return RunAuditSnapshot(
      audit: RunAudit.tryParse(run['audit']),
      identitiesByScope: identitiesByScope,
    );
  }

  static String _scopeOf(Map<String, dynamic> nodeRun, String? runId) {
    final scope = nodeRun['variable_scope'] as String?;
    if (scope != null && scope.isNotEmpty) return scope;
    return runId ?? '';
  }
}
