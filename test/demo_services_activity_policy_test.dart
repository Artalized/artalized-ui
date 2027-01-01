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

// REQ-BUG-013 AC-007 (task-08): end-to-end guard that the offline demo's
// ticker and its launched-run lifecycle actually reach every branch of the
// resolved toast policy -- waiting-for-you (fires regardless of launcher),
// failed (always, for the ticker's alternating terminal phase) and finished
// (only for a run this client launched) -- and that the policy's silent
// branches (no toast for a run started elsewhere finishing, none for the
// run on screen) stay silent.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const _project = Project(
  id: 'demo-project',
  name: 'Demo Project',
  workspacePath: '/tmp/demo-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

// Short enough that two full ticker loops (4 phases each) complete quickly.
const _activityPhase = Duration(milliseconds: 15);

void main() {
  test(
      'two ticker loops plus one client-launched run reach every reachable '
      'branch of the run-event toast policy', () async {
    final api = DemoRunningPipelinesApiService(activityPhase: _activityPhase);
    final launcher = DemoPipelineLauncherApiService();
    final launchedRuns = LaunchedRunsRegistry();
    final controller = RunningPipelinesController(
      api: api,
      launchedRuns: launchedRuns,
    );
    addTearDown(controller.dispose);
    addTearDown(api.dispose);

    final events = <RunEventNotification>[];
    final sub = controller.runEvents.listen(events.add);
    addTearDown(sub.cancel);

    await controller.setProjects(const [_project]);
    // Seed catch-up completes asynchronously; give it a beat before the
    // ticker (and the launch below) start producing events the policy
    // should observe as "not the initial catch-up".
    await Future<void>.delayed(const Duration(milliseconds: 50));

    // A run launched from this client session: recorded in the registry the
    // same way the launcher screen does the moment `triggerPipeline`
    // resolves, so its eventual `completed` transition raises "finished".
    final launchedRunId = await launcher.triggerPipeline('demo-pipeline');
    expect(launchedRunId, isNotNull);
    launchedRuns.record(launchedRunId!);

    // Poll until at least one of each reachable kind has been observed (the
    // ticker's terminal phase alternates completed/failed, so a `failed`
    // toast needs at least two full loops), then stop the ticker so the
    // counts settle instead of racing wall-clock timing.
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (DateTime.now().isBefore(deadline) &&
        !(events.any((e) => e.kind == RunEventKind.waitingForYou) &&
            events.any((e) => e.kind == RunEventKind.failed) &&
            events.any((e) => e.kind == RunEventKind.finished))) {
      await Future<void>.delayed(_activityPhase);
    }
    await api.unsubscribeProject('demo-project');
    // Let any already-scheduled emission (e.g. the launched run's own
    // delayed `completed`) land before reading the final counts.
    await Future<void>.delayed(_activityPhase * 3);

    final waitingForYou = events
        .where((e) => e.kind == RunEventKind.waitingForYou)
        .toList();
    final failed = events.where((e) => e.kind == RunEventKind.failed).toList();
    final finished = events
        .where((e) => e.kind == RunEventKind.finished)
        .toList();

    expect(waitingForYou, isNotEmpty, reason: 'observed events: $events');
    expect(failed, isNotEmpty, reason: 'observed events: $events');
    expect(finished.length, 1, reason: 'observed events: $events');
    expect(finished.single.runId, launchedRunId);
    expect(failed.every((e) => e.runId != launchedRunId), isTrue);
  });
}
