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

// REQ-UI-134 demo surface: the offline demo (`buildDemoApp()`) carries a run
// that failed on a typo in a script and a helper with the fix for it, plus one
// failed run whose nodes get the helper's other answers. The steps mirror the
// REQ-UI-134 walkthrough of the platform's doc/demo.md.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/demo/demo_run_fix.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/monitor_navigation.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

Future<void> _openDemoRun(WidgetTester tester, String runId) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1440, 900);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(buildDemoApp());
  await _waitFor(tester, find.byKey(LoginScreen.loginButtonKey));
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await waitForWorkbench(tester);
  await openRunFromRunsPage(tester, runId);
}

Future<void> _waitFor(WidgetTester tester, Finder finder) => pumpUntil(
  tester,
  () => finder.evaluate().isNotEmpty,
  description: '$finder',
  timeout: const Duration(seconds: 15),
);

Future<void> _tap(WidgetTester tester, Key key) async {
  await _waitFor(tester, find.byKey(key));
  await tester.ensureVisible(find.byKey(key));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(find.byKey(key));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DemoRunFixWorld.instance.reset();
  });

  testWidgets('the demo fixes the failed script and continues the run', (
    tester,
  ) async {
    await _openDemoRun(tester, demoFailingScriptRunId);
    await _waitFor(tester, find.byKey(RunFixButton.cardKey('deploy')));
    await _tap(tester, RunFixButton.bannerKey);
    await _waitFor(tester, find.byKey(RunFixPanel.approveKey));
    expect(find.text('- DEPLOY_TARGET = "stagging"'), findsOneWidget);
    expect(find.text('+ DEPLOY_TARGET = "staging"'), findsOneWidget);
    expect(DemoRunFixWorld.instance.scriptText, demoFailingScriptText);

    // The helper's own run, and back to the proposal.
    await _tap(tester, RunFixPanel.openHelperRunKey);
    await _waitFor(tester, find.byKey(DagNodeWidget.nodeKey('propose')));
    expect(find.text('2450 tok · claude-sonnet-5'), findsOneWidget);
    await pagesOf(tester).goBack();
    await _tap(tester, RunFixButton.bannerKey);

    await _tap(tester, RunFixPanel.approveKey);
    await _waitFor(tester, find.byKey(RunFixPanel.continueKey));
    expect(
      DemoRunFixWorld.instance.scriptText,
      contains('DEPLOY_TARGET = "staging"'),
    );
    await _tap(tester, RunFixPanel.continueKey);
    await pumpUntil(
      tester,
      () => pagesOf(tester).activePage?.runId == 'demo-run-scriptfix2',
      description: 'the continuation',
    );
    await _waitFor(tester, find.byKey(DagNodeWidget.nodeKey('announce')));
    expect(find.byKey(PipelineMonitorScreen.runFailureBannerKey), findsNothing);
  });

  testWidgets('rejecting the demo proposal leaves the script alone', (
    tester,
  ) async {
    await _openDemoRun(tester, demoFailingScriptRunId);
    await _tap(tester, RunFixButton.bannerKey);
    await _waitFor(tester, find.byKey(RunFixPanel.approveKey));
    await _tap(tester, RunFixPanel.rejectKey);
    await tester.pumpAndSettle();
    expect(find.byKey(RunFixPanel.panelKey), findsNothing);
    expect(DemoRunFixWorld.instance.scriptText, demoFailingScriptText);
  });

  testWidgets('the other failed demo run shows the other answers', (
    tester,
  ) async {
    await _openDemoRun(tester, demoFailedRunId);
    await useListRenderer(tester);

    Future<void> ask(String nodeId) async {
      await _tap(tester, RunFixButton.bannerKey);
      await _tap(tester, RunFixPanel.nodeChoiceKey(nodeId));
      await _waitFor(tester, find.byKey(RunFixPanel.causeKey));
    }

    await ask('deploy');
    expect(find.text('port = 8080'), findsOneWidget);
    await _tap(tester, RunFixPanel.rejectKey);
    await tester.pumpAndSettle();

    await ask('publish_docs');
    expect(find.byKey(RunFixPanel.commandKey), findsOneWidget);
    await _tap(tester, RunFixPanel.rejectKey);
    await tester.pumpAndSettle();

    await ask('push_release');
    expect(find.text('Explanation only'), findsOneWidget);
    expect(find.byKey(RunFixPanel.approveKey), findsNothing);
  });
}
