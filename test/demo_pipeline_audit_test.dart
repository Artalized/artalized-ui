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
import 'package:artalized_ui/src/demo/demo_pipeline_audit.dart';
import 'package:artalized_ui/src/demo/demo_run_audit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// REQ-UI-138 AC-5: the demo fake serves a pipeline audit, a deep audit plan, its
// approval and its verdicts, and every new screen works on it.

const _prefix = 'demo:deep-audit-target/';

Future<DemoPipelineMonitorApiService> _service([
  String pipelineId = demoAuditedPipelineId,
]) async {
  final service = DemoPipelineMonitorApiService();
  await service.initialize('demo', pipelineId);
  return service;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DemoDeepAudits.instance.reset();
    demoDeepAuditDuration = Duration.zero;
  });

  testWidgets('the demo goes from audit to plan to approval to verdicts', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 3600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: PipelineAuditScreen(
          source: await _service(),
          pipelineId: demoAuditedPipelineId,
          pipelineName: 'deep-audit-target',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('8 finished runs audited'), findsOneWidget);
    expect(find.byKey(PipelineAuditScreen.suspectKey(3)), findsOneWidget);

    await tester.tap(find.byKey(PipelineAuditScreen.planSuspectsKey));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(DeepAuditScreen.includeKey('${_prefix}prepare')),
    );
    await tester.pump();
    await tester.tap(find.byKey(DeepAuditScreen.approveKey));
    await tester.pump();
    await tester.pump(DeepAuditScreen.pollInterval);
    await tester.pumpAndSettle();

    expect(find.text('Completed'), findsOneWidget);
    expect(
      find.byKey(DeepAuditScreen.verdictKey('${_prefix}check/check', 'intent')),
      findsOneWidget,
    );
    expect(
      find.textContaining('dropped at approval', findRichText: true),
      findsOneWidget,
    );
  });

  test('a plan alone spends nothing, however long it waits', () async {
    final service = await _service();
    final plan = await service.planDeepAudit(nodes: ['${_prefix}draft']);

    final read = await service.getDeepAudit(plan.id);

    expect(read.status, DeepAuditStatus.proposed);
    expect(read.measuredTokens, isNull);
  });

  test('a cap that fits one session leaves the other uncovered', () async {
    final service = await _service();
    final plan = await service.planDeepAudit(
      nodes: ['${_prefix}draft', '${_prefix}deploy'],
    );

    await service.approveDeepAudit(
      plan.id,
      drop: const [],
      capTokens: plan.nodes.first.estimateTokens,
    );
    final audit = await service.getDeepAudit(plan.id);

    expect(audit.measuredByNode.keys, ['${_prefix}draft']);
    expect(audit.allNotCovered.single.nodeIdentity, '${_prefix}deploy');
    expect(audit.allNotCovered.single.reason, startsWith('spend cap reached'));
    expect(
      standingDeepVerdicts(await service.getPipelineAudit(), [audit]).keys,
      ['${_prefix}draft'],
    );
  });

  test('a judged node is planned again only when asked', () async {
    final service = await _service();
    const draft = '${_prefix}draft';
    final first = await service.planDeepAudit(nodes: [draft]);
    await service.approveDeepAudit(
      first.id,
      drop: const [],
      capTokens: first.estimateTokens,
    );
    await service.getDeepAudit(first.id);

    final second = await service.planDeepAudit(nodes: [draft]);
    final third = await service.planDeepAudit(nodes: [draft], rejudge: [draft]);

    expect(second.alreadyJudged, [draft]);
    expect(second.nodes, isEmpty);
    expect(third.nodes.single.estimateBasis, 'deep_audit_costs');
  });

  test('the demo lists its deep audits and standing verdicts', () async {
    final service = await _service();
    const draft = '${_prefix}draft';
    expect((await service.listDeepAudits()).audits, isEmpty);
    final judged = await service.planDeepAudit(nodes: [draft]);
    await service.approveDeepAudit(
      judged.id,
      drop: const [],
      capTokens: judged.estimateTokens,
    );
    final waiting = await service.planDeepAudit(nodes: ['${_prefix}deploy']);

    final list = await service.listDeepAudits();

    expect(list.audits.map((audit) => (audit.id, audit.status)), [
      (waiting.id, DeepAuditStatus.proposed),
      (judged.id, DeepAuditStatus.completed),
    ]);
    expect(list.standingVerdicts.keys, [draft]);
    expect(list.standingVerdicts[draft], hasLength(AuditScope.values.length));
    final other = await _service('demo-pipeline');
    expect((await other.listDeepAudits()).audits, isEmpty);
  });

  test('the executions of the audit open in the node history', () async {
    final service = await _service();
    final audit = await service.getPipelineAudit();

    for (final nodeRunId in {
      for (final finding in audit.findings) ...finding.nodeRunIds,
    }) {
      final detail = await service.getNodeExecution(nodeRunId);
      expect(detail.summary.nodeRunId, nodeRunId);
    }
  });

  testWidgets('node history opens the deep audit that read an execution', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 3600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = await _service();
    final plan = await service.planDeepAudit(nodes: ['${_prefix}draft']);
    await service.approveDeepAudit(
      plan.id,
      drop: const [],
      capTokens: plan.estimateTokens,
    );
    await service.getDeepAudit(plan.id);
    await tester.pumpWidget(
      MaterialApp(
        home: NodeHistoryScreen(
          source: service,
          identity: '${_prefix}draft',
          initialNodeRunId: plan.nodes.single.executions.first.nodeRunId,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(NodeHistoryScreen.deepVerdictsKey), findsOneWidget);

    await tester.tap(find.byKey(NodeHistoryScreen.openDeepAuditKey(plan.id)));
    await tester.pumpAndSettle();

    expect(find.byType(DeepAuditScreen), findsOneWidget);
    // Found this way it is known from now on, so the graph can badge its nodes.
    expect(await const DeepAuditStore().load(demoAuditedPipelineId), [plan.id]);
  });

  test('any other demo pipeline is audited without suspects', () async {
    final service = await _service('demo-pipeline');

    final audit = await service.getPipelineAudit();

    expect(audit.runs, isNotEmpty);
    expect(audit.nodes, isNotEmpty);
    expect(audit.suspects, isEmpty);
  });

  test('the recorded per-run audit stays readable', () async {
    final service = await _service();

    final snapshot = await service.getRunAudit(demoSeededAuditedRunId);

    expect(snapshot.audit!.findingCount, 5);
  });
}
