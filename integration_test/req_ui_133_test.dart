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

// REQ-UI-133: the project overview tab and the phone Runs tab no longer carry
// their launcher shortcut lists. Pipelines are still started from the table's
// Run action and the phone Launch tab, and a phone Runs tab without any run
// says so.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_editor_api_service.dart';
import 'helpers/fake_pipeline_launcher_api_service.dart';
import 'helpers/fake_pipeline_monitor_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

const _project = Project(
  id: 'proj-ui-133',
  name: 'Overview Project',
  workspacePath: '/tmp/overview-project-133',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _alpha = Pipeline(
  id: 'pipe-133-alpha',
  pipelineConfig: '.artalized/pipelines/alpha.yaml',
  status: 'registered',
);
const _beta = Pipeline(
  id: 'pipe-133-beta',
  pipelineConfig: '.artalized/pipelines/beta.yaml',
  status: 'registered',
);
const _pipelines = [_alpha, _beta];

// One required field, so the launcher stays open instead of triggering at once.
const _inputs = [
  InputDescriptor(
    inputId: 'branch',
    label: 'Branch',
    type: InputType.text,
    isRequired: true,
  ),
];

const _liveRun = PipelineRun(
  id: 'run-133-live',
  runNumber: 2,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-02T00:00:00Z',
);
const _endedRun = PipelineRun(
  id: 'run-133-ended',
  runNumber: 1,
  branch: 'main',
  status: 'completed',
  startedAt: '2026-01-01T00:00:00Z',
  endedAt: '2026-01-01T00:05:00Z',
);

class _UnreachableRunsApi extends FakeRunningPipelinesApiService {
  _UnreachableRunsApi() : super(pipelinesByProject: {_project.id: _pipelines});

  @override
  Future<List<PipelineRun>> listRunsForPipeline(
    String projectId,
    String pipelineId,
  ) async => throw StateError('runs unavailable');
}

FakeRunningPipelinesApiService _runs({bool live = false}) =>
    FakeRunningPipelinesApiService(
      pipelinesByProject: {_project.id: _pipelines},
      runsByPipeline: {
        if (live) _alpha.id: [_liveRun],
      },
    );

Future<Widget> _app({
  RunningPipelinesApiService? running,
  List<RunningRunSummary> ended = const [],
}) async {
  final server = await MockServer.start();
  server.respondTo(
    '/health',
    (_) => const MockResponse(body: '{"status":"ok"}'),
  );
  addTearDown(server.stop);
  return ArtalizedApp(
    runningPipelinesApiServiceFactory: () => running ?? _runs(),
    authClient: FakeAuthClient(),
    initialServerUrl: server.url,
    connectionPollInterval: const Duration(milliseconds: 200),
    connectionRequestTimeout: const Duration(seconds: 1),
    projectApiService: FakeProjectApiService(initialProjects: [_project]),
    pipelineApiService: FakePipelineApiService(initialPipelines: _pipelines),
    pipelineLauncherApiService: FakePipelineLauncherApiService(scan: _inputs),
    pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
      initialPipelines: _pipelines,
      initialTerminal: ended,
    ),
    incidentsApiServiceFactory: () => FakeIncidentsApiService(),
    monitorServiceFactory: (_, _) => FakePipelineMonitorApiService(),
    editorApiService: FakePipelineEditorApiService(),
  );
}

Future<void> _pumpWideOverview(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(await _app());
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await waitForWorkbench(tester);
  await openProjectInShell(tester);
}

Future<void> _pumpPhoneOverview(WidgetTester tester) async {
  await pumpCompactApp(tester, await _app());
  await openCompactDestination(tester, 'overview');
}

/// Nothing sits between the overview header and the pipelines table, and no
/// per-pipeline shortcut chip is rendered anywhere on the tab.
void _expectTableFollowsHeader(WidgetTester tester) {
  final header = find.byWidgetPredicate(
    (widget) => widget.runtimeType.toString() == '_OverviewHeader',
  );
  expect(
    tester.getTopLeft(find.byType(PipelinesTable)).dy,
    tester.getBottomLeft(header).dy,
  );
  expect(
    find.descendant(
      of: find.byType(ProjectOverviewTab),
      matching: find.byType(ActionChip),
    ),
    findsNothing,
  );
}

/// Every invocable pipeline's table row has a Run action that opens its launch
/// panel.
Future<void> _expectEveryRowLaunches(WidgetTester tester) async {
  final runActions = find.byKey(ProjectOverviewTab.runPipelineKey);
  expect(runActions, findsNWidgets(_pipelines.length));
  for (var row = 0; row < _pipelines.length; row++) {
    await tester.tap(runActions.at(row));
    await tester.pumpAndSettle();
    expect(find.byKey(LaunchPanel.panelKey), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(LaunchPanel.panelKey),
        matching: find.textContaining(_pipelines[row].name),
      ),
      findsWidgets,
    );
    await tester.tap(find.byKey(LaunchPanel.closeButtonKey));
    await tester.pumpAndSettle();
  }
}

Finder _runsSectionHeaders() => find.descendant(
  of: find.byType(CompactRunsView),
  matching: find.byType(SectionHeader),
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('AC-001: at a desktop width the table follows the header', (
    tester,
  ) async {
    await _pumpWideOverview(tester);

    _expectTableFollowsHeader(tester);
  });

  testWidgets('AC-001: at a phone width the table follows the header', (
    tester,
  ) async {
    await _pumpPhoneOverview(tester);

    _expectTableFollowsHeader(tester);
  });

  testWidgets('AC-002: the phone Runs tab has three sections, in order', (
    tester,
  ) async {
    await pumpCompactApp(
      tester,
      await _app(
        running: _runs(live: true),
        ended: [RunningRunSummary(pipelineId: _beta.id, run: _endedRun)],
      ),
    );

    expect(_runsSectionHeaders(), findsNWidgets(3));
    double top(Key key) => tester.getTopLeft(find.byKey(key)).dy;
    expect(
      top(CompactRunsView.sectionNeedsYouKey),
      lessThan(top(CompactRunsView.sectionActiveKey)),
    );
    expect(
      top(CompactRunsView.sectionActiveKey),
      lessThan(top(CompactRunsView.sectionRecentKey)),
    );
    expect(find.byKey(CompactRunsView.emptyKey), findsNothing);
  });

  testWidgets('AC-003: every table row starts its pipeline at a desktop width', (
    tester,
  ) async {
    await _pumpWideOverview(tester);

    await _expectEveryRowLaunches(tester);
  });

  testWidgets('AC-003: every table row starts its pipeline at a phone width', (
    tester,
  ) async {
    await _pumpPhoneOverview(tester);

    await _expectEveryRowLaunches(tester);
  });

  testWidgets('AC-003: the phone Launch tab starts every pipeline', (
    tester,
  ) async {
    await pumpCompactApp(tester, await _app());

    for (final pipeline in _pipelines) {
      await openCompactDestination(tester, 'launch');
      await tester.tap(
        find.byKey(Key('compact-shell-launch-row-${pipeline.id}')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PipelineLauncherScreen), findsOneWidget);
      await tester.tap(find.byKey(PipelineLauncherScreen.cancelButtonKey));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('AC-004: without any run the phone Runs tab says so', (
    tester,
  ) async {
    await pumpCompactApp(tester, await _app());

    await pumpUntil(
      tester,
      () => find.byKey(CompactRunsView.emptyKey).evaluate().isNotEmpty,
      description: 'the no-runs message',
    );
    expect(find.byType(EmptyState), findsOneWidget);
    expect(find.text('No runs yet'), findsOneWidget);
    expect(find.text('Start a pipeline from the Launch tab.'), findsOneWidget);
    expect(
      tester.getCenter(find.text('No runs yet')).dx,
      moreOrLessEquals(
        tester.getCenter(find.byType(CompactRunsView)).dx,
        epsilon: 1,
      ),
    );
    expect(_runsSectionHeaders(), findsNothing);
  });

  testWidgets('AC-004: one recent run brings the headings back', (tester) async {
    await pumpCompactApp(
      tester,
      await _app(
        ended: [RunningRunSummary(pipelineId: _beta.id, run: _endedRun)],
      ),
    );

    expect(_runsSectionHeaders(), findsNWidgets(3));
    expect(find.byKey(CompactRunsView.emptyKey), findsNothing);
  });

  testWidgets('AC-004: runs that could not be fetched are not reported as none', (
    tester,
  ) async {
    await pumpCompactApp(tester, await _app(running: _UnreachableRunsApi()));

    expect(_runsSectionHeaders(), findsNWidgets(3));
    expect(find.byKey(CompactRunsView.emptyKey), findsNothing);
  });
}
