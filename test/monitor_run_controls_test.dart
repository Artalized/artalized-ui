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
import 'package:artalized_ui/src/tooltips/app_tooltips.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

// REQ-UI-083 task-08 (AC-005) widget tests for MonitorRunControls: Run,
// Pause, Stop, Restart wired to the run state.

const _testProject = Project(
  id: 'proj-1',
  name: 'Test Project',
  workspacePath: '/tmp/test',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'pipe-1',
  pipelineConfig: 'pipeline.yaml',
  status: 'registered',
);

class _FakeLauncherService implements PipelineLauncherApiService {
  @override
  Future<List<InputDescriptor>> scanInputs(String pipelineId) async => const [];
  @override
  Future<List<String>> listBranches(String pipelineId) async => const [];
  @override
  Future<List<String>> listBindingProfiles(String pipelineId) async => const [];
  @override
  Future<String?> triggerPipeline(
    String pipelineId, {
    Map<String, String> inputs = const {},
    String? bindingProfile,
  }) async => null;
}

class _FakeMonitorService implements PipelineMonitorApiService {
  _FakeMonitorService({this.runs = const []});

  List<PipelineRun> runs;
  final List<String> cancelledRunIds = [];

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
  Future<List<PipelineRun>> listRuns() async => runs;
  @override
  Future<DagSnapshot> getDag(String runId) async =>
      DagSnapshot.fromJson(const {'run_id': 'run-1', 'nodes': [], 'edges': []});
  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async => const {};
  @override
  Future<void> triggerRun() async {}
  @override
  Future<void> fetchPrompt(String runId, String nodeRunId) async {}
  @override
  Future<NodeThreadHistory> fetchThreadHistory(String runId, String nodeId) async =>
      const NodeThreadHistory(nodeRunId: null, turns: []);
  @override
  Future<void> respondToHitlMessage(
    String runId,
    String nodeRunId,
    String response, {
    int turnIndex = 0,
  }) async {}
  @override
  Future<void> respondToHitlAccept(String runId, String nodeRunId, {int turnIndex = 0}) async {}
  @override
  Future<void> respondToHitlReviewDecide(
    String runId,
    String nodeRunId, {
    required String decision,
    String? feedback,
    Object? editedOutput,
  }) async {}
  @override
  Future<void> fetchDraft(String runId, String nodeRunId) async {}
  @override
  Future<void> subscribeRun(String runId) async {}
  @override
  Future<void> unsubscribeRun(String runId) async {}
  @override
  Future<List<ChatMessage>> getGlobalThread(String runId, {int cursor = 0}) async => const [];
  @override
  Future<({int id, String createdAt})> postChatMessage(String runId, String body) =>
      throw UnimplementedError();
  @override
  Future<void> markChatRead(String runId, String threadKey, int lastSeenMessageId) async {}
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

// Mixes in the capability so `canStopRun` can be exercised.
class _FakeMonitorServiceWithRunControl extends _FakeMonitorService
    with MonitorRunControlSource {
  _FakeMonitorServiceWithRunControl({super.runs});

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

// A helper pipeline started by another feature (the editor fix helper is
// started from an editor error banner), never from the launcher.
const _helperPipeline = Pipeline(
  id: 'pipe-helper',
  pipelineConfig: 'editor-fix-helper.yaml',
  status: 'registered',
  userInvocable: false,
);

Widget _wrap(
  PipelineMonitorController controller, {
  Pipeline pipeline = _testPipeline,
}) => Provider<PipelineLauncherApiService>.value(
      // Above the MaterialApp, not merely above the Scaffold body: a Stop/
      // Restart confirm or the launcher `showDialog` pushes its route on the
      // ROOT Navigator, which sits as a sibling of (not a descendant of) any
      // provider scoped only inside the Scaffold's body.
      value: _FakeLauncherService(),
      child: MaterialApp(
        home: Scaffold(
          body: MonitorRunControls(
            controller: controller,
            project: _testProject,
            pipeline: pipeline,
          ),
        ),
      ),
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('before any run, Run is enabled and labelled Run', (tester) async {
    final service = _FakeMonitorServiceWithRunControl();
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    await controller.initialize();

    await tester.pumpWidget(_wrap(controller));

    expect(find.byKey(MonitorRunControls.runKey), findsOneWidget);
    expect(find.byKey(MonitorRunControls.restartKey), findsNothing);
    expect(find.text('Run'), findsOneWidget);
    expect(find.text('Restart'), findsNothing);

    final button = tester.widget<TextButton>(
      find.descendant(
        of: find.byKey(MonitorRunControls.runKey),
        matching: find.byType(TextButton),
      ),
    );
    expect(button.onPressed, isNotNull);
  });

  testWidgets('once a run exists and is active, the merged button reads '
      'Restart and is disabled; Stop is enabled', (tester) async {
    final service = _FakeMonitorServiceWithRunControl(
      runs: const [
        PipelineRun(
          id: 'run-1',
          runNumber: 1,
          branch: 'main',
          status: 'running',
          startedAt: '2026-05-16T10:00:00Z',
        ),
      ],
    );
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    await controller.initialize();

    await tester.pumpWidget(_wrap(controller));

    // REQ-UI-100 AC-003: an active run offers no Restart, only the actions
    // valid for it.
    expect(find.byKey(MonitorRunControls.restartKey), findsNothing);
    expect(find.byKey(MonitorRunControls.pauseKey), findsOneWidget);

    final stopButton = tester.widget<TextButton>(
      find.descendant(
        of: find.byKey(MonitorRunControls.stopKey),
        matching: find.byType(TextButton),
      ),
    );
    expect(stopButton.onPressed, isNotNull);
  });

  testWidgets('once the active run ends, only Restart is offered, enabled',
      (tester) async {
    final service = _FakeMonitorServiceWithRunControl(
      runs: const [
        PipelineRun(
          id: 'run-1',
          runNumber: 1,
          branch: 'main',
          status: 'succeeded',
          startedAt: '2026-05-16T10:00:00Z',
        ),
      ],
    );
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    await controller.initialize();

    await tester.pumpWidget(_wrap(controller));

    final restartButton = tester.widget<TextButton>(
      find.descendant(
        of: find.byKey(MonitorRunControls.restartKey),
        matching: find.byType(TextButton),
      ),
    );
    expect(restartButton.onPressed, isNotNull);

    expect(find.byKey(MonitorRunControls.stopKey), findsNothing);
    expect(find.byKey(MonitorRunControls.pauseKey), findsNothing);
  });

  testWidgets(
      'Pause is enabled on a running run and sends runs.pause via the service',
      (tester) async {
    final service = _FakeMonitorServiceWithRunControl(
      runs: const [
        PipelineRun(
          id: 'run-1',
          runNumber: 1,
          branch: 'main',
          status: 'running',
          startedAt: '2026-05-16T10:00:00Z',
        ),
      ],
    );
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    await controller.initialize();

    await tester.pumpWidget(_wrap(controller));

    final pauseButton = tester.widget<TextButton>(
      find.descendant(
        of: find.byKey(MonitorRunControls.pauseKey),
        matching: find.byType(TextButton),
      ),
    );
    expect(pauseButton.onPressed, isNotNull);
    expect(find.byTooltip(AppTooltips.monitor.controlPause), findsOneWidget);

    await tester.tap(find.byKey(MonitorRunControls.pauseKey));
    await tester.pumpAndSettle();

    expect(service.pausedRunIds, ['run-1']);
  });

  testWidgets(
      'Resume shows in place of Pause on a paused run and sends runs.resume',
      (tester) async {
    final service = _FakeMonitorServiceWithRunControl(
      runs: const [
        PipelineRun(
          id: 'run-1',
          runNumber: 1,
          branch: 'main',
          status: 'paused',
          startedAt: '2026-05-16T10:00:00Z',
        ),
      ],
    );
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    await controller.initialize();

    await tester.pumpWidget(_wrap(controller));

    expect(find.byKey(MonitorRunControls.pauseKey), findsNothing);
    final resumeButton = tester.widget<TextButton>(
      find.descendant(
        of: find.byKey(MonitorRunControls.resumeKey),
        matching: find.byType(TextButton),
      ),
    );
    expect(resumeButton.onPressed, isNotNull);
    expect(find.byTooltip(AppTooltips.monitor.controlResume), findsOneWidget);

    await tester.tap(find.byKey(MonitorRunControls.resumeKey));
    await tester.pumpAndSettle();

    expect(service.resumedRunIds, ['run-1']);
  });

  testWidgets('Stop is disabled for a service without MonitorRunControlSource '
      'even with an active run', (tester) async {
    final service = _FakeMonitorService(
      runs: const [
        PipelineRun(
          id: 'run-1',
          runNumber: 1,
          branch: 'main',
          status: 'running',
          startedAt: '2026-05-16T10:00:00Z',
        ),
      ],
    );
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    await controller.initialize();

    await tester.pumpWidget(_wrap(controller));

    final stopButton = tester.widget<TextButton>(
      find.descendant(
        of: find.byKey(MonitorRunControls.stopKey),
        matching: find.byType(TextButton),
      ),
    );
    expect(stopButton.onPressed, isNull);
  });

  testWidgets('tapping Stop shows a confirmation before cancelling the run',
      (tester) async {
    final service = _FakeMonitorServiceWithRunControl(
      runs: const [
        PipelineRun(
          id: 'run-1',
          runNumber: 1,
          branch: 'main',
          status: 'running',
          startedAt: '2026-05-16T10:00:00Z',
        ),
      ],
    );
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    await controller.initialize();

    await tester.pumpWidget(_wrap(controller));

    await tester.tap(find.descendant(
      of: find.byKey(MonitorRunControls.stopKey),
      matching: find.byType(TextButton),
    ));
    await tester.pumpAndSettle();

    // Cancelling has not happened yet -- the confirm dialog is showing.
    expect(service.cancelledRunIds, isEmpty);
    expect(find.text('Stop this run?'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Stop'));
    await tester.pumpAndSettle();

    expect(service.cancelledRunIds, ['run-1']);
  });

  testWidgets('dismissing the Stop confirmation does not cancel the run',
      (tester) async {
    final service = _FakeMonitorServiceWithRunControl(
      runs: const [
        PipelineRun(
          id: 'run-1',
          runNumber: 1,
          branch: 'main',
          status: 'running',
          startedAt: '2026-05-16T10:00:00Z',
        ),
      ],
    );
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    await controller.initialize();

    await tester.pumpWidget(_wrap(controller));

    await tester.tap(find.descendant(
      of: find.byKey(MonitorRunControls.stopKey),
      matching: find.byType(TextButton),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();

    expect(service.cancelledRunIds, isEmpty);
  });

  testWidgets('tapping Run opens the pipeline launcher dialog', (tester) async {
    final service = _FakeMonitorServiceWithRunControl();
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl1',
    );
    await controller.initialize();

    await tester.pumpWidget(_wrap(controller));

    await tester.tap(find.descendant(
      of: find.byKey(MonitorRunControls.runKey),
      matching: find.byType(TextButton),
    ));
    // A single pump, not pumpAndSettle: the fake launcher service resolves
    // an empty descriptor list, which the real launcher screen treats as
    // "nothing to collect" and triggers + closes itself immediately (AC-005
    // of REQ-UI-034) -- settling would race past the assertion entirely.
    await tester.pump();

    expect(find.byType(PipelineLauncherScreen), findsOneWidget);
  });

  group('a pipeline that is not user-invocable', () {
    const endedRun = PipelineRun(
      id: 'run-1',
      runNumber: 1,
      branch: 'main',
      status: 'failed',
      startedAt: '2026-05-16T10:00:00Z',
    );

    Future<PipelineMonitorController> monitorWithHistory() async {
      final controller = PipelineMonitorController(
        service: _FakeMonitorServiceWithRunControl(runs: const [endedRun]),
        projectId: 'p1',
        pipelineId: 'pl1',
      );
      await controller.initialize();
      return controller;
    }

    testWidgets('offers no Run or Restart, and a hint names where it starts',
        (tester) async {
      final controller = await monitorWithHistory();

      await tester.pumpWidget(_wrap(controller, pipeline: _helperPipeline));

      expect(find.byKey(MonitorRunControls.restartKey), findsNothing);
      expect(find.byKey(MonitorRunControls.runKey), findsNothing);
      expect(find.byType(PipelineLauncherScreen), findsNothing);
      final hint = tester.widget<Tooltip>(
        find.ancestor(
          of: find.byKey(MonitorRunControls.notInvocableHintKey),
          matching: find.byType(Tooltip),
        ),
      );
      expect(hint.message, AppTooltips.monitor.controlRunNotInvocable);
      expect(hint.message, contains("editor's error banner"));
    });

    testWidgets('the compact overflow menu lists no Restart either',
        (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final controller = await monitorWithHistory();

      await tester.pumpWidget(_wrap(controller, pipeline: _helperPipeline));
      await tester.tap(find.byKey(MonitorRunControls.overflowMenuKey));
      await tester.pumpAndSettle();

      expect(
        find.byKey(MonitorRunControls.overflowItemKey('restart')),
        findsNothing,
      );
      expect(find.byKey(MonitorRunControls.notInvocableHintKey), findsOneWidget);
    });

    test('canLaunch, which also gates the F5 shortcut, refuses it', () async {
      final controller = await monitorWithHistory();

      expect(MonitorRunControls.canLaunch(controller, _helperPipeline), isFalse);
      expect(MonitorRunControls.canLaunch(controller, _testPipeline), isTrue);
    });

    testWidgets('a user-invocable pipeline with the same history keeps Restart',
        (tester) async {
      final controller = await monitorWithHistory();

      await tester.pumpWidget(_wrap(controller));

      final restart = tester.widget<TextButton>(
        find.descendant(
          of: find.byKey(MonitorRunControls.restartKey),
          matching: find.byType(TextButton),
        ),
      );
      expect(restart.onPressed, isNotNull);
      expect(find.byKey(MonitorRunControls.notInvocableHintKey), findsNothing);
    });
  });
}
