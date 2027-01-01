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

// REQ-UI-131: a snapshot carries each node's group and the parent of each
// group, and no rebuild of the snapshot drops them.

import 'dart:async';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const _groups = {'build': null, 'unit tests': 'build'};
const _groupByNode = {
  'compile': 'build',
  'test': 'unit tests',
  'call': 'build',
  'announce': null,
};

Map<String, dynamic> _node(
  String id, {
  String type = 'script',
  String state = 'idle',
  String? urgency,
}) => {
  'id': id,
  'type': type,
  'run_state': state,
  'group': _groupByNode[id],
  'sub_run_scopes': type == 'pipeline' ? ['run-1/call'] : <String>[],
  'sub_run_urgency': urgency,
};

Map<String, dynamic> _dag({String? urgency}) => {
  'run_id': 'run-1',
  'nodes': [
    _node('compile', state: 'running'),
    _node('test'),
    _node('call', type: 'pipeline', state: 'running', urgency: urgency),
    _node('announce'),
  ],
  'edges': <Map<String, dynamic>>[],
  'groups': {
    'build': {'parent': null},
    'unit tests': {'parent': 'build'},
  },
};

DagSnapshot _parse({Object? group, Object? groups, bool omit = false}) =>
    DagSnapshot.fromJson({
      'run_id': 'run-1',
      'nodes': [
        {'id': 'compile', 'type': 'script', if (!omit) 'group': group},
      ],
      'edges': <Map<String, dynamic>>[],
      if (!omit) 'groups': groups,
    });

void _expectGroupsKept(DagSnapshot snapshot) {
  expect({
    for (final node in snapshot.nodes) node.id: node.group,
  }, _groupByNode);
  expect(snapshot.groups, _groups);
}

class _GroupedRunService
    with
        MonitorNodeRunDetailSource,
        MonitorRunAuditSource,
        MonitorDeepAuditSource
    implements PipelineMonitorApiService {
  _GroupedRunService({this.runStatus = 'running'});

  final String runStatus;
  String? urgency;
  final _stateChanges = StreamController<DagNodeStateChange>.broadcast();

  void emitState(String nodeId, String state, {String? scope, String? item}) =>
      _stateChanges.add(
        DagNodeStateChange.fromJson({
          'run_id': 'run-1',
          'node_run_id': 'nr-$nodeId',
          'short_id': nodeId,
          'state': state,
          'variable_scope': scope ?? 'run-1',
          'item_key': item,
        }),
      );

  @override
  Future<DagSnapshot> getDag(String runId) async =>
      DagSnapshot.fromJson(_dag(urgency: urgency));

  @override
  Future<List<PipelineRun>> listRuns() async => [
    PipelineRun(
      id: 'run-1',
      runNumber: 1,
      branch: 'main',
      status: runStatus,
      startedAt: '2026-12-24T10:00:00Z',
    ),
  ];

  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async =>
      const {};

  @override
  Future<Map<String, NodeRunDetail>> getNodeRunDetails(String runId) async =>
      const {
        'compile': NodeRunDetail(status: 'running', servedModel: 'served'),
      };

  @override
  Future<RunAuditSnapshot> getRunAudit(String runId) async =>
      RunAuditSnapshot.fromRunPayload({
        'id': 'run-1',
        'node_runs': [
          {'short_id': 'compile', 'node_identity': 'grouped/compile'},
        ],
      });

  @override
  Future<DeepAuditList?> listDeepAudits() async => DeepAuditList.fromJson({
    'standing_verdicts': [
      {
        'node_identity': 'grouped/compile',
        'verdicts': [
          {'scope': 'intent', 'verdict': 'pass'},
        ],
      },
    ],
  });

  @override
  Stream<DagNodeStateChange> get stateChanges => _stateChanges.stream;
  @override
  Stream<NodeOutputChunk> get outputChunks => const Stream.empty();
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

Future<PipelineMonitorController> _open(_GroupedRunService service) async {
  final controller = PipelineMonitorController(
    service: service,
    projectId: 'p',
    pipelineId: 'grouped',
  );
  addTearDown(controller.dispose);
  await controller.initialize();
  return controller;
}

DagNode _nodeOf(PipelineMonitorController controller, String id) =>
    controller.dag!.nodes.firstWhere((node) => node.id == id);

void main() {
  group('parsing', () {
    test('reads each node group and each group parent', () {
      _expectGroupsKept(DagSnapshot.fromJson(_dag()));
    });

    test('trims names', () {
      final snapshot = _parse(
        group: ' build ',
        groups: {
          ' build ': {'parent': ' stage '},
        },
      );
      expect(snapshot.nodes.single.group, 'build');
      expect(snapshot.groups, {'build': 'stage'});
    });

    test('a reply without the fields, or with empty ones, has no groups', () {
      for (final snapshot in [
        _parse(omit: true),
        _parse(),
        _parse(groups: <String, dynamic>{}),
      ]) {
        expect(snapshot.nodes.single.group, isNull);
        expect(snapshot.groups, isEmpty);
      }
    });

    test('a blank or malformed value means no group', () {
      for (final value in [
        '',
        '  ',
        7,
        true,
        <String>['build'],
      ]) {
        expect(_parse(group: value).nodes.single.group, isNull);
        expect(_parse(groups: value).groups, isEmpty);
        expect(
          _parse(
            groups: {
              'build': {'parent': value},
            },
          ).groups,
          {'build': null},
        );
      }
      expect(
        _parse(
          groups: {
            ' ': {'parent': 'build'},
            'build': 'stage',
          },
        ).groups,
        isEmpty,
      );
    });
  });

  test('a batch wait reads as running', () {
    expect(DagNodeState.fromJson('waiting_for_batch'), DagNodeState.running);
  });

  group('a rebuilt snapshot keeps the groups', () {
    const snapshot = DagSnapshot(
      runId: 'run-1',
      nodes: [
        DagNode(
          id: 'compile',
          label: 'compile',
          kind: DagNodeKind.script,
          state: DagNodeState.idle,
          group: 'build',
        ),
      ],
      edges: [DagEdge(source: 'compile', target: 'compile')],
      groups: {'build': 'stage'},
    );

    void expectKept(DagSnapshot rebuilt) {
      expect(rebuilt.nodes.single.state, DagNodeState.running);
      expect(rebuilt.nodes.single.group, 'build');
      expect(rebuilt.groups, {'build': 'stage'});
      expect(rebuilt.edges, snapshot.edges);
      expect(rebuilt.runId, 'run-1');
    }

    test('after a node transition', () {
      expectKept(snapshot.withNodeState('compile', DagNodeState.running));
    });

    test('after a fan-out item transition', () {
      expectKept(
        snapshot.withItemRun(
          'compile',
          const DagItemRun(
            nodeRunId: 'nr-1',
            nodeId: 'compile',
            itemKey: 'items/0',
            state: DagNodeState.running,
          ),
        ),
      );
    });
  });

  group('the monitor controller keeps the groups', () {
    test('when it stamps usage and audit marks', () async {
      final controller = await _open(_GroupedRunService());

      expect(_nodeOf(controller, 'compile').servedModel, 'served');
      expect(_nodeOf(controller, 'compile').auditVerdicts, hasLength(1));
      _expectGroupsKept(controller.dag!);
    });

    test('when it derives skipped nodes of an ended run', () async {
      final controller = await _open(
        _GroupedRunService(runStatus: 'completed'),
      );

      expect(controller.dag!.stateOf('announce'), DagNodeState.skipped);
      _expectGroupsKept(controller.dag!);
    });

    test('on a live node frame and a live item frame', () async {
      final service = _GroupedRunService();
      final controller = await _open(service);

      service.emitState('compile', 'completed');
      service.emitState('test', 'running', item: 'items/0');
      await pumpEventQueue();

      expect(controller.dag!.stateOf('compile'), DagNodeState.completed);
      expect(_nodeOf(controller, 'test').itemRuns, hasLength(1));
      _expectGroupsKept(controller.dag!);
    });

    test('when a sub-run event refreshes the urgency', () async {
      final service = _GroupedRunService();
      final controller = await _open(service);

      service.urgency = 'failed';
      service.emitState('inner', 'failed', scope: 'run-1/call');
      await pumpEventQueue();

      expect(_nodeOf(controller, 'call').subRunUrgency, 'failed');
      _expectGroupsKept(controller.dag!);
    });
  });
}
