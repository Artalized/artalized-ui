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

import 'dart:convert';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/monitor/pipeline_audit/audit_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/audit_fakes.dart';

// REQ-UI-138 AC-3 / AC-4: the deep audit plan and its approval, then the spend,
// coverage and verdicts of the approved audit.

const _prefix = 'reference:pipelines/subject.yaml/';
const _draft = '${_prefix}draft';
const _check = '${_prefix}check';
const _report = '${_prefix}report';

Future<void> _pump(
  WidgetTester tester,
  FakeAuditSource source,
  DeepAudit audit, {
  Size size = const Size(1400, 2600),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: DeepAuditScreen(
        source: source,
        pipelineId: 'pipe-1',
        pipelineName: 'subject',
        initialAudit: audit,
      ),
    ),
  );
  await tester.pump();
}

int _estimateOf(DeepAudit plan, String identity) => plan.nodes
    .firstWhere((node) => node.nodeIdentity == identity)
    .estimateTokens;

String _capText(WidgetTester tester) => tester
    .widget<TextField>(find.byKey(DeepAuditScreen.capFieldKey))
    .controller!
    .text;

bool _canApprove(WidgetTester tester) =>
    tester
        .widget<FilledButton>(find.byKey(DeepAuditScreen.approveKey))
        .onPressed !=
    null;

DeepAudit _running(DeepAudit plan) => fixtureDeepAudit({
  'id': plan.id,
  'status': 'running',
  'measured_tokens': null,
  'costs': const <Object>[],
  'verdicts': const <Object>[],
  'not_covered': const <Object>[],
});

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('the plan', () {
    testWidgets('shows evidence, sessions, tier, estimate, basis and cap', (
      tester,
    ) async {
      final plan = fixturePlan();
      await _pump(tester, FakeAuditSource(), plan);

      final check = find.byKey(DeepAuditScreen.nodeKey(_check));
      Finder inCheck(String text) =>
          find.descendant(of: check, matching: find.textContaining(text));
      expect(inCheck('1 session on the sonnet tier'), findsOneWidget);
      expect(
        inCheck(formatTokens(_estimateOf(plan, _check))),
        findsOneWidget,
      );
      expect(inCheck('size of the evidence'), findsOneWidget);
      expect(inCheck('Inline script'), findsOneWidget);
      expect(inCheck('one of a diverging pair'), findsNWidgets(2));
      expect(_capText(tester), '${plan.estimateTokens}');
      expect(
        find.descendant(
          of: find.byKey(DeepAuditScreen.notCoveredKey),
          matching: find.textContaining('no executed run', findRichText: true),
        ),
        findsOneWidget,
      );
    });

    testWidgets('names a scope withheld for lack of history', (tester) async {
      final reply = auditFixture('deep_audit_plan')['plan'] as Map;
      final plan = jsonDecode(jsonEncode(reply)) as Map<String, dynamic>;
      const withheld = [
        {'scope': 'efficiency', 'reason': 'insufficient history: 1 of the 3'},
      ];
      final body = plan['plan'] as Map<String, dynamic>;
      for (final node in body['nodes'] as List) {
        if ((node as Map)['node_identity'] == _check) {
          node['withheld_scopes'] = withheld;
        }
      }
      body['already_judged'] = [
        {'node_identity': 'judged-node', 'withheld_scopes': withheld},
        {
          'node_identity': 'busy-node',
          'in_progress_deep_audit_ids': ['other-audit'],
        },
      ];
      await _pump(tester, FakeAuditSource(), DeepAudit.fromJson(plan));

      expect(find.text('Another deep audit is judging it now.'), findsOneWidget);
      const caption = 'Efficiency not judged: insufficient history: 1 of the 3';
      expect(find.text(caption), findsNWidgets(2));
      expect(
        find.descendant(
          of: find.byKey(DeepAuditScreen.nodeKey(_check)),
          matching: find.text(caption),
        ),
        findsOneWidget,
      );
    });

    testWidgets('spends nothing until the button is pressed', (tester) async {
      final source = FakeAuditSource();
      await _pump(tester, source, fixturePlan());

      await tester.tap(find.byKey(DeepAuditScreen.capFieldKey));
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(minutes: 5));

      expect(source.approveCalls, isEmpty);
    });

    testWidgets('approves with the dropped nodes and the cap on screen', (
      tester,
    ) async {
      final plan = fixturePlan();
      final running = _running(plan);
      final source = FakeAuditSource()
        ..approval = DeepAuditApproval(wasSuperseded: false, audit: running)
        ..deepAudits[plan.id] = fixtureDeepAudit();
      await _pump(tester, source, plan);

      await tester.tap(find.byKey(DeepAuditScreen.includeKey(_report)));
      await tester.pump();
      final kept = plan.estimateTokens - _estimateOf(plan, _report);
      expect(_capText(tester), '$kept');

      await tester.enterText(find.byKey(DeepAuditScreen.capFieldKey), '1900');
      await tester.pump();
      expect(find.text('Approve with a cap of 1,900 tokens'), findsOneWidget);
      await tester.tap(find.byKey(DeepAuditScreen.approveKey));
      await tester.pump();

      expect(source.approveCalls, hasLength(1));
      expect(source.approveCalls.single.id, plan.id);
      expect(source.approveCalls.single.drop, [_report]);
      expect(source.approveCalls.single.capTokens, 1900);
      expect(find.byKey(DeepAuditScreen.approveKey), findsNothing);
      expect(find.byKey(DeepAuditScreen.statusKey), findsOneWidget);

      // It follows the audit until that ends, then stops asking.
      await tester.pump(DeepAuditScreen.pollInterval);
      await tester.pump();
      expect(find.text('Completed'), findsOneWidget);
      final reads = source.getCalls.length;
      await tester.pump(DeepAuditScreen.pollInterval * 3);
      expect(source.getCalls, hasLength(reads));
    });

    testWidgets('the cap can be lowered, not raised or emptied', (
      tester,
    ) async {
      final plan = fixturePlan();
      await _pump(tester, FakeAuditSource(), plan);

      Future<void> enter(String cap) async {
        await tester.enterText(find.byKey(DeepAuditScreen.capFieldKey), cap);
        await tester.pump();
      }

      await enter('${plan.estimateTokens + 1}');
      expect(_canApprove(tester), isFalse);
      expect(find.textContaining('can only be lowered'), findsOneWidget);
      await enter('');
      expect(_canApprove(tester), isFalse);
      await enter('0');
      expect(_canApprove(tester), isFalse);
      await enter('1');
      expect(_canApprove(tester), isTrue);
    });

    testWidgets('dropping a node brings a cap above the rest down', (
      tester,
    ) async {
      final plan = fixturePlan();
      await _pump(tester, FakeAuditSource(), plan);
      await tester.enterText(
        find.byKey(DeepAuditScreen.capFieldKey),
        '${plan.estimateTokens - 1}',
      );
      await tester.pump();

      await tester.tap(find.byKey(DeepAuditScreen.includeKey(_draft)));
      await tester.pump();

      expect(
        _capText(tester),
        '${plan.estimateTokens - _estimateOf(plan, _draft)}',
      );
    });

    testWidgets('dropping every node leaves nothing to approve', (
      tester,
    ) async {
      final plan = fixturePlan();
      await _pump(tester, FakeAuditSource(), plan);

      for (final node in plan.nodes) {
        await tester.tap(
          find.byKey(DeepAuditScreen.includeKey(node.nodeIdentity)),
        );
        await tester.pump();
      }

      expect(_canApprove(tester), isFalse);
      expect(find.text('Keep at least one node to judge.'), findsOneWidget);
    });

    testWidgets('a rebuilt plan starts nothing and needs a new approval', (
      tester,
    ) async {
      final plan = fixturePlan();
      final rebuilt = DeepAudit.fromJson({
        ...auditFixture('deep_audit_plan')['plan'] as Map<String, dynamic>,
        'id': 'rebuilt',
      });
      final source = FakeAuditSource()
        ..approval = DeepAuditApproval(wasSuperseded: true, audit: rebuilt);
      await const DeepAuditStore().remember('pipe-1', plan.id);
      await _pump(tester, source, plan);
      await tester.tap(find.byKey(DeepAuditScreen.includeKey(_report)));
      await tester.pump();
      await tester.tap(find.byKey(DeepAuditScreen.approveKey));
      await tester.pump();
      await tester.pump();

      expect(find.byKey(DeepAuditScreen.rebuiltNoticeKey), findsOneWidget);
      expect(source.approveCalls, hasLength(1));
      // What the person took out stays out.
      expect(
        tester
            .widget<Checkbox>(find.byKey(DeepAuditScreen.includeKey(_report)))
            .value,
        isFalse,
      );
      expect(await const DeepAuditStore().load('pipe-1'), ['rebuilt']);

      await tester.tap(find.byKey(DeepAuditScreen.approveKey));
      await tester.pump();
      expect(source.approveCalls.last.id, 'rebuilt');
      expect(source.approveCalls.last.drop, [_report]);
    });

    testWidgets('a failed approval is read back, never sent again', (
      tester,
    ) async {
      final plan = fixturePlan();
      final source = FakeAuditSource()
        ..approveError = PipelineMonitorApiException(
          'WebSocket connection closed',
        )
        ..deepAudits[plan.id] = _running(plan);
      await _pump(tester, source, plan);

      await tester.tap(find.byKey(DeepAuditScreen.approveKey));
      await tester.pump();
      await tester.pump();

      expect(source.approveCalls, hasLength(1));
      expect(source.getCalls, [plan.id]);
      expect(find.byKey(DeepAuditScreen.errorKey), findsOneWidget);
      expect(find.byKey(DeepAuditScreen.approveKey), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a judged node is planned again only when asked', (
      tester,
    ) async {
      final source = FakeAuditSource();
      await _pump(
        tester,
        source,
        fixturePlan('deep_audit_plan_already_judged'),
      );

      expect(find.byKey(DeepAuditScreen.emptyPlanKey), findsOneWidget);
      expect(find.byKey(DeepAuditScreen.approveKey), findsNothing);
      await tester.tap(find.byKey(DeepAuditScreen.rejudgeKey(_check)));
      await tester.pump();

      expect(source.planCalls.single.nodes, [_check]);
      expect(source.planCalls.single.rejudge, [_check]);
      expect(source.approveCalls, isEmpty);
      expect(find.byKey(DeepAuditScreen.approveKey), findsOneWidget);
    });

    testWidgets('fits a phone', (tester) async {
      await _pump(
        tester,
        FakeAuditSource(),
        fixturePlan(),
        size: const Size(360, 740),
      );

      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.byKey(DeepAuditScreen.approveKey));
      expect(_canApprove(tester), isTrue);
    });
  });

  group('the approved audit', () {
    testWidgets('shows the spend against the cap and what was not covered', (
      tester,
    ) async {
      final audit = fixtureDeepAudit();
      await _pump(tester, FakeAuditSource(), audit);

      expect(
        tester.widget<Text>(find.byKey(DeepAuditScreen.spendKey)).data,
        '2,000 tokens measured against an approved cap of '
        '${formatTokens(audit.approvedCapTokens!)}',
      );
      Finder reason(String text) => find.descendant(
        of: find.byKey(DeepAuditScreen.notCoveredKey),
        matching: find.textContaining(text, findRichText: true),
      );
      expect(reason('$_report: dropped at approval'), findsOneWidget);
      expect(reason('$_check: spend cap reached'), findsOneWidget);
    });

    testWidgets('shows each verdict with origin, handbook rule and proposal', (
      tester,
    ) async {
      await _pump(tester, FakeAuditSource(), fixtureDeepAudit());

      for (final scope in AuditScope.values) {
        expect(
          find.byKey(DeepAuditScreen.verdictKey(_draft, scope.wireName)),
          findsOneWidget,
        );
      }
      Finder inFit(String text) => find.descendant(
        of: find.byKey(DeepAuditScreen.verdictKey(_draft, 'fit')),
        matching: find.textContaining(text),
      );
      expect(inFit('Finding (Warn)'), findsOneWidget);
      expect(inFit('Origin: Pipeline shape'), findsOneWidget);
      expect(inFit('handbook: node-type-selection'), findsOneWidget);
      expect(inFit('with a script node'), findsOneWidget);
    });

    testWidgets('an unmeasured spend is not shown as zero', (tester) async {
      await _pump(
        tester,
        FakeAuditSource(),
        fixtureDeepAudit({'measured_tokens': null, 'costs': const <Object>[]}),
      );

      expect(
        tester.widget<Text>(find.byKey(DeepAuditScreen.spendKey)).data,
        startsWith('Spend not measured'),
      );
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    testWidgets('a session that left no verdict still shows its spend', (
      tester,
    ) async {
      await _pump(
        tester,
        FakeAuditSource(),
        fixtureDeepAudit({
          'verdicts': const <Object>[],
          'not_covered': const [
            {
              'node_identity': _draft,
              'reason': 'the verdicts of this node could not be stored: full',
            },
          ],
        }),
      );

      expect(
        find.textContaining(
          'could not be stored: full (2,000 tokens measured)',
          findRichText: true,
        ),
        findsOneWidget,
      );
    });

    testWidgets('says when a session went above the cap', (tester) async {
      await _pump(
        tester,
        FakeAuditSource(),
        fixtureDeepAudit({'approved_cap_tokens': 1500}),
      );

      expect(find.textContaining('500 tokens above the cap'), findsOneWidget);
    });

    testWidgets('a failed audit names the reason and keeps its verdicts', (
      tester,
    ) async {
      await _pump(
        tester,
        FakeAuditSource(),
        fixtureDeepAudit({
          'status': 'failed',
          'status_reason': 'the auditor run ended failed',
        }),
      );

      expect(find.text('Failed: the auditor run ended failed'), findsOneWidget);
      expect(
        find.byKey(DeepAuditScreen.verdictKey(_draft, 'fit')),
        findsOneWidget,
      );
    });
  });
}
