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

// REQ-UI-083: unit coverage for the `MonitorRunControlSource` capability
// mixin's feature-detection on `PipelineMonitorController` -- `canStopRun`
// must be false for a service that never implements the mixin, and reflect
// `hasActiveRun` for one that does.

import 'dart:async';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const _dagJson = {
  'run_id': 'run-1',
  'nodes': [
    {'id': 'a', 'type': 'start', 'name': 'A', 'run_state': null},
  ],
  'edges': [],
};

const _runningRun = PipelineRun(
  id: 'run-1',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-05-16T10:00:00Z',
);

// A lightweight fake mirroring the minimal shape other controller unit
// tests use (e.g. `pipeline_monitor_controller_dag_test.dart`'s own
// `_FakeMonitorService`), kept private to this file per that same
// per-test-file fake convention. Deliberately does NOT mix in
// `MonitorRunControlSource` -- the whole point of this fake.
class _FakeMonitorServiceWithoutRunControl implements PipelineMonitorApiService {
  final _stateChanges = StreamController<DagNodeStateChange>.broadcast();
  final _outputChunks = StreamController<NodeOutputChunk>.broadcast();
  final _hitlPending = StreamController<HitlPendingItem>.broadcast();
  final _hitlPromptChunks = StreamController<HitlPromptChunk>.broadcast();
  final _runStateChanges = StreamController<RunStatusChange>.broadcast();
  final _draftUpdates = StreamController<HitlDraft>.broadcast();
  final _chatPosted = StreamController<ChatMessagePosted>.broadcast();

  @override
  Stream<DagNodeStateChange> get stateChanges => _stateChanges.stream;
  @override
  Stream<NodeOutputChunk> get outputChunks => _outputChunks.stream;
  @override
  Stream<HitlPendingItem> get hitlPending => _hitlPending.stream;
  @override
  Stream<HitlPromptChunk> get hitlPromptChunks => _hitlPromptChunks.stream;
  @override
  Stream<RunStatusChange> get runStateChanges => _runStateChanges.stream;
  @override
  Stream<HitlDraft> get draftUpdates => _draftUpdates.stream;
  @override
  Stream<ChatMessagePosted> get chatMessagePosted => _chatPosted.stream;

  @override
  Future<void> initialize(String projectId, String pipelineId) async {}

  @override
  Future<List<PipelineRun>> listRuns() async => const [_runningRun];

  @override
  Future<DagSnapshot> getDag(String runId) async =>
      DagSnapshot.fromJson(_dagJson);

  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async =>
      const {};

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
    String runId,
    String nodeRunId,
    String response, {
    int turnIndex = 0,
  }) async {}

  @override
  Future<void> respondToHitlAccept(String runId, String nodeRunId,
      {int turnIndex = 0}) async {}

  @override
  Future<void> respondToHitlReviewDecide(String runId, String nodeRunId,
      {required String decision,
          String? feedback,
          Object? editedOutput}) async {}

  @override
  Future<void> fetchDraft(String runId, String nodeRunId) async {}

  @override
  Future<void> subscribeRun(String runId) async {}

  @override
  Future<void> unsubscribeRun(String runId) async {}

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

  @override
  void dispose() {
    _stateChanges.close();
    _outputChunks.close();
    _hitlPending.close();
    _hitlPromptChunks.close();
    _runStateChanges.close();
    _draftUpdates.close();
    _chatPosted.close();
  }
}

// Same fixture, but mixing in `MonitorRunControlSource` -- the fake this
// suite uses to prove `canStopRun` flips to true once the capability is
// present.
class _FakeMonitorServiceWithRunControl extends _FakeMonitorServiceWithoutRunControl
    with MonitorRunControlSource {
  final List<String> cancelledRunIds = [];
  final List<String> pausedRunIds = [];
  final List<String> resumedRunIds = [];

  @override
  Future<void> cancelRun(String runId) async {
    cancelledRunIds.add(runId);
  }

  @override
  Future<void> pauseRun(String runId) async {
    pausedRunIds.add(runId);
  }

  @override
  Future<void> resumeRun(String runId) async {
    resumedRunIds.add(runId);
  }
}

void main() {
  group('PipelineMonitorController.canStopRun (REQ-UI-083)', () {
    test('false for a service that does not mix in MonitorRunControlSource',
        () async {
      final controller = PipelineMonitorController(
        service: _FakeMonitorServiceWithoutRunControl(),
        projectId: 'p1',
        pipelineId: 'pl1',
      );

      await controller.initialize();

      expect(controller.hasActiveRun, isTrue);
      expect(controller.canStopRun, isFalse);
    });

    test('true for a service that mixes in MonitorRunControlSource with a '
        'running run', () async {
      final controller = PipelineMonitorController(
        service: _FakeMonitorServiceWithRunControl(),
        projectId: 'p1',
        pipelineId: 'pl1',
      );

      await controller.initialize();

      expect(controller.hasActiveRun, isTrue);
      expect(controller.canStopRun, isTrue);
    });

    test('cancelSelectedRun calls through to the service for the selected '
        'run id', () async {
      final service = _FakeMonitorServiceWithRunControl();
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );

      await controller.initialize();
      await controller.cancelSelectedRun();

      expect(service.cancelledRunIds, ['run-1']);
      expect(controller.runControlError, isNull);
    });
  });

  group('PipelineMonitorController.canPauseRun/canResumeRun (REQ-SERVER-037)',
      () {
    test('pauseSelectedRun/resumeSelectedRun call through to the service '
        'for the selected run id', () async {
      final service = _FakeMonitorServiceWithRunControl();
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'p1',
        pipelineId: 'pl1',
      );

      await controller.initialize();
      expect(controller.canPauseRun, isTrue);
      expect(controller.canResumeRun, isFalse);

      await controller.pauseSelectedRun();

      expect(service.pausedRunIds, ['run-1']);
      expect(controller.runControlError, isNull);

      await controller.resumeSelectedRun();

      expect(service.resumedRunIds, ['run-1']);
    });

    test('false for a service that does not mix in MonitorRunControlSource',
        () async {
      final controller = PipelineMonitorController(
        service: _FakeMonitorServiceWithoutRunControl(),
        projectId: 'p1',
        pipelineId: 'pl1',
      );

      await controller.initialize();

      expect(controller.canPauseRun, isFalse);
      expect(controller.canResumeRun, isFalse);
    });
  });
}
