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

import 'dart:math' as math;

import '../models/node_replay.dart';
import '../monitor/pipeline_monitor_api_service.dart';
import 'demo_node_analytics.dart';

// REQ-PIPELINE-108: offline node replay for the demo. The fixtures follow the
// server's rules (N defaults to 3 and is rejected, never clamped, above 20;
// an agent node replays N times per side, a script node once per side with an
// output diff; a pruned snapshot is refused) and are returned through the
// same wire parsers the real service uses, so the launch dialog, replay badge
// and before/after view render the server's shapes without a server.

/// The demo's one execution whose replay snapshot was pruned by retention.
const String demoPrunedNodeRunId = 'demo-nr-1';

/// A script (deterministic) demo execution, replayed once per side.
const String demoScriptNodeRunId = 'check-1';

/// An agent (sampled) demo execution of the draft node, hash `demo-hash-a`.
const String demoAgentNodeRunId = 'demo-nr-5';

/// The comparison stored before any launch, for the draft node's hash pair.
const String demoSeededComparisonId = 'demo-replay-cmp-0';

const int demoReplayDefaultSamples = 3;
const int demoReplayMaxSamples = 20;

const String _currentHash = 'demo-hash-b';
const String _patchedHash = 'demo-hash-patched';
const String _scriptDiff = '--- side A\n'
    '+++ side B\n'
    '@@ -1,3 +1,3 @@\n'
    ' checked 4 files\n'
    '-0 findings\n'
    '+1 finding: trailing whitespace in notes.md\n'
    ' done\n';

const String _patchDiff = '--- side A\n'
    '+++ side B\n'
    '@@ -1,2 +1,2 @@\n'
    ' deploying the release notes\n'
    '-connection lost, giving up\n'
    '+connection lost, trying again: deployed\n';

/// What a demo launch produced, for the service to register as a run.
class DemoReplayLaunch {
  const DemoReplayLaunch({
    required this.launch,
    required this.pipelineId,
    required this.replayOf,
  });

  final NodeReplayLaunch launch;
  final String pipelineId;
  final ReplayOf replayOf;
}

class _SourceExecution {
  const _SourceExecution({
    required this.nodeRunId,
    required this.identity,
    required this.runId,
    required this.definitionHash,
    required this.deterministic,
  });

  final String nodeRunId;
  final String identity;
  final String runId;
  final String definitionHash;
  final bool deterministic;

  String get pipelineId {
    final afterPack = identity.substring(identity.indexOf(':') + 1);
    return afterPack.substring(0, afterPack.indexOf('/'));
  }
}

_SourceExecution _resolveSource(String nodeRunId) {
  final scriptNode = nodeRunId.startsWith('check-');
  final index = int.tryParse(nodeRunId.split('-').last) ?? 1;
  final String hash;
  if (scriptNode || index <= 12) {
    hash = demoHashA;
  } else if (index <= 24) {
    hash = demoHashB;
  } else {
    hash = demoHashC;
  }
  return _SourceExecution(
    nodeRunId: nodeRunId,
    identity: scriptNode ? demoSubRunIdentity : demoDraftIdentity,
    runId: 'demo-run-$index',
    definitionHash: hash,
    deterministic: scriptNode,
  );
}

double _round(double value, int digits) {
  final factor = math.pow(10, digits).toDouble();
  return (value * factor).round() / factor;
}

Map<String, dynamic> _spread(List<double> values, int digits) {
  if (values.isEmpty) {
    return {'min': null, 'median': null, 'p95': null, 'max': null};
  }
  final sorted = [...values]..sort();
  double nearestRank(double fraction) =>
      sorted[math.max((fraction * sorted.length).ceil(), 1) - 1];
  return {
    'min': _round(sorted.first, digits),
    'median': _round(nearestRank(0.5), digits),
    'p95': _round(nearestRank(0.95), digits),
    'max': _round(sorted.last, digits),
  };
}

/// One side's samples. Side B of a sampled node ends its last sample
/// `hitl_diverged` once there are at least four, so the histogram shows it.
List<Map<String, dynamic>> _sideSamples(
  String side,
  int count,
  String comparisonId,
  bool deterministic,
) => [
  for (var index = 0; index < count; index++)
    {
      'side': side,
      'sample_index': index,
      'outcome': side == 'b' && !deterministic && count >= 4 && index == count - 1
          ? replayOutcomeHitlDiverged
          : 'completed',
      'node_run_id': '$comparisonId-$side-$index',
      'total_tokens': deterministic
          ? null
          : 1400 + (side == 'b' ? 180 : 0) + index * 37,
      'reported_cost': deterministic
          ? null
          : _round(0.021 + (side == 'b' ? 0.004 : 0) + index * 0.001, 4),
      'duration_seconds': deterministic
          ? 0.4
          : _round(3.1 + (side == 'b' ? 0.6 : 0) + index * 0.2, 2),
      'output': deterministic ? 'checked 4 files' : 'Drafted the release notes.',
    },
];

Map<String, dynamic> _sideDistribution(List<Map<String, dynamic>> samples) {
  final outcomes = <String, int>{};
  for (final sample in samples) {
    final outcome = sample['outcome'] as String;
    outcomes[outcome] = (outcomes[outcome] ?? 0) + 1;
  }
  final measured = [
    for (final sample in samples)
      if (sample['outcome'] == 'completed') sample,
  ];
  return {
    'sample_count': samples.length,
    'total_tokens': _spread([
      for (final sample in measured) (sample['total_tokens'] as int).toDouble(),
    ], 0),
    'duration_seconds': _spread([
      for (final sample in measured) sample['duration_seconds'] as double,
    ], 2),
    'outcomes': outcomes,
  };
}

Map<String, dynamic> _fidelityJson(bool patched) => {
  'model': {
    'status': 'substituted',
    'detail':
        'recorded model claude-opus-4 replayed on the current claude-sonnet-5',
  },
  'prompt': {
    'status': 'exact',
    'detail': patched ? 'side B carries the patch overlay' : null,
  },
  'tools': {'status': 'exact'},
};

Map<String, dynamic> _comparisonJson({
  required String id,
  required _SourceExecution source,
  required String replayRunId,
  required String hashB,
  required int samplesPerSide,
  required bool patched,
  String outputDiff = _scriptDiff,
}) {
  final deterministic = source.deterministic;
  final samples = [
    ..._sideSamples('a', samplesPerSide, id, deterministic),
    ..._sideSamples('b', samplesPerSide, id, deterministic),
  ];
  final sideA = [
    for (final sample in samples)
      if (sample['side'] == 'a') sample,
  ];
  final sideB = [
    for (final sample in samples)
      if (sample['side'] == 'b') sample,
  ];
  return {
    'id': id,
    'node_identity': source.identity,
    'status': 'completed',
    'replay_run_id': replayRunId,
    'source_node_run_id': source.nodeRunId,
    'definition_hash_a': source.definitionHash,
    'definition_hash_b': hashB,
    'dispatch_class':
        deterministic ? replayDispatchDeterministic : replayDispatchSampled,
    'samples_per_side': samplesPerSide,
    'fidelity': _fidelityJson(patched),
    if (deterministic)
      'output_diff': outputDiff
    else
      'distribution': {
        'a': _sideDistribution(sideA),
        'b': _sideDistribution(sideB),
      },
    'created_at': '2026-11-01T09:00:00Z',
    'completed_at': '2026-11-01T09:00:20Z',
    'samples': samples,
  };
}

/// The demo's replay state: the comparisons stored so far, seeded with one for
/// the draft node's hash pair, and the launches this session made.
class DemoNodeReplay {
  DemoNodeReplay._() {
    reset();
  }

  static final DemoNodeReplay instance = DemoNodeReplay._();

  final List<Map<String, dynamic>> _comparisons = [];
  int _launchCounter = 0;

  /// Restores the seeded state; the demo app never calls it, tests do.
  void reset() {
    _launchCounter = 0;
    _comparisons
      ..clear()
      ..add(
        _comparisonJson(
          id: demoSeededComparisonId,
          source: _resolveSource(demoAgentNodeRunId),
          replayRunId: 'demo-replay-run-0',
          hashB: demoHashB,
          samplesPerSide: 5,
          patched: false,
        ),
      );
  }

  /// Launches a replay of [nodeRunId]; throws the server's error text for a
  /// request above the maximum or an execution whose snapshot was pruned.
  DemoReplayLaunch launch(
    String nodeRunId, {
    int? samples,
    String? patchPrompt,
    Map<String, String>? patchAssets,
  }) {
    final requested = samples ?? demoReplayDefaultSamples;
    if (requested < 1 || requested > demoReplayMaxSamples) {
      throw PipelineMonitorApiException(
        'samples must be an integer from 1 to $demoReplayMaxSamples '
        '(the configured maximum), got $requested',
        code: 'invalid_input',
        field: 'samples',
      );
    }
    final source = _resolveSource(nodeRunId);
    if (nodeRunId == demoPrunedNodeRunId) {
      throw PipelineMonitorApiException(
        "the replay snapshot of node '${source.identity.split('/').last}' "
        'was pruned: all parts',
        code: 'snapshot_pruned',
      );
    }
    _launchCounter++;
    final comparisonId = 'demo-replay-cmp-$_launchCounter';
    final replayRunId = 'demo-replay-run-$_launchCounter';
    final patched =
        patchPrompt != null || (patchAssets?.isNotEmpty ?? false);
    final samplesPerSide = source.deterministic ? 1 : requested;
    final hashB = patched ? _patchedHash : _currentHash;
    _comparisons.insert(
      0,
      _comparisonJson(
        id: comparisonId,
        source: source,
        replayRunId: replayRunId,
        hashB: hashB,
        samplesPerSide: samplesPerSide,
        patched: patched,
      ),
    );
    return DemoReplayLaunch(
      launch: NodeReplayLaunch(
        replayRunId: replayRunId,
        comparisonId: comparisonId,
        samplesPerSide: samplesPerSide,
        dispatchClass: source.deterministic
            ? replayDispatchDeterministic
            : replayDispatchSampled,
        definitionHashA: source.definitionHash,
        definitionHashB: hashB,
      ),
      pipelineId: source.pipelineId,
      replayOf: ReplayOf(
        nodeRunId: source.nodeRunId,
        nodeIdentity: source.identity,
        runId: source.runId,
      ),
    );
  }

  /// Stores the replay of an audit patch (REQ-PIPELINE-109) of one execution:
  /// the original definition against the patched one.
  NodeReplayComparison recordPatchReplay({
    required String comparisonId,
    required String nodeRunId,
    required String identity,
    required String runId,
    required String definitionHash,
    required bool deterministic,
  }) {
    _comparisons.insert(
      0,
      _comparisonJson(
        id: comparisonId,
        source: _SourceExecution(
          nodeRunId: nodeRunId,
          identity: identity,
          runId: runId,
          definitionHash: definitionHash,
          deterministic: deterministic,
        ),
        replayRunId: '$comparisonId-run',
        hashB: '$definitionHash-patched',
        samplesPerSide: deterministic ? 1 : demoReplayDefaultSamples,
        patched: true,
        outputDiff: _patchDiff,
      ),
    );
    return comparison(comparisonId);
  }

  /// The comparison [comparisonId] with its samples; throws when unknown.
  NodeReplayComparison comparison(String comparisonId) {
    final json = _comparisons.firstWhere(
      (entry) => entry['id'] == comparisonId,
      orElse: () => throw PipelineMonitorApiException(
        'unknown replay comparison $comparisonId',
        code: 'not_found',
      ),
    );
    return NodeReplayComparison.fromJson(json);
  }

  /// The comparisons of [identity], newest first, without samples, narrowed
  /// to an exact [hashA] / [hashB] when given.
  NodeReplayComparisonList list(
    String identity, {
    String? hashA,
    String? hashB,
  }) => NodeReplayComparisonList.fromJson({
    'node_identity': identity,
    'comparisons': [
      for (final entry in _comparisons)
        if (entry['node_identity'] == identity &&
            (hashA == null || entry['definition_hash_a'] == hashA) &&
            (hashB == null || entry['definition_hash_b'] == hashB))
          {...entry}..remove('samples'),
    ],
  });
}
