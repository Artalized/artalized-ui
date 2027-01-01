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

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/screens/monitor/monitor_scope_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// REQ-UI-113 (task-03): scope-aware monitor -- Open sub-pipeline, branch
// picker, breadcrumb back-navigation, exact-scope event filtering and the
// urgency badge, driven against a fake service that serves scoped DAGs.

Map<String, dynamic> _node(
  String id,
  String kind, {
  String state = 'running',
  List<String> scopes = const [],
  String? urgency,
}) =>
    {
      'id': id,
      'type': kind,
      'name': id,
      'run_state': state,
      'sub_run_scopes': scopes,
      'variable_scope': scopes.length == 1 ? scopes.first : null,
      'sub_run_urgency': ?urgency,
    };

Map<String, dynamic> _dag(String runId, List<Map<String, dynamic>> nodes) =>
    {'run_id': runId, 'nodes': nodes, 'edges': <Map<String, dynamic>>[]};

final Map<String, Map<String, dynamic>> _dagsByScope = {
  'run-1': _dag('run-1', [
    _node('lifecycle', 'pipeline',
        scopes: ['run-1/lc'], urgency: 'waiting_for_input'),
    _node('fan', 'pipeline', scopes: ['run-1/f1', 'run-1/f2']),
    _node('later', 'pipeline', state: 'idle'),
  ]),
  'run-1/lc': _dag('run-1/lc', [
    _node('implement', 'pipeline', scopes: ['run-1/lc/impl']),
    _node('build', 'script'),
  ]),
  'run-1/lc/impl': _dag('run-1/lc/impl', [
    _node('review-scope', 'pipeline', scopes: ['run-1/lc/impl/rs']),
    _node('build', 'script', state: 'completed'),
  ]),
  'run-1/lc/impl/rs': _dag('run-1/lc/impl/rs', [
    _node('check', 'script'),
  ]),
  'run-1/f1': _dag('run-1/f1', [_node('branch-a', 'script')]),
  'run-1/f2': _dag('run-1/f2', [_node('branch-b', 'script')]),
};

class _ScopedFakeService
    implements
        PipelineMonitorApiService,
        MonitorScopedDagSource,
        MonitorScopedThreadSource {
  final List<String> scopedRequests = [];
  final List<String> scopedHistoryRequests = [];
  int unscopedHistoryRequests = 0;

  @override
  Future<NodeThreadHistory> fetchThreadHistory(String runId, String nodeId) async {
    unscopedHistoryRequests++;
    return const NodeThreadHistory(nodeRunId: null, turns: []);
  }

  @override
  Future<NodeThreadHistory> fetchScopedThreadHistory(
    String runId,
    String nodeId,
    String variableScope,
  ) async {
    scopedHistoryRequests.add('$variableScope|$nodeId');
    return const NodeThreadHistory(nodeRunId: null, turns: []);
  }
  final _stateChanges = StreamController<DagNodeStateChange>.broadcast();
  final _outputChunks = StreamController<NodeOutputChunk>.broadcast();
  final _hitlPending = StreamController<HitlPendingItem>.broadcast();
  final _hitlPromptChunks = StreamController<HitlPromptChunk>.broadcast();
  final _runStates = StreamController<RunStatusChange>.broadcast();
  final _draftUpdates = StreamController<HitlDraft>.broadcast();
  final _chatPosted = StreamController<ChatMessagePosted>.broadcast();

  void emitState(String nodeId, String state, String scope) =>
      _stateChanges.add(DagNodeStateChange.fromJson({
        'run_id': 'run-1',
        'short_id': nodeId,
        'state': state,
        'variable_scope': scope,
      }));

  void emitChunk(String nodeId, String content, String scope) =>
      _outputChunks.add(NodeOutputChunk.fromJson({
        'run_id': 'run-1',
        'node_id': nodeId,
        'node_run_id': 'nr-$nodeId',
        'seq': 0,
        'content': content,
        'variable_scope': scope,
      }));

  void emitPending(String nodeId, String scope) =>
      _hitlPending.add(HitlPendingItem(
        runId: 'run-1',
        nodeId: nodeId,
        nodeRunId: 'nr-$nodeId',
        nodeLabel: nodeId,
        timestamp: '2026-10-27T10:00:00Z',
        variableScope: scope,
      ));

  @override
  Future<DagSnapshot> getDag(String runId) async =>
      DagSnapshot.fromJson(_dagsByScope['run-1']!);

  @override
  Future<DagSnapshot> getScopedDag(String runId, String variableScope) async {
    scopedRequests.add(variableScope);
    final dag = _dagsByScope[variableScope];
    if (dag == null) {
      throw PipelineMonitorApiException('scope_not_found');
    }
    return DagSnapshot.fromJson(dag);
  }

  @override
  Future<List<PipelineRun>> listRuns() async => const [
        PipelineRun(
          id: 'run-1',
          runNumber: 1,
          branch: 'main',
          status: 'running',
          startedAt: '2026-10-27T10:00:00Z',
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

Future<PipelineMonitorController> _openMonitor(_ScopedFakeService service) async {
  final controller = PipelineMonitorController(
    service: service,
    projectId: 'p',
    pipelineId: 'lifecycle-root',
  );
  await controller.initialize();
  return controller;
}

Future<void> _drainEvents() => Future<void>.delayed(Duration.zero);

List<String> _ids(PipelineMonitorController controller) =>
    controller.dag!.nodes.map((node) => node.id).toList();

void main() {
  group('controller drill-down (3 levels)', () {
    test('opens each level and shows only that sub-run\'s nodes', () async {
      final service = _ScopedFakeService();
      final controller = await _openMonitor(service);
      expect(_ids(controller), ['lifecycle', 'fan', 'later']);

      await controller.openSubPipeline('lifecycle');
      expect(_ids(controller), ['implement', 'build']);
      await controller.openSubPipeline('implement');
      expect(_ids(controller), ['review-scope', 'build']);
      await controller.openSubPipeline('review-scope');
      expect(_ids(controller), ['check']);

      expect(service.scopedRequests,
          ['run-1/lc', 'run-1/lc/impl', 'run-1/lc/impl/rs']);
      expect(controller.breadcrumbLabels,
          ['lifecycle-root', 'lifecycle', 'implement', 'review-scope']);
    });

    test('state, output and pending events apply only to the exact scope',
        () async {
      final service = _ScopedFakeService();
      final controller = await _openMonitor(service);
      await controller.openSubPipeline('lifecycle');
      await controller.openSubPipeline('implement');
      // `build` exists at level 2 (run-1/lc) and level 3 (run-1/lc/impl).
      expect(controller.dag!.stateOf('build'), DagNodeState.completed);

      service.emitState('build', 'failed', 'run-1/lc');
      service.emitState('build', 'failed', 'run-1');
      service.emitState('build', 'failed', 'run-1/lc/impl/rs');
      await _drainEvents();
      expect(controller.dag!.stateOf('build'), DagNodeState.completed);

      service.emitState('build', 'failed', 'run-1/lc/impl');
      await _drainEvents();
      expect(controller.dag!.stateOf('build'), DagNodeState.failed);

      service.emitChunk('build', 'sibling', 'run-1/lc');
      service.emitChunk('build', 'mine', 'run-1/lc/impl');
      await _drainEvents();
      expect(controller.liveOutputFor('build'), 'mine');

      service.emitPending('build', 'run-1/lc');
      await _drainEvents();
      expect(controller.hitlPendingItems, isEmpty);
      service.emitPending('build', 'run-1/lc/impl');
      await _drainEvents();
      expect(controller.hitlPendingItems.keys, ['build']);
    });

    test('inspector selection resets when the canvas changes level', () async {
      final controller = await _openMonitor(_ScopedFakeService());
      controller.selectNode('lifecycle');
      await controller.openSubPipeline('lifecycle');
      expect(controller.selectedNodeId, isNull);
    });
  });

  group('open sub-pipeline guards and branch picker', () {
    test('a node that has not started cannot be opened', () async {
      final service = _ScopedFakeService();
      final controller = await _openMonitor(service);
      expect(controller.subRunScopesOf('later'), isEmpty);
      await controller.openSubPipeline('later');
      expect(controller.isInSubPipeline, isFalse);
      expect(service.scopedRequests, isEmpty);
    });

    test('a fan-out node needs a branch; the picked branch opens', () async {
      final service = _ScopedFakeService();
      final controller = await _openMonitor(service);
      expect(controller.subRunScopesOf('fan'), ['run-1/f1', 'run-1/f2']);

      await controller.openSubPipeline('fan');
      expect(controller.isInSubPipeline, isFalse);

      await controller.openSubPipeline('fan', scope: 'run-1/f2');
      expect(_ids(controller), ['branch-b']);
      expect(controller.breadcrumbLabels.last, 'fan #2');
    });

    test('an unknown scope keeps the current level and reports the error',
        () async {
      final service = _ScopedFakeService();
      final controller = await _openMonitor(service);
      _dagsByScope.remove('run-1/f1');
      addTearDown(() => _dagsByScope['run-1/f1'] =
          _dag('run-1/f1', [_node('branch-a', 'script')]));

      await controller.openSubPipeline('fan', scope: 'run-1/f1');
      expect(controller.isInSubPipeline, isFalse);
      expect(controller.scopeError, contains('scope_not_found'));
      expect(_ids(controller), ['lifecycle', 'fan', 'later']);
    });
  });

  group('breadcrumb back-navigation', () {
    test('each level returns the canvas to that level', () async {
      final controller = await _openMonitor(_ScopedFakeService());
      await controller.openSubPipeline('lifecycle');
      await controller.openSubPipeline('implement');
      await controller.openSubPipeline('review-scope');

      await controller.navigateToScopeLevel(2);
      expect(_ids(controller), ['review-scope', 'build']);
      await controller.navigateToScopeLevel(1);
      expect(_ids(controller), ['implement', 'build']);
      await controller.navigateToScopeLevel(0);
      expect(_ids(controller), ['lifecycle', 'fan', 'later']);
      expect(controller.isInSubPipeline, isFalse);
    });

    test('after returning to the top, the parent canvas only takes its own '
        'scope', () async {
      final service = _ScopedFakeService();
      final controller = await _openMonitor(service);
      await controller.openSubPipeline('lifecycle');
      await controller.navigateToScopeLevel(0);

      service.emitState('lifecycle', 'completed', 'run-1/lc');
      await _drainEvents();
      expect(controller.dag!.stateOf('lifecycle'), DagNodeState.running);
      service.emitState('lifecycle', 'completed', 'run-1');
      await _drainEvents();
      expect(controller.dag!.stateOf('lifecycle'), DagNodeState.completed);
    });
  });

  group('MonitorScopeBar and urgency badge widgets', () {
    Future<PipelineMonitorController> pump(WidgetTester tester) async {
      final controller = (await tester.runAsync(
        () => _openMonitor(_ScopedFakeService()),
      ))!;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          home: Scaffold(body: MonitorScopeBar(controller: controller)),
        ),
      );
      return controller;
    }

    testWidgets('Open sub-pipeline shows for a started pipeline node only',
        (tester) async {
      final controller = await pump(tester);
      expect(find.byKey(MonitorScopeBar.openButtonKey), findsNothing);

      controller.selectNode('later');
      await tester.pump();
      expect(find.byKey(MonitorScopeBar.openButtonKey), findsNothing);

      controller.selectNode('lifecycle');
      await tester.pump();
      expect(find.byKey(MonitorScopeBar.openButtonKey), findsOneWidget);
    });

    testWidgets('a fan-out node offers a branch picker, one entry per branch',
        (tester) async {
      final controller = await pump(tester);
      controller.selectNode('fan');
      await tester.pump();

      await tester.tap(find.byKey(MonitorScopeBar.openButtonKey));
      await tester.pumpAndSettle();
      expect(find.byKey(MonitorScopeBar.branchItemKey(0)), findsOneWidget);
      expect(find.byKey(MonitorScopeBar.branchItemKey(1)), findsOneWidget);
      expect(find.byKey(MonitorScopeBar.branchItemKey(2)), findsNothing);

      await tester.runAsync(() async {
        await tester.tap(find.byKey(MonitorScopeBar.branchItemKey(1)));
        await _drainEvents();
      });
      await tester.pumpAndSettle();
      expect(controller.breadcrumbLabels.last, 'fan #2');
    });

    testWidgets('breadcrumb segments navigate back level by level',
        (tester) async {
      final controller = await pump(tester);
      await tester.runAsync(() async {
        await controller.openSubPipeline('lifecycle');
        await controller.openSubPipeline('implement');
      });
      await tester.pump();
      for (var depth = 0; depth < 3; depth++) {
        expect(find.byKey(MonitorScopeBar.breadcrumbSegmentKey(depth)),
            findsOneWidget);
      }

      await tester.runAsync(() async {
        await tester.tap(find.byKey(MonitorScopeBar.breadcrumbSegmentKey(1)));
        await _drainEvents();
      });
      await tester.pump();
      expect(_ids(controller), ['implement', 'build']);

      await tester.runAsync(() async {
        await tester.tap(find.byKey(MonitorScopeBar.breadcrumbSegmentKey(0)));
        await _drainEvents();
      });
      await tester.pump();
      expect(_ids(controller), ['lifecycle', 'fan', 'later']);
    });

    testWidgets('a waiting descendant badges the top-level pipeline node',
        (tester) async {
      final snapshot = DagSnapshot.fromJson(_dagsByScope['run-1']!);
      final lifecycle = snapshot.nodes.firstWhere((n) => n.id == 'lifecycle');
      final fan = snapshot.nodes.firstWhere((n) => n.id == 'fan');
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          home: Scaffold(
            body: Column(children: [
              SizedBox(width: 300, child: DagNodeWidget(node: lifecycle)),
              SizedBox(width: 300, child: DagNodeWidget(node: fan)),
            ]),
          ),
        ),
      );
      expect(find.byKey(DagNodeWidget.urgencyBadgeKey('lifecycle')),
          findsOneWidget);
      expect(find.byTooltip('Sub-pipeline: Waiting for you'), findsOneWidget);
      expect(find.byKey(DagNodeWidget.urgencyBadgeKey('fan')), findsNothing);
      expect(lifecycle.subRunUrgency, 'waiting_for_input');
    });
  });
  group('thread panel follows the selected scope (AC-002)', () {
    test('a scoped thread resolves history by scope and takes only that '
        'scope\'s output', () async {
      final service = _ScopedFakeService();
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'build',
        manageSubscription: false,
        variableScope: 'run-1/lc/impl',
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      expect(service.scopedHistoryRequests, ['run-1/lc/impl|build']);
      expect(service.unscopedHistoryRequests, 0);

      service.emitChunk('build', 'parent', 'run-1');
      service.emitChunk('build', 'sibling', 'run-1/lc');
      service.emitChunk('build', 'mine', 'run-1/lc/impl');
      await _drainEvents();
      final text = controller.segments
          .whereType<OutputSegment>()
          .map((segment) => segment.text)
          .join();
      expect(text, 'mine');
    });

    test('a top-level thread keeps the unscoped history request', () async {
      final service = _ScopedFakeService();
      final controller = NodeThreadController(
        service: service,
        runId: 'run-1',
        nodeId: 'build',
        manageSubscription: false,
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      expect(service.unscopedHistoryRequests, 1);
      expect(service.scopedHistoryRequests, isEmpty);
    });
  });

  group('urgency badge refreshes on descendant events (AC-003)', () {
    String? urgencyOf(PipelineMonitorController controller, String id) =>
        controller.dag!.nodes.firstWhere((n) => n.id == id).subRunUrgency;

    test('a deeper scope\'s event re-reads the level and rolls the badge up',
        () async {
      final service = _ScopedFakeService();
      final controller = await _openMonitor(service);
      expect(urgencyOf(controller, 'lifecycle'), 'waiting_for_input');
      final original = _dagsByScope['run-1']!;
      addTearDown(() => _dagsByScope['run-1'] = original);

      // The subtree turned failed server-side; an event arrives for run-1/lc.
      _dagsByScope['run-1'] = _dag('run-1', [
        _node('lifecycle', 'pipeline',
            scopes: ['run-1/lc'], urgency: 'failed'),
        _node('fan', 'pipeline', scopes: ['run-1/f1', 'run-1/f2']),
        _node('later', 'pipeline', state: 'idle'),
      ]);
      service.emitState('build', 'failed', 'run-1/lc/impl');
      await _drainEvents();
      await _drainEvents();
      expect(urgencyOf(controller, 'lifecycle'), 'failed');
      // Live states of the level are untouched by the refresh.
      expect(controller.dag!.stateOf('later'), DagNodeState.idle);

      // Subtree settled: the badge clears.
      _dagsByScope['run-1'] = _dag('run-1', [
        _node('lifecycle', 'pipeline', scopes: ['run-1/lc']),
        _node('fan', 'pipeline', scopes: ['run-1/f1', 'run-1/f2']),
        _node('later', 'pipeline', state: 'idle'),
      ]);
      service.emitPending('review', 'run-1/lc/impl/rs');
      await _drainEvents();
      await _drainEvents();
      expect(urgencyOf(controller, 'lifecycle'), isNull);
    });

    test('events for the shown scope or unrelated scopes do not refetch',
        () async {
      final service = _ScopedFakeService();
      final controller = await _openMonitor(service);
      await controller.openSubPipeline('lifecycle');
      service.scopedRequests.clear();

      service.emitState('build', 'failed', 'run-1/lc');
      service.emitState('build', 'failed', 'run-1/f1');
      service.emitState('build', 'failed', 'run-1');
      await _drainEvents();
      await _drainEvents();
      expect(service.scopedRequests, isEmpty);

      service.emitState('build', 'failed', 'run-1/lc/impl');
      await _drainEvents();
      await _drainEvents();
      expect(service.scopedRequests, ['run-1/lc']);
    });
  });
}
