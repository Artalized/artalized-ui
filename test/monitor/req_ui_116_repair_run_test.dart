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

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/screens/monitor/monitor_scope_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// REQ-UI-116: the Agent Watchdog repair run opens from the failed node. The
// replies are the server's own, captured by
// `server/tests/test_repair_run_drilldown.py` into
// `integration_test/fixtures/run_repair_wire.json`.

final Map<String, dynamic> _wire =
    jsonDecode(
          File(
            'integration_test/fixtures/run_repair_wire.json',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;

Map<String, dynamic> _dagFixture(String key) =>
    (_wire[key] as Map<String, dynamic>)['dag'] as Map<String, dynamic>;

const _attemptOneScope = 'run-repair-1/flaky__agent_watchdog_recovery';
const _attemptTwoScope = 'run-repair-1/flaky__agent_watchdog_recovery_2';

class _RepairFakeService
    implements PipelineMonitorApiService, MonitorScopedDagSource {
  final List<String> scopedRequests = [];

  final _stateChanges = StreamController<DagNodeStateChange>.broadcast();
  final _outputChunks = StreamController<NodeOutputChunk>.broadcast();
  final _hitlPending = StreamController<HitlPendingItem>.broadcast();
  final _hitlPromptChunks = StreamController<HitlPromptChunk>.broadcast();
  final _runStates = StreamController<RunStatusChange>.broadcast();
  final _draftUpdates = StreamController<HitlDraft>.broadcast();
  final _chatPosted = StreamController<ChatMessagePosted>.broadcast();

  @override
  Future<DagSnapshot> getDag(String runId) async =>
      DagSnapshot.fromJson(_dagFixture('runs_dag_top'));

  @override
  Future<DagSnapshot> getScopedDag(String runId, String variableScope) async {
    scopedRequests.add(variableScope);
    final key = switch (variableScope) {
      _attemptOneScope => 'runs_dag_repair_attempt_1',
      _attemptTwoScope => 'runs_dag_repair_attempt_2',
      _ => null,
    };
    if (key == null) {
      throw PipelineMonitorApiException('scope_not_found');
    }
    return DagSnapshot.fromJson(_dagFixture(key));
  }

  @override
  Future<List<PipelineRun>> listRuns() async => const [
    PipelineRun(
      id: 'run-repair-1',
      runNumber: 1,
      branch: 'main',
      status: 'running',
      startedAt: '2026-04-01T00:00:00Z',
    ),
  ];

  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async =>
      const {};

  @override
  Stream<DagNodeStateChange> get stateChanges => _stateChanges.stream;
  @override
  Stream<NodeOutputChunk> get outputChunks => _outputChunks.stream;
  @override
  Stream<HitlPendingItem> get hitlPending => _hitlPending.stream;
  @override
  Stream<HitlPromptChunk> get hitlPromptChunks => _hitlPromptChunks.stream;
  @override
  Stream<RunStatusChange> get runStateChanges => _runStates.stream;
  @override
  Stream<HitlDraft> get draftUpdates => _draftUpdates.stream;
  @override
  Stream<ChatMessagePosted> get chatMessagePosted => _chatPosted.stream;

  @override
  Future<void> subscribeRun(String runId) async {}
  @override
  Future<void> unsubscribeRun(String runId) async {}
  @override
  Future<void> initialize(String projectId, String pipelineId) async {}
  @override
  void dispose() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<PipelineMonitorController> _openMonitor(
  _RepairFakeService service,
) async {
  final controller = PipelineMonitorController(
    service: service,
    projectId: 'p',
    pipelineId: 'watched-deploy',
  );
  await controller.initialize();
  return controller;
}

List<String> _ids(PipelineMonitorController controller) =>
    controller.dag!.nodes.map((node) => node.id).toList();

DagNode _flaky() => DagSnapshot.fromJson(
  _dagFixture('runs_dag_top'),
).nodes.firstWhere((node) => node.id == 'flaky');

void main() {
  group('wire models', () {
    test(
      'a node carries one repair run per attempt, apart from sub-run scopes',
      () {
        final flaky = _flaky();

        expect(flaky.repairRuns.map((repair) => repair.attempt), [1, 2]);
        expect(flaky.repairRuns.map((repair) => repair.scope), [
          _attemptOneScope,
          _attemptTwoScope,
        ]);
        expect(
          flaky.repairRuns.first.label,
          'Agent Watchdog repair, attempt 1',
        );
        expect(flaky.subRunScopes, isEmpty);
        expect(flaky.canOpenSubPipeline, isFalse);
      },
    );

    test('a node without repair runs parses to an empty list', () {
      final after = DagSnapshot.fromJson(
        _dagFixture('runs_dag_top'),
      ).nodes.firstWhere((node) => node.id == 'after');

      expect(after.repairRuns, isEmpty);
    });

    test(
      'the recovery invocation\'s output is kept apart from the node output',
      () {
        final run =
            (_wire['runs_get_skill_recovery'] as Map<String, dynamic>)['run']
                as Map<String, dynamic>;

        final detail = parseNodeRunDetails(run)['step']!;

        expect(detail.recoveryOutputs.map((entry) => entry.attempt), [1]);
        expect(
          detail.recoveryOutputs.single.output,
          'the recovery invocation\'s final answer',
        );
      },
    );

    test('a node run without recovery outputs parses to an empty list', () {
      expect(
        NodeRunDetail.fromJson(const {'status': 'completed'}).recoveryOutputs,
        isEmpty,
      );
    });
  });

  group('controller opens a repair run (AC-002, AC-003)', () {
    test(
      'each attempt opens the repair pipeline\'s nodes with its label',
      () async {
        final service = _RepairFakeService();
        final controller = await _openMonitor(service);
        expect(_ids(controller), ['after', 'flaky', 'main']);
        expect(controller.repairRunsOf('flaky'), hasLength(2));

        await controller.openRepairRun('flaky', scope: _attemptOneScope);
        expect(_ids(controller), ['begin', 'publish']);
        expect(controller.breadcrumbLabels, [
          'watched-deploy',
          'Agent Watchdog repair, attempt 1',
        ]);

        await controller.navigateToScopeLevel(0);
        await controller.openRepairRun('flaky', scope: _attemptTwoScope);
        expect(
          controller.breadcrumbLabels.last,
          'Agent Watchdog repair, attempt 2',
        );
        expect(service.scopedRequests, [_attemptOneScope, _attemptTwoScope]);
      },
    );

    test('without a scope the latest attempt opens', () async {
      final controller = await _openMonitor(_RepairFakeService());

      await controller.openRepairRun('flaky');

      expect(
        controller.breadcrumbLabels.last,
        'Agent Watchdog repair, attempt 2',
      );
    });

    test(
      'a node with no repair run, or an unknown scope, opens nothing',
      () async {
        final service = _RepairFakeService();
        final controller = await _openMonitor(service);

        await controller.openRepairRun('after');
        await controller.openRepairRun('flaky', scope: 'run-repair-1/other');

        expect(controller.isInSubPipeline, isFalse);
        expect(service.scopedRequests, isEmpty);
      },
    );
  });

  group('widgets', () {
    Future<PipelineMonitorController> pumpScopeBar(WidgetTester tester) async {
      final controller = (await tester.runAsync(
        () => _openMonitor(_RepairFakeService()),
      ))!;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          home: Scaffold(body: MonitorScopeBar(controller: controller)),
        ),
      );
      return controller;
    }

    testWidgets(
      'the scope bar offers the repair run for the failed node only',
      (tester) async {
        final controller = await pumpScopeBar(tester);
        expect(find.byKey(MonitorScopeBar.openRepairButtonKey), findsNothing);

        controller.selectNode('after');
        await tester.pump();
        expect(find.byKey(MonitorScopeBar.openRepairButtonKey), findsNothing);

        controller.selectNode('flaky');
        await tester.pump();
        expect(find.byKey(MonitorScopeBar.openRepairButtonKey), findsOneWidget);
        expect(find.byKey(MonitorScopeBar.openButtonKey), findsNothing);
      },
    );

    testWidgets(
      'the attempt picker opens the chosen repair run and labels it',
      (tester) async {
        final controller = await pumpScopeBar(tester);
        controller.selectNode('flaky');
        await tester.pump();

        await tester.tap(find.byKey(MonitorScopeBar.openRepairButtonKey));
        await tester.pumpAndSettle();
        expect(find.byKey(MonitorScopeBar.repairItemKey(0)), findsOneWidget);
        expect(find.byKey(MonitorScopeBar.repairItemKey(1)), findsOneWidget);

        await tester.runAsync(() async {
          await tester.tap(find.byKey(MonitorScopeBar.repairItemKey(1)));
          await Future<void>.delayed(Duration.zero);
        });
        await tester.pumpAndSettle();

        expect(_ids(controller), ['begin', 'publish']);
        expect(find.text('Agent Watchdog repair, attempt 2'), findsOneWidget);
      },
    );

    testWidgets('the failed node card carries the repair-run marker', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          home: Scaffold(
            body: Column(
              children: [
                SizedBox(width: 300, child: DagNodeWidget(node: _flaky())),
              ],
            ),
          ),
        ),
      );

      expect(
        find.byKey(DagNodeWidget.repairRunBadgeKey('flaky')),
        findsOneWidget,
      );
    });

    testWidgets('the detail panel lists the repair runs and opens one', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final opened = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          home: Scaffold(
            body: InspectorOverviewTab(
              node: _flaky(),
              detail: null,
              selectedRun: null,
              onOpenRepairRun: opened.add,
            ),
          ),
        ),
      );

      expect(
        find.byKey(InspectorOverviewTab.repairRunsSectionKey),
        findsOneWidget,
      );
      await tester.tap(find.byKey(InspectorOverviewTab.repairRunOpenKey(2)));
      expect(opened, [_attemptTwoScope]);
      expect(find.text('Agent Watchdog repair, attempt 1'), findsOneWidget);
    });

    testWidgets(
      'the recovery output shows apart from the usage rows, beside them',
      (tester) async {
        tester.view.physicalSize = const Size(900, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final run =
            (_wire['runs_get_skill_recovery'] as Map<String, dynamic>)['run']
                as Map<String, dynamic>;
        final detail = NodeRunDetail.fromJson({
          ...(run['node_runs'] as List).last as Map<String, dynamic>,
          'invocation_count': 1,
          'invocations': [
            {
              'attempt_number': 1,
              'invocation_kind': 'watchdog_recovery',
              'outcome_status': 'success',
              'usage_reported': false,
              'served_model': null,
              'created_at': '2026-04-01T00:00:00Z',
            },
          ],
        });
        final node = DagNode(
          id: 'step',
          label: 'step',
          kind: DagNodeKind.script,
          state: DagNodeState.completed,
          invocations: detail.invocations,
          invocationCount: detail.invocationCount,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light),
            home: Scaffold(
              body: InspectorOverviewTab(
                node: node,
                detail: detail,
                selectedRun: null,
              ),
            ),
          ),
        );

        expect(
          find.byKey(InspectorOverviewTab.invocationsSectionKey),
          findsOneWidget,
        );
        expect(find.textContaining('watchdog_recovery'), findsOneWidget);
        expect(
          find.byKey(InspectorOverviewTab.recoveryOutputsSectionKey),
          findsOneWidget,
        );
        expect(
          find.byKey(InspectorOverviewTab.recoveryOutputKey(1)),
          findsOneWidget,
        );
        expect(
          find.text(
            'Recovery attempt 1: the recovery invocation\'s final answer',
          ),
          findsOneWidget,
        );
      },
    );
  });
}
