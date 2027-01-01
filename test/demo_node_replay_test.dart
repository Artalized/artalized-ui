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

// REQ-PIPELINE-108 (AC-005 TC-005-04, AC-008 demo path): guards that the
// offline demo fakes exercise node replay -- launch, the replay badge on the
// run, the before/after distribution with N samples per side, the script
// output diff, and the two refusals -- without a server.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/demo/demo_node_analytics.dart';
import 'package:artalized_ui/src/demo/demo_node_replay.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DemoPipelineMonitorApiService service;

  setUp(() {
    DemoNodeReplay.instance.reset();
    service = DemoPipelineMonitorApiService();
  });

  test('a launch creates a completed replay run listed with the replay badge',
      () async {
    await service.initialize('demo-project', 'demo-pipeline');
    final replayRunsBefore =
        (await service.listRuns()).where((run) => run.isReplay).length;

    final launch = await service.launchNodeReplay(demoAgentNodeRunId);

    final runs = await service.listRuns();
    final replayRun = runs.firstWhere((run) => run.id == launch.replayRunId);
    expect(replayRun.isReplay, isTrue);
    expect(replayRun.status, 'completed');
    expect(replayRun.replayOf!.nodeRunId, demoAgentNodeRunId);
    expect(replayRun.replayOf!.nodeIdentity, demoDraftIdentity);
    expect(replayRun.replayComparisonId, launch.comparisonId);
    expect(
      MonitorRunHeader.replayBadgeText(replayRun.replayOf!),
      startsWith('Replay of $demoDraftIdentity'),
    );
    expect(
      runs.where((run) => run.isReplay),
      hasLength(replayRunsBefore + 1),
    );
  });

  test('an agent replay carries N samples per side, N defaulting to 3, with '
      'one hitl_diverged outcome once N is at least 4', () async {
    final defaulted = await service.launchNodeReplay(demoAgentNodeRunId);
    expect(defaulted.samplesPerSide, demoReplayDefaultSamples);

    final launch = await service.launchNodeReplay(
      demoAgentNodeRunId,
      samples: 5,
    );
    final comparison = await service.getReplayComparison(launch.comparisonId);

    expect(comparison.isSampled, isTrue);
    expect(comparison.dispatchClass, replayDispatchSampled);
    expect(comparison.distributionA!.sampleCount, 5);
    expect(comparison.distributionB!.sampleCount, 5);
    expect(comparison.distributionA!.outcomes, {'completed': 5});
    expect(comparison.distributionB!.outcomes, {
      'completed': 4,
      replayOutcomeHitlDiverged: 1,
    });
    expect(comparison.samples, hasLength(10));
    expect(comparison.distributionA!.totalTokens.median, isNotNull);
    final substituted = comparison.fidelity.where(
      (entry) => entry.status == 'substituted',
    );
    expect(substituted.map((entry) => entry.part), ['model']);

    final fewer = await service.getReplayComparison(
      (await service.launchNodeReplay(demoAgentNodeRunId, samples: 3))
          .comparisonId,
    );
    expect(fewer.distributionB!.outcomes, {'completed': 3});
  });

  test('a patched N=4 replay differs from the original by definition hash '
      'and keeps one hitl_diverged sample', () async {
    final launch = await service.launchNodeReplay(
      demoAgentNodeRunId,
      samples: 4,
      patchPrompt: 'Answer in one sentence.',
    );
    final comparison = await service.getReplayComparison(launch.comparisonId);

    expect(comparison.distributionA!.sampleCount, 4);
    expect(comparison.distributionB!.sampleCount, 4);
    expect(comparison.distributionB!.outcomes[replayOutcomeHitlDiverged], 1);
    expect(comparison.definitionHashA, isNot(comparison.definitionHashB));
    expect(comparison.fidelity.firstWhere((e) => e.part == 'prompt').detail,
        contains('patch'));
  });

  test('a script replay has one sample per side and a unified output diff',
      () async {
    final launch = await service.launchNodeReplay(
      demoScriptNodeRunId,
      samples: 7,
    );
    final comparison = await service.getReplayComparison(launch.comparisonId);

    expect(launch.samplesPerSide, 1);
    expect(comparison.dispatchClass, replayDispatchDeterministic);
    expect(comparison.isSampled, isFalse);
    expect(comparison.hasOutputDiff, isTrue);
    expect(comparison.outputDiff, contains('@@'));
    expect(comparison.outputDiff, contains('-0 findings'));
    expect(comparison.samples.where((sample) => sample.side == 'a'), hasLength(1));
    expect(comparison.samples.where((sample) => sample.side == 'b'), hasLength(1));
  });

  test('the seeded comparison and launched ones list under the node '
      'identity, newest first, filtered by the hash pair', () async {
    final seeded = await service.listReplayComparisons(
      demoDraftIdentity,
      hashA: demoHashA,
      hashB: demoHashB,
    );
    expect(seeded.comparisons.map((entry) => entry.id), [
      demoSeededComparisonId,
    ]);
    expect(seeded.comparisons.single.samples, isEmpty);

    final launch = await service.launchNodeReplay(demoAgentNodeRunId);
    final afterLaunch = await service.listReplayComparisons(
      demoDraftIdentity,
      hashA: demoHashA,
      hashB: demoHashB,
    );
    expect(afterLaunch.comparisons.map((entry) => entry.id), [
      launch.comparisonId,
      demoSeededComparisonId,
    ]);

    final other = await service.listReplayComparisons(demoResearchIdentity);
    expect(other.comparisons, isEmpty);
  });

  test('a request above the maximum is rejected with the server text, never '
      'clamped', () async {
    await expectLater(
      service.launchNodeReplay(demoAgentNodeRunId, samples: 21),
      throwsA(
        isA<PipelineMonitorApiException>()
            .having((error) => error.code, 'code', 'invalid_input')
            .having((error) => error.field, 'field', 'samples')
            .having(
              (error) => error.message,
              'message',
              'samples must be an integer from 1 to 20 '
                  '(the configured maximum), got 21',
            ),
      ),
    );
    final accepted = await service.launchNodeReplay(
      demoAgentNodeRunId,
      samples: demoReplayMaxSamples,
    );
    expect(accepted.samplesPerSide, demoReplayMaxSamples);
  });

  test('the pruned demo execution is refused with snapshot_pruned and leaves '
      'no run behind', () async {
    await service.initialize('demo-project', 'demo-pipeline');
    final replayRunsBefore =
        (await service.listRuns()).where((run) => run.isReplay).length;

    await expectLater(
      service.launchNodeReplay(demoPrunedNodeRunId),
      throwsA(
        isA<PipelineMonitorApiException>()
            .having((error) => error.code, 'code', 'snapshot_pruned')
            .having(
              (error) => error.message,
              'message',
              contains('was pruned'),
            ),
      ),
    );
    expect(
      (await service.listRuns()).where((run) => run.isReplay),
      hasLength(replayRunsBefore),
    );
  });
}
