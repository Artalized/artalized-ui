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

// REQ-UI-135: the Projects page's cards -- every field, the owner and home
// rules, the counts, and the narrow and wide layouts. The flows through the
// real app are in integration_test/req_ui_135_test.dart.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../integration_test/helpers/fake_auth_client.dart';
import '../integration_test/helpers/fake_project_api_service.dart';
import '../integration_test/helpers/fake_running_pipelines_api_service.dart';

const _me = 'test-user'; // FakeAuthClient's default userId.

Project _project(
  String id, {
  String? ownerId = _me,
  bool home = false,
  String status = 'idle',
  String? configRoot,
  bool? canModify,
}) => Project(
  id: id,
  name: 'Project $id',
  workspacePath: '/srv/work/$id',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: status,
  ownerId: ownerId,
  home: home,
  configRoot: configRoot,
  canModify: canModify,
);

final _projects = [
  _project('mine', configRoot: '/etc/artalized/mine'),
  _project('home', home: true),
  _project('foreign', ownerId: 'someone-else', status: 'pipeline running'),
  _project('legacy', ownerId: null),
  _project('gone', status: 'orphaned'),
  // What the server says wins over the account that registered the project.
  _project('from-cli', ownerId: 'local-owner', canModify: true),
  _project('refused', canModify: false),
];

class _Harness {
  late WorkbenchPageController tabs;
  late FakeProjectApiService service;
  late FakeRunningPipelinesApiService runs;
  final switched = <String>[];
  String currentId = 'mine';
}

Future<_Harness> _pump(WidgetTester tester, {required double width}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 900);
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(<String, Object>{});

  final harness = _Harness()
    ..service = FakeProjectApiService(initialProjects: _projects)
    ..runs = FakeRunningPipelinesApiService(
      pipelinesByProject: {
        'mine': const [
          Pipeline(id: 'p', pipelineConfig: 'p.yaml', status: 'registered'),
        ],
      },
      runsByPipeline: {
        'p': const [
          PipelineRun(
            id: 'run-1',
            runNumber: 1,
            branch: 'main',
            status: 'running',
            startedAt: '2026-01-01T00:00:00Z',
          ),
        ],
      },
    )
    ..tabs = WorkbenchPageController(
      projectId: 'mine',
      preferences: WorkbenchPreferences(),
    );
  addTearDown(harness.tabs.dispose);
  final auth = AuthController(FakeAuthClient());
  await auth.login();
  final list = ProjectListController(harness.service);
  await list.loadProjects();
  final attention = ProjectAttentionController(
    runningPipelines: RunningPipelinesController(api: harness.runs),
  )..setActiveProject('mine');
  addTearDown(attention.dispose);
  await attention.setProjects(_projects);
  harness.tabs.selectDestination(WorkbenchDestination.projects);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthController>.value(value: auth),
        ChangeNotifierProvider<ProjectListController>.value(value: list),
        ChangeNotifierProvider<WorkbenchPageController>.value(
          value: harness.tabs,
        ),
        Provider<Project>.value(value: _projects.first),
        Provider<WorkbenchProjectActions>.value(
          value: WorkbenchProjectActions(
            projectList: list,
            currentProjectId: () => harness.currentId,
            switchProject: (project) async {
              harness.switched.add(project.id);
              harness.currentId = project.id;
            },
          ),
        ),
      ],
      child: MaterialApp(
        theme: buildAppTheme(),
        home: ProjectAttentionScope(
          controller: attention,
          child: const Scaffold(body: ProjectsPage()),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return harness;
}

String _text(WidgetTester tester, Key key) =>
    tester.widget<Text>(find.byKey(key)).data!;

Future<void> _tap(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

void main() {
  for (final width in [1280.0, 360.0]) {
    testWidgets('lists every project with its details at ${width.toInt()} px', (
      tester,
    ) async {
      await _pump(tester, width: width);

      for (final project in _projects) {
        expect(find.byKey(ProjectsPage.cardKey(project.id)), findsOneWidget);
        expect(find.text(project.name), findsOneWidget);
        expect(
          _text(tester, ProjectsPage.workspaceKey(project.id)),
          project.workspacePath,
        );
        expect(
          _text(tester, ProjectsPage.configRootKey(project.id)),
          project.configRoot,
        );
      }
      expect(_text(tester, ProjectsPage.ownerKey('mine')), 'You');
      expect(_text(tester, ProjectsPage.ownerKey('foreign')), 'someone-else');
      expect(_text(tester, ProjectsPage.ownerKey('legacy')), 'Not recorded');
      expect(_text(tester, ProjectsPage.ownerKey('from-cli')), 'This computer');
      expect(find.byKey(ProjectsPage.homeKey('home')), findsOneWidget);
      expect(find.byKey(ProjectsPage.homeKey('mine')), findsNothing);
      expect(find.byKey(ProjectsPage.currentKey('mine')), findsOneWidget);
      expect(find.byKey(ProjectsPage.currentKey('home')), findsNothing);

      // A live run wins over the status the list was loaded with.
      expect(_text(tester, ProjectsPage.statusKey('mine')), 'Pipeline running');
      expect(_text(tester, ProjectsPage.statusKey('home')), 'Idle');
      expect(
        _text(tester, ProjectsPage.statusKey('foreign')),
        'Pipeline running',
      );
      expect(
        _text(tester, ProjectsPage.statusKey('gone')),
        'Workspace folder missing',
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('offers Rename and Remove for owned, non-home projects only', (
    tester,
  ) async {
    await _pump(tester, width: 1280);

    for (final id in ['mine', 'gone', 'from-cli']) {
      expect(find.byKey(ProjectsPage.renameKey(id)), findsOneWidget);
      expect(find.byKey(ProjectsPage.removeKey(id)), findsOneWidget);
    }
    for (final id in ['home', 'foreign', 'legacy', 'refused']) {
      expect(find.byKey(ProjectsPage.renameKey(id)), findsNothing);
      expect(find.byKey(ProjectsPage.removeKey(id)), findsNothing);
      expect(find.byKey(ProjectsPage.openKey(id)), findsOneWidget);
    }
  });

  testWidgets(
    'each count opens that project\'s runs with the matching filter',
    (tester) async {
      final harness = await _pump(tester, width: 1280);
      expect(
        find.descendant(
          of: find.byKey(ProjectsPage.runningCountKey('mine')),
          matching: find.text('1 running'),
        ),
        findsOneWidget,
      );

      for (final (key, filter) in [
        (ProjectsPage.runningCountKey('foreign'), RunsStatusFilter.active),
        (ProjectsPage.waitingCountKey('foreign'), RunsStatusFilter.needsYou),
        (ProjectsPage.failedCountKey('foreign'), RunsStatusFilter.failed),
      ]) {
        harness.tabs.selectDestination(WorkbenchDestination.projects);
        await _tap(tester, key);
        expect(harness.currentId, 'foreign');
        expect(harness.tabs.activeDestination, WorkbenchDestination.runs);
        expect(harness.tabs.consumeRunsFilter(), filter);
      }
    },
  );

  testWidgets('Open switches to another project and shows the Overview of the '
      'open one', (tester) async {
    final harness = await _pump(tester, width: 1280);

    await _tap(tester, ProjectsPage.openKey('mine'));
    expect(harness.switched, isEmpty);
    expect(harness.tabs.activeDestination, WorkbenchDestination.overview);

    await _tap(tester, ProjectsPage.openKey('foreign'));
    expect(harness.switched, ['foreign']);
  });

  testWidgets('every control names its project to a screen reader', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, width: 1280);

    for (final label in [
      'Open Project mine',
      'Rename Project mine',
      'Remove Project mine',
      '1 running in Project mine',
      '0 waiting for you in Project mine',
    ]) {
      expect(
        tester.getSemantics(find.bySemanticsLabel(label)),
        isSemantics(isButton: true, hasTapAction: true),
        reason: label,
      );
    }
    semantics.dispose();
  });

  testWidgets('reloads the list each time the page is shown, and reports a '
      'failed reload', (tester) async {
    final harness = await _pump(tester, width: 1280);
    expect(find.byKey(ProjectsPage.errorKey), findsNothing);

    harness.service.shouldFail = true;
    harness.tabs.selectDestination(WorkbenchDestination.runs);
    harness.tabs.selectDestination(WorkbenchDestination.projects);
    await tester.pumpAndSettle();
    expect(find.byKey(ProjectsPage.errorKey), findsOneWidget);
    expect(find.byKey(ProjectsPage.cardKey('mine')), findsOneWidget);

    harness.service.shouldFail = false;
    await tester.tap(find.byKey(ErrorNotice.retryKey));
    await tester.pumpAndSettle();
    expect(find.byKey(ProjectsPage.errorKey), findsNothing);
  });
}
