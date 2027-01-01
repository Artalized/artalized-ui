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

// REQ-PIPELINE-108: parsed shapes of the server's `node_history_replay`,
// `node_history_replay_comparison` and `node_history_replay_comparisons`
// messages, and of the `replay_of` link a replay run carries. The server owns
// every figure and every limit; the client parses and renders, tolerating
// unknown fields. A null on the wire stays null here (never 0).

int? _intOrNull(Object? raw) => raw is num ? raw.toInt() : null;

double? _doubleOrNull(Object? raw) => raw is num ? raw.toDouble() : null;

Map<String, dynamic> _mapOrEmpty(Object? raw) =>
    raw is Map ? Map<String, dynamic>.from(raw) : const <String, dynamic>{};

/// The dispatch class of a replayed node: `sampled` replays N times per side,
/// `deterministic` replays once per side and reports an output diff.
const String replayDispatchSampled = 'sampled';
const String replayDispatchDeterministic = 'deterministic';

/// The outcome label the server gives a sample that asked a human more
/// questions than the recording holds.
const String replayOutcomeHitlDiverged = 'hitl_diverged';

/// The link a replay run carries to the execution it replays.
@immutable
class ReplayOf {
  const ReplayOf({
    required this.nodeRunId,
    required this.nodeIdentity,
    required this.runId,
  });

  final String nodeRunId;
  final String nodeIdentity;
  final String runId;

  /// The node id, the last segment of `<pack>:<pipeline>/<node>`.
  String get nodeLabel {
    final slash = nodeIdentity.lastIndexOf('/');
    return slash < 0 ? nodeIdentity : nodeIdentity.substring(slash + 1);
  }

  /// Parses the wire `replay_of` object; null when it is absent or malformed.
  static ReplayOf? tryParse(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final nodeRunId = raw['node_run_id'];
    if (nodeRunId is! String || nodeRunId.isEmpty) {
      return null;
    }
    return ReplayOf(
      nodeRunId: nodeRunId,
      nodeIdentity: raw['node_identity'] as String? ?? '',
      runId: raw['run_id'] as String? ?? '',
    );
  }
}

/// The reply to `node_history.replay`.
@immutable
class NodeReplayLaunch {
  const NodeReplayLaunch({
    required this.replayRunId,
    required this.comparisonId,
    this.samplesPerSide,
    this.dispatchClass,
    this.definitionHashA,
    this.definitionHashB,
  });

  final String replayRunId;
  final String comparisonId;
  final int? samplesPerSide;
  final String? dispatchClass;
  final String? definitionHashA;
  final String? definitionHashB;

  factory NodeReplayLaunch.fromJson(Map<String, dynamic> json) =>
      NodeReplayLaunch(
        replayRunId: json['replay_run_id'] as String? ?? '',
        comparisonId: json['comparison_id'] as String? ?? '',
        samplesPerSide: _intOrNull(json['samples_per_side']),
        dispatchClass: json['dispatch_class'] as String?,
        definitionHashA: json['definition_hash_a'] as String?,
        definitionHashB: json['definition_hash_b'] as String?,
      );
}

/// min / median / p95 / max of one measured quantity over a side's samples.
@immutable
class ReplaySpread {
  const ReplaySpread({this.min, this.median, this.p95, this.max});

  final double? min;
  final double? median;
  final double? p95;
  final double? max;

  factory ReplaySpread.fromJson(Map<String, dynamic> json) => ReplaySpread(
        min: _doubleOrNull(json['min']),
        median: _doubleOrNull(json['median']),
        p95: _doubleOrNull(json['p95']),
        max: _doubleOrNull(json['max']),
      );
}

/// One side's distribution over its samples.
@immutable
class ReplaySideDistribution {
  const ReplaySideDistribution({
    this.sampleCount = 0,
    this.totalTokens = const ReplaySpread(),
    this.durationSeconds = const ReplaySpread(),
    this.outcomes = const {},
  });

  final int sampleCount;
  final ReplaySpread totalTokens;
  final ReplaySpread durationSeconds;

  /// Outcome label (`completed`, `failed`, `hitl_diverged`, `refused`) to count.
  final Map<String, int> outcomes;

  factory ReplaySideDistribution.fromJson(Map<String, dynamic> json) {
    final rawOutcomes = _mapOrEmpty(json['outcomes']);
    return ReplaySideDistribution(
      sampleCount: _intOrNull(json['sample_count']) ?? 0,
      totalTokens: ReplaySpread.fromJson(_mapOrEmpty(json['total_tokens'])),
      durationSeconds:
          ReplaySpread.fromJson(_mapOrEmpty(json['duration_seconds'])),
      outcomes: {
        for (final entry in rawOutcomes.entries)
          entry.key: _intOrNull(entry.value) ?? 0,
      },
    );
  }
}

/// How faithfully one snapshot part was reproduced.
@immutable
class ReplayFidelityEntry {
  const ReplayFidelityEntry({
    required this.part,
    required this.status,
    this.detail,
  });

  final String part;

  /// `exact`, `substituted` or `not_reproduced`; an unknown value is kept.
  final String status;
  final String? detail;
}

/// One replay sample, a node-run row under the replay run.
@immutable
class NodeReplaySample {
  const NodeReplaySample({
    required this.side,
    required this.sampleIndex,
    required this.outcome,
    this.nodeRunId,
    this.totalTokens,
    this.reportedCost,
    this.durationSeconds,
    this.output,
  });

  final String side;
  final int sampleIndex;
  final String outcome;
  final String? nodeRunId;
  final int? totalTokens;
  final double? reportedCost;
  final double? durationSeconds;
  final String? output;

  factory NodeReplaySample.fromJson(Map<String, dynamic> json) =>
      NodeReplaySample(
        side: json['side'] as String? ?? '',
        sampleIndex: _intOrNull(json['sample_index']) ?? 0,
        outcome: json['outcome'] as String? ?? 'unknown',
        nodeRunId: json['node_run_id'] as String?,
        totalTokens: _intOrNull(json['total_tokens']),
        reportedCost: _doubleOrNull(json['reported_cost']),
        durationSeconds: _doubleOrNull(json['duration_seconds']),
        output: json['output'] as String?,
      );
}

/// A stored replay comparison (`node_history_replay_comparison`, or one entry
/// of `node_history_replay_comparisons`, which carries no samples).
@immutable
class NodeReplayComparison {
  const NodeReplayComparison({
    required this.id,
    required this.nodeIdentity,
    required this.status,
    this.replayRunId,
    this.sourceNodeRunId,
    this.definitionHashA,
    this.definitionHashB,
    this.dispatchClass,
    this.samplesPerSide,
    this.refusalReason,
    this.fidelity = const [],
    this.distributionA,
    this.distributionB,
    this.outputDiff,
    this.createdAt,
    this.completedAt,
    this.samples = const [],
  });

  final String id;
  final String nodeIdentity;

  /// `pending`, `running`, `completed`, `failed` or `refused`.
  final String status;
  final String? replayRunId;
  final String? sourceNodeRunId;
  final String? definitionHashA;
  final String? definitionHashB;
  final String? dispatchClass;
  final int? samplesPerSide;
  final String? refusalReason;
  final List<ReplayFidelityEntry> fidelity;

  /// Set for a sampled node; null for a deterministic one.
  final ReplaySideDistribution? distributionA;
  final ReplaySideDistribution? distributionB;

  /// The unified diff of side A against side B; set for a deterministic node.
  final String? outputDiff;
  final String? createdAt;
  final String? completedAt;
  final List<NodeReplaySample> samples;

  bool get isSampled => distributionA != null || distributionB != null;

  bool get hasOutputDiff => outputDiff != null;

  factory NodeReplayComparison.fromJson(Map<String, dynamic> json) {
    final rawFidelity = _mapOrEmpty(json['fidelity']);
    final rawDistribution = json['distribution'];
    final distribution = _mapOrEmpty(rawDistribution);
    final rawSamples = json['samples'];
    return NodeReplayComparison(
      id: json['id'] as String? ?? '',
      nodeIdentity: json['node_identity'] as String? ?? '',
      status: json['status'] as String? ?? 'unknown',
      replayRunId: json['replay_run_id'] as String?,
      sourceNodeRunId: json['source_node_run_id'] as String?,
      definitionHashA: json['definition_hash_a'] as String?,
      definitionHashB: json['definition_hash_b'] as String?,
      dispatchClass: json['dispatch_class'] as String?,
      samplesPerSide: _intOrNull(json['samples_per_side']),
      refusalReason: json['refusal_reason'] as String?,
      fidelity: [
        for (final entry in rawFidelity.entries)
          ReplayFidelityEntry(
            part: entry.key,
            status: _mapOrEmpty(entry.value)['status'] as String? ?? 'unknown',
            detail: _mapOrEmpty(entry.value)['detail'] as String?,
          ),
      ],
      distributionA: distribution['a'] is Map
          ? ReplaySideDistribution.fromJson(_mapOrEmpty(distribution['a']))
          : null,
      distributionB: distribution['b'] is Map
          ? ReplaySideDistribution.fromJson(_mapOrEmpty(distribution['b']))
          : null,
      outputDiff: json['output_diff'] as String?,
      createdAt: json['created_at'] as String?,
      completedAt: json['completed_at'] as String?,
      samples: [
        if (rawSamples is List)
          for (final sample in rawSamples)
            NodeReplaySample.fromJson(_mapOrEmpty(sample)),
      ],
    );
  }
}

/// The stored comparisons for one node identity, newest first.
@immutable
class NodeReplayComparisonList {
  const NodeReplayComparisonList({
    required this.nodeIdentity,
    this.comparisons = const [],
  });

  final String nodeIdentity;
  final List<NodeReplayComparison> comparisons;

  factory NodeReplayComparisonList.fromJson(Map<String, dynamic> json) =>
      NodeReplayComparisonList(
        nodeIdentity: json['node_identity'] as String? ?? '',
        comparisons: [
          for (final entry
              in (json['comparisons'] as List<dynamic>? ?? const []))
            NodeReplayComparison.fromJson(_mapOrEmpty(entry)),
        ],
      );
}

/// What the launch dialog prefills its patch editors from. Supplied by a
/// caller that can read the node's definition (the pipeline editor holds it);
/// absent otherwise, in which case the editors start empty.
@immutable
class NodeReplayDefinition {
  const NodeReplayDefinition({
    this.nodeType,
    this.prompt,
    this.assets = const {},
  });

  /// The node's `type:` (`agent`, `script`, ...), which decides the
  /// dispatch-class hint; null when unknown.
  final String? nodeType;

  /// The node's inline prompt, or null when it has none.
  final String? prompt;

  /// Pack-relative asset path to its current text (empty when not readable).
  final Map<String, String> assets;

  /// Whether the node replays once per side with an output diff.
  bool get isDeterministic => nodeType == 'script';
}
