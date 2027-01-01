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
import 'package:artalized_ui/src/demo/demo_audit_patches.dart';
import 'package:artalized_ui/src/demo/demo_node_replay.dart';
import 'package:artalized_ui/src/demo/demo_pipeline_audit.dart';
import 'package:artalized_ui/src/demo/demo_run_audit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/audit_fakes.dart';

// REQ-PIPELINE-109: the demo fakes make one proven and one unproven patch, and
// the run monitor lists the patches that rest on the selected run.

const _prefix = 'demo:deep-audit-target/';

Future<DemoPipelineMonitorApiService> _service() async {
  final service = DemoPipelineMonitorApiService();
  await service.initialize('demo', demoAuditedPipelineId);
  return service;
}

/// Runs a deep audit of [nodes] and returns it with its verdicts.
Future<DeepAudit> _judge(
  DemoPipelineMonitorApiService service,
  List<String> nodes,
) async {
  final plan = await service.planDeepAudit(
    nodes: [for (final node in nodes) '$_prefix$node'],
  );
  await service.approveDeepAudit(
    plan.id,
    drop: const [],
    capTokens: plan.estimateTokens,
  );
  return service.getDeepAudit(plan.id);
}

List<String> _findingIds(DeepAudit audit, {bool withFit = false}) => [
  for (final verdict in audit.verdicts)
    if (verdict.verdict.isFinding &&
        (withFit || verdict.verdict.scope != AuditScope.fit))
      verdict.id!,
];

int _estimate(AuditPatchPlan plan) =>
    plan.findings.fold(0, (sum, finding) => sum + finding.estimateTokens);

Future<PipelineMonitorController> _monitor(
  PipelineMonitorApiService service,
) async {
  final controller = PipelineMonitorController(
    service: service,
    projectId: 'demo',
    pipelineId: demoAuditedPipelineId,
  );
  await controller.initialize();
  await controller.selectRun(
    controller.runs.firstWhere((run) => run.id == demoSeededAuditedRunId),
  );
  await controller.refreshDeepVerdicts();
  return controller;
}

/// A server that lists deep audits but predates the patch calls.
class _OlderServer extends DemoPipelineMonitorApiService {
  int patchListCalls = 0;

  @override
  Future<List<AuditPatch>> listAuditPatches({
    String? deepAuditId,
    String? runId,
  }) {
    patchListCalls++;
    throw unknownRequest('audit_patches.list');
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DemoDeepAudits.instance.reset();
    DemoAuditPatches.instance.reset();
    DemoNodeReplay.instance.reset();
    demoDeepAuditDuration = Duration.zero;
    demoAuditPatchDuration = Duration.zero;
  });

  test('one patch is proven and merged, one stays unproven', () async {
    final service = await _service();
    final audit = await _judge(service, ['draft', 'deploy']);
    final plan = await service.planAuditPatches(
      audit.id,
      verdictIds: _findingIds(audit, withFit: true),
    );
    expect(plan.status, AuditPatchPlanStatus.proposed);
    expect(plan.notPatched.single.scopeLabel, 'Fit');

    await service.approveAuditPatches(
      plan.id,
      drop: [
        for (final finding in plan.findings)
          if (finding.scopeLabel == 'Intent') finding.verdictId,
      ],
      capTokens: _estimate(plan),
    );
    final ended = await service.getAuditPatchPlan(plan.id);

    expect(ended.status, AuditPatchPlanStatus.completed);
    expect(
      {for (final patch in ended.patches) patch.scopeLabel: patch.status},
      {
        'Fit': AuditPatchStatus.notPatched,
        'Efficiency': AuditPatchStatus.unproven,
        'Robustness': AuditPatchStatus.proven,
      },
    );
    final proven = ended.patches.firstWhere(
      (patch) => patch.status == AuditPatchStatus.proven,
    );
    // Its criterion is fewer failures than the original.
    expect(
      proven.evidence.any(
        (replayed) =>
            replayed.original.completed < replayed.original.samples &&
            replayed.patched.completed == replayed.patched.samples,
      ),
      isTrue,
    );
    expect(proven.integration!.commit, isNotEmpty);
    expect(proven.metrics!.delta!['failure_rate']!.relative, -1);
    final unproven = ended.patches.firstWhere(
      (patch) => patch.status == AuditPatchStatus.unproven,
    );
    expect(unproven.reason, contains('the median tokens rose from'));
    for (final id in [...proven.comparisonIds, ...unproven.comparisonIds]) {
      expect((await service.getReplayComparison(id)).id, id);
    }
  });

  test('a covered finding, a raised cap and a second approval are refused', () async {
    final service = await _service();
    final audit = await _judge(service, ['deploy']);
    final ids = _findingIds(audit);
    final plan = await service.planAuditPatches(audit.id, verdictIds: ids);
    Future<AuditPatchPlan> approve(int cap) =>
        service.approveAuditPatches(plan.id, drop: const [], capTokens: cap);

    await expectLater(
      approve(_estimate(plan) + 1),
      throwsA(isA<PipelineMonitorApiException>()),
    );
    await approve(_estimate(plan));
    await expectLater(
      approve(_estimate(plan)),
      throwsA(isA<PipelineMonitorApiException>()),
    );
    await expectLater(
      service.planAuditPatches(audit.id, verdictIds: ids),
      throwsA(isA<PipelineMonitorApiException>()),
    );
  });

  test('a low cap stops the steps and is given as the reason', () async {
    final service = await _service();
    final audit = await _judge(service, ['deploy']);
    final plan = await service.planAuditPatches(
      audit.id,
      verdictIds: _findingIds(audit),
    );
    final authoring = plan.findings.single.steps.first.tokens;

    await service.approveAuditPatches(
      plan.id,
      drop: const [],
      capTokens: authoring,
    );
    final patch = (await service.getAuditPatchPlan(plan.id)).patches.single;

    expect(patch.status, AuditPatchStatus.unproven);
    expect(patch.reason, startsWith('spend cap reached'));
  });

  test('a node in a called pipeline is warned about and stays unproven', () async {
    final service = await _service();
    final audit = await _judge(service, ['check/check']);
    final plan = await service.planAuditPatches(
      audit.id,
      verdictIds: _findingIds(audit),
    );
    expect(plan.findings.single.canBeProven, isFalse);

    await service.approveAuditPatches(
      plan.id,
      drop: const [],
      capTokens: _estimate(plan),
    );
    final patch = (await service.getAuditPatchPlan(plan.id)).patches.single;

    expect(patch.status, AuditPatchStatus.unproven);
    expect(patch.reason, contains('was refused'));
  });

  testWidgets('the demo screens go from findings to a merged patch', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 5200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = await _service();
    final audit = await _judge(service, ['draft', 'deploy']);
    await tester.pumpWidget(
      MaterialApp(
        home: DeepAuditScreen(
          source: service,
          pipelineId: demoAuditedPipelineId,
          pipelineName: 'deep-audit-target',
          initialAudit: audit,
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final id in _findingIds(audit)) {
      await tester.tap(find.byKey(AuditPatchSection.selectKey(id)));
    }
    await tester.pump();
    await tester.tap(find.byKey(AuditPatchSection.planKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(AuditPatchPlanScreen.approveKey));
    await tester.pumpAndSettle();
    expect(find.text('Completed'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Proven · Robustness'), findsOneWidget);
    expect(find.text('Unproven · Efficiency'), findsOneWidget);
    expect(find.textContaining('commit c0ffee'), findsOneWidget);

    final comparison = find.text('Open the comparison').first;
    await tester.tap(comparison);
    await tester.pumpAndSettle();
    expect(find.byKey(NodeHistoryScreen.replayDetailKey), findsOneWidget);
  });

  group('the run monitor', () {
    test('lists the patches that rest on the selected run', () async {
      final service = await _service();
      final audit = await _judge(service, ['deploy']);
      final plan = await service.planAuditPatches(
        audit.id,
        verdictIds: _findingIds(audit),
      );
      await service.approveAuditPatches(
        plan.id,
        drop: const [],
        capTokens: _estimate(plan),
      );

      final controller = await _monitor(service);
      addTearDown(controller.dispose);
      expect(
        controller.runAuditPatches.single.status,
        AuditPatchStatus.proven,
      );

      // No finding rests on an execution of the oldest run.
      await controller.selectRun(
        controller.runs.firstWhere((run) => run.runNumber == 1),
      );
      expect(controller.runAuditPatches, isEmpty);
      await controller.refreshDeepVerdicts();
      expect(controller.runAuditPatches, isEmpty);
    });

    test('asks for patches only where a deep audit is listed', () async {
      final service = _OlderServer();
      await service.initialize('demo', demoAuditedPipelineId);
      final before = await _monitor(service);
      addTearDown(before.dispose);
      expect(service.patchListCalls, 0);

      await _judge(service, ['deploy']);
      await before.refreshDeepVerdicts();
      expect(service.patchListCalls, 1);
      expect(before.runAuditPatches, isEmpty);
      expect(before.error, isNull);
    });
  });
}
