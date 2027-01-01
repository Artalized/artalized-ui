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
import 'package:artalized_ui/src/monitor/pipeline_audit/audit_patch_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/audit_fakes.dart';

// REQ-PIPELINE-109: from the findings of a deep audit to a patch plan, its
// approval and its patches. The plans and patches are the platform's capture.

const _correctness = 'id-4';
const _intent = 'id-7';
const _efficiency = 'id-8';
const _fit = 'id-10';

Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  Size size = const Size(1400, 3600),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: home));
  await tester.pump();
}

Future<void> _pumpAudit(
  WidgetTester tester,
  FakeAuditSource source, {
  ValueChanged<String>? onOpenRun,
}) => _pump(
  tester,
  DeepAuditScreen(
    source: source,
    pipelineId: 'pipe-1',
    pipelineName: 'ap',
    initialAudit: fixturePatchableAudit(),
    onOpenRun: onOpenRun,
  ),
);

Future<void> _pumpPlan(
  WidgetTester tester,
  FakeAuditPatchSource source, {
  AuditPatchPlan? plan,
  Size size = const Size(1400, 3600),
}) => _pump(
  tester,
  AuditPatchPlanScreen(source: source, initialPlan: plan ?? source.patchPlan),
  size: size,
);

Checkbox _checkbox(WidgetTester tester, Key key) =>
    tester.widget<Checkbox>(find.byKey(key));

String _capText(WidgetTester tester) => tester
    .widget<TextField>(find.byKey(AuditPatchPlanScreen.capFieldKey))
    .controller!
    .text;

bool _canApprove(WidgetTester tester) =>
    tester
        .widget<FilledButton>(find.byKey(AuditPatchPlanScreen.approveKey))
        .onPressed !=
    null;

Finder _inPatch(String patchId, String text) => find.descendant(
  of: find.byKey(AuditPatchCard.cardKey(patchId)),
  matching: find.textContaining(text),
);

PipelineMonitorApiException _refusal(String message, {String? code}) =>
    PipelineMonitorApiException(message, code: code ?? 'invalid_request');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('the findings of a deep audit', () {
    testWidgets('are chosen and planned, a fit finding is not', (tester) async {
      final source = FakeAuditPatchSource();
      await _pumpAudit(tester, source);

      final fit = AuditPatchSection.selectKey(_fit);
      expect(_checkbox(tester, fit).onChanged, isNull);
      expect(find.textContaining('Cannot be patched: it asks'), findsOneWidget);
      // A verdict that passed is no finding to patch.
      expect(find.byKey(AuditPatchSection.selectKey('passed')), findsNothing);

      await tester.tap(find.byKey(fit));
      await tester.tap(find.byKey(AuditPatchSection.selectKey(_efficiency)));
      await tester.tap(find.byKey(AuditPatchSection.selectKey(_correctness)));
      await tester.pump();
      expect(find.text('Plan patches for 2 selected findings'), findsOneWidget);
      await tester.tap(find.byKey(AuditPatchSection.planKey));
      await tester.pumpAndSettle();

      expect(source.patchPlanCalls, [
        [_correctness, _efficiency],
      ]);
      expect(source.patchApproveCalls, isEmpty);
      expect(find.byType(AuditPatchPlanScreen), findsOneWidget);
    });

    testWidgets('with a proven patch or one in progress cannot be chosen', (
      tester,
    ) async {
      final source = FakeAuditPatchSource()
        ..patches = [
          ...fixturePatches(),
          AuditPatch.fromJson(const {
            'patch_id': 'busy',
            'verdict_id': _efficiency,
            'status': 'replaying',
          }),
        ];
      await _pumpAudit(tester, source);

      for (final id in [_correctness, _intent, _efficiency]) {
        expect(
          _checkbox(tester, AuditPatchSection.selectKey(id)).onChanged,
          isNull,
        );
      }
      expect(find.text('It has a proven patch.'), findsNWidgets(2));
      expect(find.text('A patch is being made.'), findsOneWidget);

      // It is followed until it ends, and an unproven one can be tried again.
      source.patches = fixturePatches();
      await tester.pump(AuditPatchPlanScreen.pollInterval);
      await tester.pump();
      expect(
        _checkbox(tester, AuditPatchSection.selectKey(_efficiency)).onChanged,
        isNotNull,
      );
    });

    testWidgets('a refused plan is explained and spends nothing', (
      tester,
    ) async {
      final source = FakeAuditPatchSource()
        ..patchPlanError = _refusal(
          'verdict id-4 already has patch id-13, which is proven',
        );
      await _pumpAudit(tester, source);
      await tester.tap(find.byKey(AuditPatchSection.selectKey(_correctness)));
      await tester.pump();
      await tester.tap(find.byKey(AuditPatchSection.planKey));
      await tester.pumpAndSettle();

      expect(
        tester.widget<Text>(find.byKey(AuditPatchSection.planErrorKey)).data,
        startsWith('A chosen finding already has a proven patch'),
      );
      expect(find.byType(AuditPatchPlanScreen), findsNothing);
    });

    testWidgets('a server without the calls shows nothing and no error', (
      tester,
    ) async {
      for (final source in [
        FakeAuditSource(),
        FakeAuditPatchSource()..patches = null,
      ]) {
        await _pumpAudit(tester, source);
        expect(find.byKey(AuditPatchSection.sectionKey), findsNothing);
        expect(find.byType(ErrorNotice), findsNothing);
        expect(find.byKey(DeepAuditScreen.statusKey), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a list that cannot be read says so', (tester) async {
      final source = FakeAuditPatchSource()
        ..patchListError = _refusal('audit patching is not available');
      await _pumpAudit(tester, source);

      expect(find.byKey(AuditPatchSection.errorKey), findsOneWidget);
      expect(find.byKey(AuditPatchSection.planKey), findsNothing);
    });
  });

  group('the patches of a deep audit', () {
    testWidgets('show status, reason and replay evidence', (tester) async {
      await _pumpAudit(
        tester,
        FakeAuditPatchSource()..patches = fixturePatches(),
      );

      expect(_inPatch('id-13', 'Proven · Correctness'), findsOneWidget);
      expect(
        _inPatch(
          'id-13',
          'Original: 1 of 1 sample completed · tokens not measured · not judged',
        ),
        findsOneWidget,
      );
      expect(_inPatch('id-13', 'judged: pass'), findsOneWidget);
      expect(
        _inPatch(
          'id-13',
          'Regression test: fails on the original files, passes on the patched',
        ),
        findsOneWidget,
      );
      expect(_inPatch('id-21', 'Unproven · Efficiency'), findsOneWidget);
      expect(_inPatch('id-21', 'rose from 100 to 120'), findsOneWidget);
      expect(_inPatch('id-21', 'median 120 tokens'), findsOneWidget);
      expect(_inPatch('id-12', 'Not patched · Fit'), findsOneWidget);
      expect(_inPatch('id-12', 'A fit finding asks'), findsOneWidget);
    });

    testWidgets('a merged one links its run and commit and shows the metrics', (
      tester,
    ) async {
      final opened = <String>[];
      await _pumpAudit(
        tester,
        FakeAuditPatchSource()
          ..patches = fixturePatches('audit_patches_list_merged'),
        onOpenRun: opened.add,
      );

      expect(_inPatch('id-13', 'Merged'), findsOneWidget);
      expect(_inPatch('id-13', 'commit c0ffee'), findsOneWidget);
      expect(
        _inPatch('id-13', 'Duration p50 (s): 4 before, 2 after (-50.0%)'),
        findsOneWidget,
      );
      expect(_inPatch('id-13', 'Mean total tokens'), findsNothing);
      await tester.tap(find.byKey(AuditPatchCard.integrationRunKey('id-13')));
      expect(opened, ['id-24']);
    });

    testWidgets('open the plan they belong to', (tester) async {
      await _pumpAudit(
        tester,
        FakeAuditPatchSource()..patches = fixturePatches(),
      );

      await tester.tap(find.byKey(AuditPatchCard.openPlanKey('id-13')));
      await tester.pumpAndSettle();

      expect(find.byType(AuditPatchPlanScreen), findsOneWidget);
      expect(find.text('Completed'), findsOneWidget);
    });
  });

  group('the plan', () {
    testWidgets('shows files, the estimate by step with its basis and the cap', (
      tester,
    ) async {
      await _pumpPlan(tester, FakeAuditPatchSource());

      Finder inReport(String text) => find.descendant(
        of: find.byKey(AuditPatchPlanScreen.findingKey(_efficiency)),
        matching: find.textContaining(text),
      );
      expect(inReport('Files it may change: report.md'), findsOneWidget);
      expect(
        inReport(
          'Replay: 600 tokens, average measured tokens of earlier executions',
        ),
        findsOneWidget,
      );
      expect(inReport('Write the patch: 1,000 tokens, size of'), findsOneWidget);
      expect(find.textContaining('0 tokens, no model is used'), findsNWidgets(2));
      expect(_capText(tester), '3000');
      expect(
        find.descendant(
          of: find.byKey(AuditPatchPlanScreen.notPatchedKey),
          matching: find.textContaining('A fit finding asks'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('warns about a patch that can only end unproven', (
      tester,
    ) async {
      final record =
          auditPatchFixture('audit_patch_plan')['plan'] as Map<String, dynamic>;
      final finding = ((record['plan'] as Map)['findings'] as List).first as Map;
      finding['can_be_proven'] = false;
      ((finding['executions'] as List).first as Map)['preflight'] = {
        'outcome': 'refused',
        'message': 'the snapshot was pruned',
      };
      await _pumpPlan(
        tester,
        FakeAuditPatchSource(),
        plan: AuditPatchPlan.fromJson(record),
      );

      expect(find.textContaining('can only end unproven'), findsOneWidget);
      expect(
        find.text('It cannot be replayed: the snapshot was pruned'),
        findsOneWidget,
      );
    });

    testWidgets('starts only on the button, with the drops and lowered cap', (
      tester,
    ) async {
      final source = FakeAuditPatchSource();
      await _pumpPlan(tester, source);
      await tester.tap(
        find.byKey(AuditPatchPlanScreen.includeKey(_efficiency)),
      );
      await tester.pump();
      expect(_capText(tester), '2000');

      final cap = find.byKey(AuditPatchPlanScreen.capFieldKey);
      await tester.enterText(cap, '2001');
      await tester.pump();
      expect(_canApprove(tester), isFalse);
      expect(find.textContaining('can only be lowered'), findsOneWidget);
      await tester.enterText(cap, '1500');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(const Duration(minutes: 5));
      expect(source.patchApproveCalls, isEmpty);

      await tester.tap(find.byKey(AuditPatchPlanScreen.approveKey));
      await tester.pump();
      final call = source.patchApproveCalls.single;
      expect(call.id, 'id-1');
      expect(call.drop, [_efficiency]);
      expect(call.capTokens, 1500);
      expect(find.byKey(AuditPatchPlanScreen.approveKey), findsNothing);
      expect(find.text('Running'), findsOneWidget);

      // It follows the plan until that ends, then stops asking.
      await tester.pump(AuditPatchPlanScreen.pollInterval);
      await tester.pump();
      expect(find.text('Completed'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(AuditPatchPlanScreen.spendKey)).data,
        '3,674 tokens counted against an approved cap of 1,000 tokens',
      );
      expect(_inPatch('id-13', 'Judge the result: 7 tokens'), findsOneWidget);
      await tester.pump(AuditPatchPlanScreen.pollInterval * 3);
      expect(source.patchPlanReads, 1);
    });

    testWidgets('an approval during an upgrade can be given again', (
      tester,
    ) async {
      final source = FakeAuditPatchSource()
        ..patchApproveError = _refusal(
          'the server is being upgraded',
          code: 'upgrade_in_progress',
        )
        ..storedPlan = fixturePatchPlan();
      await _pumpPlan(tester, source);
      await tester.tap(find.byKey(AuditPatchPlanScreen.approveKey));
      await tester.pump();
      await tester.pump();

      expect(
        find.textContaining('The server is being upgraded, so nothing was'),
        findsOneWidget,
      );
      expect(_canApprove(tester), isTrue);
    });

    testWidgets('an approval whose reply was lost is read, not sent again', (
      tester,
    ) async {
      final source = FakeAuditPatchSource()
        ..patchApproveError = PipelineMonitorApiException('connection closed');
      await _pumpPlan(tester, source);
      await tester.tap(find.byKey(AuditPatchPlanScreen.approveKey));
      await tester.pump();
      await tester.pump();

      expect(source.patchApproveCalls, hasLength(1));
      expect(find.byKey(AuditPatchPlanScreen.errorKey), findsOneWidget);
      expect(find.byKey(AuditPatchPlanScreen.approveKey), findsNothing);
      expect(find.text('Completed'), findsOneWidget);
    });

    testWidgets('dropping every finding leaves nothing to approve', (
      tester,
    ) async {
      final source = FakeAuditPatchSource();
      await _pumpPlan(tester, source);
      for (final id in [_correctness, _intent, _efficiency]) {
        await tester.tap(find.byKey(AuditPatchPlanScreen.includeKey(id)));
        await tester.pump();
      }

      expect(_canApprove(tester), isFalse);
      expect(find.text('Keep at least one finding to patch.'), findsOneWidget);
    });

    testWidgets('fits a phone, as a proposal and when finished', (
      tester,
    ) async {
      const phone = Size(360, 740);
      final source = FakeAuditPatchSource();
      await _pumpPlan(tester, source, size: phone);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.byKey(AuditPatchPlanScreen.approveKey));
      expect(_canApprove(tester), isTrue);

      await tester.pumpWidget(const SizedBox());
      await _pumpPlan(tester, source, plan: source.storedPlan, size: phone);
      expect(tester.takeException(), isNull);
    });
  });

  test('the server refusals and reasons read as plain words', () {
    expect(
      auditPatchReasonText(
        'spend cap reached: 5000 tokens are spent and the next judge step is '
        'estimated at 3000, which exceeds the approved cap of 7000',
      ),
      'The spending cap was reached. 5,000 tokens were spent, and judging the '
      'result was estimated at 3,000 tokens, more than the cap of 7,000 tokens '
      'allows.',
    );
    expect(
      auditPatchReasonText(
        'watchdog_integration is off in the server settings (operator opt-in, '
        'off by default)',
      ),
      startsWith('Automatic patch integration is switched off'),
    );
    final refused = auditPatchFixture('audit_patch_approval_refused');
    expect(
      auditPatchErrorText(_refusal(refused['message'] as String)),
      'The cap is above the estimate of this plan. Enter a lower one.',
    );
    expect(
      auditPatchErrorText(
        _refusal('verdict v already has patch p, which is judging'),
      ),
      startsWith('A patch for a chosen finding is still being made'),
    );
    expect(
      auditPatchErrorText(
        _refusal('the plan is running, not proposed; only a proposed plan'),
      ),
      'This plan was approved before, so nothing new was started.',
    );
  });
}
