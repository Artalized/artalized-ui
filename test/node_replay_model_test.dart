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

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

// REQ-PIPELINE-108: parsing of the replay wire shapes and the replay link a
// run carries.

const _sampledJson = <String, dynamic>{
  'type': 'node_history_replay_comparison',
  'id': 'cmp-1',
  'project_id': 'p',
  'replay_run_id': 'run-r',
  'source_node_run_id': 'nr-9',
  'node_identity': 'pack:pipe/draft',
  'definition_hash_a': 'aaaa',
  'definition_hash_b': 'bbbb',
  'patch_blob': 'blob:sha256:1',
  'dispatch_class': 'sampled',
  'samples_per_side': 3,
  'status': 'completed',
  'refusal_reason': null,
  'fidelity': {
    'served_model': {'status': 'exact', 'detail': 'served model x'},
    'workspace': {'status': 'not_reproduced'},
  },
  'distribution': {
    'a': {
      'sample_count': 3,
      'total_tokens': {'min': 90, 'median': 100, 'p95': 110, 'max': 110},
      'duration_seconds': {'min': 1.0, 'median': 1.2, 'p95': 1.9, 'max': 1.9},
      'outcomes': {'completed': 3},
    },
    'b': {
      'sample_count': 3,
      'outcomes': {'completed': 2, 'hitl_diverged': 1},
      'a_future_field': true,
    },
  },
  'output_diff': null,
  'created_at': '2026-11-09T10:00:00Z',
  'samples': [
    {
      'side': 'a',
      'sample_index': 0,
      'node_run_id': 'sn-1',
      'outcome': 'completed',
      'total_tokens': 100,
      'reported_cost': 0.002,
      'duration_seconds': 1.2,
      'output': 'text',
    },
  ],
  'an_unknown_field': 1,
};

void main() {
  test('NodeReplayLaunch parses the launch reply', () {
    final launch = NodeReplayLaunch.fromJson(const {
      'type': 'node_history_replay',
      'replay_run_id': 'run-r',
      'comparison_id': 'cmp-1',
      'samples_per_side': 3,
      'dispatch_class': 'sampled',
      'definition_hash_a': 'aaaa',
      'definition_hash_b': 'bbbb',
      'extra': 'ignored',
    });

    expect(launch.replayRunId, 'run-r');
    expect(launch.comparisonId, 'cmp-1');
    expect(launch.samplesPerSide, 3);
    expect(launch.dispatchClass, replayDispatchSampled);
    expect(launch.definitionHashA, 'aaaa');
    expect(launch.definitionHashB, 'bbbb');
  });

  test('a sampled comparison parses distribution, fidelity and samples', () {
    final comparison = NodeReplayComparison.fromJson(_sampledJson);

    expect(comparison.isSampled, isTrue);
    expect(comparison.hasOutputDiff, isFalse);
    expect(comparison.samplesPerSide, 3);
    expect(comparison.distributionA!.totalTokens.median, 100);
    expect(comparison.distributionA!.durationSeconds.p95, 1.9);
    expect(comparison.distributionB!.outcomes, {
      'completed': 2,
      replayOutcomeHitlDiverged: 1,
    });
    expect(comparison.distributionB!.totalTokens.median, isNull,
        reason: 'a missing figure stays null, never 0');
    expect(comparison.fidelity.map((entry) => entry.part),
        ['served_model', 'workspace']);
    expect(comparison.fidelity.last.status, 'not_reproduced');
    expect(comparison.fidelity.last.detail, isNull);
    expect(comparison.samples.single.totalTokens, 100);
    expect(comparison.samples.single.reportedCost, 0.002);
  });

  test('a single comparison carries the output diff and no distribution', () {
    final comparison = NodeReplayComparison.fromJson(const {
      'id': 'cmp-2',
      'node_identity': 'pack:pipe/check',
      'dispatch_class': 'deterministic',
      'status': 'completed',
      'distribution': null,
      'output_diff': '--- a\n+++ b\n-x\n+y\n',
    });

    expect(comparison.isSampled, isFalse);
    expect(comparison.hasOutputDiff, isTrue);
    expect(comparison.outputDiff, contains('+y'));
    expect(comparison.samples, isEmpty);
  });

  test('a refused comparison keeps the refusal reason', () {
    final comparison = NodeReplayComparison.fromJson(const {
      'id': 'cmp-3',
      'node_identity': 'pack:pipe/draft',
      'status': 'refused',
      'refusal_reason': 'workspace_commit_unavailable: gone',
    });

    expect(comparison.status, 'refused');
    expect(comparison.refusalReason, 'workspace_commit_unavailable: gone');
  });

  test('the comparison list parses every entry', () {
    final list = NodeReplayComparisonList.fromJson({
      'type': 'node_history_replay_comparisons',
      'node_identity': 'pack:pipe/draft',
      'comparisons': [_sampledJson],
    });

    expect(list.nodeIdentity, 'pack:pipe/draft');
    expect(list.comparisons.single.id, 'cmp-1');
  });

  test('ReplayOf parses and rejects a malformed link', () {
    final replayOf = ReplayOf.tryParse(const {
      'node_run_id': 'nr-9',
      'node_identity': 'pack:pipe/draft',
      'run_id': 'run-1',
    });

    expect(replayOf!.nodeLabel, 'draft');
    expect(ReplayOf.tryParse(null), isNull);
    expect(ReplayOf.tryParse(const {'node_identity': 'x'}), isNull);
  });

  test('only a replay run carries replay_of and replay_comparison_id', () {
    final normal = PipelineRun.fromJson(const {
      'id': 'run-1',
      'run_number': 1,
      'branch': 'main',
      'status': 'completed',
    });
    final replay = PipelineRun.fromJson(const {
      'id': 'run-2',
      'run_number': 2,
      'branch': 'main',
      'status': 'running',
      'replay_of': {
        'node_run_id': 'nr-9',
        'node_identity': 'pack:pipe/draft',
        'run_id': 'run-1',
      },
      'replay_comparison_id': 'cmp-1',
    });

    expect(normal.isReplay, isFalse);
    expect(normal.replayComparisonId, isNull);
    expect(replay.isReplay, isTrue);
    expect(replay.replayOf!.nodeRunId, 'nr-9');
    expect(replay.replayComparisonId, 'cmp-1');
  });

  test('the replay badge names the node identity and the execution', () {
    const replayOf = ReplayOf(
      nodeRunId: 'nr-0123456789',
      nodeIdentity: 'pack:pipe/draft',
      runId: 'run-1',
    );

    expect(
      MonitorRunHeader.replayBadgeText(replayOf),
      'Replay of pack:pipe/draft (23456789)',
    );
  });
}
