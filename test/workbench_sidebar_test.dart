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

import 'package:artalized_ui/src/auth/auth_controller.dart';
import 'package:artalized_ui/src/incidents/incidents_api_service.dart';
import 'package:artalized_ui/src/incidents/incidents_controller.dart';
import 'package:artalized_ui/src/models/incident.dart';
import 'package:artalized_ui/src/models/pipeline.dart';
import 'package:artalized_ui/src/models/project.dart';
import 'package:artalized_ui/src/pipelines/pipeline_api_service.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_controller.dart';
import 'package:artalized_ui/src/projects/project_list_controller.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_api_service.dart'
    show NodeRunStateChange;
import 'package:artalized_ui/src/running/running_pipelines_controller.dart';
import 'package:artalized_ui/src/shell/workbench_activity_controller.dart';
import 'package:artalized_ui/src/shell/workbench_preferences.dart';
import 'package:artalized_ui/src/shell/workbench_run_row.dart';
import 'package:artalized_ui/src/shell/workbench_shell.dart';
import 'package:artalized_ui/src/shell/workbench_project_actions.dart';
import 'package:artalized_ui/src/shell/workbench_sidebar.dart';
import 'package:artalized_ui/src/shell/workbench_page.dart';
import 'package:artalized_ui/src/shell/workbench_page_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../integration_test/helpers/fake_auth_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/workbench_run_fakes.dart';

const _currentProject = Project(
  id: 'proj-1',
  name: 'Current project',
  workspacePath: '/tmp/current',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);
const _otherProject = Project(
  id: 'proj-2',
  name: 'Other project',
  workspacePath: '/tmp/other',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

class _FakeProjectList extends ChangeNotifier implements ProjectListController {
  @override
  List<Project> get projects => const [_currentProject, _otherProject];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeIncidentsApi implements IncidentsApiService {
  @override
  Future<void> initialize() async {}

  @override
  Future<List<Incident>> listIncidents({
    bool? resolved,
    String? pipelineId,
    String? projectId,
  }) async => const [];

  @override
  Future<List<int>> resolveIncidents(
    List<int> incidentIds, {
    required String projectId,
  }) => throw UnimplementedError();

  @override
  Stream<List<int>> get incidentsClosed => const Stream.empty();

  @override
  Stream<Incident> get incidentCreated => const Stream.empty();

  @override
  void dispose() {}
}

class _FakePipelineApi implements PipelineApiService {
  @override
  Future<List<Pipeline>> listPipelines(String projectId) async => const [];
}

class _FakeThreadUnreadSource extends ChangeNotifier
    implements WorkbenchThreadUnreadSource {
  @override
  int get unreadThreadCount => 0;

  @override
  List<WorkbenchRunThread> get threads => const [];

  @override
  bool get isLoaded => true;

  @override
  Future<void> refresh() async {}

  @override
  void markThreadRead(String runId, String threadKey) {}

  @override
  void trackRuns(Iterable<WorkbenchTrackedRun> runs) {}
}

void main() {
  late WorkbenchPageController pageController;
  late FakeRunningApi runningApi;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<void> pumpSidebar(
    WidgetTester tester, {
    VoidCallback? onCollapse,
  }) async {
    final seeded = await seedRunControllers(
      _currentProject,
      () => tester.pump(Duration.zero),
    );
    runningApi = seeded.runningApi;
    final incidents = IncidentsController(
      api: _FakeIncidentsApi(),
      pipelineApi: _FakePipelineApi(),
      projectId: _currentProject.id,
    );
    await incidents.initialize();
    final activity = WorkbenchActivityController(
      runningPipelines: seeded.running,
      incidents: incidents,
      threadUnread: _FakeThreadUnreadSource(),
    );
    pageController = WorkbenchPageController(
      projectId: _currentProject.id,
      preferences: WorkbenchPreferences(),
    );
    addTearDown(pageController.dispose);

    final projectList = _FakeProjectList();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthController>.value(
            value: AuthController(FakeAuthClient()),
          ),
          Provider<WorkbenchProjectActions>.value(
            value: WorkbenchProjectActions(
              projectList: projectList,
              currentProjectId: () => _currentProject.id,
              switchProject: (_) async {},
            ),
          ),
          ChangeNotifierProvider<WorkbenchPageController>.value(
            value: pageController,
          ),
          ChangeNotifierProvider<WorkbenchActivityController>.value(
            value: activity,
          ),
          ChangeNotifierProvider<RunningPipelinesController>.value(
            value: seeded.running,
          ),
          ChangeNotifierProvider<PipelineOverviewController>.value(
            value: seeded.overview,
          ),
          Provider<Project>.value(value: _currentProject),
          ChangeNotifierProvider<ProjectListController>.value(
            value: projectList,
          ),
          Provider<WorkbenchProjectSwitcher>.value(value: (_) async {}),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              child: WorkbenchSidebar(onCollapse: onCollapse),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  String countText(WidgetTester tester, String sectionId) {
    final badge = find.byKey(WorkbenchSidebar.sectionCountKey(sectionId));
    return tester
        .widget<Text>(find.descendant(of: badge, matching: find.byType(Text)))
        .data!;
  }

  void expectCountsMatchRows(
    WidgetTester tester, {
    required int needsYou,
    required int active,
  }) {
    expect(countText(tester, WorkbenchSidebar.needsYouSectionId), '$needsYou');
    expect(countText(tester, WorkbenchSidebar.activeRunsSectionId), '$active');
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is WorkbenchRunRow &&
            widget.key.toString().contains('needs-you-row'),
      ),
      findsNWidgets(needsYou),
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is WorkbenchRunRow &&
            widget.key.toString().contains('sidebar-run-row'),
      ),
      findsNWidgets(active),
    );
  }

  testWidgets('has no Pipelines section and no Test cases rows', (
    tester,
  ) async {
    await pumpSidebar(tester);

    expect(find.text('PIPELINES'), findsNothing);
    expect(find.text('Pipelines'), findsNothing);
    expect(find.text('Test cases'), findsNothing);
    expect(find.text('Open YAML definition'), findsNothing);
  });

  testWidgets('Needs you and Active runs render as WorkbenchRunRows', (
    tester,
  ) async {
    await pumpSidebar(tester);

    expect(
      find.byKey(WorkbenchSidebar.needsYouRowKey('run-hitl', 'Approval')),
      findsOneWidget,
    );
    expect(
      tester.widget(
        find.byKey(WorkbenchSidebar.needsYouRowKey('run-hitl', 'Approval')),
      ),
      isA<WorkbenchRunRow>(),
    );
    expect(
      tester.widget(find.byKey(WorkbenchSidebar.runRowKey('run-plain'))),
      isA<WorkbenchRunRow>(),
    );
    expect(find.text('Active runs'.toUpperCase()), findsOneWidget);
  });

  testWidgets('counts equal rendered rows before and after filtering', (
    tester,
  ) async {
    await pumpSidebar(tester);
    expectCountsMatchRows(tester, needsYou: 1, active: 1);

    await tester.enterText(
      find.byKey(WorkbenchSidebar.searchFieldKey),
      'approval',
    );
    await tester.pumpAndSettle();
    // Node name matches only the Needs you row.
    expectCountsMatchRows(tester, needsYou: 1, active: 0);

    await tester.enterText(find.byKey(WorkbenchSidebar.searchFieldKey), 'beta');
    await tester.pumpAndSettle();
    expectCountsMatchRows(tester, needsYou: 0, active: 1);

    // Run #1 is the waiting run: Needs you only, never Active runs too.
    await tester.enterText(find.byKey(WorkbenchSidebar.searchFieldKey), '#1');
    await tester.pumpAndSettle();
    expectCountsMatchRows(tester, needsYou: 1, active: 0);
  });

  testWidgets('filter with no match shows the empty line', (tester) async {
    await pumpSidebar(tester);

    await tester.enterText(
      find.byKey(WorkbenchSidebar.searchFieldKey),
      'zzz-nothing',
    );
    await tester.pumpAndSettle();

    expect(find.byKey(WorkbenchSidebar.noMatchesKey), findsOneWidget);
    expect(find.text('No matching runs'), findsOneWidget);
    expectCountsMatchRows(tester, needsYou: 0, active: 0);
  });

  testWidgets('Enter opens the first match as a runMonitor tab', (
    tester,
  ) async {
    await pumpSidebar(tester);

    await tester.enterText(find.byKey(WorkbenchSidebar.searchFieldKey), 'beta');
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();

    final tab = pageController.activePage;
    expect(tab?.kind, WorkbenchPageKind.runMonitor);
    expect(tab?.runId, 'run-plain');
  });

  testWidgets('a waiting run is listed under Needs you only', (tester) async {
    await pumpSidebar(tester);

    expect(
      find.byKey(WorkbenchSidebar.needsYouRowKey('run-hitl', 'Approval')),
      findsOneWidget,
    );
    expect(find.byKey(WorkbenchSidebar.runRowKey('run-hitl')), findsNothing);
    expect(find.byKey(WorkbenchSidebar.runRowKey('run-plain')), findsOneWidget);
    expect(
      find.byKey(WorkbenchSidebar.needsYouRowKey('run-plain', 'Approval')),
      findsNothing,
    );
  });

  testWidgets('a run moves between sections live as a wait opens and closes', (
    tester,
  ) async {
    await pumpSidebar(tester);
    expectCountsMatchRows(tester, needsYou: 1, active: 1);

    runningApi.emitNodeRunState(
      const NodeRunStateChange(
        runId: 'run-plain',
        nodeRunId: 'node-run-2',
        nodeId: 'node-2',
        nodeName: 'Review',
        status: 'hitl_needed',
      ),
    );
    await tester.pumpAndSettle();
    expectCountsMatchRows(tester, needsYou: 2, active: 0);
    expect(find.byKey(WorkbenchSidebar.runRowKey('run-plain')), findsNothing);

    runningApi.emitNodeRunState(
      const NodeRunStateChange(
        runId: 'run-plain',
        nodeRunId: 'node-run-2',
        nodeId: 'node-2',
        nodeName: 'Review',
        status: 'running',
      ),
    );
    await tester.pumpAndSettle();
    expectCountsMatchRows(tester, needsYou: 1, active: 1);
    expect(find.byKey(WorkbenchSidebar.runRowKey('run-plain')), findsOneWidget);
  });

  testWidgets('Active runs counts 0 when every live run is waiting', (
    tester,
  ) async {
    await pumpSidebar(tester);
    runningApi.emitNodeRunState(
      const NodeRunStateChange(
        runId: 'run-plain',
        nodeRunId: 'node-run-2',
        nodeId: 'node-2',
        nodeName: 'Review',
        status: 'hitl_needed',
      ),
    );
    await tester.pumpAndSettle();

    expectCountsMatchRows(tester, needsYou: 2, active: 0);
  });

  testWidgets('has no All runs link', (tester) async {
    await pumpSidebar(tester);

    expect(find.text('All runs'), findsNothing);
    expect(find.byIcon(Icons.history), findsNothing);
  });

  testWidgets('the header collapse control is present with its tooltip', (
    tester,
  ) async {
    var collapsed = 0;
    await pumpSidebar(tester, onCollapse: () => collapsed++);

    final control = find.byKey(WorkbenchSidebar.collapseToggleKey);
    expect(control, findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(WorkbenchSidebar.headerKey),
        matching: control,
      ),
      findsOneWidget,
    );
    expect(tester.widget<IconButton>(control).tooltip, 'Collapse sidebar');
    await tester.tap(control);
    expect(collapsed, 1);
  });

  testWidgets('switcher marks only the current project', (tester) async {
    await pumpSidebar(tester);

    await tester.tap(find.byKey(WorkbenchSidebar.switcherKey));
    await tester.pumpAndSettle();

    expect(find.byKey(WorkbenchSidebar.currentProjectMarkKey), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(WorkbenchSidebar.switcherItemKey('proj-1')),
        matching: find.byKey(WorkbenchSidebar.currentProjectMarkKey),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(WorkbenchSidebar.switcherItemKey('proj-2')),
        matching: find.byKey(WorkbenchSidebar.currentProjectMarkKey),
      ),
      findsNothing,
    );
  });
}
