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

// REQ-BUG-027: the run monitor's All threads pane is a plain thread list: the
// bottom panel's tab names it, and the panel's own control collapses it. One
// test per acceptance criterion, driven through the rendered pane of the
// workbench composition.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_monitor_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

const _project = Project(
  id: 'proj-027',
  name: 'REQ-BUG-027 Project',
  workspacePath: '/tmp/test-req-bug-027',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'pipe-027',
  pipelineConfig: '.artalized/pipelines/req-bug-027.yaml',
  status: 'registered',
);

const _run = PipelineRun(
  id: 'run-027',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

const _nodes = [
  DagNode(
    id: 'gate',
    label: 'Release gate',
    kind: DagNodeKind.hitl,
    state: DagNodeState.completed,
  ),
];

const _threads = [
  ChatThread(
    threadKey: 'global',
    kind: 'global',
    label: 'Run Notes',
    unreadCount: 0,
  ),
  ChatThread(
    threadKey: 'nr-gate',
    kind: 'node',
    nodeId: 'gate',
    nodeRunId: 'nr-gate',
    label: 'Ship it?',
    unreadCount: 1,
  ),
];

Finder get _pane => find.byKey(WorkbenchBottomPanel.contentKey);

Finder _inPane(Finder matching) =>
    find.descendant(of: _pane, matching: matching);

/// Opens the run's monitor and its All threads pane through the chat icon.
Future<void> _openThreadsPane(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(const <String, Object>{});
  final server = await MockServer.start();
  server.respondTo(
    '/health',
    (_) => const MockResponse(body: '{"status":"ok"}'),
  );
  addTearDown(server.stop);
  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: [_project]),
      pipelineApiService: FakePipelineApiService(
        initialPipelines: const [_pipeline],
      ),
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
        initialPipelines: const [_pipeline],
        initialRunning: const [
          RunningRunSummary(pipelineId: 'pipe-027', run: _run),
        ],
      ),
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(
        pipelinesByProject: {
          _project.id: const [_pipeline],
        },
        runsByPipeline: {
          _pipeline.id: const [_run],
        },
      ),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      monitorServiceFactory: (_, _) => FakePipelineMonitorApiService(
        initialThreads: _threads,
        runs: const [_run],
        dagNodes: _nodes,
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openRunFromRunsPage(tester, _run.id);
  await tester.tap(find.byKey(PipelineMonitorScreen.chatIconKey));
  await tester.pumpAndSettle();
}

/// The list starts at the pane's top edge, with nothing above its first row.
void _expectListDirectlyUnderTabBar(WidgetTester tester) {
  expect(_inPane(find.text('Threads')), findsNothing);
  expect(
    tester.getTopLeft(_inPane(find.byKey(ThreadListDrawer.globalRowKey))).dy,
    moreOrLessEquals(tester.getTopLeft(_pane).dy, epsilon: 1),
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('AC-001: the thread list sits directly under the tab bar, with '
      'no second heading', (tester) async {
    await _openThreadsPane(tester);

    expect(find.text('All threads'), findsOneWidget);
    _expectListDirectlyUnderTabBar(tester);
  });

  testWidgets('AC-002: the panel\'s own collapse control is the only one and '
      'the list has no control besides its rows', (tester) async {
    await _openThreadsPane(tester);

    expect(_inPane(find.byType(IconButton)), findsNothing);
    expect(_inPane(find.byIcon(Icons.chevron_right)), findsNothing);
    expect(_inPane(find.byType(InkWell)), findsNWidgets(_threads.length));

    await tester.tap(_inPane(find.byKey(ThreadListDrawer.globalRowKey)));
    await tester.pumpAndSettle();
    expect(find.byType(GlobalChatScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(WorkbenchBottomPanel.collapseToggleKey));
    await tester.pumpAndSettle();
    expect(_pane, findsNothing);
  });

  testWidgets('AC-003: a thread opens inline under its node name, with a way '
      'back to the list', (tester) async {
    await _openThreadsPane(tester);

    await tester.tap(_inPane(find.byKey(ThreadListDrawer.nodeRowKey('gate'))));
    await tester.pumpAndSettle();
    expect(_inPane(find.byType(NodeThreadView)), findsOneWidget);
    expect(_inPane(find.text('Release gate')), findsOneWidget);

    await tester.tap(find.byKey(RunThreadsPane.backToListKey));
    await tester.pumpAndSettle();
    expect(_inPane(find.byType(NodeThreadView)), findsNothing);
    _expectListDirectlyUnderTabBar(tester);
  });

  testWidgets('AC-004: the demo pane lists at least two threads under no '
      'second heading', (tester) async {
    tester.view.physicalSize = const Size(1440, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(const <String, Object>{});
    await tester.pumpWidget(buildDemoApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(LoginScreen.loginButtonKey));
    await waitForWorkbench(tester);
    await openRunFromRunsPage(tester, 'demo-run-12345678');
    await pumpUntil(
      tester,
      () => find
          .byKey(PipelineMonitorScreen.chatIconKey)
          .evaluate()
          .isNotEmpty,
      description: 'the demo run monitor',
    );
    await tester.tap(find.byKey(PipelineMonitorScreen.chatIconKey));
    await pumpUntil(
      tester,
      () => _inPane(find.byType(ListTile)).evaluate().length >= 2,
      description: 'the demo run\'s threads',
    );
    _expectListDirectlyUnderTabBar(tester);
  });
}
