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

import 'package:artalized_ui/src/connection/live_connection.dart';
import 'package:artalized_ui/src/models/project.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_api_service.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_controller.dart';
import 'package:artalized_ui/src/running/running_pipelines_controller.dart';
import 'package:artalized_ui/src/shell/workbench_preferences.dart';
import 'package:artalized_ui/src/shell/workbench_run_row.dart';
import 'package:artalized_ui/src/shell/workbench_runs_document.dart';
import 'package:artalized_ui/src/shell/workbench_page_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/paged_overview_api.dart';
import 'support/workbench_run_fakes.dart';

const _project = Project(
  id: 'proj-1',
  name: 'Project One',
  workspacePath: '/tmp/proj-1',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'active',
);

class _DroppingOverviewApi extends FakeOverviewApi with LiveConnectionSource {
  _DroppingOverviewApi()
    : super(
        pipelines: [fixturePipeline('alpha')],
        terminal: [
          RunningRunSummary(
            pipelineId: 'alpha',
            run: fixtureRun('run-done', 1, 'completed', '2026-01-01T00:01:00Z'),
          ),
        ],
      );

  final states = StreamController<LiveConnectionState>.broadcast();

  @override
  Stream<LiveConnectionState> get connectionStates => states.stream;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> pumpDocument(
    WidgetTester tester,
    RunningPipelinesController running,
    PipelineOverviewController overview,
  ) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<RunningPipelinesController>.value(
            value: running,
          ),
          ChangeNotifierProvider<PipelineOverviewController>.value(
            value: overview,
          ),
          ChangeNotifierProvider<WorkbenchPageController>(
            create: (_) => WorkbenchPageController(
              projectId: _project.id,
              preferences: WorkbenchPreferences(),
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: WorkbenchRunsDocument())),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pumpSeeded(WidgetTester tester) async {
    final seeded = await seedRunControllers(
      _project,
      () => tester.pump(Duration.zero),
    );
    await pumpDocument(tester, seeded.running, seeded.overview);
  }

  Set<String> renderedRunIds(WidgetTester tester) => {
    for (final row in tester.widgetList<WorkbenchRunRow>(
      find.byType(WorkbenchRunRow),
    ))
      row.runId,
  };

  Future<void> selectStatus(
    WidgetTester tester,
    RunsStatusFilter filter,
  ) async {
    await tester.tap(
      find.byKey(WorkbenchRunsDocument.statusFilterKey(filter.name)),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('renders every run as a WorkbenchRunRow, newest first', (
    tester,
  ) async {
    await pumpSeeded(tester);

    final rows = tester
        .widgetList<WorkbenchRunRow>(find.byType(WorkbenchRunRow))
        .toList();
    expect(rows.map((row) => row.runId), [
      'run-stop',
      'run-bad',
      'run-done',
      'run-plain',
      'run-hitl',
    ]);
    expect(rows.map((row) => row.runNumber), [5, 4, 3, 2, 1]);
    expect(find.byKey(WorkbenchRunsDocument.headerKey), findsOneWidget);
    expect(find.text('#5'), findsOneWidget);
    expect(find.text('5 runs'), findsOneWidget);
  });

  testWidgets(
    'REQ-BUG-037: after a reconnect every row shows the relative time of its '
    'recorded start, ordered by that start, on every rebuild',
    (tester) async {
      String ago(Duration age) => DateTime.now()
          .toUtc()
          .subtract(age + const Duration(minutes: 1))
          .toIso8601String();
      final startedThreeHoursAgo = ago(const Duration(hours: 3));
      final startedFiveHoursAgo = ago(const Duration(hours: 5));
      final startedOneHourAgo = ago(const Duration(hours: 1));

      final runningApi = FakeRunningApi(
        pipelinesByProject: {
          _project.id: [fixturePipeline('alpha')],
        },
      );
      final overviewApi = FakeOverviewApi(
        pipelines: [fixturePipeline('alpha')],
        terminal: [
          RunningRunSummary(
            pipelineId: 'alpha',
            run: fixtureRun('run-a', 1, 'completed', startedThreeHoursAgo),
          ),
          RunningRunSummary(
            pipelineId: 'alpha',
            run: fixtureRun('run-b', 2, 'failed', startedFiveHoursAgo),
          ),
        ],
      );
      final running = RunningPipelinesController(api: runningApi);
      await running.setProjects([_project]);
      await tester.pump(Duration.zero);
      final overview = PipelineOverviewController(
        projectId: _project.id,
        api: overviewApi,
      );
      await overview.initialize();

      // The first poll after the reconnect reports every existing run, ended
      // hours ago, and each frame carries the run's recorded times.
      void firstPoll() {
        for (final frame in [
          RunStateChange(
            runId: 'run-a',
            pipelineId: 'alpha',
            status: 'completed',
            projectId: _project.id,
            runNumber: 1,
            startedAt: startedThreeHoursAgo,
            endedAt: startedThreeHoursAgo,
          ),
          RunStateChange(
            runId: 'run-b',
            pipelineId: 'alpha',
            status: 'failed',
            projectId: _project.id,
            runNumber: 2,
            startedAt: startedFiveHoursAgo,
            endedAt: startedFiveHoursAgo,
          ),
          RunStateChange(
            runId: 'run-c',
            pipelineId: 'alpha',
            status: 'failed',
            projectId: _project.id,
            runNumber: 3,
            startedAt: startedOneHourAgo,
            endedAt: startedOneHourAgo,
          ),
        ]) {
          runningApi.emitRunState(frame);
          overviewApi.emitRunState(frame);
        }
      }

      firstPoll();
      await tester.pump(Duration.zero);
      await pumpDocument(tester, running, overview);

      void expectRecordedHistory() {
        final rows = tester
            .widgetList<WorkbenchRunRow>(find.byType(WorkbenchRunRow))
            .toList();
        expect(rows.map((row) => row.runId), ['run-c', 'run-a', 'run-b']);
        expect(rows.map((row) => row.startedAt), [
          startedOneHourAgo,
          startedThreeHoursAgo,
          startedFiveHoursAgo,
        ]);
        expect(find.text('1h ago'), findsOneWidget);
        expect(find.text('3h ago'), findsOneWidget);
        expect(find.text('5h ago'), findsOneWidget);
      }

      expectRecordedHistory();

      // Rebuilding the list, even after the same frames arrive again, never
      // moves a run's start time.
      firstPoll();
      await tester.pump(Duration.zero);
      await pumpDocument(tester, running, overview);
      expectRecordedHistory();
    },
  );

  testWidgets('each status filter yields the expected subset', (tester) async {
    await pumpSeeded(tester);

    await selectStatus(tester, RunsStatusFilter.active);
    expect(renderedRunIds(tester), {'run-hitl', 'run-plain'});

    await selectStatus(tester, RunsStatusFilter.needsYou);
    expect(renderedRunIds(tester), {'run-hitl'});

    await selectStatus(tester, RunsStatusFilter.succeeded);
    expect(renderedRunIds(tester), {'run-done'});

    await selectStatus(tester, RunsStatusFilter.failed);
    expect(renderedRunIds(tester), {'run-bad'});

    await selectStatus(tester, RunsStatusFilter.cancelled);
    expect(renderedRunIds(tester), {'run-stop'});

    await selectStatus(tester, RunsStatusFilter.all);
    expect(renderedRunIds(tester).length, 5);
  });

  testWidgets('pipeline filter narrows and combines with status', (
    tester,
  ) async {
    await pumpSeeded(tester);

    await tester.tap(find.byKey(WorkbenchRunsDocument.pipelineFilterKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('beta').last);
    await tester.pumpAndSettle();
    expect(renderedRunIds(tester), {'run-plain', 'run-bad'});

    await selectStatus(tester, RunsStatusFilter.failed);
    expect(renderedRunIds(tester), {'run-bad'});
  });

  testWidgets('filtered-empty state offers Clear filters', (tester) async {
    await pumpSeeded(tester);

    await tester.tap(find.byKey(WorkbenchRunsDocument.pipelineFilterKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('beta').last);
    await tester.pumpAndSettle();
    await selectStatus(tester, RunsStatusFilter.cancelled);

    expect(find.byKey(WorkbenchRunsDocument.filteredEmptyKey), findsOneWidget);
    expect(find.byKey(WorkbenchRunsDocument.emptyKey), findsNothing);
    expect(find.text('No runs match these filters'), findsOneWidget);

    await tester.tap(find.text('Clear filters'));
    await tester.pumpAndSettle();
    expect(renderedRunIds(tester).length, 5);
  });

  testWidgets('no runs at all shows the Browse pipelines empty state', (
    tester,
  ) async {
    final running = RunningPipelinesController(api: FakeRunningApi());
    await running.setProjects([_project]);
    await tester.pump(Duration.zero);
    final overview = PipelineOverviewController(
      projectId: _project.id,
      api: FakeOverviewApi(),
    );
    await overview.initialize();

    await pumpDocument(tester, running, overview);

    expect(find.byKey(WorkbenchRunsDocument.emptyKey), findsOneWidget);
    expect(find.text('Browse pipelines'), findsOneWidget);
  });

  testWidgets('a run present in both sources renders once, as terminal', (
    tester,
  ) async {
    final seeded = await seedRunControllers(
      _project,
      () => tester.pump(Duration.zero),
    );
    // run-plain is live in the running controller; also report it terminal.
    final overview = PipelineOverviewController(
      projectId: _project.id,
      api: FakeOverviewApi(
        pipelines: [fixturePipeline('beta')],
        terminal: [
          RunningRunSummary(
            pipelineId: 'beta',
            run: fixtureRun(
              'run-plain',
              2,
              'completed',
              '2026-01-01T00:02:00Z',
            ),
          ),
        ],
      ),
    );
    await overview.initialize();

    await pumpDocument(tester, seeded.running, overview);

    final rows = tester
        .widgetList<WorkbenchRunRow>(find.byType(WorkbenchRunRow))
        .where((row) => row.runId == 'run-plain')
        .toList();
    expect(rows, hasLength(1));
    expect(rows.single.status, 'completed');
  });

  testWidgets(
    'shows a connection error with retry instead of a never-ending skeleton',
    (tester) async {
      final api = FakeRunningApi(
        pipelinesByProject: {
          _project.id: [fixturePipeline('alpha')],
        },
        runsByPipeline: {
          'alpha': [fixtureRun('run-a', 1, 'running', '2026-01-01T00:01:00Z')],
        },
      )..initializeError = Exception('connection refused');
      final running = RunningPipelinesController(api: api);
      await running.setProjects([_project]);
      final overview = PipelineOverviewController(
        projectId: _project.id,
        api: FakeOverviewApi(pipelines: [fixturePipeline('alpha')]),
      );
      await overview.initialize();

      await pumpDocument(tester, running, overview);

      expect(find.byKey(WorkbenchRunsDocument.loadingKey), findsNothing);
      expect(find.byKey(WorkbenchRunsDocument.errorKey), findsOneWidget);

      api.initializeError = null;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(find.byKey(WorkbenchRunsDocument.errorKey), findsNothing);
      expect(renderedRunIds(tester), {'run-a'});
    },
  );

  testWidgets('says the list may be out of date while the connection is down '
      'or reconnecting', (tester) async {
    final api = _DroppingOverviewApi();
    final overview = PipelineOverviewController(
      projectId: _project.id,
      api: api,
    );
    await overview.initialize();
    final running = RunningPipelinesController(api: FakeRunningApi());
    await running.setProjects([_project]);
    await pumpDocument(tester, running, overview);
    final notice = find.byKey(WorkbenchRunsDocument.disconnectedKey);
    expect(notice, findsNothing);

    for (final state in [
      LiveConnectionState.disconnected,
      LiveConnectionState.reconnecting,
    ]) {
      api.states.add(state);
      await tester.pumpAndSettle();
      expect(notice, findsOneWidget);
      expect(find.textContaining('may be out of date'), findsOneWidget);
      expect(renderedRunIds(tester), {'run-done'});
    }

    api.states.add(LiveConnectionState.connected);
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
  });

  testWidgets('loads further pages and never shows the loaded count as the '
      'total', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final overview = PipelineOverviewController(
      projectId: _project.id,
      api: PagedOverviewApi(),
    );
    await overview.initialize();
    final running = RunningPipelinesController(api: FakeRunningApi());
    await running.setProjects([_project]);
    await pumpDocument(tester, running, overview);
    String count() => tester
        .widget<Text>(find.byKey(WorkbenchRunsDocument.countKey))
        .data!;
    expect(count(), '20+ runs');

    await tester.tap(find.byKey(WorkbenchRunsDocument.loadMoreKey));
    await tester.pumpAndSettle();

    expect(count(), '22 runs');
    expect(find.byKey(WorkbenchRunsDocument.loadMoreKey), findsNothing);
    await tester.scrollUntilVisible(
      find.byKey(WorkbenchRunsDocument.rowKey('run-1')),
      400,
      scrollable: find.descendant(
        of: find.byKey(WorkbenchRunsDocument.listKey),
        matching: find.byType(Scrollable),
      ),
    );
  });
}
