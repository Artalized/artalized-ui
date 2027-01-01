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

// REQ-BUG-037 AC-005: the demo's fake run service sends the recorded
// `started_at` on every run-state frame it emits, and `ended_at` once the run
// has ended, as the real server's `run_state_changed` frame does.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const _activityPhase = Duration(milliseconds: 15);

void main() {
  test('every demo run-state frame carries the recorded start time, and the '
      'terminal ones the end time', () async {
    final api = DemoRunningPipelinesApiService(activityPhase: _activityPhase);
    addTearDown(api.dispose);

    final frames = <RunStateChange>[];
    final sub = api.runStateChanges.listen(frames.add);
    addTearDown(sub.cancel);

    await api.subscribeProject('demo-project');
    await api.subscribeProject('demo-project-sandbox');
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (DateTime.now().isBefore(deadline) &&
        frames.where((f) => isTerminalRunStatus(f.status)).length < 3) {
      await Future<void>.delayed(_activityPhase);
    }
    await api.unsubscribeProject('demo-project');
    await api.unsubscribeProject('demo-project-sandbox');

    expect(frames.any((f) => isTerminalRunStatus(f.status)), isTrue);
    expect(frames.any((f) => !isTerminalRunStatus(f.status)), isTrue);
    for (final frame in frames) {
      expect(frame.startedAt, isNotEmpty, reason: '${frame.runId} start');
      expect(DateTime.tryParse(frame.startedAt!), isNotNull);
      if (isTerminalRunStatus(frame.status)) {
        expect(frame.endedAt, isNotNull, reason: '${frame.runId} end');
      } else {
        expect(frame.endedAt, isNull, reason: '${frame.runId} end');
      }
    }
  });
}
