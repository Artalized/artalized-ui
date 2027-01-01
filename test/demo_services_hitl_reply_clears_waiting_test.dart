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

// Guards the hand-off between the two offline fakes that a phone Reply round
// trip spans: the monitor fake owns the HITL reply verbs, while the Runs list
// (and so the card's Reply action) derives its waiting state from the
// running-pipelines fake's node-state stream. `demo_app.dart` builds the two
// from separate factories, so a reply answered through the monitor used to
// leave the Runs list offering Reply for a run nobody was waiting on any
// more. Every widget test in this suite supplies its own fake for one side or
// the other, so only a test that drives BOTH fakes can catch that gap.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('answering the seeded reviewer-gate clears the waiting node on the '
      'running-pipelines stream', () async {
    final running = DemoRunningPipelinesApiService();
    final monitor = DemoPipelineMonitorApiService();
    addTearDown(running.dispose);
    addTearDown(monitor.dispose);

    // Broadcast streams drop events with no listener, so both futures are
    // armed before the subscribe that seeds the waiting node.
    final waitingFuture = running.nodeRunStateChanges
        .firstWhere((event) => event.status == 'hitl_needed');
    final cleared = running.nodeRunStateChanges.firstWhere(
      (event) =>
          event.nodeShortId == 'reviewer-gate' &&
          event.status != 'hitl_needed',
    );
    await running.subscribeRun('demo-run-12345678');

    // The seeded waiting node, as the Runs list first sees it.
    final waiting = await waitingFuture;
    expect(waiting.runId, 'demo-run-12345678');
    expect(waiting.nodeShortId, 'reviewer-gate');

    await monitor.respondToHitlMessage(
      'demo-run-12345678',
      'nr-demo-reviewer-gate',
      'Looks good, ship it',
    );

    // Without the relay this never arrives and the await below times out.
    expect((await cleared).nodeShortId, 'reviewer-gate');
  });

  test('a reply for some other run leaves the seeded waiting node alone',
      () async {
    final running = DemoRunningPipelinesApiService();
    final monitor = DemoPipelineMonitorApiService();
    addTearDown(running.dispose);
    addTearDown(monitor.dispose);

    var clearedSeededNode = false;
    final sub = running.nodeRunStateChanges.listen((event) {
      if (event.nodeShortId == 'reviewer-gate' &&
          event.status != 'hitl_needed') {
        clearedSeededNode = true;
      }
    });
    addTearDown(sub.cancel);
    await running.subscribeRun('demo-run-12345678');

    await monitor.respondToHitlMessage(
      'some-other-run',
      'nr-demo-reviewer-gate',
      'unrelated',
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(clearedSeededNode, isFalse);
  });

  // REQ-BUG-013 AC-006 (SHELL-03): the reviewer-gate's *resolved* history
  // must number its turns strictly below the still-pending question's turn
  // index, or the pending item glues onto an existing turn instead of
  // rendering last and separately. This fails on the old fixture, where the
  // resolved history fell back to the generic two-turn fallback (max index
  // 1) while the pending item defaulted to `turnIndex: 0`.
  //
  // bug-002 (see the test below) had `fetchThreadHistory` legitimately grow
  // a same-index entry for the still-pending turn itself -- with a null
  // `response` before it's answered -- so a round trip through
  // `respondToHitlMessage` can be observed on reopen. That entry is not part
  // of the *resolved* history AC-006 is guarding: it shares the pending
  // item's own index by construction, not by colliding with it, so the
  // check below is scoped to turns that already carry a response.
  test(
      'the reviewer-gate history turn index stays strictly below the '
      'pending item turn index', () async {
    final monitor = DemoPipelineMonitorApiService();
    addTearDown(monitor.dispose);

    final pending = await monitor.hitlPending.first;
    expect(pending.nodeId, 'reviewer-gate');

    final history = await monitor.fetchThreadHistory(
      'demo-run-12345678',
      'reviewer-gate',
    );
    final maxResolvedHistoryTurnIndex = history.turns
        .where((turn) => turn.response != null)
        .map((turn) => turn.turnIndex)
        .fold(-1, (max, index) => index > max ? index : max);

    expect(maxResolvedHistoryTurnIndex, lessThan(pending.turnIndex));
  });

  // bug-002: once the seeded reviewer-gate item is answered, reopening its
  // thread must show the reply on the pending turn rather than a still-null
  // response -- the real server's hitl.history returns the resolved row's
  // response once `hitl.respond.message`/`hitl.respond.accept` fills it in.
  test(
      'reopening the reviewer-gate thread after answering shows the reply '
      'on the pending turn', () async {
    final monitor = DemoPipelineMonitorApiService();
    addTearDown(monitor.dispose);

    final before = await monitor.fetchThreadHistory(
      'demo-run-12345678',
      'reviewer-gate',
    );
    expect(before.turns.last.response, isNull);

    await monitor.respondToHitlMessage(
      'demo-run-12345678',
      'nr-demo-reviewer-gate',
      'Looks good, ship it',
    );

    final after = await monitor.fetchThreadHistory(
      'demo-run-12345678',
      'reviewer-gate',
    );
    expect(after.turns.last.turnIndex, before.turns.last.turnIndex);
    expect(after.turns.last.response, 'Looks good, ship it');
  });

  // bug-003: the real server's accept path (`_handle_hitl_respond_accept` in
  // server/artalized_server/api.py) stores an empty string when the operator
  // sent no messages before accepting -- never an invented "accepted"
  // sentence. Asserting the exact value catches the demo drifting back to a
  // fabricated reply, not just to any non-null one.
  test(
      'accepting the seeded reviewer-gate with no prior message records an '
      'empty reply, matching the real server', () async {
    final monitor = DemoPipelineMonitorApiService();
    addTearDown(monitor.dispose);

    await monitor.respondToHitlAccept(
      'demo-run-12345678',
      'nr-demo-reviewer-gate',
    );

    final after = await monitor.fetchThreadHistory(
      'demo-run-12345678',
      'reviewer-gate',
    );
    expect(after.turns.last.response, '');
  });
}
