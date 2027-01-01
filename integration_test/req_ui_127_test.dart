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

// REQ-UI-127 AC-001..AC-004: the run monitor inspector shows a node's history
// as a History tab. Every case drives the rendered affordances (the runs list,
// the DAG node, the inspector tab bar, the history rows and the Open full
// history action) of the real offline demo workbench -- the same
// `Demo*ApiService` set `buildDemoApp()` wires -- so the assertions describe
// what the demo walkthrough in doc/demo.md shows.
//
// The demo's `narrate` node carries a node identity and four executions, one
// in each seeded run of the demo pipeline; its `deploy` node has no recorded
// history. The demo ticker rebuilds the shell every [_testActivityPhase], so
// the tree never settles and every wait polls instead of `pumpAndSettle`.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/pump_helpers.dart';

const _testActivityPhase = Duration(milliseconds: 250);

const _currentRunId = 'demo-run-12345678';
const _narrateNodeId = 'narrate';
const _noHistoryNodeId = 'deploy';
const _narrateIdentity = 'demo:demo-pipeline/narrate';

// The narrate executions the demo serves, newest first, with the run number
// each seeded run carries.
const _expectedRows = <(String, String, String)>[
  ('nr-demo-narrate', '#1', 'Running'),
  ('demo-narrate-nr-2', '#2', 'Failed'),
  ('demo-narrate-nr-3', '#3', 'Succeeded'),
  ('demo-narrate-nr-4', '#4', 'Cancelled'),
];

Widget _demoApp() {
  return ArtalizedApp(
    authClient: DemoAuthClient(),
    httpClient: DemoHttpClient(),
    projectApiService: DemoProjectApiService(),
    pipelineApiService: DemoPipelineApiService(),
    pipelineLauncherApiService: DemoPipelineLauncherApiService(),
    editorApiService: DemoPipelineEditorApiService(),
    monitorServiceFactory: (_, _) => DemoPipelineMonitorApiService(),
    pipelineOverviewApiServiceFactory: () => DemoPipelineOverviewApiService(),
    runningPipelinesApiServiceFactory: () =>
        DemoRunningPipelinesApiService(activityPhase: _testActivityPhase),
    packsApiServiceFactory: () => DemoPacksApiService(),
    incidentsApiServiceFactory: () => DemoIncidentsApiService(),
    lastActiveProjectPreferences: DemoLastActiveProjectPreferences(),
    testRunnerApiService: DemoTestRunnerApiService(),
  );
}

Future<void> _pumpFor(WidgetTester tester, Duration duration) async {
  await tester.pump();
  await tester.pump(duration);
  await tester.pump();
}

/// Taps [finder] and pumps until [ready] holds.
Future<void> _tapUntil(
  WidgetTester tester,
  Finder finder,
  bool Function() ready, {
  required String description,
}) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await pumpUntil(tester, ready, description: description);
}

Future<void> _signIntoDemoProject(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1600, 1000);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await tester.pumpWidget(_demoApp());
  await pumpUntil(
    tester,
    () => find.byKey(LoginScreen.loginButtonKey).evaluate().isNotEmpty,
    description: 'demo login screen',
  );
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await pumpUntil(
    tester,
    () => find.byType(WorkbenchSidebar).evaluate().isNotEmpty,
    description: 'Demo Project workbench after demo login',
  );
}

/// Opens the current demo run's monitor from the Runs destination and selects
/// [nodeId] from the row-per-node list renderer, so the inspector mounts.
Future<void> _openInspectorFor(WidgetTester tester, String nodeId) async {
  await _signIntoDemoProject(tester);
  await _tapUntil(
    tester,
    find.byKey(WorkbenchRail.runsKey),
    () => find.byKey(WorkbenchRunsDocument.listKey).evaluate().isNotEmpty,
    description: 'Runs destination list',
  );
  await _tapUntil(
    tester,
    find.byKey(WorkbenchRunsDocument.rowKey(_currentRunId)),
    () => find.byType(PipelineMonitorScreen).evaluate().isNotEmpty,
    description: 'run monitor of $_currentRunId',
  );
  if (find.byKey(CanvasDagRenderer.canvasKey).evaluate().isNotEmpty) {
    await _tapUntil(
      tester,
      find.byKey(PipelineMonitorScreen.rendererToggleKey),
      () => find.byKey(CanvasDagRenderer.canvasKey).evaluate().isEmpty,
      description: 'list DAG renderer',
    );
  }
  await _tapUntil(
    tester,
    find.byKey(DagNodeWidget.nodeKey(nodeId)),
    () => find.byType(MonitorInspector).evaluate().isNotEmpty,
    description: 'inspector for node $nodeId',
  );
}

Future<void> _openHistoryTab(WidgetTester tester) => _tapUntil(
  tester,
  find.byKey(MonitorInspector.tabKey('History')),
  () =>
      find.byKey(InspectorHistoryTab.listKey).evaluate().isNotEmpty ||
      find.byKey(InspectorHistoryTab.emptyKey).evaluate().isNotEmpty,
  description: 'History tab content',
);

List<String> _tabLabels(WidgetTester tester) {
  final tabBar = tester.widget<TabBar>(
    find.descendant(
      of: find.byType(MonitorInspector),
      matching: find.byType(TabBar),
    ),
  );
  return [for (final tab in tabBar.tabs) (tab as Tab).text!];
}

String _textOf(WidgetTester tester, Key key) =>
    tester.widget<Text>(find.byKey(key)).data!;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'AC-001: History follows Thread on every node and no Node history button '
    'floats above the tab bar',
    (tester) async {
      await _openInspectorFor(tester, _narrateNodeId);

      expect(_tabLabels(tester), [
        'Overview',
        'Inputs',
        'Output',
        'Incidents',
        'Thread',
        'History',
        'Interactions',
      ]);
      expect(find.text('Node history'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(MonitorInspector),
          matching: find.byIcon(Icons.history),
        ),
        findsNothing,
      );

      await _tapUntil(
        tester,
        find.byKey(DagNodeWidget.nodeKey(_noHistoryNodeId)),
        () => find.byKey(DagNodeWidget.nodeKey(_noHistoryNodeId)).evaluate().isNotEmpty,
        description: 'a script node row',
      );
      await _pumpFor(tester, const Duration(milliseconds: 300));
      expect(
        _tabLabels(tester),
        containsAllInOrder(['Thread', 'History']),
      );
    },
  );

  testWidgets(
    'AC-002: the History tab lists the node executions across runs newest '
    'first and marks the current run',
    (tester) async {
      await _openInspectorFor(tester, _narrateNodeId);
      await _openHistoryTab(tester);

      final rowKeys = tester
          .widgetList<ListTile>(
            find.descendant(
              of: find.byKey(InspectorHistoryTab.listKey),
              matching: find.byType(ListTile),
            ),
          )
          .map((tile) => tile.key)
          .toList();
      expect(rowKeys, [
        for (final row in _expectedRows) InspectorHistoryTab.rowKey(row.$1),
      ]);

      for (final (nodeRunId, runLabel, status) in _expectedRows) {
        expect(_textOf(tester, InspectorHistoryTab.runLabelKey(nodeRunId)), runLabel);
        expect(_textOf(tester, InspectorHistoryTab.statusKey(nodeRunId)), status);
        expect(find.byKey(InspectorHistoryTab.startedKey(nodeRunId)), findsOneWidget);
        expect(
          _textOf(tester, InspectorHistoryTab.durationKey(nodeRunId)),
          endsWith('s'),
        );
        expect(
          _textOf(tester, InspectorHistoryTab.tokensKey(nodeRunId)),
          endsWith(' tokens'),
        );
      }

      expect(
        find.byKey(InspectorHistoryTab.currentMarkerKey('nr-demo-narrate')),
        findsOneWidget,
      );
      expect(find.text('Current run'), findsOneWidget);
    },
  );

  testWidgets(
    'AC-003: selecting an execution opens it in the node history view and '
    'Open full history opens the view with its filters',
    (tester) async {
      await _openInspectorFor(tester, _narrateNodeId);
      await _openHistoryTab(tester);

      await _tapUntil(
        tester,
        find.byKey(InspectorHistoryTab.rowKey('demo-narrate-nr-3')),
        () => find.byType(NodeHistoryScreen).evaluate().isNotEmpty,
        description: 'node history view for the selected execution',
      );
      final selected = tester.widget<NodeHistoryScreen>(
        find.byType(NodeHistoryScreen),
      );
      expect(selected.identity, _narrateIdentity);
      expect(selected.initialNodeRunId, 'demo-narrate-nr-3');
      await pumpUntil(
        tester,
        () => find.byKey(NodeHistoryScreen.detailKey).evaluate().isNotEmpty,
        description: 'the selected execution detail',
      );

      await tester.pageBack();
      await pumpUntil(
        tester,
        () => find.byType(NodeHistoryScreen).evaluate().isEmpty,
        description: 'return to the run monitor',
      );

      await _tapUntil(
        tester,
        find.byKey(InspectorHistoryTab.openFullKey),
        () => find.byType(NodeHistoryScreen).evaluate().isNotEmpty,
        description: 'full node history view',
      );
      final full = tester.widget<NodeHistoryScreen>(
        find.byType(NodeHistoryScreen),
      );
      expect(full.identity, _narrateIdentity);
      expect(full.initialNodeRunId, isNull);
      expect(find.byKey(NodeHistoryScreen.filterBarKey), findsOneWidget);
      expect(find.byKey(NodeHistoryScreen.tabKey('stats')), findsOneWidget);
      expect(find.byKey(NodeHistoryScreen.tabKey('trend')), findsOneWidget);
      expect(find.byKey(NodeHistoryScreen.tabKey('compare')), findsOneWidget);
    },
  );

  testWidgets(
    'AC-004: a node with no recorded history shows the History tab with an '
    'empty state',
    (tester) async {
      await _openInspectorFor(tester, _noHistoryNodeId);

      expect(find.byKey(MonitorInspector.tabKey('History')), findsOneWidget);
      await _openHistoryTab(tester);

      expect(find.byKey(InspectorHistoryTab.emptyKey), findsOneWidget);
      expect(find.text('No history is recorded for this node.'), findsOneWidget);
      expect(find.byKey(InspectorHistoryTab.listKey), findsNothing);
    },
  );
}
