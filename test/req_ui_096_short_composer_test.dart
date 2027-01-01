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
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/req_ui_096_fakes.dart';

// REQ-UI-096 AC1/AC2/AC7: the one reply composer must stay usable when the
// inspector is short -- seen in the offscreen demo with the bottom panel
// open, where an artifact-approval draft pushed the reply field out of an
// inspector about 200 px tall ("BOTTOM OVERFLOWED BY 84 PIXELS").

const _draft = FileDraft(
  nodeRunId: waitingNodeRunId,
  path: 'docs/release-notes.md',
  content:
      '# Release\n\nLine one\nLine two\nLine three\nLine four\nLine five\n'
      'Line six\nLine seven\nLine eight\nLine nine\nLine ten',
);

Future<void> _pumpComposer(
  WidgetTester tester,
  double height, {
  Size window = const Size(1400, 900),
  double width = 420,
}) async {
  await setSurface(tester, window);
  final service = FakeWaitingMonitorService(draft: _draft);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            height: height,
            child: NodeThreadView(
              runId: 'run-1',
              nodeId: waitingNodeId,
              monitorService: service,
              initialStatus: NodeRunStatus.hitlNeeded,
              initialPending: fixturePendingItem(),
              manageSubscription: false,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final window in const [Size(1400, 900), Size(900, 900)]) {
    for (final height in const [200.0, 260.0, 600.0]) {
      testWidgets(
        'a ${height.toInt()} px composer in a ${window.width.toInt()} '
        'px window keeps its reply field and buttons inside the pane',
        (tester) async {
          await _pumpComposer(tester, height, window: window);

          expect(tester.takeException(), isNull);
          expect(
            find.byKey(NodeThreadView.acceptButtonKey),
            findsOneWidget,
            reason: 'the draft makes this an artifact approval',
          );
          final pane = tester.getRect(find.byType(NodeThreadView));
          for (final key in [
            NodeThreadView.inputFieldKey,
            NodeThreadView.sendButtonKey,
            NodeThreadView.acceptButtonKey,
          ]) {
            final rect = tester.getRect(find.byKey(key));
            expect(
              rect.bottom <= pane.bottom + 0.5 && rect.top >= pane.top - 0.5,
              isTrue,
              reason: '$key $rect must lie inside the pane $pane',
            );
          }
        },
      );
    }
  }

  testWidgets('a narrow composer in a wide window stacks its buttons so '
      'the reply field keeps the pane width', (tester) async {
    await _pumpComposer(tester, 400, width: 260);

    expect(tester.takeException(), isNull);
    final field = tester.getRect(find.byKey(NodeThreadView.inputFieldKey));
    expect(field.width, greaterThan(200));
  });

  testWidgets('a tall composer still shows the draft', (tester) async {
    await _pumpComposer(tester, 600);
    expect(find.byKey(NodeThreadView.draftPanelKey), findsOneWidget);
  });
}
