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

// REQ-UI-131: which groups of a run are open, and the view the monitor draws
// from them.

import 'dart:async';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _node(String id, String state, [String? group]) => {
  'id': id,
  'type': id == 'call' ? 'pipeline' : 'script',
  'run_state': state,
  'group': group,
  'sub_run_scopes': id == 'call' ? ['run-1/call'] : <String>[],
};

const _nestedGroups = {
  'delivery': {'parent': null},
  'checks': {'parent': 'delivery'},
  'setup': {'parent': null},
};

// "review" waits two groups deep; "setup" and everything in it is done.
Map<String, dynamic> _waitingRun(String runId) => {
  'run_id': runId,
  'nodes': [
    _node('install', 'completed', 'setup'),
    _node('optional', 'skipped'),
    _node('call', 'completed', 'setup'),
    _node('review', 'hitl_needed', 'checks'),
  ],
  'edges': <Map<String, dynamic>>[],
  'groups': _nestedGroups,
};

// The same graph with nothing active, so every group starts closed.
Map<String, dynamic> _finishedRun(String runId) => {
  ..._waitingRun(runId),
  'nodes': [
    _node('install', 'completed', 'setup'),
    _node('optional', 'skipped'),
    _node('call', 'completed', 'setup'),
    _node('review', 'completed', 'checks'),
  ],
};

// The callee has a group of the same name as its caller.
const _subRunDag = {
  'run_id': 'run-1',
  'nodes': [
    {
      'id': 'inner',
      'type': 'script',
      'run_state': 'completed',
      'group': 'delivery',
    },
  ],
  'edges': <Map<String, dynamic>>[],
  'groups': {
    'delivery': {'parent': null},
  },
};

PipelineRun _run(String id, int number) => PipelineRun(
  id: id,
  runNumber: number,
  branch: 'main',
  status: 'running',
  startedAt: '2026-12-24T10:00:00Z',
);

class _GroupedRunService
    with MonitorScopedDagSource
    implements PipelineMonitorApiService {
  _GroupedRunService(this.dagByRun);

  final Map<String, Map<String, dynamic>> dagByRun;
  final _stateChanges = StreamController<DagNodeStateChange>.broadcast();
  final _outputChunks = StreamController<NodeOutputChunk>.broadcast();

  Future<void> emitState(String nodeId, String state) async {
    _stateChanges.add(
      DagNodeStateChange.fromJson({
        'run_id': 'run-1',
        'node_run_id': 'nr-$nodeId',
        'short_id': nodeId,
        'state': state,
        'variable_scope': 'run-1',
      }),
    );
    await pumpEventQueue();
  }

  Future<void> emitOutput(String nodeId) async {
    _outputChunks.add(
      NodeOutputChunk(
        runId: 'run-1',
        nodeId: nodeId,
        content: 'line',
        variableScope: 'run-1',
      ),
    );
    await pumpEventQueue();
  }

  @override
  Future<DagSnapshot> getDag(String runId) async =>
      DagSnapshot.fromJson(dagByRun[runId]!);

  @override
  Future<DagSnapshot> getScopedDag(String runId, String variableScope) async =>
      DagSnapshot.fromJson(_subRunDag);

  @override
  Future<List<PipelineRun>> listRuns() async => [
    for (final (index, id) in dagByRun.keys.indexed) _run(id, index + 1),
  ];

  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async =>
      const {};

  @override
  Stream<DagNodeStateChange> get stateChanges => _stateChanges.stream;
  @override
  Stream<NodeOutputChunk> get outputChunks => _outputChunks.stream;
  @override
  Stream<HitlPendingItem> get hitlPending => const Stream.empty();
  @override
  Stream<HitlPromptChunk> get hitlPromptChunks => const Stream.empty();
  @override
  Stream<RunStatusChange> get runStateChanges => const Stream.empty();
  @override
  Stream<HitlDraft> get draftUpdates => const Stream.empty();
  @override
  Stream<ChatMessagePosted> get chatMessagePosted => const Stream.empty();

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

Future<(PipelineMonitorController, _GroupedRunService)> _open(
  Map<String, Map<String, dynamic>> dagByRun, {
  String? initialNodeId,
}) async {
  final service = _GroupedRunService(dagByRun);
  final controller = PipelineMonitorController(
    service: service,
    projectId: 'p',
    pipelineId: 'grouped',
    initialNodeId: initialNodeId,
  );
  addTearDown(controller.dispose);
  await controller.initialize();
  return (controller, service);
}

DagView _viewOf(PipelineMonitorController controller) =>
    controller.dagViewWith(showSkipped: false)!;

DagViewItem? _itemOf(PipelineMonitorController controller, String nodeId) =>
    _viewOf(controller).itemByNodeId[nodeId];

void main() {
  group('the open groups', () {
    test('start as the ones that hold activity, at any depth', () async {
      final (controller, _) = await _open({'run-1': _waitingRun('run-1')});

      expect(controller.openGroups, {'delivery', 'checks'});
      expect(_itemOf(controller, 'review'), isA<DagViewNode>());
      expect(_itemOf(controller, 'install'), isA<DagViewGroup>());
    });

    test('do not change on a live transition', () async {
      final (controller, service) = await _open({
        'run-1': _waitingRun('run-1'),
      });

      await service.emitState('install', 'failed');
      await service.emitState('review', 'completed');

      expect(controller.openGroups, {'delivery', 'checks'});
      final setup = _itemOf(controller, 'install')! as DagViewGroup;
      expect(setup.isOpen, isFalse);
      expect(setup.status, DagNodeState.failed);
    });

    test('toggle one by one and notify', () async {
      final (controller, _) = await _open({'run-1': _waitingRun('run-1')});
      var notifications = 0;
      controller.addListener(() => notifications++);

      controller.toggleGroup('setup');
      expect(controller.openGroups, {'delivery', 'checks', 'setup'});
      expect(_itemOf(controller, 'install'), isA<DagViewNode>());

      controller.toggleGroup('delivery');
      expect(controller.openGroups, {'checks', 'setup'});
      expect(_itemOf(controller, 'review')!.id, DagViewGroup.idOf('delivery'));
      expect(notifications, 2);
    });

    test('are kept per run', () async {
      final (controller, _) = await _open({
        'run-1': _waitingRun('run-1'),
        'run-2': _finishedRun('run-2'),
      });
      final [first, second] = controller.runs;
      controller.toggleGroup('checks');

      await controller.selectRun(second);
      expect(controller.openGroups, isEmpty);
      controller.toggleGroup('setup');

      await controller.selectRun(first);
      expect(controller.openGroups, {'delivery'});
      await controller.selectRun(second);
      expect(controller.openGroups, {'setup'});
    });

    test('are kept per scope', () async {
      final (controller, _) = await _open({'run-1': _waitingRun('run-1')});
      controller.toggleGroup('checks');

      await controller.openSubPipeline('call');
      expect(controller.isInSubPipeline, isTrue);
      expect(controller.openGroups, isEmpty);
      controller.toggleGroup('delivery');

      await controller.navigateToScopeLevel(0);
      expect(controller.openGroups, {'delivery'});
      controller.toggleGroup('delivery');

      await controller.openSubPipeline('call');
      expect(controller.openGroups, {'delivery'});
      expect(_itemOf(controller, 'inner'), isA<DagViewNode>());
    });
  });

  group('the view', () {
    test('is null without a run', () async {
      final (controller, _) = await _open({});

      expect(controller.dagViewWith(showSkipped: false), isNull);
    });

    test('is the same object until something it shows changes', () async {
      final (controller, service) = await _open({
        'run-1': _waitingRun('run-1'),
      });
      controller.selectNode('review');
      final view = _viewOf(controller);

      await service.emitOutput('review');
      expect(controller.liveOutputFor('review'), 'line');
      expect(_viewOf(controller), same(view));

      await service.emitState('review', 'running');
      final afterTransition = _viewOf(controller);
      expect(afterTransition, isNot(same(view)));

      controller.toggleGroup('setup');
      final afterToggle = _viewOf(controller);
      expect(afterToggle, isNot(same(afterTransition)));

      final withSkipped = controller.dagViewWith(showSkipped: true)!;
      expect(withSkipped.itemByNodeId['optional'], isA<DagViewNode>());
      expect(controller.dagViewWith(showSkipped: true), same(withSkipped));
      expect(_itemOf(controller, 'optional'), isA<DagViewSkippedMarker>());
    });
  });

  group('selecting a node', () {
    test('opens every group that holds it, also when selected again', () async {
      final (controller, _) = await _open({'run-1': _finishedRun('run-1')});
      expect(controller.openGroups, isEmpty);

      controller.selectNode('review');
      expect(controller.openGroups, {'delivery', 'checks'});

      controller.toggleGroup('delivery');
      var notifications = 0;
      controller.addListener(() => notifications++);
      controller.selectNode('review');
      expect(controller.openGroups, {'delivery', 'checks'});
      expect(notifications, 1);

      controller.selectNode('review');
      expect(notifications, 1);
    });

    test('for its answer opens every group that holds it', () async {
      final (controller, _) = await _open({'run-1': _waitingRun('run-1')});
      controller.selectNode('review');
      controller.toggleGroup('checks');
      controller.toggleGroup('delivery');

      controller.requestAnswer('review');

      expect(controller.openGroups, {'delivery', 'checks'});
      expect(controller.answerRequest?.nodeId, 'review');
      expect(_itemOf(controller, 'review'), isA<DagViewNode>());
    });

    test('that stays selected in another run opens its groups there', () async {
      final (controller, _) = await _open({
        'run-1': _waitingRun('run-1'),
        'run-2': _finishedRun('run-2'),
      });
      controller.selectNode('review');

      await controller.selectRun(controller.runs.last);

      expect(controller.selectedNodeId, 'review');
      expect(controller.openGroups, {'delivery', 'checks'});
    });

    test('at the start of the monitor opens its groups', () async {
      final (controller, _) = await _open({
        'run-1': _finishedRun('run-1'),
      }, initialNodeId: 'review');

      expect(controller.openGroups, {'delivery', 'checks'});
      expect(_itemOf(controller, 'review'), isA<DagViewNode>());
    });

    test('that is folded at the start leaves it in its marker', () async {
      final dag = _finishedRun('run-1');
      (dag['nodes'] as List).add(_node('extra', 'skipped', 'checks'));
      final (controller, _) = await _open({
        'run-1': dag,
      }, initialNodeId: 'extra');

      expect(controller.selectedNodeId, 'extra');
      expect(controller.openGroups, {'delivery', 'checks'});
      expect(_itemOf(controller, 'extra'), isA<DagViewSkippedMarker>());
    });
  });

  test('the show-skipped setting is off at first and notifies', () {
    final flags = FeatureFlags();
    addTearDown(flags.dispose);
    var notifications = 0;
    flags.addListener(() => notifications++);
    expect(flags.showSkippedNodes, isFalse);

    flags.showSkippedNodes = true;
    flags.showSkippedNodes = true;

    expect(flags.showSkippedNodes, isTrue);
    expect(notifications, 1);
  });
}
