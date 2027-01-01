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

// REQ-PIPELINE-076: per-node-run token usage and reported cost, parsed from
// the `usage` object the server attaches to a `runs.get` node_run entry and
// to the attempt-scoped `node_run_state_changed` broadcast. The server always
// emits a full object with every member explicit (never a bare 0 for "not
// reported", never the key omitted), so a client never has to distinguish
// "old row predating this field" from "this tool reported nothing" -- both
// read as every field null, and [hasAnyFigure] is false either way.
//
// Mirrors the file-header and doc-comment style of node_run_detail.dart.
// REQ-PIPELINE-089: a prompt-cache lapse flagged before a shared/fork node's
// `--resume` -- the predecessor node run sat idle longer than the effective
// cache TTL, so the resume re-bills the whole prefix as a cache write. Null on
// [NodeUsage.cacheLapse] for a normal cache write.
@immutable
class CacheLapse {
  const CacheLapse({
    required this.predecessor,
    required this.elapsedSeconds,
    required this.effectiveTtlSeconds,
  });

  final String predecessor;
  final double elapsedSeconds;
  final int effectiveTtlSeconds;

  // Tolerant of a null or malformed member: anything that is not a complete
  // lapse marker reads as "no lapse".
  static CacheLapse? tryParse(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    final predecessor = json['predecessor'];
    final elapsed = json['elapsed_seconds'];
    final ttl = json['effective_ttl_seconds'];
    if (predecessor is! String || elapsed is! num || ttl is! num) {
      return null;
    }
    return CacheLapse(
      predecessor: predecessor,
      elapsedSeconds: elapsed.toDouble(),
      effectiveTtlSeconds: ttl.toInt(),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CacheLapse &&
          predecessor == other.predecessor &&
          elapsedSeconds == other.elapsedSeconds &&
          effectiveTtlSeconds == other.effectiveTtlSeconds;

  @override
  int get hashCode =>
      Object.hash(predecessor, elapsedSeconds, effectiveTtlSeconds);
}

@immutable
class NodeUsage {
  const NodeUsage({
    this.inputTokens,
    this.outputTokens,
    this.cacheCreationTokens,
    this.cacheReadTokens,
    this.thinkingTokens,
    this.reportedCost,
    this.cacheLapse,
  });

  // No usage reported at all -- every field null. Used both as the parse
  // fallback for a missing/malformed `usage` object and to seed a node that
  // has not started.
  static const empty = NodeUsage();

  final int? inputTokens;
  final int? outputTokens;
  final int? cacheCreationTokens;
  final int? cacheReadTokens;
  final int? thinkingTokens;
  final double? reportedCost;
  final CacheLapse? cacheLapse;

  // True when at least one figure was reported. A node whose tool reports no
  // usage at all (or that has not started) has every field null and this is
  // false -- the caller renders "not reported" / "measuring…", NEVER "0".
  bool get hasAnyFigure =>
      inputTokens != null ||
      outputTokens != null ||
      cacheCreationTokens != null ||
      cacheReadTokens != null ||
      thinkingTokens != null ||
      reportedCost != null;

  // Tolerant of a null or partial `usage` object -- a server build that
  // predates the field, or a node_run row it predates, both read as
  // [NodeUsage.empty] rather than throwing.
  factory NodeUsage.fromJson(Map<String, dynamic>? usageJson) {
    if (usageJson == null) {
      return empty;
    }
    final rawCost = usageJson['reported_cost'];
    return NodeUsage(
      inputTokens: usageJson['input_tokens'] as int?,
      outputTokens: usageJson['output_tokens'] as int?,
      cacheCreationTokens: usageJson['cache_creation_tokens'] as int?,
      cacheReadTokens: usageJson['cache_read_tokens'] as int?,
      thinkingTokens: usageJson['thinking_tokens'] as int?,
      reportedCost: rawCost is num ? rawCost.toDouble() : null,
      cacheLapse: CacheLapse.tryParse(usageJson['cache_lapse']),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NodeUsage &&
          inputTokens == other.inputTokens &&
          outputTokens == other.outputTokens &&
          cacheCreationTokens == other.cacheCreationTokens &&
          cacheReadTokens == other.cacheReadTokens &&
          thinkingTokens == other.thinkingTokens &&
          reportedCost == other.reportedCost &&
          cacheLapse == other.cacheLapse;

  @override
  int get hashCode => Object.hash(
    inputTokens,
    outputTokens,
    cacheCreationTokens,
    cacheReadTokens,
    thinkingTokens,
    reportedCost,
    cacheLapse,
  );
}

// REQ-PIPELINE-082 AC-004: one `node_run_usage` ledger row for a single
// AI-tool invocation attempt, as carried by a node run's `invocations[]`
// array (both on a `runs.get` node_run entry and on the `node_run_state_changed`
// frame). Lets the detail panel render a per-attempt breakdown instead of
// only the summed [NodeUsage] the node run's `usage` field carries.
@immutable
class NodeInvocationUsage {
  const NodeInvocationUsage({
    required this.attemptNumber,
    required this.invocationKind,
    required this.outcomeStatus,
    required this.usageReported,
    this.usage = NodeUsage.empty,
    this.servedModel,
    this.createdAt,
  });

  final int attemptNumber;
  // One of: agent_node, logic_node,
  // output_schema_retry, review_reject_rerun, watchdog_recovery.
  final String invocationKind;
  // e.g. "success" | "error".
  final String outcomeStatus;
  // AC-002: false means the AI tool reported nothing at all for this
  // attempt -- every member of [usage] is null, distinct from a measured
  // zero.
  final bool usageReported;
  final NodeUsage usage;
  final String? servedModel;
  final String? createdAt;

  factory NodeInvocationUsage.fromJson(Map<String, dynamic> json) {
    return NodeInvocationUsage(
      attemptNumber: (json['attempt_number'] as num?)?.toInt() ?? 0,
      invocationKind: json['invocation_kind'] as String? ?? '',
      outcomeStatus: json['outcome_status'] as String? ?? '',
      usageReported: json['usage_reported'] == true,
      usage: NodeUsage.fromJson(json['usage'] as Map<String, dynamic>?),
      servedModel: json['served_model'] as String?,
      createdAt: json['created_at'] as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NodeInvocationUsage &&
          attemptNumber == other.attemptNumber &&
          invocationKind == other.invocationKind &&
          outcomeStatus == other.outcomeStatus &&
          usageReported == other.usageReported &&
          usage == other.usage &&
          servedModel == other.servedModel &&
          createdAt == other.createdAt;

  @override
  int get hashCode => Object.hash(
    attemptNumber,
    invocationKind,
    outcomeStatus,
    usageReported,
    usage,
    servedModel,
    createdAt,
  );
}

// Parses a node run's `invocations` array (both `runs.get` and the live
// `node_run_state_changed` frame carry it -- see `doc/server-websocket-api.md`
// REQ-PIPELINE-082 AC-004). Tolerant of a missing/malformed list, which reads
// as no ledger rows yet rather than throwing.
List<NodeInvocationUsage> parseNodeInvocations(dynamic invocationsJson) {
  if (invocationsJson is! List) {
    return const [];
  }
  return invocationsJson
      .whereType<Map<String, dynamic>>()
      .map(NodeInvocationUsage.fromJson)
      .toList(growable: false);
}
