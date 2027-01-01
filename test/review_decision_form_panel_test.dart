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

// REQ-PIPELINE-129 AC-003/AC-004: the review panel renders the decision form
// and an approval carries the full typed output with only the rows replaced.

import 'dart:convert';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _rows = [
  {'item': 'flour', 'note': '500 g', 'decision': 'keep', 'comment': ''},
  {'item': 'butter', 'note': '250 g', 'decision': 'keep', 'comment': ''},
];

ReviewPromptContent _content({bool withForm = true}) {
  return ReviewPromptContent.fromContentBlocks([
    {
      'type': 'review',
      'producer_node_id': 'producer',
      'in_band_output': jsonEncode({'rows': _rows, 'meta': 'kept'}),
      'out_of_band_paths': <String>[],
      if (withForm)
        'decision_form': {
          'rows': 'rows',
          'label': 'item',
          'context': 'note',
          'choice': {
            'key': 'decision',
            'choices': ['keep', 'swap', 'drop'],
          },
          'text_fields': ['comment'],
        },
    },
  ])!;
}

Future<List<Object?>> _pump(
  WidgetTester tester, {
  bool withForm = true,
  List<String>? rejections,
  UnsentInputStore? unsentInput,
}) async {
  final approvals = <Object?>[];
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: ReviewDecisionPanel(
            content: _content(withForm: withForm),
            isDeciding: false,
            errorText: null,
            onApprove: approvals.add,
            onReject: (feedback) => rejections?.add(feedback),
            unsentInput: unsentInput,
            unsentKey: 'review',
          ),
        ),
      ),
    ),
  );
  return approvals;
}

bool _selected(WidgetTester tester, int row, String choice) => tester
    .widget<ChoiceChip>(
      find.byKey(ReviewDecisionPanel.decisionFormChoiceKey(row, choice)),
    )
    .selected;

void main() {
  testWidgets('a field being typed in stays visible above the keyboard', (
    tester,
  ) async {
    final height = ValueNotifier<double>(500);
    addTearDown(height.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          resizeToAvoidBottomInset: false,
          body: ValueListenableBuilder<double>(
            valueListenable: height,
            builder: (context, value, _) => Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                key: const Key('pane'),
                height: value,
                child: ReviewDecisionPanel(
                  content: _content(),
                  isDeciding: false,
                  errorText: null,
                  onApprove: (_) {},
                  onReject: (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final field = find.byKey(
      ReviewDecisionPanel.decisionFormTextKey(1, 'comment'),
    );
    final pane = find.byKey(const Key('pane'));
    final approve = find.byKey(ReviewDecisionPanel.approveButtonKey);
    expect(tester.getRect(pane).contains(tester.getCenter(approve)), isTrue);
    await tester.ensureVisible(field);
    await tester.tap(field);
    await tester.pumpAndSettle();

    height.value = 100;
    tester.view.viewInsets = const FakeViewPadding(bottom: 900);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    tester.testTextInput.enterText('less butter');
    await tester.pumpAndSettle();

    expect(find.text('less butter'), findsOneWidget);
    expect(tester.getRect(pane).contains(tester.getCenter(field)), isTrue);
    expect(field.hitTestable(), findsOneWidget);

    await tester.ensureVisible(approve);
    await tester.pumpAndSettle();
    expect(approve.hitTestable(), findsOneWidget);
  });

  // REQ-UI-136: leaving the run closes this panel.
  testWidgets('row edits and feedback come back when the panel does', (
    tester,
  ) async {
    final store = UnsentInputStore();
    await _pump(tester, unsentInput: store);
    await tester.tap(
      find.byKey(ReviewDecisionPanel.decisionFormChoiceKey(0, 'swap')),
    );
    await tester.enterText(
      find.byKey(ReviewDecisionPanel.decisionFormTextKey(1, 'comment')),
      'less',
    );
    await tester.enterText(
      find.byKey(ReviewDecisionPanel.feedbackFieldKey),
      'half a thought',
    );
    await tester.pumpWidget(const SizedBox.shrink());

    final approvals = await _pump(tester, unsentInput: store);
    expect(_selected(tester, 0, 'swap'), isTrue);
    expect(find.text('less'), findsOneWidget);
    expect(find.text('half a thought'), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(ReviewDecisionPanel.approveButtonKey),
    );
    await tester.tap(find.byKey(ReviewDecisionPanel.approveButtonKey));
    final rows = (approvals.single! as Map)['rows'] as List;
    expect((rows[0] as Map)['decision'], 'swap');
    expect((rows[1] as Map)['comment'], 'less');
  });

  testWidgets('renders a card per row with the preselected choice marked', (
    tester,
  ) async {
    await _pump(tester);

    expect(find.byKey(ReviewDecisionPanel.decisionFormKey), findsOneWidget);
    expect(
      find.byKey(ReviewDecisionPanel.decisionFormRowKey(0)),
      findsOneWidget,
    );
    expect(
      find.byKey(ReviewDecisionPanel.decisionFormRowKey(1)),
      findsOneWidget,
    );
    expect(find.text('flour'), findsOneWidget);
    expect(find.text('250 g'), findsOneWidget);
    expect(_selected(tester, 0, 'keep'), isTrue);
    expect(_selected(tester, 0, 'swap'), isFalse);
    expect(find.byKey(ReviewDecisionPanel.inBandOutputKey), findsNothing);
  });

  testWidgets('without a form the plain in-band output renders', (
    tester,
  ) async {
    await _pump(tester, withForm: false);

    expect(find.byKey(ReviewDecisionPanel.decisionFormKey), findsNothing);
    expect(find.byKey(ReviewDecisionPanel.inBandOutputKey), findsOneWidget);
  });

  testWidgets('approving unedited passes null', (tester) async {
    final approvals = await _pump(tester);

    await tester.tap(find.byKey(ReviewDecisionPanel.approveButtonKey));

    expect(approvals, [null]);
  });

  testWidgets('approving after edits passes the full output, rows replaced', (
    tester,
  ) async {
    final approvals = await _pump(tester);

    await tester.tap(
      find.byKey(ReviewDecisionPanel.decisionFormChoiceKey(0, 'swap')),
    );
    await tester.pump();
    await tester.enterText(
      find.byKey(ReviewDecisionPanel.decisionFormTextKey(1, 'comment')),
      'vegan',
    );
    await tester.pump();
    await tester.tap(find.byKey(ReviewDecisionPanel.approveButtonKey));

    expect(_selected(tester, 0, 'swap'), isTrue);
    expect(_selected(tester, 0, 'keep'), isFalse);
    expect(approvals, [
      {
        'rows': [
          {'item': 'flour', 'note': '500 g', 'decision': 'swap', 'comment': ''},
          {
            'item': 'butter',
            'note': '250 g',
            'decision': 'keep',
            'comment': 'vegan',
          },
        ],
        'meta': 'kept',
      },
    ]);
  });

  testWidgets('an edit reverted to the original approves as plain', (
    tester,
  ) async {
    final approvals = await _pump(tester);

    await tester.tap(
      find.byKey(ReviewDecisionPanel.decisionFormChoiceKey(0, 'swap')),
    );
    await tester.pump();
    await tester.tap(
      find.byKey(ReviewDecisionPanel.decisionFormChoiceKey(0, 'keep')),
    );
    await tester.pump();
    await tester.tap(find.byKey(ReviewDecisionPanel.approveButtonKey));

    expect(approvals, [null]);
  });

  testWidgets('rejecting sends feedback only and discards row edits', (
    tester,
  ) async {
    final rejections = <String>[];
    final approvals = await _pump(tester, rejections: rejections);

    await tester.tap(
      find.byKey(ReviewDecisionPanel.decisionFormChoiceKey(0, 'drop')),
    );
    await tester.pump();
    await tester.enterText(
      find.byKey(ReviewDecisionPanel.feedbackFieldKey),
      'redo it',
    );
    await tester.pump();
    await tester.tap(find.byKey(ReviewDecisionPanel.rejectButtonKey));

    expect(rejections, ['redo it']);
    expect(approvals, isEmpty);
  });
}
