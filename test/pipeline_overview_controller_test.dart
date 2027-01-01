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

import 'package:artalized_ui/src/models/pipeline.dart';
import 'package:artalized_ui/src/models/pipeline_run.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_api_service.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_controller.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('PipelineOverviewController', () {
    test('initial load populates available + running, sorted alphabetically '
        'when sort mode is alphabetical', () async {
      final api = _FakeApi(
        pipelines: [
          _pipe('p2', 'beta'),
          _pipe('p1', 'alpha'),
          _pipe('p3', 'gamma', userInvocable: false),
        ],
        running: [
          _running('p2', 'run-9999aaaa'),
        ],
      );
      SharedPreferences.setMockInitialValues(<String, Object>{
        'pipeline_overview/proj-1':
            '{"sortMode":"alphabetical","manualOrder":[],"showNonInvocable":false}',
      });
      final controller = PipelineOverviewController(
        projectId: 'proj-1',
        api: api,
      );
      await controller.initialize();

      expect(controller.isLoading, isFalse);
      expect(controller.error, isNull);
      // p3 hidden because userInvocable=false; alphabetical p1 then p2.
      expect(
        controller.displayedAvailable.map((p) => p.id).toList(),
        ['p1', 'p2'],
      );
      expect(controller.runningRuns, hasLength(1));
      expect(controller.runningRuns.first.shortRunId, '9999aaaa');
    });

    test('toggleShowNonInvocable reveals filtered pipelines and persists',
        () async {
      final api = _FakeApi(
        pipelines: [
          _pipe('p1', 'alpha'),
          _pipe('p2', 'beta', userInvocable: false),
        ],
      );
      final controller = PipelineOverviewController(
        projectId: 'proj-1',
        api: api,
      );
      await controller.initialize();
      expect(controller.displayedAvailable.map((p) => p.id), ['p1']);

      await controller.toggleShowNonInvocable();
      expect(
        controller.displayedAvailable.map((p) => p.id).toSet(),
        {'p1', 'p2'},
      );

      // Persist round-trip.
      final prefs = PipelineOverviewPreferences();
      final stored = await prefs.load('proj-1');
      expect(stored.showNonInvocable, isTrue);
    });

    test('reorderManual updates and persists manual order', () async {
      final api = _FakeApi(pipelines: [
        _pipe('p1', 'alpha'),
        _pipe('p2', 'beta'),
        _pipe('p3', 'gamma'),
      ]);
      final controller = PipelineOverviewController(
        projectId: 'proj-1',
        api: api,
      );
      await controller.initialize();
      expect(controller.sortMode, PipelineSortMode.manual);
      // Before any drag, manual order is empty -> falls back to alphabetical.
      expect(
        controller.displayedAvailable.map((p) => p.id).toList(),
        ['p1', 'p2', 'p3'],
      );

      // Drag p1 (index 0) past p3 (target index 3 -> compensated to 2).
      await controller.reorderManual(0, 3);
      expect(
        controller.displayedAvailable.map((p) => p.id).toList(),
        ['p2', 'p3', 'p1'],
      );

      final prefs = PipelineOverviewPreferences();
      final stored = await prefs.load('proj-1');
      expect(stored.manualOrder, ['p2', 'p3', 'p1']);
    });

    test('setSortMode switches order and persists', () async {
      final api = _FakeApi(pipelines: [
        _pipe('p2', 'beta'),
        _pipe('p1', 'alpha'),
      ]);
      final controller = PipelineOverviewController(
        projectId: 'proj-1',
        api: api,
      );
      await controller.initialize();
      // Manual + empty order -> alphabetical fallback.
      expect(controller.displayedAvailable.first.id, 'p1');
      await controller.setSortMode(PipelineSortMode.alphabetical);
      expect(controller.sortMode, PipelineSortMode.alphabetical);
      expect(controller.displayedAvailable.first.id, 'p1');

      final prefs = PipelineOverviewPreferences();
      final stored = await prefs.load('proj-1');
      expect(stored.sortMode, PipelineSortMode.alphabetical);
    });

    test('refreshPipelines re-fetches and exposes newly-registered pipelines',
        () async {
      final api = _FakeApi(pipelines: [_pipe('p1', 'alpha')]);
      final controller = PipelineOverviewController(
        projectId: 'proj-1',
        api: api,
      );
      await controller.initialize();
      expect(controller.allPipelines.map((p) => p.id).toList(), ['p1']);

      var notified = false;
      controller.addListener(() => notified = true);
      api.pipelines = [_pipe('p1', 'alpha'), _pipe('p2', 'beta')];
      await controller.refreshPipelines();

      expect(
        controller.allPipelines.map((p) => p.id).toSet(),
        {'p1', 'p2'},
      );
      expect(notified, isTrue);
    });

    test('refreshPipelines keeps the prior list and stays error-free on a '
        'failing request', () async {
      final api = _FakeApi(pipelines: [_pipe('p1', 'alpha')]);
      final controller = PipelineOverviewController(
        projectId: 'proj-1',
        api: api,
      );
      await controller.initialize();

      api.failNextListPipelines = true;
      await controller.refreshPipelines();

      expect(controller.allPipelines.map((p) => p.id).toList(), ['p1']);
      expect(controller.error, isNull);
    });

    test('run_state_changed broadcasts add and remove running runs', () async {
      final api = _FakeApi(pipelines: [_pipe('p1', 'alpha')]);
      final controller = PipelineOverviewController(
        projectId: 'proj-1',
        api: api,
      );
      await controller.initialize();
      expect(controller.runningRuns, isEmpty);

      api.emitRunState(const RunStateChange(
        runId: 'run-aaaa',
        pipelineId: 'p1',
        status: 'running',
      ));
      await Future<void>.delayed(Duration.zero);
      expect(controller.runningRuns, hasLength(1));
      expect(controller.runningRuns.first.run.id, 'run-aaaa');

      api.emitRunState(const RunStateChange(
        runId: 'run-aaaa',
        pipelineId: 'p1',
        status: 'completed',
      ));
      await Future<void>.delayed(Duration.zero);
      expect(controller.runningRuns, isEmpty);
    });

    test('node_run_state_changed running broadcast sets current node name',
        () async {
      final api = _FakeApi(
        pipelines: [_pipe('p1', 'alpha')],
        running: [_running('p1', 'run-aaaa')],
      );
      final controller = PipelineOverviewController(
        projectId: 'proj-1',
        api: api,
      );
      await controller.initialize();
      expect(controller.runningRuns.first.currentNodeName, '');

      api.emitNodeRunState(const NodeRunStateChange(
        runId: 'run-aaaa',
        nodeRunId: 'nr-1',
        nodeId: 'build',
        nodeName: 'Build the thing',
        status: 'running',
      ));
      await Future<void>.delayed(Duration.zero);
      expect(controller.runningRuns.first.currentNodeName, 'Build the thing');

      api.emitNodeRunState(const NodeRunStateChange(
        runId: 'run-aaaa',
        nodeRunId: 'nr-1',
        nodeId: 'build',
        nodeName: 'Build the thing',
        status: 'succeeded',
      ));
      await Future<void>.delayed(Duration.zero);
      expect(controller.runningRuns.first.currentNodeName, '');
    });

    test('initial load populates recentTerminalRuns, newest first', () async {
      final api = _FakeApi(
        pipelines: [_pipe('p1', 'alpha')],
        terminal: [
          _terminal('p1', 'run-older', startedAt: '2026-01-01T00:00:00Z'),
          _terminal('p1', 'run-newer', startedAt: '2026-01-02T00:00:00Z'),
        ],
      );
      final controller = PipelineOverviewController(
        projectId: 'proj-1',
        api: api,
      );
      await controller.initialize();

      expect(
        controller.recentTerminalRuns.map((v) => v.run.id).toList(),
        ['run-newer', 'run-older'],
      );
    });

    test(
        'a run_state_changed transition to a terminal status moves the run '
        'from runningRuns into recentTerminalRuns', () async {
      final api = _FakeApi(
        pipelines: [_pipe('p1', 'alpha')],
        running: [_running('p1', 'run-aaaa')],
      );
      final controller = PipelineOverviewController(
        projectId: 'proj-1',
        api: api,
      );
      await controller.initialize();
      expect(controller.runningRuns, hasLength(1));
      expect(controller.recentTerminalRuns, isEmpty);

      api.emitRunState(const RunStateChange(
        runId: 'run-aaaa',
        pipelineId: 'p1',
        status: 'failed',
      ));
      await Future<void>.delayed(Duration.zero);

      expect(controller.runningRuns, isEmpty);
      expect(controller.recentTerminalRuns, hasLength(1));
      expect(controller.recentTerminalRuns.first.run.id, 'run-aaaa');
      expect(controller.recentTerminalRuns.first.run.status, 'failed');
    });

    test(
        'REQ-BUG-037: a terminal frame for a run already listed as a recent '
        'terminal run keeps that run\'s recorded start time', () async {
      final api = _FakeApi(
        pipelines: [_pipe('p1', 'alpha')],
        terminal: [
          _terminal('p1', 'run-old', startedAt: '2026-01-01T00:00:00Z'),
        ],
      );
      final controller = PipelineOverviewController(
        projectId: 'proj-1',
        api: api,
      );
      await controller.initialize();

      // The first poll after a reconnect re-reports every existing run.
      api.emitRunState(const RunStateChange(
        runId: 'run-old',
        pipelineId: 'p1',
        status: 'completed',
        startedAt: '2026-01-01T00:00:00Z',
        endedAt: '2026-01-01T00:05:00Z',
      ));
      await Future<void>.delayed(Duration.zero);

      final run = controller.recentTerminalRuns.single.run;
      expect(run.startedAt, '2026-01-01T00:00:00Z');
      expect(run.endedAt, '2026-01-01T00:05:00Z');
    });

    test(
        'REQ-BUG-037: a terminal frame without times for a listed run keeps '
        'the listed run\'s recorded times and never reads the clock',
        () async {
      final api = _FakeApi(
        pipelines: [_pipe('p1', 'alpha')],
        terminal: [
          _terminal('p1', 'run-old', startedAt: '2026-01-01T00:00:00Z'),
        ],
      );
      final controller = PipelineOverviewController(
        projectId: 'proj-1',
        api: api,
      );
      await controller.initialize();

      api.emitRunState(const RunStateChange(
        runId: 'run-old',
        pipelineId: 'p1',
        status: 'completed',
      ));
      await Future<void>.delayed(Duration.zero);

      final run = controller.recentTerminalRuns.single.run;
      expect(run.startedAt, '2026-01-01T00:00:00Z');
      expect(run.endedAt, '2026-01-01T00:00:00Z');
    });

    test(
        'REQ-BUG-037: a terminal frame for an unknown run shows the frame\'s '
        'start and end times', () async {
      final api = _FakeApi(pipelines: [_pipe('p1', 'alpha')]);
      final controller = PipelineOverviewController(
        projectId: 'proj-1',
        api: api,
      );
      await controller.initialize();

      api.emitRunState(const RunStateChange(
        runId: 'run-unknown',
        pipelineId: 'p1',
        status: 'failed',
        startedAt: '2026-01-02T10:00:00Z',
        endedAt: '2026-01-02T10:07:00Z',
      ));
      await Future<void>.delayed(Duration.zero);

      final run = controller.recentTerminalRuns.single.run;
      expect(run.startedAt, '2026-01-02T10:00:00Z');
      expect(run.endedAt, '2026-01-02T10:07:00Z');
    });

    test(
        'REQ-BUG-037: a running frame for an unknown run shows the frame\'s '
        'start time, and a frame without one leaves it unset', () async {
      final api = _FakeApi(pipelines: [_pipe('p1', 'alpha')]);
      final controller = PipelineOverviewController(
        projectId: 'proj-1',
        api: api,
      );
      await controller.initialize();

      api.emitRunState(const RunStateChange(
        runId: 'run-with-time',
        pipelineId: 'p1',
        status: 'running',
        startedAt: '2026-01-02T10:00:00Z',
      ));
      api.emitRunState(const RunStateChange(
        runId: 'run-no-time',
        pipelineId: 'p1',
        status: 'running',
      ));
      await Future<void>.delayed(Duration.zero);

      final byId = {
        for (final view in controller.runningRuns) view.run.id: view.run,
      };
      expect(byId['run-with-time']!.startedAt, '2026-01-02T10:00:00Z');
      expect(byId['run-no-time']!.startedAt, isEmpty);
    });

    test(
        'a run_state_changed broadcast with a non-terminal, non-running '
        'status (e.g. a freshly created run\'s "pending") does not appear '
        'in recentTerminalRuns (bug-001)', () async {
      final api = _FakeApi(pipelines: [_pipe('p1', 'alpha')]);
      final controller = PipelineOverviewController(
        projectId: 'proj-1',
        api: api,
      );
      await controller.initialize();
      expect(controller.runningRuns, isEmpty);
      expect(controller.recentTerminalRuns, isEmpty);

      api.emitRunState(const RunStateChange(
        runId: 'run-aaaa',
        pipelineId: 'p1',
        status: 'pending',
      ));
      await Future<void>.delayed(Duration.zero);

      expect(controller.runningRuns, isEmpty);
      expect(controller.recentTerminalRuns, isEmpty);
    });

    test(
        'live terminal transitions are all kept, so loaded history is never '
        'trimmed away', () async {
      // REQ-BUG-039: more than one history page of runs ending live.
      final api = _FakeApi(
        pipelines: [_pipe('p1', 'alpha')],
        running: [
          for (var i = 0; i < 21; i++)
            _running(
              'p1',
              'run-$i',
              startedAt: '2026-01-01T${i.toString().padLeft(2, '0')}:00:00Z',
            ),
        ],
      );
      final controller = PipelineOverviewController(
        projectId: 'proj-1',
        api: api,
      );
      await controller.initialize();
      expect(controller.runningRuns, hasLength(21));

      for (var i = 0; i < 21; i++) {
        api.emitRunState(RunStateChange(
          runId: 'run-$i',
          pipelineId: 'p1',
          status: 'completed',
        ));
      }
      await Future<void>.delayed(Duration.zero);

      expect(controller.recentTerminalRuns, hasLength(21));
      expect(
        controller.recentTerminalRuns.map((v) => v.run.id),
        contains('run-0'),
      );
    });

    test('filterQuery narrows displayedAvailable by name and pack label, '
        'case-insensitively', () async {
      final api = _FakeApi(
        pipelines: [
          _pipe('p1', 'Alpha', pack: 'artalized/demo'),
          _pipe('p2', 'Beta', pack: 'artalized/reference'),
          _pipe('p3', 'Gamma'),
        ],
      );
      final controller = PipelineOverviewController(
        projectId: 'proj-1',
        api: api,
      );
      await controller.initialize();

      // Empty query matches everything, including the null-pack pipeline.
      expect(
        controller.displayedAvailable.map((p) => p.id).toSet(),
        {'p1', 'p2', 'p3'},
      );

      // Matches on name, case-insensitively.
      controller.setFilterQuery('ALPHA');
      expect(
        controller.displayedAvailable.map((p) => p.id).toList(),
        ['p1'],
      );

      // Matches on pack label, case-insensitively.
      controller.setFilterQuery('reference');
      expect(
        controller.displayedAvailable.map((p) => p.id).toList(),
        ['p2'],
      );

      // A pipeline with a null pack never matches a non-empty query on pack.
      controller.setFilterQuery('demo');
      expect(
        controller.displayedAvailable.map((p) => p.id).toList(),
        ['p1'],
      );

      // No match at all.
      controller.setFilterQuery('nonexistent');
      expect(controller.displayedAvailable, isEmpty);

      // Clearing the query restores every pipeline.
      controller.setFilterQuery('');
      expect(
        controller.displayedAvailable.map((p) => p.id).toSet(),
        {'p1', 'p2', 'p3'},
      );
    });

    test('lastRunFor returns the newest run across running and terminal '
        'maps, and null when none is known', () async {
      final api = _FakeApi(
        pipelines: [_pipe('p1', 'alpha'), _pipe('p2', 'beta')],
        running: [
          _running('p1', 'run-running',
              startedAt: '2026-01-01T00:00:00Z'),
        ],
        terminal: [
          _terminal('p1', 'run-terminal-old',
              startedAt: '2025-12-31T00:00:00Z'),
          _terminal('p1', 'run-terminal-new',
              startedAt: '2026-01-02T00:00:00Z'),
        ],
      );
      final controller = PipelineOverviewController(
        projectId: 'proj-1',
        api: api,
      );
      await controller.initialize();

      // The newest terminal run postdates the single running run.
      expect(controller.lastRunFor('p1')?.id, 'run-terminal-new');
      expect(controller.lastRunFor('p2'), isNull);
    });

    test('projectedRunNumberFor is max(runNumber) + 1 across running and '
        'terminal maps, ignoring runNumber 0 placeholders, and 1 when no '
        'run is known', () async {
      final api = _FakeApi(
        pipelines: [
          _pipe('p1', 'alpha'),
          _pipe('p2', 'beta'),
          _pipe('p3', 'gamma'),
        ],
        running: [
          _running('p1', 'run-running', runNumber: 3),
          // A runNumber:0 placeholder must not peg the projection at 1.
          _running('p2', 'run-placeholder', runNumber: 0),
        ],
        terminal: [
          _terminal('p1', 'run-terminal', runNumber: 5),
        ],
      );
      final controller = PipelineOverviewController(
        projectId: 'proj-1',
        api: api,
      );
      await controller.initialize();

      // Highest across running (3) and terminal (5) is 5, so projects to 6.
      expect(controller.projectedRunNumberFor('p1'), 6);
      // Only a runNumber:0 placeholder is known; ignored, so projects to 1.
      expect(controller.projectedRunNumberFor('p2'), 1);
      // No run known at all.
      expect(controller.projectedRunNumberFor('p3'), 1);
    });
  });
}

Pipeline _pipe(
  String id,
  String name, {
  bool userInvocable = true,
  String? pack,
}) =>
    Pipeline(
      id: id,
      pipelineConfig: '$name.yaml',
      status: 'registered',
      userInvocable: userInvocable,
      pack: pack,
    );

RunningRunSummary _running(
  String pipelineId,
  String runId, {
  String startedAt = '2026-01-01T00:00:00Z',
  int runNumber = 1,
}) =>
    RunningRunSummary(
      pipelineId: pipelineId,
      run: PipelineRun(
        id: runId,
        runNumber: runNumber,
        branch: 'main',
        status: 'running',
        startedAt: startedAt,
      ),
    );

RunningRunSummary _terminal(
  String pipelineId,
  String runId, {
  String startedAt = '2026-01-01T00:00:00Z',
  String status = 'completed',
  int runNumber = 1,
}) =>
    RunningRunSummary(
      pipelineId: pipelineId,
      run: PipelineRun(
        id: runId,
        runNumber: runNumber,
        branch: 'main',
        status: status,
        startedAt: startedAt,
        endedAt: startedAt,
      ),
    );

class _FakeApi implements PipelineOverviewApiService {
  _FakeApi({
    this.pipelines = const [],
    this.running = const [],
    this.terminal = const [],
  });

  List<Pipeline> pipelines;
  final List<RunningRunSummary> running;
  final List<RunningRunSummary> terminal;

  // Lets a test simulate `refreshPipelines()` hitting a failing request.
  bool failNextListPipelines = false;

  final _runStateController = StreamController<RunStateChange>.broadcast();
  final _nodeStateController =
      StreamController<NodeRunStateChange>.broadcast();
  final List<String> subscribedRuns = [];

  void emitRunState(RunStateChange event) => _runStateController.add(event);
  void emitNodeRunState(NodeRunStateChange event) =>
      _nodeStateController.add(event);

  @override
  Future<void> initialize(String projectId) async {}

  @override
  Future<List<Pipeline>> listPipelines() async {
    if (failNextListPipelines) {
      failNextListPipelines = false;
      throw StateError('simulated listPipelines failure');
    }
    return pipelines;
  }

  @override
  Future<List<RunningRunSummary>> listRunningRuns(List<Pipeline> _) async =>
      running;

  @override
  Future<TerminalRunsPage> listTerminalRuns(
    Pipeline pipeline, {
    int page = 0,
  }) async => TerminalRunsPage([
    for (final summary in terminal)
      if (summary.pipelineId == pipeline.id) summary,
  ]);

  @override
  Future<void> subscribeRun(String runId) async {
    subscribedRuns.add(runId);
  }

  @override
  Future<void> unsubscribeRun(String runId) async {}

  @override
  Stream<RunStateChange> get runStateChanges => _runStateController.stream;

  @override
  Stream<NodeRunStateChange> get nodeRunStateChanges =>
      _nodeStateController.stream;

  @override
  void dispose() {
    _runStateController.close();
    _nodeStateController.close();
  }
}
