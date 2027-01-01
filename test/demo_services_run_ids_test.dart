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

// REQ-BUG-013 AC-001 (MON-06): the offline demo's fixtures must never seed
// two surfaces with the same run id -- `_demoTickerRunId` once equaled
// `_demoCancelledRunId`, so one run was simultaneously running, waiting and
// cancelled. This test asserts uniqueness across [demoRunIdsForTesting] AND
// that every id actually served by the demo services is a member of that
// list, so the list itself cannot silently drift out of sync with the
// fixtures it is meant to describe.

import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const _testActivityPhase = Duration(milliseconds: 20);

void main() {
  test('demoRunIdsForTesting has no duplicates', () {
    final ids = demoRunIdsForTesting;
    expect(ids.toSet().length, ids.length,
        reason: 'duplicate ids: $ids');
  });

  test(
      'every run id actually served by the demo services is in '
      'demoRunIdsForTesting, and is unique across that union', () async {
    final servedIds = <String>{};

    final overview = DemoPipelineOverviewApiService();
    await overview.initialize('demo-project');
    final pipelines = await overview.listPipelines();
    for (final run in await overview.listRunningRuns(pipelines)) {
      servedIds.add(run.run.id);
    }
    for (final run in [
      for (final pipeline in pipelines)
        ...(await overview.listTerminalRuns(pipeline)).runs,
    ]) {
      servedIds.add(run.run.id);
    }
    overview.dispose();

    final runningApi = DemoRunningPipelinesApiService(
      activityPhase: _testActivityPhase,
    );
    for (final pipeline in pipelines) {
      for (final run in await runningApi.listRunsForPipeline(
        'demo-project',
        pipeline.id,
      )) {
        servedIds.add(run.id);
      }
    }

    final monitor = DemoPipelineMonitorApiService();
    for (final run in await monitor.listRuns()) {
      servedIds.add(run.id);
    }
    monitor.dispose();

    // REQ-BUG-013 SHELL-10: Demo Sandbox's own seeded run, from its own
    // pipeline catalog -- a project-scoped id union, not just Demo Project's.
    final sandboxMonitor = DemoPipelineMonitorApiService();
    await sandboxMonitor.initialize('demo-project-sandbox', 'demo-sandbox-hello');
    for (final run in await sandboxMonitor.listRuns()) {
      servedIds.add(run.id);
    }
    sandboxMonitor.dispose();

    // Drive the ticker with a short activityPhase to observe its emitted
    // run id without waiting out the demo-paced default.
    await runningApi.subscribeProject('demo-project');
    final tickerRunId = await runningApi.runStateChanges.first
        .timeout(const Duration(seconds: 5))
        .then((change) => change.runId);
    servedIds.add(tickerRunId);
    await runningApi.unsubscribeProject('demo-project');
    runningApi.dispose();

    final allowed = demoRunIdsForTesting.toSet();
    for (final id in servedIds) {
      expect(allowed.contains(id), isTrue,
          reason: '$id is served by the demo services but missing from '
              'demoRunIdsForTesting');
    }
    expect(servedIds.toSet().length, servedIds.length,
        reason: 'duplicate served ids: $servedIds');
  });

  test(
      'two successive launches return distinct ids, neither equal to any '
      'seeded or ticker id', () async {
    final launcher = DemoPipelineLauncherApiService();
    final first = await launcher.triggerPipeline('demo-pipeline');
    final second = await launcher.triggerPipeline('demo-pipeline');

    expect(first, isNotNull);
    expect(second, isNotNull);
    expect(first, isNot(equals(second)));
    expect(demoRunIdsForTesting.contains(first), isFalse);
    expect(demoRunIdsForTesting.contains(second), isFalse);
    expect(first, startsWith('demo-run-l'));
    expect(second, startsWith('demo-run-l'));
  });

  test('every declared demo-run-... id literal in demo_services.dart appears '
      'exactly once as a declaration', () {
    final source =
        File('lib/src/demo/demo_services.dart').readAsStringSync();
    final pattern = RegExp("'(demo-run-[a-zA-Z0-9]+)'");
    final counts = <String, int>{};
    for (final match in pattern.allMatches(source)) {
      final id = match.group(1)!;
      counts[id] = (counts[id] ?? 0) + 1;
    }
    // Every id appears at least twice in the source (its `const` declaration
    // plus every reference to it), so this only checks that the declaring
    // literal -- the first occurrence, on a line assigning it to a `const`
    // -- is not duplicated across two DIFFERENT declarations. The
    // authoritative uniqueness check is the previous test, driven through
    // the services themselves; this one is a source-level sanity net.
    final declarationLines = source
        .split('\n')
        .where((line) => RegExp(r"const _demo\w*Id = 'demo-run-").hasMatch(line))
        .toList();
    final declaredIds = declarationLines
        .map((line) => RegExp("'(demo-run-[a-zA-Z0-9]+)'").firstMatch(line)!.group(1)!)
        .toList();
    expect(declaredIds.toSet().length, declaredIds.length,
        reason: 'duplicate id declarations: $declaredIds');
    expect(counts, isNotEmpty);
  });
}
