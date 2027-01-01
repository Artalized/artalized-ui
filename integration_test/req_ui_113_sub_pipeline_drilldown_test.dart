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

// REQ-UI-113: the run monitor steps into a sub-pipeline's live DAG. Drives the
// real monitor screen against the offline demo's nested run (three levels):
// opens two levels, asserts a live output chunk lands in the sub-DAG and not
// in the parent, then navigates back through the breadcrumb.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/demo/demo_nested_run.dart';
import 'package:artalized_ui/src/screens/monitor/monitor_scope_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/monitor_navigation.dart';
import 'helpers/pump_helpers.dart';

const _project = Project(
  id: 'demo-project',
  name: 'Demo Project',
  workspacePath: '/tmp/demo',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: demoNestedPipelineId,
  pipelineConfig: '.artalized/pipelines/scoped-review-fanout.yaml',
  status: 'registered',
);

Widget _harness(DemoPipelineMonitorApiService service) => MaterialApp(
      theme: buildAppTheme(brightness: Brightness.light),
      home: MultiProvider(
        providers: [
          ChangeNotifierProvider<FeatureFlags>(create: (_) => FeatureFlags()),
          ChangeNotifierProvider<AuthController>(
            create: (_) => AuthController(FakeAuthClient()),
          ),
        ],
        child: PipelineMonitorScreen(
          project: _project,
          pipeline: _pipeline,
          initialRunId: demoNestedRunId,
          monitorService: service,
        ),
      ),
    );

Finder _liveOutput(String text) => find.textContaining(text);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'TC-001/TC-004: open two levels, a live chunk lands in the sub-DAG only, '
    'then the breadcrumb navigates back -- AC-001/AC-002/AC-004',
    (tester) async {
      final service = DemoPipelineMonitorApiService();
      await service.initialize('demo-project', demoNestedPipelineId);
      addTearDown(service.dispose);
      // Counts the demo's top-level-scope chunks (same node id as the deep
      // one), so the isolation checks below only run once one was emitted.
      var topLevelChunksEmitted = 0;
      final chunkSubscription = service.outputChunks.listen((chunk) {
        if (chunk.variableScope == demoNestedRunId) topLevelChunksEmitted++;
      });
      addTearDown(chunkSubscription.cancel);
      await tester.pumpWidget(_harness(service));

      await selectDagNode(tester, 'review');
      await pumpUntil(
        tester,
        () => find.byKey(MonitorScopeBar.openButtonKey).evaluate().isNotEmpty,
        description: 'Open sub-pipeline action for the started node',
      );

      // Level 1: the fan-out node needs a branch pick.
      await tester.tap(find.byKey(MonitorScopeBar.openButtonKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(MonitorScopeBar.branchItemKey(0)));
      await pumpUntil(
        tester,
        () => find.byKey(DagNodeWidget.nodeKey('validate')).evaluate().isNotEmpty,
        description: 'level-1 DAG (scoped-review branch)',
      );
      expect(find.byKey(DagNodeWidget.nodeKey('review')), findsNothing);
      expect(find.byKey(MonitorScopeBar.breadcrumbSegmentKey(1)),
          findsOneWidget);

      // Level 2: the single-scope pipeline node opens straight in.
      await selectDagNode(tester, 'validate');
      await tester.tap(find.byKey(MonitorScopeBar.openButtonKey));
      await pumpUntil(
        tester,
        () => find.byKey(DagNodeWidget.nodeKey('verdict')).evaluate().isNotEmpty,
        description: 'level-2 DAG (sub-validate call)',
      );
      expect(find.byKey(MonitorScopeBar.breadcrumbSegmentKey(2)),
          findsOneWidget);

      // A live chunk for this scope lands on the sub-DAG's node; the
      // same-id chunk the demo emits at the top-level scope never does.
      await selectDagNode(tester, demoNestedStreamingNodeId);
      await openInspectorTab(tester, 'Output');
      await pumpUntil(
        tester,
        () => _liveOutput('validate: ').evaluate().isNotEmpty,
        description: 'live chunk in the sub-DAG node output',
      );
      // Wait for a top-level chunk to have been emitted while this sub-DAG is
      // open: only then does its absence prove scope isolation.
      final emittedBefore = topLevelChunksEmitted;
      await pumpUntil(
        tester,
        () => topLevelChunksEmitted > emittedBefore,
        description: 'a top-level chunk emitted while the sub-DAG is shown',
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(_liveOutput('top-level check: waiting'), findsNothing);

      // Back to the top level through the breadcrumb: the parent canvas is
      // restored and does not carry the sub-run's output.
      await tester.tap(find.byKey(MonitorScopeBar.breadcrumbSegmentKey(0)));
      await pumpUntil(
        tester,
        () => find.byKey(DagNodeWidget.nodeKey('review')).evaluate().isNotEmpty,
        description: 'top-level DAG after breadcrumb back-navigation',
      );
      expect(find.byKey(DagNodeWidget.nodeKey('verdict')), findsNothing);
      await selectDagNode(tester, demoNestedStreamingNodeId);
      await openInspectorTab(tester, 'Output');
      // The parent's own stream shows up again (positive check), and the
      // sub-run's output does not.
      await pumpUntil(
        tester,
        () => _liveOutput('top-level check: waiting').evaluate().isNotEmpty,
        description: 'top-level chunk after going back',
      );
      expect(_liveOutput('validate: '), findsNothing);
    },
  );
}
