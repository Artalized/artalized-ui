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
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/req_ui_096_fakes.dart';

// REQ-UI-127 AC-001..AC-004: the run monitor inspector's History tab, driven
// through the real PipelineMonitorScreen (inspector, tab bar, node history
// screen) over an in-memory service that serves `node_history.list`.

const _identity = 'pack:pipe/docs';

NodeExecutionSummary _execution(
  String nodeRunId,
  String runId, {
  String status = 'completed',
  String? startedAt = '2026-05-16T10:00:00Z',
  double? durationSeconds = 4.5,
  int? totalTokens = 1200,
}) => NodeExecutionSummary(
  nodeRunId: nodeRunId,
  runId: runId,
  status: status,
  startedAt: startedAt,
  durationSeconds: durationSeconds,
  totalTokens: totalTokens,
  nodeIdentity: _identity,
);

class _HistoryService extends FakeWaitingMonitorService
    with MonitorNodeRunDetailSource, MonitorNodeHistorySource {
  _HistoryService({
    required this.executions,
    this.identityForNodes = const {'docs': _identity, 'build': 'pack:pipe/build'},
    super.runs,
  });

  final List<NodeExecutionSummary> executions;
  final Map<String, String> identityForNodes;
  final requestedLimits = <int?>[];
  final requestedIdentities = <String>[];
  final executionRequests = <String>[];

  @override
  Future<Map<String, NodeRunDetail>> getNodeRunDetails(String runId) async => {
    for (final entry in identityForNodes.entries)
      entry.key: NodeRunDetail.fromJson({
        'status': 'completed',
        'node_identity': entry.value,
      }),
  };

  @override
  Future<NodeHistoryPage> listNodeHistory(
    String identity, {
    Map<String, Object> filters = const {},
    String? cursor,
    int? limit,
  }) async {
    requestedIdentities.add(identity);
    requestedLimits.add(limit);
    return NodeHistoryPage(executions: executions);
  }

  @override
  Future<NodeExecutionDetail> getNodeExecution(String nodeRunId) async {
    executionRequests.add(nodeRunId);
    return NodeExecutionDetail(
      summary: executions.firstWhere((e) => e.nodeRunId == nodeRunId),
      inputs: const {'topic': 'notes'},
      output: 'done',
    );
  }

  @override
  Future<NodeHistoryStorage> getNodeHistoryStorage() async =>
      const NodeHistoryStorage();
}

// Serves no node-history capability at all.
class _PlainService extends FakeWaitingMonitorService
    with MonitorNodeRunDetailSource {
  @override
  Future<Map<String, NodeRunDetail>> getNodeRunDetails(String runId) async => {
    'docs': NodeRunDetail.fromJson({
      'status': 'completed',
      'node_identity': _identity,
    }),
  };
}

final _runs = [
  fixtureRun(),
  const PipelineRun(
    id: 'run-0',
    runNumber: 6,
    branch: 'main',
    status: 'completed',
    startedAt: '2026-05-15T10:00:00Z',
  ),
];

Future<void> _pumpMonitor(
  WidgetTester tester,
  PipelineMonitorApiService service, {
  required String nodeId,
}) async {
  await setSurface(tester, const Size(1600, 1000));
  await tester.pumpWidget(monitorScreenHost(service, initialNodeId: nodeId));
  await tester.pumpAndSettle();
}

Future<void> _openHistoryTab(WidgetTester tester) async {
  final tab = find.byKey(MonitorInspector.tabKey('History'));
  await tester.ensureVisible(tab);
  await tester.tap(tab);
  await tester.pumpAndSettle();
}

List<String> _tabLabels(WidgetTester tester) {
  final tabBar = tester.widget<TabBar>(
    find.descendant(
      of: find.byType(MonitorInspector),
      matching: find.byType(TabBar),
    ),
  );
  return [for (final tab in tabBar.tabs) (tab as Tab).text!];
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('AC-001 tab position and the removed button', () {
    testWidgets('History follows Thread on a script node', (tester) async {
      await _pumpMonitor(
        tester,
        _HistoryService(executions: const [], runs: _runs),
        nodeId: 'build',
      );

      expect(_tabLabels(tester), [
        'Overview',
        'Inputs',
        'Output',
        'Incidents',
        'Thread',
        'History',
      ]);
    });

    testWidgets('History follows Thread and precedes Interactions on an agent '
        'node', (tester) async {
      await _pumpMonitor(
        tester,
        _HistoryService(executions: const [], runs: _runs),
        nodeId: 'docs',
      );

      expect(_tabLabels(tester), [
        'Overview',
        'Inputs',
        'Output',
        'Incidents',
        'Thread',
        'History',
        'Interactions',
      ]);
    });

    testWidgets('no floating Node history button renders above the tab bar', (
      tester,
    ) async {
      await _pumpMonitor(
        tester,
        _HistoryService(
          executions: [_execution('nr-1', 'run-1')],
          runs: _runs,
        ),
        nodeId: 'docs',
      );

      expect(find.text('Node history'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(MonitorInspector),
          matching: find.byIcon(Icons.history),
        ),
        findsNothing,
      );
    });

    testWidgets('the tab set is unchanged when another node is selected', (
      tester,
    ) async {
      await _pumpMonitor(
        tester,
        _HistoryService(executions: const [], runs: _runs),
        nodeId: 'build',
      );
      await _openHistoryTab(tester);

      await tester.tap(find.byKey(DagNodeWidget.nodeKey('lint')));
      await tester.pumpAndSettle();

      final tabBar = tester.widget<TabBar>(
        find.descendant(
          of: find.byType(MonitorInspector),
          matching: find.byType(TabBar),
        ),
      );
      expect(MonitorInspector.tabNames[tabBar.controller!.index], 'History');
    });
  });

  group('AC-002 recent executions across runs', () {
    testWidgets('rows keep the server order and show run number, status, '
        'start, duration and tokens', (tester) async {
      final service = _HistoryService(
        runs: _runs,
        executions: [
          _execution('nr-new', 'run-1', status: 'running', totalTokens: 900),
          _execution(
            'nr-mid',
            'run-0',
            status: 'failed',
            startedAt: '2026-05-15T10:00:00Z',
            durationSeconds: 12.25,
            totalTokens: 3400,
          ),
          _execution(
            'nr-old',
            'run-unlisted-12345678',
            startedAt: null,
            durationSeconds: null,
            totalTokens: null,
          ),
        ],
      );
      await _pumpMonitor(tester, service, nodeId: 'docs');
      await _openHistoryTab(tester);

      final rowOrder = tester
          .widgetList<ListTile>(
            find.descendant(
              of: find.byKey(InspectorHistoryTab.listKey),
              matching: find.byType(ListTile),
            ),
          )
          .map((tile) => tile.key)
          .toList();
      expect(rowOrder, [
        InspectorHistoryTab.rowKey('nr-new'),
        InspectorHistoryTab.rowKey('nr-mid'),
        InspectorHistoryTab.rowKey('nr-old'),
      ]);

      String text(Key key) => tester.widget<Text>(find.byKey(key)).data!;
      expect(text(InspectorHistoryTab.runLabelKey('nr-new')), '#1');
      expect(text(InspectorHistoryTab.runLabelKey('nr-mid')), '#6');
      // A run outside the loaded list falls back to the run id's tail.
      expect(text(InspectorHistoryTab.runLabelKey('nr-old')), '12345678');
      expect(text(InspectorHistoryTab.statusKey('nr-new')), 'Running');
      expect(text(InspectorHistoryTab.statusKey('nr-mid')), 'Failed');
      expect(text(InspectorHistoryTab.durationKey('nr-mid')), '12.25s');
      expect(text(InspectorHistoryTab.tokensKey('nr-mid')), '3400 tokens');
      expect(
        tester
            .widget<RelativeTimestamp>(
              find.byKey(InspectorHistoryTab.startedKey('nr-mid')),
            )
            .iso,
        '2026-05-15T10:00:00Z',
      );
      expect(text(InspectorHistoryTab.startedKey('nr-old')), '-');
      expect(text(InspectorHistoryTab.durationKey('nr-old')), '-');
      expect(text(InspectorHistoryTab.tokensKey('nr-old')), '-');
    });

    testWidgets('only the execution of the selected run carries the current '
        'marker', (tester) async {
      final service = _HistoryService(
        runs: _runs,
        executions: [
          _execution('nr-new', 'run-1'),
          _execution('nr-mid', 'run-0'),
        ],
      );
      await _pumpMonitor(tester, service, nodeId: 'docs');
      await _openHistoryTab(tester);

      expect(
        find.byKey(InspectorHistoryTab.currentMarkerKey('nr-new')),
        findsOneWidget,
      );
      expect(
        find.byKey(InspectorHistoryTab.currentMarkerKey('nr-mid')),
        findsNothing,
      );
      expect(find.text('Current run'), findsOneWidget);
    });

    testWidgets('requests one page of the 10 newest executions for the node '
        'identity', (tester) async {
      final service = _HistoryService(
        runs: _runs,
        executions: [_execution('nr-new', 'run-1')],
      );
      await _pumpMonitor(tester, service, nodeId: 'docs');
      await _openHistoryTab(tester);

      expect(service.requestedIdentities, [_identity]);
      expect(service.requestedLimits, [InspectorHistoryTab.recentLimit]);
      expect(InspectorHistoryTab.recentLimit, 10);
    });
  });

  group('AC-003 opening the node history view', () {
    testWidgets('selecting a row opens the node history with that execution '
        'selected', (tester) async {
      final service = _HistoryService(
        runs: _runs,
        executions: [
          _execution('nr-new', 'run-1'),
          _execution('nr-mid', 'run-0'),
        ],
      );
      await _pumpMonitor(tester, service, nodeId: 'docs');
      await _openHistoryTab(tester);

      await tester.tap(find.byKey(InspectorHistoryTab.rowKey('nr-mid')));
      await tester.pumpAndSettle();

      final screen = tester.widget<NodeHistoryScreen>(
        find.byType(NodeHistoryScreen),
      );
      expect(screen.identity, _identity);
      expect(screen.initialNodeRunId, 'nr-mid');
      expect(service.executionRequests, contains('nr-mid'));
      expect(find.byKey(NodeHistoryScreen.detailKey), findsOneWidget);
    });

    testWidgets('Open full history opens the node history view with no '
        'preselected execution', (tester) async {
      final service = _HistoryService(
        runs: _runs,
        executions: [_execution('nr-new', 'run-1')],
      );
      await _pumpMonitor(tester, service, nodeId: 'docs');
      await _openHistoryTab(tester);

      await tester.tap(find.byKey(InspectorHistoryTab.openFullKey));
      await tester.pumpAndSettle();

      final screen = tester.widget<NodeHistoryScreen>(
        find.byType(NodeHistoryScreen),
      );
      expect(screen.identity, _identity);
      expect(screen.initialNodeRunId, isNull);
      expect(find.byKey(NodeHistoryScreen.filterBarKey), findsOneWidget);
      expect(find.byKey(NodeHistoryScreen.detailKey), findsNothing);
    });
  });

  group('AC-004 empty state', () {
    testWidgets('a node with no recorded executions shows the empty state', (
      tester,
    ) async {
      await _pumpMonitor(
        tester,
        _HistoryService(executions: const [], runs: _runs),
        nodeId: 'docs',
      );
      await _openHistoryTab(tester);

      expect(find.byKey(InspectorHistoryTab.emptyKey), findsOneWidget);
      expect(find.text('No history is recorded for this node.'), findsOneWidget);
      expect(find.byKey(InspectorHistoryTab.listKey), findsNothing);
      expect(find.byKey(InspectorHistoryTab.openFullKey), findsNothing);
    });

    testWidgets('a node without a resolvable identity keeps the tab and shows '
        'the empty state without querying', (tester) async {
      final service = _HistoryService(
        runs: _runs,
        executions: [_execution('nr-new', 'run-1')],
        identityForNodes: const {},
      );
      await _pumpMonitor(tester, service, nodeId: 'docs');
      await _openHistoryTab(tester);

      expect(find.byKey(MonitorInspector.tabKey('History')), findsOneWidget);
      expect(find.byKey(InspectorHistoryTab.emptyKey), findsOneWidget);
      expect(service.requestedIdentities, isEmpty);
    });

    testWidgets('a service without node history keeps the tab and shows the '
        'empty state', (tester) async {
      await _pumpMonitor(tester, _PlainService(), nodeId: 'docs');
      await _openHistoryTab(tester);

      expect(find.byKey(InspectorHistoryTab.emptyKey), findsOneWidget);
    });
  });
}
