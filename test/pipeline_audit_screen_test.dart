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
import 'package:artalized_ui/src/monitor/pipeline_audit/audit_widgets.dart';
import 'package:artalized_ui/src/monitor/pipeline_audit/audited_node_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/audit_fakes.dart';

// REQ-UI-138 AC-2 / AC-3: the pipeline audit screen over the server's own reply,
// and the step from it to a deep audit plan.

const _prefix = 'reference:pipelines/subject.yaml/';
const _draft = '${_prefix}draft';
const _check = '${_prefix}check';
const _report = '${_prefix}report';
const _archive = '${_prefix}archive';

class _AuditOnlySource with MonitorPipelineAuditSource {
  @override
  Future<PipelineAudit> getPipelineAudit({
    int? lastRuns,
    String? startedAfter,
    String? startedBefore,
  }) async => fixtureAudit();
}

/// Serves node history as well, so executions open.
class _HistorySource extends FakeAuditSource with MonitorNodeHistorySource {
  final opened = <String>[];

  @override
  Future<NodeHistoryPage> listNodeHistory(
    String identity, {
    Map<String, Object> filters = const {},
    String? cursor,
    int? limit,
  }) async => const NodeHistoryPage(executions: []);

  @override
  Future<NodeExecutionDetail> getNodeExecution(String nodeRunId) async {
    opened.add(nodeRunId);
    return NodeExecutionDetail.fromJson(auditFixture('node_history_execution'));
  }

  @override
  Future<NodeHistoryStorage> getNodeHistoryStorage() async =>
      const NodeHistoryStorage();
}

Future<void> _pump(
  WidgetTester tester,
  MonitorPipelineAuditSource source, {
  ValueChanged<String>? onOpenRun,
  Size size = const Size(1400, 3200),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: PipelineAuditScreen(
        source: source,
        pipelineId: 'pipeline-audit-1',
        pipelineName: 'subject',
        onOpenRun: onOpenRun,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, Key dropdown, String label) async {
  await tester.tap(find.byKey(dropdown));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

OutlinedButton _button(WidgetTester tester, Key key) =>
    tester.widget<OutlinedButton>(find.byKey(key));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('audits the last N runs or a time window', (tester) async {
    final source = FakeAuditSource();
    await _pump(tester, source);
    expect(source.auditCalls.single.lastRuns, 20);
    expect(find.text('10 finished runs audited'), findsOneWidget);

    await _choose(tester, PipelineAuditScreen.lastRunsKey, '50 runs');
    expect(source.auditCalls.last.lastRuns, 50);

    await tester.tap(
      find.byKey(PipelineAuditScreen.selectionKey(AuditSelection.timeWindow)),
    );
    await tester.pumpAndSettle();
    await _choose(tester, PipelineAuditScreen.windowKey, 'Last 24 hours');

    final window = source.auditCalls.last;
    expect(window.lastRuns, isNull);
    final age = DateTime.now().toUtc().difference(
      DateTime.parse(window.startedAfter!),
    );
    expect(age.inMinutes, 24 * 60);
    expect(window.startedAfter, endsWith('Z'));
  });

  testWidgets('a node folds out its trend by time and by pack revision', (
    tester,
  ) async {
    await _pump(tester, FakeAuditSource());

    await tester.tap(find.byKey(AuditedNodeTile.expandKey(_draft)));
    await tester.pumpAndSettle();

    expect(find.byKey(NodeHistoryScreen.nodeTrendKey), findsOneWidget);
    final table = tester.widget<DataTable>(
      find.byKey(AuditedNodeTile.revisionsKey(_draft)),
    );
    expect(table.rows, hasLength(2));
    expect(find.text('rev-a'), findsOneWidget);
    expect(
      tester
          .widget<Text>(
            find.byKey(AuditedNodeTile.shiftKey(_draft, 'duration_seconds')),
          )
          .data,
      'Median duration shifted from 4.00 s to 9.00 s (+125%) at revision '
      'rev-b',
    );
  });

  testWidgets('a finding opens the runs and executions it rests on', (
    tester,
  ) async {
    final openedRuns = <String>[];
    final source = _HistorySource();
    await _pump(tester, source, onOpenRun: openedRuns.add);
    final index = source.audit.findings.indexWhere(
      (finding) => finding.nodeIdentity == _check,
    );
    final finding = source.audit.findings[index];
    Finder inFinding(Finder matching) => find.descendant(
      of: find.byKey(PipelineAuditScreen.findingKey(index)),
      matching: matching,
    );

    expect(inFinding(find.textContaining('Inconsistency')), findsOneWidget);
    expect(inFinding(find.text(finding.summary)), findsOneWidget);
    // Ten of each: the rest unfolds.
    final lastRun = AuditEvidenceLinks.runKey(finding.runIds.last);
    expect(inFinding(find.byKey(lastRun)), findsNothing);
    await tester.tap(inFinding(find.text('Show 8 more')));
    await tester.pumpAndSettle();
    await tester.tap(inFinding(find.byKey(lastRun)));
    expect(openedRuns, [finding.runIds.last]);
    expect(inFinding(find.text('#10')), findsOneWidget);
    // The executions that differ can be told apart.
    expect(inFinding(find.text('#4 Failed')), findsOneWidget);
    expect(inFinding(find.text('#5 Succeeded')), findsOneWidget);

    await tester.tap(
      inFinding(
        find.byKey(AuditEvidenceLinks.executionKey(finding.nodeRunIds.first)),
      ),
    );
    await tester.pumpAndSettle();
    expect(source.opened.first, finding.nodeRunIds.first);
    expect(find.byType(NodeHistoryScreen), findsOneWidget);
  });

  testWidgets('ranks the suspects, inconsistency before fit', (tester) async {
    await _pump(tester, FakeAuditSource());

    Finder inSuspect(int rank, String text) => find.descendant(
      of: find.byKey(PipelineAuditScreen.suspectKey(rank)),
      matching: find.textContaining(text),
    );
    expect(inSuspect(1, _check), findsOneWidget);
    expect(inSuspect(1, 'Same inputs, different result'), findsOneWidget);
    expect(inSuspect(2, _archive), findsOneWidget);
    expect(inSuspect(2, 'Fit · Never executed'), findsOneWidget);
  });

  testWidgets('says plainly when there are too few runs to judge', (
    tester,
  ) async {
    final source = FakeAuditSource()
      ..audit = fixtureAudit('pipeline_audit_too_few');
    await _pump(tester, source);

    expect(find.byKey(PipelineAuditScreen.tooFewRunsKey), findsOneWidget);
    expect(find.byKey(AuditedNodeTile.tooFewKey(_check)), findsOneWidget);
  });

  testWidgets('one node that ran too seldom is told apart', (tester) async {
    await _pump(tester, FakeAuditSource());

    expect(find.byKey(PipelineAuditScreen.tooFewRunsKey), findsNothing);
    expect(
      tester
          .widget<AuditCaption>(
            find.byKey(AuditedNodeTile.tooFewKey(_report)),
          )
          .text,
      'Too few runs to judge: 3 of the 5 executions needed.',
    );
    expect(find.byKey(AuditedNodeTile.tooFewKey(_check)), findsNothing);
  });

  testWidgets('no finished run is an empty audit, not an error', (
    tester,
  ) async {
    final source = FakeAuditSource()
      ..audit = fixtureAudit('pipeline_audit_empty');
    await _pump(tester, source);

    expect(find.byKey(PipelineAuditScreen.emptyKey), findsOneWidget);
    expect(find.byKey(PipelineAuditScreen.errorKey), findsNothing);
  });

  testWidgets('the ranked suspects or the chosen nodes become a plan', (
    tester,
  ) async {
    final source = FakeAuditSource();
    await _pump(tester, source);
    expect(
      _button(tester, PipelineAuditScreen.planSelectedKey).onPressed,
      isNull,
    );

    await tester.tap(find.byKey(PipelineAuditScreen.planSuspectsKey));
    await tester.pumpAndSettle();
    expect(source.planCalls.single.nodes, [_check, _archive]);
    expect(source.planCalls.single.lastRuns, 20);
    expect(find.byType(DeepAuditScreen), findsOneWidget);
    expect(source.approveCalls, isEmpty);

    source.deepAudits[source.plan.id] = source.plan;
    await tester.pageBack();
    await tester.pumpAndSettle();
    // The plan waits in the list until someone approves it.
    expect(
      find.byKey(PipelineAuditScreen.deepAuditKey(source.plan.id)),
      findsOneWidget,
    );

    await tester.tap(find.byKey(AuditedNodeTile.selectKey(_draft)));
    await tester.pump();
    await tester.tap(find.byKey(PipelineAuditScreen.planSelectedKey));
    await tester.pumpAndSettle();
    expect(source.planCalls.last.nodes, [_draft]);
    expect(source.approveCalls, isEmpty);
  });

  testWidgets('opens a deep audit started elsewhere by its id', (tester) async {
    final deepAudit = fixtureDeepAudit();
    final source = FakeAuditSource()..deepAudits[deepAudit.id] = deepAudit;
    await _pump(tester, source);

    await tester.enterText(
      find.byKey(PipelineAuditScreen.openIdFieldKey),
      ' ${deepAudit.id} ',
    );
    await tester.tap(find.byKey(PipelineAuditScreen.openIdButtonKey));
    await tester.pumpAndSettle();

    expect(find.byType(DeepAuditScreen), findsOneWidget);
    expect(await const DeepAuditStore().load('pipeline-audit-1'), [
      deepAudit.id,
    ]);
  });

  testWidgets('lists and opens the deep audits the server knows', (
    tester,
  ) async {
    final deepAudit = fixtureDeepAudit();
    final listed = fixtureDeepAuditList();
    final source = FakeAuditSource()
      ..deepAuditList = DeepAuditList(
        audits: [listed.audits.first, DeepAuditSummary.of(deepAudit)],
      )
      ..deepAudits[deepAudit.id] = deepAudit;
    await _pump(tester, source);

    expect(source.getCalls, isEmpty);
    expect(
      find.textContaining('The newest plans and audits of this pipeline'),
      findsOneWidget,
    );
    expect(find.textContaining('on this device'), findsNothing);
    expect(
      find.byKey(PipelineAuditScreen.deepAuditKey(listed.audits.first.id)),
      findsOneWidget,
    );

    await tester.tap(find.byKey(PipelineAuditScreen.deepAuditKey(deepAudit.id)));
    await tester.pumpAndSettle();

    expect(source.getCalls.first, deepAudit.id);
    expect(find.byType(DeepAuditScreen), findsOneWidget);
    expect(source.approveCalls, isEmpty);
  });

  testWidgets("another pipeline's deep audit is refused", (tester) async {
    final foreign = fixtureDeepAudit({'pipeline_id': 'other'});
    final source = FakeAuditSource()..deepAudits[foreign.id] = foreign;
    await _pump(tester, source);

    await tester.enterText(
      find.byKey(PipelineAuditScreen.openIdFieldKey),
      foreign.id,
    );
    await tester.tap(find.byKey(PipelineAuditScreen.openIdButtonKey));
    await tester.pumpAndSettle();

    expect(find.byType(DeepAuditScreen), findsNothing);
    expect(find.textContaining('belongs to another pipeline'), findsOneWidget);
  });

  group('an older server', () {
    testWidgets('without the listing shows what this device knows', (
      tester,
    ) async {
      final deepAudit = fixtureDeepAudit();
      await const DeepAuditStore().remember('pipeline-audit-1', deepAudit.id);
      final source = FakeAuditSource()..deepAudits[deepAudit.id] = deepAudit;
      await _pump(tester, source);

      expect(
        find.byKey(PipelineAuditScreen.deepAuditKey(deepAudit.id)),
        findsOneWidget,
      );
      expect(find.textContaining('opened on this device'), findsOneWidget);
      expect(find.byKey(PipelineAuditScreen.planErrorKey), findsNothing);
    });

    testWidgets('without the pipeline audit says so', (tester) async {
      final source = FakeAuditSource()
        ..auditError = unknownRequest('pipeline_audit.get');
      await _pump(tester, source);

      expect(
        find.textContaining('This server does not offer the pipeline audit'),
        findsOneWidget,
      );
    });

    testWidgets('without the deep audit keeps the free audit', (tester) async {
      final source = FakeAuditSource()
        ..planError = unknownRequest('deep_audit.plan');
      await _pump(tester, source);

      await tester.tap(find.byKey(PipelineAuditScreen.planSuspectsKey));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('This server does not offer the deep audit'),
        findsOneWidget,
      );
      expect(find.byKey(PipelineAuditScreen.planSuspectsKey), findsNothing);
      expect(find.byKey(AuditedNodeTile.selectKey(_draft)), findsNothing);
      expect(find.byKey(AuditedNodeTile.expandKey(_draft)), findsOneWidget);
    });
  });

  testWidgets('a service without the deep audit offers no plan', (
    tester,
  ) async {
    await _pump(tester, _AuditOnlySource());

    expect(find.byKey(PipelineAuditScreen.planSuspectsKey), findsNothing);
    expect(find.byKey(PipelineAuditScreen.openIdFieldKey), findsNothing);
    expect(find.byKey(AuditedNodeTile.expandKey(_draft)), findsOneWidget);
  });

  testWidgets('fits a phone with a node folded out', (tester) async {
    await _pump(tester, FakeAuditSource(), size: const Size(360, 740));
    final tile = find.byKey(AuditedNodeTile.expandKey(_draft));
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
