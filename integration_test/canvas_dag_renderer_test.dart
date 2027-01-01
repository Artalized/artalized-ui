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

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/screens/monitor/monitor_cockpit_body.dart';
import 'package:artalized_ui/src/tooltips/app_tooltips.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/fake_auth_client.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_launcher_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _testProject = Project(
  id: 'proj-1',
  name: 'Test Project',
  workspacePath: '/tmp/test-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'pipe-1',
  pipelineConfig: '.artalized/pipelines/development.yaml',
  status: 'registered',
);

const _testRunningRun = PipelineRun(
  id: 'run-1',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

PipelineOverviewApiServiceFactory _overviewFactory() {
  return () => FakePipelineOverviewApiService(
        initialPipelines: const [_testPipeline],
        initialRunning: const [
          RunningRunSummary(pipelineId: 'pipe-1', run: _testRunningRun),
        ],
      );
}

// REQ-UI-086: the workbench sidebar's Runs section is driven by
// `RunningPipelinesController`, a separate data source from
// `PipelineOverviewApiService.initialRunning` above -- both need the same
// fixture seeded so `_navigateToMonitor`'s sidebar row actually appears.
RunningPipelinesApiServiceFactory _runningPipelinesFactory() {
  return () => FakeRunningPipelinesApiService(
        pipelinesByProject: const {
          'proj-1': [_testPipeline],
        },
        runsByPipeline: const {
          'pipe-1': [_testRunningRun],
        },
      );
}

// Response types follow the asymmetric request/response naming the client
// expects (WebSocketPipelineMonitorApiService._routeMessage): requests use
// dotted names, responses use underscored / shorter names, and the DAG body is
// nested under a `dag` key. Mirrors the proven pipeline_monitor_test.dart.
final _dagResponse = {
  'type': 'run_dag',
  'dag': {
    'run_id': 'run-1',
    'nodes': [
      {'id': 'node-start', 'label': 'Start', 'kind': 'start', 'state': 'completed'},
      {'id': 'node-build', 'label': 'Build', 'kind': 'script', 'state': 'running'},
      {'id': 'node-decide', 'label': 'Decide', 'kind': 'agent_router', 'state': 'idle'},
    ],
    'edges': [
      {'source': 'node-start', 'target': 'node-build'},
      {'source': 'node-build', 'target': 'node-decide'},
    ],
  },
};

final _runsListResponse = {
  'type': 'runs_list',
  'runs': [
    {
      'id': 'run-1',
      'run_number': 1,
      'branch': 'main',
      'status': 'running',
      'started_at': '2026-01-01T00:00:00Z',
      'ended_at': null,
    },
  ],
};

final _nodeOutputsResponse = {
  'type': 'run',
  'run_id': 'run-1',
  'node_runs': <dynamic>[],
};

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

// REQ-UI-126: a chain long enough that the graph is larger than the workbench
// canvas pane at scale 1.
final _longChainDagResponse = {
  'type': 'run_dag',
  'dag': {
    'run_id': 'run-1',
    'nodes': [
      for (var index = 0; index < 12; index++)
        {
          'id': 'node-$index',
          'label': 'Step $index',
          'kind': 'script',
          'state': 'idle',
        },
    ],
    'edges': [
      for (var index = 0; index < 11; index++)
        {'source': 'node-$index', 'target': 'node-${index + 1}'},
    ],
  },
};

Future<void> _installWsHandler(
  MockServer server, {
  Map<String, Object?>? dagResponse,
}) async {
  server.respondToWebSocket('/', (session) async {
    // 1. Auth.
    await session.receiveJson();
    session.sendJson({'type': 'auth_ok'});

    // REQ-UI-086: seeding the fixture's running run into
    // `FakeRunningPipelinesApiService` (so it appears in the sidebar) also
    // makes `WorkbenchShell`'s `RunningPipelinesThreadUnreadSource` open its
    // own real monitor connection for it (to seed the unread-thread badge),
    // entirely independent of the connection this test drives through to the
    // monitor tab (see req_ui_064_test.dart's own rationale for the same
    // pattern). That second connection follows this same fixed step
    // sequence only up to whatever it actually asks for (project subscribe,
    // then a chat thread list, never a DAG), then sits idle -- so whichever
    // of the two connections is NOT the real monitor's ends up waiting here
    // forever for a message that never arrives, until it closes at test
    // teardown. Wrap the sequence so that expected close never surfaces as
    // an uncaught exception on the wrong connection.
    try {
      // 2. Project subscription (initialize → _subscribeProject). The monitor
      //    blocks on this completer, so it MUST be answered or the screen spins
      //    forever and pumpAndSettle times out.
      final projectSub = await session.receiveJson();
      session.sendJson({
        'type': 'runs_subscribed',
        'scope': projectSub['scope'],
        'scope_id': projectSub['scope_id'],
      });

      // 3. Runs list.
      await session.receiveJson();
      session.sendJson(_runsListResponse);

      // 4. DAG for the selected run.
      await session.receiveJson();
      session.sendJson(dagResponse ?? _dagResponse);

      // 5. Node outputs (lifecycle).
      await session.receiveJson();
      session.sendJson(_nodeOutputsResponse);

      // 6. Per-run subscription (selectRun → subscribeRun).
      final runSub = await session.receiveJson();
      session.sendJson({
        'type': 'runs_subscribed',
        'scope': runSub['scope'],
        'scope_id': runSub['scope_id'],
      });
    } on StateError {
      // Socket closed — test teardown, or the thread-unread source's own
      // connection closing once it has what it needs.
      return;
    }

    // The monitor also emits chat.list_threads (REQ-UI-040) after run
    // selection; ChatIndicatorController is best-effort and swallows a missing
    // reply, so we keep the socket open without draining it (mirrors
    // pipeline_monitor_test.dart, which passes).
    await session.done.catchError((_) {});
  });
}

Future<void> _navigateToMonitor(WidgetTester tester) async {
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();

  await openProjectInShell(tester);

  // REQ-UI-086: the running pipeline's doorway to its monitor is now the
  // workbench sidebar's Runs section, not a `ProjectOverviewTab` tile;
  // the launcher path (REQ-UI-015) only applies when invoking a NEW run from
  // the pipelines table.
  await openRunMonitorFromSidebar(tester, _testRunningRun.id);

  // Wait for the monitor to finish loading (WS round-trip completes async).
  await pumpUntil(
    tester,
    () =>
        find.byType(DropdownButtonFormField<PipelineRun>).evaluate().isNotEmpty ||
        find.byKey(PipelineMonitorScreen.errorKey).evaluate().isNotEmpty,
    description: 'monitor loaded',
    timeout: const Duration(seconds: 10),
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // REQ-UI-082: WorkbenchShell persists per-project tab/geometry state
  // through real SharedPreferences by default -- unmocked, that store
  // is backed by an on-disk file that survives across separate
  // `flutter test` process invocations (and is shared by every test
  // file that happens to reuse a project id), so a tab left open by an
  // earlier run can silently restore into this one. Reset per test so
  // every project shell here starts from a clean slate.
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  // REQ-UI-083 AC-001: the canvas renderer is now the default; a
  // default-constructed FeatureFlags must already report it without any
  // explicit override -- the coverage the fixture below (which sets
  // `useCanvasRenderer = true` explicitly, TC-002/TC-004) does not exercise
  // on its own.
  test('a default-constructed FeatureFlags already reports canvas', () {
    expect(FeatureFlags().useCanvasRenderer, isTrue);
  });

  group('Canvas DAG Renderer (REQ-UI-010)', () {
    testWidgets(
      'TC-005: feature flag toggles between list and canvas renderer (AC-005)',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        await _installWsHandler(server);
        addTearDown(server.stop);

        final flags = FeatureFlags();
        await tester.pumpWidget(
          ArtalizedApp(
          runningPipelinesApiServiceFactory: _runningPipelinesFactory(),
          incidentsApiServiceFactory: () => FakeIncidentsApiService(),
            authClient: FakeAuthClient(),
            initialServerUrl: server.url,
            connectionPollInterval: const Duration(milliseconds: 200),
            connectionRequestTimeout: const Duration(seconds: 1),
            projectApiService: FakeProjectApiService(
              initialProjects: [_testProject],
            ),
            pipelineApiService: FakePipelineApiService(
              initialPipelines: [_testPipeline],
            ),
            pipelineLauncherApiService: FakePipelineLauncherApiService(),
            pipelineOverviewApiServiceFactory: _overviewFactory(),
            featureFlags: flags,
          ),
        );
        await tester.pumpAndSettle();
        await _navigateToMonitor(tester);

        // REQ-UI-083 AC-001 / DEV-001: canvas is now the default renderer --
        // a default-constructed FeatureFlags (no explicit override, as used
        // here) already reports it, so the monitor opens on canvas with no
        // toggle at all.
        expect(find.byKey(CanvasDagRenderer.canvasKey), findsOneWidget);
        expect(find.byKey(DagNodeWidget.nodeKey('node-start')), findsOneWidget);
        expect(find.byKey(DagNodeWidget.nodeKey('node-build')), findsOneWidget);
        expect(find.byKey(DagNodeWidget.nodeKey('node-decide')), findsOneWidget);

        // Toggle to the list renderer via the AppBar button.
        await tester.tap(find.byKey(PipelineMonitorScreen.rendererToggleKey));
        await tester.pumpAndSettle();

        // List renderer is now active (no canvas key).
        expect(find.byKey(CanvasDagRenderer.canvasKey), findsNothing);
        expect(find.byKey(DagNodeWidget.nodeKey('node-start')), findsOneWidget);
        expect(find.byKey(DagNodeWidget.nodeKey('node-build')), findsOneWidget);
        expect(find.byKey(DagNodeWidget.nodeKey('node-decide')), findsOneWidget);

        // Toggle back to the canvas renderer.
        await tester.tap(find.byKey(PipelineMonitorScreen.rendererToggleKey));
        await tester.pumpAndSettle();

        // Canvas renderer is restored.
        expect(find.byKey(CanvasDagRenderer.canvasKey), findsOneWidget);
        expect(find.byKey(DagNodeWidget.nodeKey('node-start')), findsOneWidget);
      },
    );

    testWidgets(
      'TC-002 + TC-004: canvas renderer shows nodes and edges for DAG fixture (AC-002, AC-004)',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        await _installWsHandler(server);
        addTearDown(server.stop);

        final flags = FeatureFlags()..useCanvasRenderer = true;
        await tester.pumpWidget(
          ArtalizedApp(
          runningPipelinesApiServiceFactory: _runningPipelinesFactory(),
          incidentsApiServiceFactory: () => FakeIncidentsApiService(),
            authClient: FakeAuthClient(),
            initialServerUrl: server.url,
            connectionPollInterval: const Duration(milliseconds: 200),
            connectionRequestTimeout: const Duration(seconds: 1),
            projectApiService: FakeProjectApiService(
              initialProjects: [_testProject],
            ),
            pipelineApiService: FakePipelineApiService(
              initialPipelines: [_testPipeline],
            ),
            pipelineLauncherApiService: FakePipelineLauncherApiService(),
            pipelineOverviewApiServiceFactory: _overviewFactory(),
            featureFlags: flags,
          ),
        );
        await tester.pumpAndSettle();
        await _navigateToMonitor(tester);

        // Canvas renderer is active.
        expect(find.byKey(CanvasDagRenderer.canvasKey), findsOneWidget);

        // All three nodes from the DAG fixture are rendered.
        expect(find.byKey(DagNodeWidget.nodeKey('node-start')), findsOneWidget);
        expect(find.byKey(DagNodeWidget.nodeKey('node-build')), findsOneWidget);
        expect(find.byKey(DagNodeWidget.nodeKey('node-decide')), findsOneWidget);

        // InteractiveViewer wraps the canvas for scroll/zoom.
        expect(find.byType(InteractiveViewer), findsOneWidget);

        // CustomPaint is present (edge drawing layer).
        expect(find.byType(CustomPaint), findsWidgets);
      },
    );

    // REQ-UI-126: the run monitor canvas bounds its pan.
    Future<void> pumpMonitor(
      WidgetTester tester, {
      Map<String, Object?>? dagResponse,
    }) async {
      final server = await MockServer.start();
      server.respondTo('/health', _okHealth);
      await _installWsHandler(server, dagResponse: dagResponse);
      addTearDown(server.stop);

      await tester.pumpWidget(
        ArtalizedApp(
          runningPipelinesApiServiceFactory: _runningPipelinesFactory(),
          incidentsApiServiceFactory: () => FakeIncidentsApiService(),
          authClient: FakeAuthClient(),
          initialServerUrl: server.url,
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
          projectApiService: FakeProjectApiService(
            initialProjects: [_testProject],
          ),
          pipelineApiService: FakePipelineApiService(
            initialPipelines: [_testPipeline],
          ),
          pipelineLauncherApiService: FakePipelineLauncherApiService(),
          pipelineOverviewApiServiceFactory: _overviewFactory(),
          featureFlags: FeatureFlags(),
        ),
      );
      await tester.pumpAndSettle();
      await _navigateToMonitor(tester);
      expect(find.byKey(CanvasDagRenderer.canvasKey), findsOneWidget);
    }

    Rect canvasPane(WidgetTester tester) =>
        tester.getRect(find.byType(InteractiveViewer));

    Rect graphRect(WidgetTester tester) =>
        tester.getRect(find.byKey(CanvasDagRenderer.canvasKey));

    void expectGraphInView(WidgetTester tester) {
      final overlap = graphRect(tester).intersect(canvasPane(tester));
      expect(
        overlap.width > 0 && overlap.height > 0,
        isTrue,
        reason: 'part of the graph must stay inside the canvas pane',
      );
    }

    TransformationController canvasController(WidgetTester tester) => tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!;

    const dragDirections = [
      Offset(-5000, 0),
      Offset(5000, 0),
      Offset(0, -5000),
      Offset(0, 5000),
    ];

    for (final scenario in {
      'a graph that fits the pane': null,
      'a graph larger than the pane': _longChainDagResponse,
    }.entries) {
      testWidgets(
        'REQ-UI-126 AC-001: a drag in any direction at every zoom level keeps '
        'part of ${scenario.key} in view',
        (tester) async {
          await pumpMonitor(tester, dagResponse: scenario.value);

          for (final scale in const [0.25, 1.0, 2.0]) {
            for (final direction in dragDirections) {
              canvasController(tester).value = Matrix4.diagonal3Values(
                scale,
                scale,
                1.0,
              );
              await tester.pumpAndSettle();
              final before = graphRect(tester).topLeft;

              await tester.dragFrom(canvasPane(tester).center, direction);
              await tester.pumpAndSettle();

              expect(
                graphRect(tester).topLeft,
                isNot(before),
                reason: 'the drag must move the graph',
              );
              expectGraphInView(tester);
            }
          }
        },
      );
    }

    testWidgets(
      'REQ-UI-126 AC-001: a graph that fits the pane can still be dragged',
      (tester) async {
        await pumpMonitor(tester);
        final before = graphRect(tester).topLeft;

        await tester.dragFrom(canvasPane(tester).center, const Offset(120, 80));
        await tester.pumpAndSettle();

        expect(graphRect(tester).topLeft, isNot(before));
      },
    );

    testWidgets(
      'REQ-UI-126 AC-002: no zoom path leaves the graph outside the pane',
      (tester) async {
        await pumpMonitor(tester, dagResponse: _longChainDagResponse);

        Future<void> dragToLimit(Offset direction) async {
          await tester.dragFrom(canvasPane(tester).center, direction);
          await tester.pumpAndSettle();
        }

        // Zoom buttons.
        await dragToLimit(const Offset(5000, 5000));
        for (var press = 0; press < 12; press++) {
          await tester.tap(find.byIcon(Icons.remove));
          await tester.pump();
          expectGraphInView(tester);
        }
        for (var press = 0; press < 20; press++) {
          await tester.tap(find.byIcon(Icons.add));
          await tester.pump();
          expectGraphInView(tester);
        }

        // Ctrl+= and Ctrl+-.
        await dragToLimit(const Offset(-5000, -5000));
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        for (final key in [
          for (var press = 0; press < 12; press++) LogicalKeyboardKey.minus,
          for (var press = 0; press < 20; press++) LogicalKeyboardKey.equal,
        ]) {
          await tester.sendKeyEvent(key);
          await tester.pump();
          expectGraphInView(tester);
        }
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

        // Scroll wheel about a corner of the pane.
        await dragToLimit(const Offset(5000, 5000));
        final pane = canvasPane(tester);
        final mouse = TestPointer(1, PointerDeviceKind.mouse);
        for (final corner in [
          pane.topLeft + const Offset(2, 2),
          pane.bottomRight - const Offset(2, 2),
        ]) {
          await tester.sendEventToBinding(mouse.hover(corner));
          for (final wheelDelta in const [900.0, -900.0, 900.0, -900.0]) {
            await tester.sendEventToBinding(
              mouse.scroll(Offset(0, wheelDelta)),
            );
            await tester.pump();
            expectGraphInView(tester);
          }
        }

        // Reset zoom.
        await dragToLimit(const Offset(-5000, -5000));
        await tester.tap(find.byTooltip(AppTooltips.canvas.resetZoom));
        await tester.pump();
        expectGraphInView(tester);

        // Centring on a node, from the limit of a drag.
        final controller = tester
            .widget<MonitorCockpitBody>(find.byType(MonitorCockpitBody))
            .controller;
        await dragToLimit(const Offset(5000, 5000));
        for (final nodeId in const ['node-11', 'node-0']) {
          controller.requestAnswer(nodeId);
          await tester.pumpAndSettle();
          expectGraphInView(tester);
        }
      },
    );

    testWidgets(
      'REQ-UI-126 AC-003: the pan stops at the shared margin past the graph '
      'edge and the unbounded pan is gone',
      (tester) async {
        await pumpMonitor(tester, dagResponse: _longChainDagResponse);

        await tester.dragFrom(canvasPane(tester).center, const Offset(0, 5000));
        await tester.pumpAndSettle();

        expect(
          graphRect(tester).top - canvasPane(tester).top,
          closeTo(AppSpacing.canvasPanMargin, 0.5),
        );
      },
    );

    testWidgets(
      'REQ-UI-126 AC-004: fit-to-view keeps the minimap drawing every node and '
      'the viewport rectangle',
      (tester) async {
        await pumpMonitor(tester, dagResponse: _longChainDagResponse);
        await tester.dragFrom(
          canvasPane(tester).center,
          const Offset(5000, 5000),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(CanvasDagRenderer.fitToViewKey));
        await tester.pumpAndSettle();

        final scale = canvasController(tester).value.entry(0, 0);
        if (scale > CanvasDagRenderer.legibleMinScale + 1e-6) {
          final pane = canvasPane(tester);
          for (var index = 0; index < 12; index++) {
            final nodeRect = tester.getRect(
              find.byKey(DagNodeWidget.nodeKey('node-$index')),
            );
            expect(pane.expandToInclude(nodeRect), pane);
          }
        }
        final minimap = tester.widget<CanvasMinimap>(
          find.byType(CanvasMinimap),
        );
        expect(minimap.nodePositions.length, 12);
        expect(
          find.byKey(CanvasDagRenderer.minimapViewportKey),
          findsOneWidget,
        );
      },
    );
  });
}
