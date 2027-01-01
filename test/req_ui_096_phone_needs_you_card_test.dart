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

import 'package:artalized_ui/src/shell/compact/compact_runs_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/req_ui_096_shell_fakes.dart';

// REQ-UI-096 AC6: on a phone, a Needs-you card names the waiting node and
// leads with a labelled Reply, and a waiting run is not repeated as an
// identical card under Active runs.

Future<SeededShell> _pumpRuns(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(360, 1600));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final shell = await seedShell(tester);
  await tester.pumpWidget(shell.wrap(const CompactRunsView()));
  await tester.pumpAndSettle();
  return shell;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('the Needs-you card names the waiting node', (tester) async {
    await _pumpRuns(tester);

    final card = find.byKey(
      CompactRunsView.needsYouRowKey(seededWaitingRunId, seededWaitingNodeId),
    );
    expect(
      find.descendant(
        of: card,
        matching: find.text('Waiting on $seededWaitingNodeName'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('Reply is a labelled button and the first, primary action', (
    tester,
  ) async {
    await _pumpRuns(tester);

    final card = find.byKey(
      CompactRunsView.needsYouRowKey(seededWaitingRunId, seededWaitingNodeId),
    );
    final reply = find.descendant(
      of: card,
      matching: find.byKey(
        CompactRunsView.replyKey(seededWaitingRunId, seededWaitingNodeId),
      ),
    );
    expect(reply, findsOneWidget);
    expect(tester.widget(reply), isA<FilledButton>());
    expect(
      find.descendant(of: reply, matching: find.text('Reply')),
      findsOneWidget,
    );

    final open = find.descendant(
      of: card,
      matching: find.byKey(CompactRunsView.openKey(seededWaitingRunId)),
    );
    final replyRect = tester.getRect(reply);
    final openRect = tester.getRect(open);
    final replyComesFirst = replyRect.top < openRect.top ||
        (replyRect.top == openRect.top && replyRect.left < openRect.left);
    expect(replyComesFirst, isTrue, reason: 'Reply leads the card actions');
  });

  testWidgets('a waiting run is not repeated under Active runs', (tester) async {
    await _pumpRuns(tester);

    expect(
      find.byKey(CompactRunsView.activeRowKey(seededWaitingRunId)),
      findsOneWidget,
      reason: 'only the Needs-you card shows the waiting run',
    );
    expect(
      find.byKey(CompactRunsView.activeRowKey(seededPlainRunId)),
      findsOneWidget,
    );
    final activeHeaderTop =
        tester.getTopLeft(find.byKey(CompactRunsView.sectionActiveKey)).dy;
    final waitingCardTop = tester
        .getTopLeft(find.byKey(CompactRunsView.activeRowKey(seededWaitingRunId)))
        .dy;
    expect(waitingCardTop, lessThan(activeHeaderTop));
  });
}
