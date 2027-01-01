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

// REQ-UI-138: the offline demo's audit target, driven through the REAL demo
// fakes (`lib/src/demo/`) and the rendered app. From a run's monitor a person
// opens the pipeline audit, plans a deep audit of the suspects, approves it and
// reads the verdicts; back on the graph the judged nodes carry them. From the
// finished audit a person plans and approves patches (REQ-PIPELINE-109), and
// follows the merged one to its integration run. The per-run audit recorded before the server removed it stays readable beside that.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/demo/demo_audit_patches.dart';
import 'package:artalized_ui/src/demo/demo_pipeline_audit.dart';
import 'package:artalized_ui/src/demo/demo_run_audit.dart';
import 'package:artalized_ui/src/screens/monitor/audit_findings_pane.dart';
import 'package:artalized_ui/src/screens/monitor/audit_patches_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

const _pipeline = Pipeline(
  id: demoAuditedPipelineId,
  pipelineConfig: demoAuditedPipelineConfig,
  status: 'registered',
  pack: 'artalized/demo',
);

// Signs in and opens the monitor of the seeded run of the audit target.
Future<void> _openSeededRun(WidgetTester tester) async {
  await tester.pumpWidget(buildDemoApp());
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await waitForWorkbench(tester);
  final pages = tester
      .element(find.byType(WorkbenchPageHost))
      .read<WorkbenchPageController>();
  pages.open(
    WorkbenchPage(
      id: WorkbenchPage.idFor(
        kind: WorkbenchPageKind.runMonitor,
        runId: demoSeededAuditedRunId,
      ),
      kind: WorkbenchPageKind.runMonitor,
      title: _pipeline.name,
      pipelineId: _pipeline.id,
      runId: demoSeededAuditedRunId,
    ),
  );
  await pumpUntil(
    tester,
    () => find
        .byKey(PipelineMonitorScreen.pipelineAuditKey)
        .evaluate()
        .isNotEmpty,
    description: 'run monitor with its audit action',
  );
}

Future<void> _tap(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(key));
}

Future<void> _waitFor(WidgetTester tester, Key key) => pumpUntil(
  tester,
  () => find.byKey(key).evaluate().isNotEmpty,
  description: '$key',
  timeout: const Duration(seconds: 30),
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DemoDeepAudits.instance.reset();
    DemoAuditPatches.instance.reset();
    demoDeepAuditDuration = const Duration(milliseconds: 500);
    demoAuditPatchDuration = const Duration(milliseconds: 500);
  });

  testWidgets('a deep audit goes from suspects to badges on the graph', (
    tester,
  ) async {
    await _openSeededRun(tester);
    final deployBadge = find.byKey(DagNodeWidget.auditBadgeKey('deploy'));
    expect(deployBadge, findsNothing);

    await _tap(tester, PipelineMonitorScreen.pipelineAuditKey);
    await pumpUntil(
      tester,
      () => find
          .byKey(PipelineAuditScreen.suspectKey(1))
          .evaluate()
          .isNotEmpty,
      description: 'ranked suspects',
    );
    await _tap(tester, PipelineAuditScreen.planSuspectsKey);
    await pumpUntil(
      tester,
      () => find.byKey(DeepAuditScreen.approveKey).evaluate().isNotEmpty,
      description: 'the plan',
    );
    expect(find.byKey(DeepAuditScreen.statusKey), findsNothing);

    await _tap(tester, DeepAuditScreen.approveKey);
    await pumpUntil(
      tester,
      () => find.text('Completed').evaluate().isNotEmpty,
      description: 'the finished audit',
      timeout: const Duration(seconds: 30),
    );
    expect(
      tester.widget<Text>(find.byKey(DeepAuditScreen.spendKey)).data,
      contains('measured against an approved cap of'),
    );

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await pumpUntil(
      tester,
      () => deployBadge.evaluate().isNotEmpty,
      description: 'the deep verdict on the graph',
    );
    // The deploy node has one finding, a warning about its recovery.
    expect(
      tester.widget<AuditVerdictBadge>(deployBadge).level,
      AuditBadgeLevel.warn,
    );
    // The announce node was no suspect, so nothing judged it.
    expect(
      find.byKey(DagNodeWidget.auditBadgeKey('announce')),
      findsNothing,
    );
  });

  testWidgets('findings become a proven, merged and an unproven patch', (
    tester,
  ) async {
    await _openSeededRun(tester);
    await _tap(tester, PipelineMonitorScreen.pipelineAuditKey);
    await _waitFor(tester, PipelineAuditScreen.planSuspectsKey);
    await _tap(tester, PipelineAuditScreen.planSuspectsKey);
    await _waitFor(tester, DeepAuditScreen.approveKey);
    await _tap(tester, DeepAuditScreen.approveKey);
    // The patches appear only once the audit has ended.
    await _waitFor(tester, AuditPatchSection.planKey);

    for (final finding in ['deploy-robustness', 'check-correctness']) {
      await _tap(
        tester,
        AuditPatchSection.selectKey('demo-deep-audit-1-$finding'),
      );
      await tester.pumpAndSettle();
    }
    await _tap(tester, AuditPatchSection.planKey);
    await _waitFor(tester, AuditPatchPlanScreen.approveKey);
    expect(find.textContaining('can only end unproven'), findsOneWidget);
    await _tap(tester, AuditPatchPlanScreen.approveKey);
    await pumpUntil(
      tester,
      () => find.text('Completed').evaluate().isNotEmpty,
      description: 'the finished patch plan',
      timeout: const Duration(seconds: 30),
    );
    expect(find.text('Proven · Robustness'), findsOneWidget);
    expect(find.text('Unproven · Correctness'), findsOneWidget);

    // The seeded run is part of the evidence, so its monitor lists them too.
    for (var page = 0; page < 3; page++) {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    final tab = WorkbenchBottomPanel.paneTabKey(AuditPatchesPane.paneId);
    final expand = find.byKey(WorkbenchBottomPanel.expandToggleKey);
    if (expand.evaluate().isNotEmpty) {
      await tester.tap(expand);
      await tester.pumpAndSettle();
    }
    await _waitFor(tester, tab);
    await tester.tap(find.byKey(tab));
    await _waitFor(tester, AuditPatchesPane.listKey);
    final run = find.text('Open the patch integration run');
    await tester.scrollUntilVisible(
      run,
      100,
      scrollable: find
          .descendant(
            of: find.byKey(AuditPatchesPane.listKey),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(run);
    await tester.pumpAndSettle();

    final active = tester
        .element(find.byType(WorkbenchPageHost))
        .read<WorkbenchPageController>()
        .activePage!;
    expect(active.runId, 'demo-run-wdint002');
    expect(active.pipelineId, 'demo-example-watchdog-integrate');
  });

  testWidgets('a finding opens the run it rests on', (tester) async {
    await _openSeededRun(tester);
    await _tap(tester, PipelineMonitorScreen.pipelineAuditKey);
    await pumpUntil(
      tester,
      () => find
          .byKey(PipelineAuditScreen.findingKey(0))
          .evaluate()
          .isNotEmpty,
      description: 'findings',
    );
    final run = find.descendant(
      of: find.byKey(PipelineAuditScreen.findingKey(0)),
      matching: find.text('#3'),
    );
    await tester.ensureVisible(run);
    await tester.pumpAndSettle();
    await tester.tap(run);
    await tester.pumpAndSettle();

    expect(find.byType(PipelineAuditScreen), findsNothing);
    expect(find.textContaining('#3'), findsWidgets);
  });

  testWidgets('the recorded per-run verdicts stay readable', (tester) async {
    await _openSeededRun(tester);
    await pumpUntil(
      tester,
      () => find
          .byKey(PipelineMonitorScreen.runAuditBadgeKey)
          .evaluate()
          .isNotEmpty,
      description: 'the recorded audit in the run header',
    );
    final expand = find.byKey(WorkbenchBottomPanel.expandToggleKey);
    if (expand.evaluate().isNotEmpty) {
      await tester.tap(expand);
      await tester.pumpAndSettle();
    }
    await tester.tap(
      find.byKey(WorkbenchBottomPanel.paneTabKey('audit-findings')),
    );
    await pumpUntil(
      tester,
      () => find.byKey(AuditFindingsPane.listKey).evaluate().isNotEmpty,
      description: 'findings list',
    );

    expect(find.textContaining('rule agent-session-context'), findsOneWidget);
    expect(find.textContaining('Open in pipeline generator'), findsOneWidget);
  });
}
