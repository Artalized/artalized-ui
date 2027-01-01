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

// REQ-UI-124: the desktop sidebar lists each live run once and collapses from
// its header. One testWidgets per test case, each driving the rendered
// affordance (tap, tooltip lookup, relaunch) on the real `ArtalizedApp`
// workbench composition over fake API services -- never a controller call
// standing in for the user.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_packs_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_editor_api_service.dart';
import 'helpers/fake_pipeline_monitor_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/fake_secure_session_store.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';

const _userId = 'test-user'; // FakeAuthClient's default userId.

const _project = Project(
  id: 'proj-124',
  name: 'Sidebar Project',
  workspacePath: '/tmp/sidebar-124',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'pipe-124',
  pipelineConfig: '.artalized/pipelines/sidebar.yaml',
  status: 'registered',
  userInvocable: true,
);

PipelineRun _run(String id, int number) => PipelineRun(
  id: id,
  runNumber: number,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:${number.toString().padLeft(2, '0')}:00Z',
);

final _waitingRun = _run('run-waiting', 1);
final _plainRun = _run('run-plain', 2);

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

/// Mounts the workbench into [_project] and returns the live running-runs
/// fake so a test can broadcast node events. [extraRuns] adds live runs with
/// nothing waiting. [freshPreferences] is false on a relaunch, so the
/// previous launch's persisted workbench state is restored.
Future<FakeRunningPipelinesApiService> _pumpWorkbench(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
  int extraRuns = 0,
  bool freshPreferences = true,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  if (freshPreferences) {
    SharedPreferences.setMockInitialValues({
      'last-active-project/$_userId': _project.id,
    });
  }
  final runs = [
    _waitingRun,
    _plainRun,
    for (var index = 0; index < extraRuns; index++)
      _run('run-extra-$index', 3 + index),
  ];
  final runningApi = FakeRunningPipelinesApiService(
    pipelinesByProject: {
      _project.id: const [_pipeline],
    },
    runsByPipeline: {_pipeline.id: runs},
  );
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  addTearDown(server.stop);
  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(userId: _userId),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      sessionStore: FakeSecureSessionStore(
        initial: const PersistedSession(sessionToken: 'tok', userId: _userId),
      ),
      projectApiService: FakeProjectApiService(
        initialProjects: const [_project],
      ),
      pipelineApiService: FakePipelineApiService(
        initialPipelines: const [_pipeline],
      ),
      pipelineOverviewApiServiceFactory: () =>
          FakePipelineOverviewApiService(initialPipelines: const [_pipeline]),
      runningPipelinesApiServiceFactory: () => runningApi,
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      packsApiServiceFactory: () => FakePacksApiService(),
      monitorServiceFactory: (_, _) =>
          FakePipelineMonitorApiService(runs: runs),
      editorApiService: FakePipelineEditorApiService(),
    ),
  );
  await pumpUntil(
    tester,
    () => find.byType(WorkbenchShell).evaluate().isNotEmpty,
    description: 'workbench shell mounted',
  );
  await tester.pumpAndSettle();
  await _emitNodeState(
    tester,
    runningApi,
    _waitingRun.id,
    'node-1',
    'hitl_needed',
  );
  return runningApi;
}

Future<void> _emitNodeState(
  WidgetTester tester,
  FakeRunningPipelinesApiService runningApi,
  String runId,
  String nodeId,
  String status,
) async {
  runningApi.emitNodeRunState(
    NodeRunStateChange(
      runId: runId,
      nodeRunId: 'nr-$runId-$nodeId',
      nodeId: nodeId,
      nodeName: 'Approval',
      status: status,
    ),
  );
  await tester.pumpAndSettle();
}

Finder _needsYouRow(String runId) => find.byWidgetPredicate((widget) {
  final key = widget.key;
  return key is ValueKey<String> &&
      key.value.startsWith('workbench-sidebar-needs-you-row-$runId-');
});

Finder _activeRow(String runId) =>
    find.byKey(WorkbenchSidebar.runRowKey(runId));

String _countText(WidgetTester tester, String sectionId) => tester
    .widget<Text>(
      find.descendant(
        of: find.byKey(WorkbenchSidebar.sectionCountKey(sectionId)),
        matching: find.byType(Text),
      ),
    )
    .data!;

int _countRows(String prefix) => find
    .byWidgetPredicate((widget) {
      final key = widget.key;
      return key is ValueKey<String> && key.value.startsWith(prefix);
    })
    .evaluate()
    .length;

/// Quits the app and launches it again on the persisted preferences.
Future<void> _relaunch(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
  await _pumpWorkbench(tester, freshPreferences: false);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('TC-001 (AC-001): each live run is listed once and moves live', () {
    testWidgets(
      'a waiting run is under Needs you only, a plain run under Active runs '
      'only, and a run moves when a wait opens and is answered',
      (tester) async {
        final runningApi = await _pumpWorkbench(tester);

        expect(_needsYouRow(_waitingRun.id), findsOneWidget);
        expect(_activeRow(_waitingRun.id), findsNothing);
        expect(_activeRow(_plainRun.id), findsOneWidget);
        expect(_needsYouRow(_plainRun.id), findsNothing);

        await _emitNodeState(
          tester,
          runningApi,
          _plainRun.id,
          'node-2',
          'hitl_needed',
        );
        expect(_needsYouRow(_plainRun.id), findsOneWidget);
        expect(_activeRow(_plainRun.id), findsNothing);

        await _emitNodeState(
          tester,
          runningApi,
          _plainRun.id,
          'node-2',
          'running',
        );
        expect(_needsYouRow(_plainRun.id), findsNothing);
        expect(_activeRow(_plainRun.id), findsOneWidget);
      },
    );
  });

  group('TC-002 (AC-002): the Active runs count follows the listed rows', () {
    testWidgets(
      'the count excludes waiting runs and reads 0 when every run is waiting',
      (tester) async {
        final runningApi = await _pumpWorkbench(tester);

        expect(_countText(tester, WorkbenchSidebar.activeRunsSectionId), '1');
        expect(_countRows('workbench-sidebar-run-row-'), 1);

        await _emitNodeState(
          tester,
          runningApi,
          _plainRun.id,
          'node-2',
          'hitl_needed',
        );
        expect(_countText(tester, WorkbenchSidebar.activeRunsSectionId), '0');
        expect(_countRows('workbench-sidebar-run-row-'), 0);
        expect(_countText(tester, WorkbenchSidebar.needsYouSectionId), '2');
      },
    );
  });

  group('TC-003 (AC-003): no All runs link, the rail opens the run list', () {
    testWidgets(
      'the sidebar carries no All runs link and the rail Runs destination '
      'opens the full run list',
      (tester) async {
        await _pumpWorkbench(tester);

        expect(
          find.descendant(
            of: find.byType(WorkbenchSidebar),
            matching: find.text('All runs'),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byType(WorkbenchSidebar),
            matching: find.byIcon(Icons.history),
          ),
          findsNothing,
        );

        await tester.tap(find.byKey(WorkbenchRail.runsKey));
        await tester.pumpAndSettle();
        expect(find.byType(WorkbenchRunsDocument), findsOneWidget);
      },
    );
  });

  group('TC-004 (AC-004): the header collapses the sidebar', () {
    testWidgets(
      'the header control is visible with many runs, collapses to the edge '
      'bar, persists across a relaunch and is the only collapse control',
      (tester) async {
        await _pumpWorkbench(tester, extraRuns: 40);

        final tooltip = find.byTooltip('Collapse sidebar');
        expect(tooltip, findsOneWidget);
        final control = find.byKey(WorkbenchSidebar.collapseToggleKey);
        expect(control, findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(WorkbenchSidebar.headerKey),
            matching: control,
          ),
          findsOneWidget,
        );
        // Visible without scrolling: inside both the sidebar slot and the
        // viewport although the run list overflows.
        final controlRect = tester.getRect(control);
        final slotRect = tester.getRect(
          find.byKey(WorkbenchShell.sidebarSlotKey),
        );
        expect(slotRect.contains(controlRect.center), isTrue);
        expect(controlRect.top, greaterThanOrEqualTo(0));
        // The bottom-edge chevron is gone: one collapse control.
        expect(
          find.descendant(
            of: find.byKey(WorkbenchShell.sidebarSlotKey),
            matching: find.byIcon(Icons.chevron_left),
          ),
          findsNothing,
        );

        await tester.tap(control);
        await tester.pumpAndSettle();
        expect(find.byKey(WorkbenchShell.sidebarSlotKey), findsNothing);
        expect(
          find.byKey(WorkbenchShell.sidebarExpandToggleKey),
          findsOneWidget,
        );

        await _relaunch(tester);
        expect(find.byKey(WorkbenchShell.sidebarSlotKey), findsNothing);
        expect(
          find.byKey(WorkbenchShell.sidebarExpandToggleKey),
          findsOneWidget,
        );

        await tester.tap(find.byKey(WorkbenchShell.sidebarExpandToggleKey));
        await tester.pumpAndSettle();
        expect(find.byKey(WorkbenchShell.sidebarSlotKey), findsOneWidget);
        expect(find.byKey(WorkbenchSidebar.collapseToggleKey), findsOneWidget);
      },
    );

    testWidgets(
      'at medium width the overlay header control closes the overlay and '
      'the overlay has no bottom chevron',
      (tester) async {
        await _pumpWorkbench(tester, size: const Size(800, 900));

        await tester.tap(find.byKey(WorkbenchShell.sidebarExpandToggleKey));
        await tester.pumpAndSettle();
        expect(find.byKey(WorkbenchShell.sidebarSlotKey), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(WorkbenchShell.sidebarSlotKey),
            matching: find.byIcon(Icons.chevron_left),
          ),
          findsNothing,
        );

        await tester.tap(find.byKey(WorkbenchSidebar.collapseToggleKey));
        await tester.pumpAndSettle();
        expect(find.byKey(WorkbenchShell.sidebarSlotKey), findsNothing);
      },
    );
  });
}
