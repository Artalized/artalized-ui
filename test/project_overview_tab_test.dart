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

// REQ-UI-111: the pinned project overview tab carries every feature the
// retired Pipelines tab and start page offered.

import 'dart:async';

import 'package:artalized_ui/src/demo/demo_services.dart';
import 'package:artalized_ui/src/models/dag_snapshot.dart';
import 'package:artalized_ui/src/models/pipeline.dart';
import 'package:artalized_ui/src/models/pipeline_run.dart';
import 'package:artalized_ui/src/models/project.dart';
import 'package:artalized_ui/src/pipelines/launch_panel.dart';
import 'package:artalized_ui/src/pipelines/pipeline_launcher_api_service.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_api_service.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_controller.dart';
import 'package:artalized_ui/src/pipelines/pipelines_table.dart';
import 'package:artalized_ui/src/running/running_pipelines_api_service.dart';
import 'package:artalized_ui/src/running/running_pipelines_controller.dart';
import 'package:artalized_ui/src/shell/project_overview_tab.dart';
import 'package:artalized_ui/src/shell/workbench_destination.dart';
import 'package:artalized_ui/src/shell/workbench_preferences.dart';
import 'package:artalized_ui/src/shell/workbench_page.dart';
import 'package:artalized_ui/src/shell/workbench_page_controller.dart';
import 'package:artalized_ui/src/worktrees/editor_launch_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _project = Project(
  id: 'proj-1',
  name: 'Project One',
  workspacePath: '/tmp/proj-1',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'active',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  late WorkbenchPageController pageController;

  final invocable = Pipeline(
    id: 'pipe-1',
    pipelineConfig: 'pipe-1.yaml',
    status: 'registered',
    userInvocable: true,
  );
  final internal = Pipeline(
    id: 'pipe-internal',
    pipelineConfig: 'pipe-internal.yaml',
    status: 'registered',
    userInvocable: false,
  );

  Future<PipelineOverviewController> overviewWith(
    List<Pipeline> pipelines, {
    List<RunningRunSummary> terminal = const [],
  }) async {
    final overview = PipelineOverviewController(
      projectId: _project.id,
      api: _FakeOverviewApi(pipelines: pipelines, terminal: terminal),
    );
    await overview.initialize();
    return overview;
  }

  Future<void> pumpOverviewTab(
    WidgetTester tester, {
    required PipelineOverviewController overview,
    bool editorAvailable = true,
    Size size = const Size(1400, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    pageController = WorkbenchPageController(
      projectId: _project.id,
      preferences: WorkbenchPreferences(),
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<Project>.value(value: _project),
          ChangeNotifierProvider<RunningPipelinesController>.value(
            value: RunningPipelinesController(api: _FakeRunningApi()),
          ),
          ChangeNotifierProvider<PipelineOverviewController>.value(
            value: overview,
          ),
          ChangeNotifierProvider<WorkbenchPageController>.value(
            value: pageController,
          ),
          Provider<EditorLaunchServiceFactory>.value(
            value: () => _FakeEditorLaunchService(available: editorAvailable),
          ),
          Provider<PipelineLauncherApiService>.value(
            value: DemoPipelineLauncherApiService(),
          ),
        ],
        child: const MaterialApp(
          home: ProjectOverviewTab(project: _project),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('lists every pipeline in the table with filter and sort', (
    tester,
  ) async {
    final overview = await overviewWith([invocable]);
    await pumpOverviewTab(tester, overview: overview);

    expect(find.byKey(ProjectOverviewTab.filterFieldKey), findsOneWidget);
    expect(find.byKey(ProjectOverviewTab.sortToggleKey), findsOneWidget);
    expect(find.byKey(const ValueKey('available-pipe-1')), findsOneWidget);
  });

  testWidgets('a pipeline from the personal pack source carries a personal badge', (
    tester,
  ) async {
    final personal = Pipeline.fromJson({
      'id': 'pipe-personal',
      'pipeline_config': 'commit-style:pipelines/commit.yaml',
      'status': 'registered',
      'provenance': 'personal',
    });
    final overview = await overviewWith([invocable, personal]);
    await pumpOverviewTab(tester, overview: overview);

    expect(personal.isPersonal, isTrue);
    expect(invocable.isPersonal, isFalse);
    expect(
      find.byKey(PipelinesTable.personalBadgeKey('pipe-personal')),
      findsOneWidget,
    );
    expect(
      find.byKey(PipelinesTable.personalBadgeKey('pipe-1')),
      findsNothing,
    );
  });

  testWidgets('the non-invocable toggle shows and hides internal pipelines', (
    tester,
  ) async {
    final overview = await overviewWith([invocable, internal]);
    await pumpOverviewTab(tester, overview: overview);
    final internalRow = find.byKey(const ValueKey('available-pipe-internal'));
    final wasShowing = internalRow.evaluate().isNotEmpty;

    await tester.tap(find.byKey(ProjectOverviewTab.showNonInvocableToggleKey));
    await tester.pumpAndSettle();

    expect(internalRow.evaluate().isNotEmpty, isNot(wasShowing));
  });

  testWidgets('selecting a pipeline row opens its editor tab', (tester) async {
    final overview = await overviewWith([invocable]);
    await pumpOverviewTab(tester, overview: overview);

    await tester.tap(find.byKey(const ValueKey('available-pipe-1')));
    await tester.pumpAndSettle();

    expect(pageController.activePage?.kind, WorkbenchPageKind.pipelineEditor);
    expect(pageController.activePage?.pipelineId, 'pipe-1');
  });

  testWidgets('a row Run action docks the launch panel beside the table', (
    tester,
  ) async {
    final overview = await overviewWith([invocable]);
    await pumpOverviewTab(tester, overview: overview);

    await tester.tap(find.byKey(ProjectOverviewTab.runPipelineKey).first);
    await tester.pumpAndSettle();

    expect(find.byType(LaunchPanel), findsOneWidget);
    expect(find.byKey(ProjectOverviewTab.availableListKey), findsOneWidget);
  });

  testWidgets('a docked launch panel narrows the table without overflow', (
    tester,
  ) async {
    // Just above the compact breakpoint the docked panel leaves the table
    // too narrow for the labelled toolbar controls.
    final overview = await overviewWith([invocable]);
    await pumpOverviewTab(
      tester,
      overview: overview,
      size: const Size(800, 900),
    );

    await tester.tap(find.byKey(ProjectOverviewTab.runPipelineKey).first);
    await tester.pumpAndSettle();

    expect(find.byType(LaunchPanel), findsOneWidget);
    expect(find.byKey(ProjectOverviewTab.availableListKey), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('on a compact width the launch panel replaces the table', (
    tester,
  ) async {
    final overview = await overviewWith([invocable]);
    await pumpOverviewTab(
      tester,
      overview: overview,
      size: const Size(400, 900),
    );

    await tester.tap(find.byKey(ProjectOverviewTab.runPipelineKey).first);
    await tester.pumpAndSettle();

    expect(find.byType(LaunchPanel), findsOneWidget);
    expect(find.byKey(ProjectOverviewTab.availableListKey), findsNothing);
  });

  testWidgets('a populated last-run cell opens that run monitor tab', (
    tester,
  ) async {
    final overview = await overviewWith(
      [invocable],
      terminal: [_terminal('pipe-1', 'run-done')],
    );
    await pumpOverviewTab(tester, overview: overview);

    await tester.tap(find.byKey(ProjectOverviewTab.lastRunCellKey('pipe-1')));
    await tester.pumpAndSettle();

    expect(pageController.activePage?.kind, WorkbenchPageKind.runMonitor);
    expect(pageController.activePage?.runId, 'run-done');
  });

  testWidgets('New pipeline and Open in IDE are offered', (tester) async {
    final overview = await overviewWith([invocable]);
    await pumpOverviewTab(tester, overview: overview);

    expect(find.byKey(PipelinesTable.newPipelineKey), findsOneWidget);
    await tester.tap(find.byKey(ProjectOverviewTab.openInEditorMenuKey));
    await tester.pumpAndSettle();
    expect(find.byKey(ProjectOverviewTab.openInEditorItemKey), findsOneWidget);
  });

  testWidgets('Open in IDE is absent when the editor launch is unavailable', (
    tester,
  ) async {
    final overview = await overviewWith([invocable]);
    await pumpOverviewTab(tester, overview: overview, editorAvailable: false);

    expect(find.byKey(ProjectOverviewTab.openInEditorMenuKey), findsNothing);
  });

  testWidgets('View all runs shows the Runs destination, not a tab', (
    tester,
  ) async {
    final overview = await overviewWith(const []);
    await pumpOverviewTab(tester, overview: overview);

    await tester.tap(find.byKey(ProjectOverviewTab.viewAllRunsKey));
    await tester.pumpAndSettle();

    expect(pageController.activeDestination, WorkbenchDestination.runs);
    expect(pageController.activePage, isNull);
  });

  testWidgets('a pipeline load failure shows the retry notice in the tab', (
    tester,
  ) async {
    final overview = PipelineOverviewController(
      projectId: _project.id,
      api: _FakeOverviewApi(failListing: true),
    );
    await overview.initialize();
    await pumpOverviewTab(tester, overview: overview);

    expect(find.byKey(ProjectOverviewTab.errorKey), findsOneWidget);
  });
}

class _FakeEditorLaunchService implements EditorLaunchService {
  _FakeEditorLaunchService({required this.available});

  final bool available;

  @override
  Future<bool> isAvailable(String workspacePath) async => available;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

RunningRunSummary _terminal(
  String pipelineId,
  String runId, {
  String startedAt = '2026-01-01T00:00:00Z',
}) => RunningRunSummary(
  pipelineId: pipelineId,
  run: PipelineRun(
    id: runId,
    runNumber: 1,
    branch: 'main',
    status: 'completed',
    startedAt: startedAt,
    endedAt: startedAt,
  ),
);

class _FakeRunningApi implements RunningPipelinesApiService {
  _FakeRunningApi({
    Map<String, List<Pipeline>>? pipelinesByProject,
    Map<String, List<PipelineRun>>? runsByPipeline,
  }) : pipelinesByProject = pipelinesByProject ?? const {},
       runsByPipeline = runsByPipeline ?? const {};

  final Map<String, List<Pipeline>> pipelinesByProject;
  final Map<String, List<PipelineRun>> runsByPipeline;

  final _runStateController = StreamController<RunStateChange>.broadcast();
  final _nodeStateController = StreamController<NodeRunStateChange>.broadcast();

  void emitNodeRunState(NodeRunStateChange event) =>
      _nodeStateController.add(event);

  @override
  Future<void> initialize() async {}

  @override
  Future<void> subscribeProject(String projectId) async {}

  @override
  Future<void> unsubscribeProject(String projectId) async {}

  @override
  Future<List<Pipeline>> listPipelines(String projectId) async =>
      List.of(pipelinesByProject[projectId] ?? const []);

  @override
  Future<List<PipelineRun>> listRunsForPipeline(
    String projectId,
    String pipelineId,
  ) async => List.of(runsByPipeline[pipelineId] ?? const []);

  @override
  Future<List<ProjectRun>> listRunsForProject(
    String projectId, {
    required List<String> statuses,
  }) async => throw ProjectRunListingUnsupported();

  @override
  Future<DagSnapshot> getDag(String runId, String projectId) async =>
      throw UnimplementedError('not exercised by this test');

  @override
  Future<void> subscribeRun(String runId) async {}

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

class _FakeOverviewApi implements PipelineOverviewApiService {
  _FakeOverviewApi({
    this.pipelines = const [],
    this.terminal = const [],
    this.failListing = false,
  });

  final List<Pipeline> pipelines;
  final bool failListing;
  final List<RunningRunSummary> terminal;

  final _runStateController = StreamController<RunStateChange>.broadcast();
  final _nodeStateController = StreamController<NodeRunStateChange>.broadcast();

  @override
  Future<void> initialize(String projectId) async {}

  @override
  Future<List<Pipeline>> listPipelines() async {
    if (failListing) throw Exception('listing failed');
    return pipelines;
  }

  @override
  Future<List<RunningRunSummary>> listRunningRuns(List<Pipeline> _) async =>
      const [];

  @override
  Future<TerminalRunsPage> listTerminalRuns(
    Pipeline pipeline, {
    int page = 0,
  }) async => TerminalRunsPage([
    for (final summary in terminal)
      if (summary.pipelineId == pipeline.id) summary,
  ]);

  @override
  Future<void> subscribeRun(String runId) async {}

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
