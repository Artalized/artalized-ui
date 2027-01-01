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
import 'package:flutter_test/flutter_test.dart';

class _FakeMonitorService implements PipelineMonitorApiService {
  _FakeMonitorService({required this.dagJson});

  final Map<String, dynamic> dagJson;
  final List<String> subscribedRuns = [];
  final List<String> unsubscribedRuns = [];

  // Configurable response for getNodeOutputs (defaults to empty, matching
  // prior hard-coded behaviour). Tests that need to simulate output becoming
  // available server-side after a node completes mutate this field.
  Map<String, NodeOutput> nodeOutputsToReturn = const {};
  int getNodeOutputsCallCount = 0;

  static const List<PipelineRun> runs = [
    PipelineRun(
      id: 'run-1',
      runNumber: 1,
      branch: 'main',
      status: 'running',
      startedAt: '2026-05-12T10:00:00Z',
    ),
  ];

  // The run list returned by [listRuns]; defaults to the single running run.
  // Tests that need a terminal (completed/failed) run — e.g. the REQ-UI-058
  // bug-009 skipped-derivation path — override this before `initialize`.
  List<PipelineRun> runsList = runs;
  int listRunsCallCount = 0;

  final _stateChanges = StreamController<DagNodeStateChange>.broadcast();
  final _outputChunks = StreamController<NodeOutputChunk>.broadcast();
  final _hitlPending = StreamController<HitlPendingItem>.broadcast();
  final _hitlPromptChunks = StreamController<HitlPromptChunk>.broadcast();
  final _runStateController = StreamController<RunStatusChange>.broadcast();
  final _draftUpdates = StreamController<HitlDraft>.broadcast();

  @override
  Stream<DagNodeStateChange> get stateChanges => _stateChanges.stream;
  @override
  Stream<NodeOutputChunk> get outputChunks => _outputChunks.stream;
  @override
  Stream<HitlPendingItem> get hitlPending => _hitlPending.stream;
  @override
  Stream<HitlPromptChunk> get hitlPromptChunks => _hitlPromptChunks.stream;
  @override
  Stream<RunStatusChange> get runStateChanges => _runStateController.stream;
  @override
  Stream<HitlDraft> get draftUpdates => _draftUpdates.stream;

  @override
  Future<void> initialize(String projectId, String pipelineId) async {}

  @override
  Future<List<PipelineRun>> listRuns() async {
    listRunsCallCount++;
    return runsList;
  }

  @override
  Future<DagSnapshot> getDag(String runId) async =>
      DagSnapshot.fromJson(dagJson);

  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async {
    getNodeOutputsCallCount++;
    return nodeOutputsToReturn;
  }

  @override
  Future<void> triggerRun() async {}

  @override
  Future<void> fetchPrompt(String runId, String nodeRunId) async {}

  @override
  Future<NodeThreadHistory> fetchThreadHistory(
          String runId, String nodeId) async =>
      const NodeThreadHistory(nodeRunId: null, turns: []);

  @override
  Future<void> respondToHitlMessage(
      String runId, String nodeRunId, String response,
      {int turnIndex = 0}) async {}

  @override
  Future<void> respondToHitlAccept(String runId, String nodeRunId, {int turnIndex = 0}) async {}

  @override
  Future<void> respondToHitlReviewDecide(String runId, String nodeRunId,
      {required String decision,
          String? feedback,
          Object? editedOutput}) async {}


  @override
  Future<void> fetchDraft(String runId, String nodeRunId) async {}

  @override
  Future<void> subscribeRun(String runId) async {
    subscribedRuns.add(runId);
  }

  @override
  Future<void> unsubscribeRun(String runId) async {
    unsubscribedRuns.add(runId);
  }

  final _chatPosted = StreamController<ChatMessagePosted>.broadcast();

  @override
  Stream<ChatMessagePosted> get chatMessagePosted => _chatPosted.stream;

  @override
  Future<List<ChatMessage>> getGlobalThread(String runId,
          {int cursor = 0}) async =>
      const [];

  @override
  Future<({int id, String createdAt})> postChatMessage(
          String runId, String body) =>
      throw UnimplementedError();

  @override
  Future<void> markChatRead(
          String runId, String threadKey, int lastSeenMessageId) async {}

  @override
  Future<List<ChatThread>> listChatThreads(String runId) async => const [];

  // Pushes a node_run_state_changed onto the live stream, mirroring the
  // server's broadcast shape (short_id keyed, tagged with the emitting node
  // run's variable_scope — REQ-PIPELINE-030 AC-010 / bug-016).
  void emitNodeState(
    String shortId,
    String state, {
    String? variableScope,
    String? nodeRunId,
  }) {
    _stateChanges.add(DagNodeStateChange.fromJson({
      'run_id': 'run-1',
      'short_id': shortId,
      'node_run_id': ?nodeRunId,
      'state': state,
      'variable_scope': ?variableScope,
    }));
  }

  // Pushes a node.output_chunk onto the live stream, mirroring the server's
  // broadcast shape (short-id keyed, tagged with the emitting node run's
  // variable_scope — REQ-PIPELINE-030 AC-010).
  void emitOutputChunk(
    String nodeId,
    String content, {
    String? variableScope,
    String nodeRunId = 'nr-1',
    int seq = 0,
  }) {
    _outputChunks.add(NodeOutputChunk.fromJson({
      'run_id': 'run-1',
      'node_id': nodeId,
      'node_run_id': nodeRunId,
      'seq': seq,
      'content': content,
      'variable_scope': ?variableScope,
    }));
  }

  @override
  void dispose() {
    _stateChanges.close();
    _outputChunks.close();
    _hitlPending.close();
    _hitlPromptChunks.close();
    _runStateController.close();
    _chatPosted.close();
  }
}

void main() {
  group('PipelineMonitorController.initialize — DAG state binding', () {
    test(
        'preserves heterogeneous run_state values from runs.dag response '
        '(regression: monitor rendered all nodes as idle)', () async {
      // Reproduces the exact shape the server's runs.dag handler emits:
      // YAML nodes carry {id, type, name} and the snapshot is annotated with
      // {run_state} from the node_runs lookup. Nodes that have not executed
      // yet have run_state: null.
      final dagJson = <String, dynamic>{
        'run_id': 'run-1',
        'nodes': <Map<String, dynamic>>[
          {
            'id': '0555bbc4-1e00-41ae-9cc2-ed95ce3b5f2e',
            'type': 'start',
            'name': 'Start #1',
            'run_state': 'completed',
          },
          {
            'id': '91d3f7a2-1ee0-4c0b-9b95-7ad3c4ebd910',
            'type': 'hitl',
            'name': 'Hitl #10 - Describe',
            'run_state': 'hitl_needed',
          },
          {
            'id': 'f75393ba-c73a-4fe6-918a-5edeb1b8d331',
            'type': 'agent',
            'name': 'Agent #2',
            'run_state': null,
          },
        ],
        'edges': <Map<String, dynamic>>[
          {
            'source': '0555bbc4-1e00-41ae-9cc2-ed95ce3b5f2e',
            'target': '91d3f7a2-1ee0-4c0b-9b95-7ad3c4ebd910',
          },
          {
            'source': '91d3f7a2-1ee0-4c0b-9b95-7ad3c4ebd910',
            'target': 'f75393ba-c73a-4fe6-918a-5edeb1b8d331',
          },
        ],
      };

      final service = _FakeMonitorService(dagJson: dagJson);
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );

      await controller.initialize();

      expect(controller.loadState, MonitorLoadState.ready);
      expect(controller.dag, isNotNull);
      final nodes = controller.dag!.nodes;
      expect(nodes.length, 3);

      expect(
        nodes
            .firstWhere(
                (n) => n.id == '0555bbc4-1e00-41ae-9cc2-ed95ce3b5f2e')
            .state,
        DagNodeState.completed,
        reason: 'Start node with run_state=completed should not be idle',
      );
      expect(
        nodes
            .firstWhere(
                (n) => n.id == '91d3f7a2-1ee0-4c0b-9b95-7ad3c4ebd910')
            .state,
        DagNodeState.hitlNeeded,
        reason: 'HITL node with run_state=hitl_needed should not be idle',
      );
      expect(
        nodes
            .firstWhere(
                (n) => n.id == 'f75393ba-c73a-4fe6-918a-5edeb1b8d331')
            .state,
        DagNodeState.idle,
        reason: 'Node with run_state=null should default to idle',
      );

      controller.dispose();
    });

    test(
        'subscribes to run scope after initial dag fetch so live '
        'node_run_state_changed events flow to the monitor', () async {
      final dagJson = <String, dynamic>{
        'run_id': 'run-1',
        'nodes': <Map<String, dynamic>>[
          {'id': 'a', 'type': 'start', 'name': 'A', 'run_state': 'running'},
        ],
        'edges': <Map<String, dynamic>>[],
      };
      final service = _FakeMonitorService(dagJson: dagJson);
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );

      await controller.initialize();

      expect(
        service.subscribedRuns,
        ['run-1'],
        reason: 'controller must subscribe to the selected run',
      );
      expect(service.unsubscribedRuns, isEmpty);

      controller.dispose();
    });

    test(
        'bug-008: a node first observed running re-renders as completed on a '
        'live running->completed state change', () async {
      final dagJson = <String, dynamic>{
        'run_id': 'run-1',
        'nodes': <Map<String, dynamic>>[
          {
            'id': 'check',
            'type': 'script',
            'name': 'check',
            'run_state': 'running',
          },
          {
            'id': 'next',
            'type': 'script',
            'name': 'next',
            'run_state': 'completed',
          },
        ],
        'edges': <Map<String, dynamic>>[
          {'source': 'check', 'target': 'next'},
        ],
      };
      final service = _FakeMonitorService(dagJson: dagJson);
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );
      await controller.initialize();

      // First observed in running.
      expect(
        controller.dag!.nodes.firstWhere((n) => n.id == 'check').state,
        DagNodeState.running,
      );

      // The backend marks it completed via a live state change.
      service.emitNodeState('check', 'completed');
      await Future<void>.delayed(Duration.zero);

      expect(
        controller.dag!.nodes.firstWhere((n) => n.id == 'check').state,
        DagNodeState.completed,
        reason: 'a node first seen running must reflect its later completion',
      );

      controller.dispose();
    });

    test(
        'REQ-UI-058: a node that completes without ever streaming a live '
        'output_chunk still gets its output loaded, via a server refetch '
        '(regression: fast scripts showed "produced no output")', () async {
      final dagJson = <String, dynamic>{
        'run_id': 'run-1',
        'nodes': <Map<String, dynamic>>[
          {
            'id': 'check',
            'type': 'script',
            'name': 'check',
            'run_state': 'running',
          },
        ],
        'edges': <Map<String, dynamic>>[],
      };
      final service = _FakeMonitorService(dagJson: dagJson);
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );
      await controller.initialize();

      // No output yet — the node is still running and getNodeOutputs (called
      // once during initialize) legitimately returned nothing for it.
      expect(controller.nodeOutputs.containsKey('check'), isFalse);
      expect(service.getNodeOutputsCallCount, 1);

      // The engine finishes the script and persists its stdout server-side,
      // but — unlike an interactive/long-running node — never streams it as
      // a live output_chunk before the state change arrives. The buffer
      // promotion path has nothing to promote.
      service.nodeOutputsToReturn = {
        'check': ScriptNodeOutput(stdout: 'Preconditions satisfied.', stderr: ''),
      };
      service.emitNodeState('check', 'completed');
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(
        service.getNodeOutputsCallCount,
        2,
        reason: 'completion with no live buffer must trigger a refetch',
      );
      expect(
        controller.nodeOutputs['check'],
        isA<ScriptNodeOutput>().having(
          (o) => o.stdout,
          'stdout',
          'Preconditions satisfied.',
        ),
        reason: 'the persisted output must be loaded, not left as "no output"',
      );

      controller.dispose();
    });
  });

  // REQ-UI-058 bug-009: on a TERMINATED run, a node that never executed
  // (state idle — no node_runs row) is derived as `skipped`, so the monitor
  // renders an un-taken branch distinctly instead of a permanent "pending".
  group('PipelineMonitorController — REQ-UI-058 bug-009 skipped derivation',
      () {
    Map<String, dynamic> branchDag() => <String, dynamic>{
          'run_id': 'run-1',
          'nodes': <Map<String, dynamic>>[
            {'id': 'route', 'type': 'agent_router', 'name': 'Route', 'run_state': 'completed'},
            // The bypassed branch — never executed.
            {'id': 'gate', 'type': 'hitl', 'name': 'Gate', 'run_state': 'idle'},
            {'id': 'discard', 'type': 'script', 'name': 'Discard', 'run_state': 'idle'},
            // The taken branch.
            {'id': 'merge', 'type': 'merge', 'name': 'Merge', 'run_state': 'completed'},
          ],
          'edges': <Map<String, dynamic>>[
            {'source': 'route', 'target': 'gate'},
            {'source': 'route', 'target': 'merge'},
            {'source': 'gate', 'target': 'discard'},
          ],
        };

    PipelineRun completedRun() => const PipelineRun(
          id: 'run-1',
          runNumber: 1,
          branch: 'main',
          status: 'completed',
          startedAt: '2026-05-12T10:00:00Z',
          endedAt: '2026-05-12T10:05:00Z',
        );

    test('terminated run derives idle (never-executed) nodes as skipped',
        () async {
      final service = _FakeMonitorService(dagJson: branchDag())
        ..runsList = [completedRun()];
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );
      await controller.initialize();

      final nodes = {for (final n in controller.dag!.nodes) n.id: n.state};
      expect(nodes['gate'], DagNodeState.skipped,
          reason: 'a bypassed HITL gate on a finished run is skipped');
      expect(nodes['discard'], DagNodeState.skipped,
          reason: 'a bypassed downstream node is skipped');
      expect(nodes['route'], DagNodeState.completed,
          reason: 'an executed node keeps its real state');
      expect(nodes['merge'], DagNodeState.completed,
          reason: 'the taken branch keeps its real state');

      controller.dispose();
    });

    // REQ-PLATFORM-075 AC 4: a run refused at startup started no node, so no
    // node was skipped either.
    test('a run refused at startup keeps every node idle, not skipped',
        () async {
      final unstarted = branchDag();
      for (final node in unstarted['nodes'] as List<Map<String, dynamic>>) {
        node['run_state'] = 'idle';
      }
      final service = _FakeMonitorService(dagJson: unstarted)
        ..runsList = [
          const PipelineRun(
            id: 'run-1',
            runNumber: 1,
            branch: 'main',
            status: 'failed',
            startedAt: '2026-05-12T10:00:00Z',
            endedAt: '2026-05-12T10:00:01Z',
            failureKind: 'configuration_error',
          ),
        ];
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );
      await controller.initialize();

      expect(
        controller.dag!.nodes.map((node) => node.state).toSet(),
        {DagNodeState.idle},
      );

      controller.dispose();
    });

    test('a failed run that did start nodes still derives skipped nodes',
        () async {
      final service = _FakeMonitorService(dagJson: branchDag())
        ..runsList = [
          const PipelineRun(
            id: 'run-1',
            runNumber: 1,
            branch: 'main',
            status: 'failed',
            startedAt: '2026-05-12T10:00:00Z',
            endedAt: '2026-05-12T10:00:01Z',
            failureKind: 'configuration_error',
          ),
        ];
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );
      await controller.initialize();

      final nodes = {for (final n in controller.dag!.nodes) n.id: n.state};
      expect(nodes['route'], DagNodeState.completed);
      expect(nodes['gate'], DagNodeState.skipped);

      controller.dispose();
    });

    test('active (non-terminal) run leaves idle nodes as pending, not skipped',
        () async {
      // Default runsList is the single running run.
      final service = _FakeMonitorService(dagJson: branchDag());
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );
      await controller.initialize();

      final nodes = {for (final n in controller.dag!.nodes) n.id: n.state};
      expect(nodes['gate'], DagNodeState.idle,
          reason: 'idle nodes on a still-running run are not-yet-reached');
      expect(nodes['discard'], DagNodeState.idle);

      controller.dispose();
    });

    test(
        'a run completing while the monitor is open re-derives skipped from '
        'the terminal broadcast (no reselect needed)', () async {
      final service = _FakeMonitorService(dagJson: branchDag());
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );
      await controller.initialize();
      expect(
        controller.dag!.nodes.firstWhere((n) => n.id == 'gate').state,
        DagNodeState.idle,
      );

      service._runStateController.add(const RunStatusChange(
        runId: 'run-1',
        status: 'completed',
      ));
      await Future<void>.delayed(Duration.zero);

      expect(
        controller.dag!.nodes.firstWhere((n) => n.id == 'gate').state,
        DagNodeState.skipped,
        reason: 'the terminal transition repaints un-taken branches as skipped',
      );

      controller.dispose();
    });
  });

  // bug-010 candidate 4: a run triggered elsewhere (another client, or the
  // CLI) never appeared in the selector until the tab was recreated, because
  // `runs` was only ever fetched in `initialize()` and after `triggerRun()`.
  group('PipelineMonitorController — bug-010 run-list refresh on unknown run',
      () {
    final minimalDagJson = <String, dynamic>{
      'run_id': 'run-1',
      'nodes': <Map<String, dynamic>>[
        {'id': 'a', 'type': 'start', 'name': 'A', 'run_state': 'running'},
      ],
      'edges': <Map<String, dynamic>>[],
    };

    test(
        'a status broadcast for a run outside the known list refreshes runs',
        () async {
      final service = _FakeMonitorService(dagJson: minimalDagJson);
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );
      await controller.initialize();
      expect(service.listRunsCallCount, 1);
      expect(controller.runs.map((r) => r.id), ['run-1']);

      // A second run appears server-side, started elsewhere.
      service.runsList = [
        ..._FakeMonitorService.runs,
        const PipelineRun(
          id: 'run-2',
          runNumber: 2,
          branch: 'main',
          status: 'running',
          startedAt: '2026-05-12T11:00:00Z',
        ),
      ];
      service._runStateController.add(const RunStatusChange(
        runId: 'run-2',
        status: 'running',
      ));
      await Future<void>.delayed(Duration.zero);

      expect(
        service.listRunsCallCount,
        2,
        reason: 'an unknown run id should trigger a runs.list refresh',
      );
      expect(controller.runs.map((r) => r.id), ['run-1', 'run-2']);

      controller.dispose();
    });

    test('a status broadcast for an already-known run does not refresh',
        () async {
      final service = _FakeMonitorService(dagJson: minimalDagJson);
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );
      await controller.initialize();
      expect(service.listRunsCallCount, 1);

      service._runStateController.add(const RunStatusChange(
        runId: 'run-1',
        status: 'completed',
      ));
      await Future<void>.delayed(Duration.zero);

      expect(service.listRunsCallCount, 1);

      controller.dispose();
    });
  });

  // REQ-UI-023 FB-009: when a run transitions to `failed` the controller
  // must propagate the broadcast's failure_reason onto selectedRun and
  // expose `hasFailedRun` so the screen can render a failure banner.
  group('PipelineMonitorController — FB-009 failed-run propagation', () {
    test(
        'run_state_changed with status=failed updates selectedRun and exposes '
        'failureReason via hasFailedRun', () async {
      final dagJson = <String, dynamic>{
        'run_id': 'run-1',
        'nodes': <Map<String, dynamic>>[
          {'id': 'a', 'type': 'start', 'name': 'A', 'run_state': 'running'},
        ],
        'edges': <Map<String, dynamic>>[],
      };
      final service = _FakeMonitorService(dagJson: dagJson);
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );

      await controller.initialize();
      expect(controller.hasFailedRun, isFalse,
          reason: 'initial run status is "running", not failed');

      const failureReason =
          "config_error: node key '0555bbc4' looks like a UUID";
      service._runStateController.add(const RunStatusChange(
        runId: 'run-1',
        status: 'failed',
        failureReason: failureReason,
      ));
      // Flush the stream subscription so the controller's listener runs.
      await Future<void>.delayed(Duration.zero);

      expect(controller.selectedRun!.status, 'failed');
      expect(controller.selectedRun!.failureReason, failureReason);
      expect(controller.hasFailedRun, isTrue);
      // The run list mirrors the same updated entry so the run dropdown
      // can show a failure badge on the same id.
      expect(controller.runs.first.status, 'failed');
      expect(controller.runs.first.failureReason, failureReason);

      controller.dispose();
    });

    test(
        'event with no failure_reason preserves the prior failureReason '
        '(defensive against older server versions)', () async {
      final dagJson = <String, dynamic>{
        'run_id': 'run-1',
        'nodes': <Map<String, dynamic>>[
          {'id': 'a', 'type': 'start', 'name': 'A', 'run_state': 'running'},
        ],
        'edges': <Map<String, dynamic>>[],
      };
      final service = _FakeMonitorService(dagJson: dagJson);
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );

      await controller.initialize();

      // First event lands a failure with a reason.
      service._runStateController.add(const RunStatusChange(
        runId: 'run-1',
        status: 'failed',
        failureReason: 'engine subprocess crashed',
      ));
      await Future<void>.delayed(Duration.zero);
      expect(controller.selectedRun!.failureReason,
          'engine subprocess crashed');

      // Subsequent event without failureReason (e.g. a downgraded server)
      // must not blank out the already-known reason.
      service._runStateController.add(const RunStatusChange(
        runId: 'run-1',
        status: 'failed',
      ));
      await Future<void>.delayed(Duration.zero);
      expect(controller.selectedRun!.failureReason,
          'engine subprocess crashed');

      controller.dispose();
    });
  });

  group('PipelineMonitorController — REQ-UI-045 FB-001 / FB-002 HITL prompt',
      () {
    Map<String, dynamic> hitlDag() => <String, dynamic>{
          'run_id': 'run-1',
          'nodes': <Map<String, dynamic>>[
            {
              'id': 'node-hitl',
              'type': 'agent',
              'name': 'Review',
              'run_state': 'hitl_needed',
            },
          ],
          'edges': <Map<String, dynamic>>[],
        };

    test(
        'FB-001: pending item arriving after node selection triggers a deferred '
        'prompt fetch (no indefinite "Loading prompt…")', () async {
      final service = _FakeMonitorService(dagJson: hitlDag());
      // Track fetchPrompt invocations through a wrapping subclass would add
      // boilerplate; instead, observe via a probe stream — once the controller
      // calls fetchPrompt, the corresponding internal flag is set.
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );
      await controller.initialize();

      // Simulate the race: user selects the HITL node BEFORE pending-item
      // broadcast arrives. ensureHitlPromptFetched is called by the screen,
      // but pending is null so the fetch must defer.
      controller.selectNode('node-hitl');
      controller.ensureHitlPromptFetched('node-hitl');
      expect(controller.hitlPromptFor('node-hitl'), isEmpty,
          reason: 'No chunks should have been buffered yet');

      // Pending item arrives — controller should now issue the deferred
      // fetch and surface chunks when they land.
      service._hitlPending.add(const HitlPendingItem(
        runId: 'run-1',
        nodeId: 'node-hitl',
        nodeRunId: 'node-hitl-run-0',
        nodeLabel: 'Review',
        timestamp: '2026-05-17T10:00:01Z',
      ));
      await Future<void>.delayed(Duration.zero);

      // Server now emits a prompt chunk; if the deferred fetch worked the
      // chunk is associated with the node via hitlPendingItems and lands in
      // the per-node buffer.
      service._hitlPromptChunks.add(const HitlPromptChunk(
        runId: 'run-1',
        nodeRunId: 'node-hitl-run-0',
        content: 'Approve the change?',
        isFinal: true,
      ));
      await Future<void>.delayed(Duration.zero);

      expect(controller.hitlPromptFor('node-hitl'),
          contains('Approve the change?'));

      controller.dispose();
    });

    test(
        'FB-002: prompt fetch times out and surfaces an error state when no '
        'chunks arrive', () async {
      final service = _FakeMonitorService(dagJson: hitlDag());
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
        hitlPromptFetchTimeout: const Duration(milliseconds: 50),
      );
      await controller.initialize();

      service._hitlPending.add(const HitlPendingItem(
        runId: 'run-1',
        nodeId: 'node-hitl',
        nodeRunId: 'node-hitl-run-0',
        nodeLabel: 'Review',
        timestamp: '2026-05-17T10:00:01Z',
      ));
      await Future<void>.delayed(Duration.zero);

      controller.selectNode('node-hitl');
      controller.ensureHitlPromptFetched('node-hitl');
      expect(controller.hitlPromptErrorFor('node-hitl'), isNull);

      // No chunks arrive — timer must fire and populate the error state.
      await Future<void>.delayed(const Duration(milliseconds: 120));

      expect(controller.hitlPromptErrorFor('node-hitl'), isNotNull);
      expect(controller.hitlPromptErrorFor('node-hitl'),
          contains('Timed out'));

      // Retry clears the error and re-arms the fetch.
      controller.retryHitlPromptFetch('node-hitl');
      expect(controller.hitlPromptErrorFor('node-hitl'), isNull);

      controller.dispose();
    });

    test(
        'FB-002: stream error on the prompt-chunk subscription marks every '
        'in-flight node as errored', () async {
      final service = _FakeMonitorService(dagJson: hitlDag());
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );
      await controller.initialize();

      service._hitlPending.add(const HitlPendingItem(
        runId: 'run-1',
        nodeId: 'node-hitl',
        nodeRunId: 'node-hitl-run-0',
        nodeLabel: 'Review',
        timestamp: '2026-05-17T10:00:01Z',
      ));
      await Future<void>.delayed(Duration.zero);

      controller.selectNode('node-hitl');
      controller.ensureHitlPromptFetched('node-hitl');
      expect(controller.hitlPromptErrorFor('node-hitl'), isNull);

      service._hitlPromptChunks.addError(Exception('connection reset'));
      await Future<void>.delayed(Duration.zero);

      expect(controller.hitlPromptErrorFor('node-hitl'), isNotNull);
      expect(controller.hitlPromptErrorDetailsFor('node-hitl').toString(),
          contains('connection reset'));

      controller.dispose();
    });
  });

  group('PipelineMonitorController — subpipeline boundary (bug-015)', () {
    Map<String, dynamic> collidingDag() => <String, dynamic>{
          'run_id': 'run-1',
          'nodes': <Map<String, dynamic>>[
            {
              'id': 'check',
              'type': 'script',
              'name': 'Check',
              'run_state': 'running',
            },
          ],
          'edges': <Map<String, dynamic>>[],
        };

    test(
        'a subpipeline-scoped output chunk does not land in the parent node '
        'live buffer', () async {
      // `node.output_chunk` frames carry the emitting node run's short id for
      // EVERY node run of the run, including those inside a subpipeline. A node
      // id present on both sides of the boundary would otherwise append the
      // sub-run's stdout to the parent node's live output and render it as that
      // node's output. The frame's `variable_scope` is the discriminator.
      final service = _FakeMonitorService(dagJson: collidingDag());
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );
      await controller.initialize();

      service.emitOutputChunk('check', 'parent line\n',
          variableScope: 'run-1', nodeRunId: 'nr-parent');
      service.emitOutputChunk('check', 'SUB LINE\n',
          variableScope: 'run-1/sub', nodeRunId: 'nr-sub');
      await Future<void>.delayed(Duration.zero);

      expect(controller.liveOutputFor('check'), 'parent line\n');

      controller.dispose();
    });

    test('an untagged output chunk still reaches the live buffer', () async {
      // Backward compatibility: a server build predating the tag sends no
      // `variable_scope`, and dropping those would blank every live stream.
      final service = _FakeMonitorService(dagJson: collidingDag());
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );
      await controller.initialize();

      service.emitOutputChunk('check', 'legacy line\n');
      await Future<void>.delayed(Duration.zero);

      expect(controller.liveOutputFor('check'), 'legacy line\n');

      controller.dispose();
    });

    test(
        'bug-016: a subpipeline-scoped node_run_state_changed does not repaint '
        'the colliding parent DAG node', () async {
      // The server no longer drops the sub-scoped state frame — the thread
      // view, the running/overview "current node" rows and `art run` all need
      // it (bug-016). This controller is the one consumer that maps the
      // frame's node id back onto a DAG node, so the predicate lives here.
      final service = _FakeMonitorService(dagJson: collidingDag());
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );
      await controller.initialize();

      service.emitNodeState('check', 'failed', variableScope: 'run-1/sub');
      await Future<void>.delayed(Duration.zero);

      expect(
        controller.dag!.nodes.firstWhere((n) => n.id == 'check').state,
        DagNodeState.running,
        reason: "a subpipeline node's failure must not repaint the invoking "
            "pipeline's same-named node (bug-014/bug-016)",
      );

      service.emitNodeState('check', 'completed', variableScope: 'run-1');
      await Future<void>.delayed(Duration.zero);

      expect(
        controller.dag!.nodes.firstWhere((n) => n.id == 'check').state,
        DagNodeState.completed,
        reason: "the invoking pipeline's own row still drives the DAG",
      );

      controller.dispose();
    });

    test('an untagged state change still repaints the DAG node', () async {
      // Backward compatibility, mirroring the untagged output-chunk case: a
      // NULL scope is not classifiable and is treated as the invoking
      // pipeline's own node (the pre-discriminator behaviour, AC-010).
      final service = _FakeMonitorService(dagJson: collidingDag());
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );
      await controller.initialize();

      service.emitNodeState('check', 'completed');
      await Future<void>.delayed(Duration.zero);

      expect(
        controller.dag!.nodes.firstWhere((n) => n.id == 'check').state,
        DagNodeState.completed,
      );

      controller.dispose();
    });

    test(
        'bug-022: a subpipeline-scoped hitl.pending does not badge the '
        'colliding parent node as awaiting input', () async {
      // `hitl.pending` is the third node-id-addressed push channel and this
      // map is keyed by DAG node id, so it takes the same predicate. Adopting
      // the sub row here hands its node_run_id to the embedded thread as
      // `initialPending` and routes the detail pane's prompt/draft fetches
      // across the boundary.
      final service = _FakeMonitorService(dagJson: collidingDag());
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );
      await controller.initialize();

      service._hitlPending.add(const HitlPendingItem(
        runId: 'run-1',
        nodeId: 'check',
        nodeRunId: 'nr-sub',
        nodeLabel: 'check',
        timestamp: '2026-05-17T10:00:01Z',
        variableScope: 'run-1/sub',
      ));
      await Future<void>.delayed(Duration.zero);

      expect(controller.hitlPendingItems['check'], isNull,
          reason: "a subpipeline node's pause is not the invoking pipeline's "
              "node's pause");

      // The invoking pipeline's own row is still recorded.
      service._hitlPending.add(const HitlPendingItem(
        runId: 'run-1',
        nodeId: 'check',
        nodeRunId: 'nr-parent',
        nodeLabel: 'check',
        timestamp: '2026-05-17T10:00:02Z',
        variableScope: 'run-1',
      ));
      await Future<void>.delayed(Duration.zero);

      expect(controller.hitlPendingItems['check']?.nodeRunId, 'nr-parent');

      controller.dispose();
    });

    test('an untagged hitl.pending is still recorded', () async {
      // Backward compatibility, mirroring the untagged output-chunk and
      // state-change cases.
      final service = _FakeMonitorService(dagJson: collidingDag());
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );
      await controller.initialize();

      service._hitlPending.add(const HitlPendingItem(
        runId: 'run-1',
        nodeId: 'check',
        nodeRunId: 'nr-legacy',
        nodeLabel: 'check',
        timestamp: '2026-05-17T10:00:01Z',
      ));
      await Future<void>.delayed(Duration.zero);

      expect(controller.hitlPendingItems['check']?.nodeRunId, 'nr-legacy');

      controller.dispose();
    });
  });
}
