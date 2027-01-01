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

// REQ-UI-125: the run monitor's node details pane is resizable and collapsible
// so the DAG gets the width. One group per acceptance criterion, driven
// through the real rendered affordances of the workbench composition (the
// canvas nodes, the drag handle, the collapse control, the edge bar, the run
// header's Answer button) -- never a widget callback invoked directly.
//
// The monitor's service comes through `ArtalizedApp.monitorServiceFactory`,
// the same documented seam `req_ui_125_test.dart` uses.

import 'dart:async';
import 'dart:convert';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/screens/monitor/monitor_cockpit_body.dart';
import 'package:artalized_ui/src/tooltips/app_tooltips.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

const _project = Project(
  id: 'proj-125',
  name: 'REQ-UI-125 Project',
  workspacePath: '/tmp/test-req-ui-125',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'pipe-125',
  pipelineConfig: '.artalized/pipelines/req-ui-125.yaml',
  status: 'registered',
);

const _run = PipelineRun(
  id: 'run-125',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

const _nodes = [
  DagNode(
    id: 'start',
    label: 'Start',
    kind: DagNodeKind.start,
    state: DagNodeState.completed,
  ),
  DagNode(
    id: 'build',
    label: 'Build',
    kind: DagNodeKind.script,
    state: DagNodeState.running,
  ),
  DagNode(
    id: 'ask',
    label: 'Ask',
    kind: DagNodeKind.hitl,
    state: DagNodeState.hitlNeeded,
  ),
];

const _threads = [
  ChatThread(
    threadKey: 'global',
    kind: 'global',
    label: 'Pipeline run notes',
    unreadCount: 0,
  ),
  ChatThread(
    threadKey: 'node:start',
    kind: 'node',
    nodeId: 'start',
    label: 'Start',
    unreadCount: 1,
  ),
  ChatThread(
    threadKey: 'node:build',
    kind: 'node',
    nodeId: 'build',
    label: 'Build',
    unreadCount: 2,
  ),
];

const _expandedSize = Size(1440, 900);
const _mediumSize = Size(800, 900);

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

// Minimal editor service: no test in this file saves through the editor, it
// only needs to open and render without erroring.
class _NoopEditorApiService implements PipelineEditorApiService {
  @override
  Future<List<BindingCopyTarget>> bindingCopyTargets(
    String workspace,
    String sourcePipelineConfig,
  ) async => const <BindingCopyTarget>[];

  @override
  Future<List<String>> copyBindings(
    String workspace,
    String sourcePipelineConfig,
  ) async => const <String>[];
  static const _yaml = '''
pipeline:
  id: req-ui-125-pipeline
  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
''';

  @override
  Future<PipelineReadResult> readPipeline(
    String workspace,
    String pipelineConfig,
  ) async => const PipelineReadResult(yaml: _yaml);

  @override
  Future<String?> writePipeline(
    String workspace,
    String pipelineConfig,
    String yaml,
  ) async => null;

  @override
  Future<StubRunReport?> stubRunPipeline(
    String workspace,
    String pipelineConfig,
  ) async => null;

  @override
  Future<PipelineValidationResult> validatePipeline(
    String workspace,
    String pipelineConfig,
    String yaml,
  ) async => const PipelineValidationResult(valid: true);

  @override
  Future<ReviewReport?> reviewPipeline(
    String workspace,
    String pipelineConfig,
  ) async => null;

  @override
  Future<WorkspaceBrowseResult> browseWorkspace(
    String projectId,
    String path,
  ) async => WorkspaceBrowseResult(path: path, entries: const []);

  @override
  Future<Map<String, String>> readArtializedModels(String workspace) async =>
      const {};

  @override
  Future<Map<String, String>> readArtializedConfigKeys(
    String workspace,
  ) async => const {};

  @override
  Future<List<ContractInfo>> readWorkspaceContracts(String workspace) async =>
      const [];
}

// REQ-UI-125: controllable fake monitor service exercising the
// exact seams `PipelineMonitorController` consumes -- `listRuns`/`getDag`
// for the DAG and `listChatThreads` for the run's thread list. Every other
// member is a harmless stub, mirroring `req_ui_091_test.dart`'s own fake.
class _FakeMonitorService
    with MonitorRunControlSource
    implements PipelineMonitorApiService, MonitorIncidentSource {
  _FakeMonitorService({
    required this.run,
    required this.nodes,
    this.threads = const [],
  });

  final PipelineRun run;
  final List<DagNode> nodes;
  final List<ChatThread> threads;

  final _stateChanges = StreamController<DagNodeStateChange>.broadcast();
  final _outputChunks = StreamController<NodeOutputChunk>.broadcast();
  final _hitlPending = StreamController<HitlPendingItem>.broadcast();
  final _hitlPromptChunks = StreamController<HitlPromptChunk>.broadcast();
  final _runStateChanges = StreamController<RunStatusChange>.broadcast();
  final _draftUpdates = StreamController<HitlDraft>.broadcast();
  final _chatPosted = StreamController<ChatMessagePosted>.broadcast();
  final _incidentCreated = StreamController<Incident>.broadcast();

  @override
  Future<void> cancelRun(String runId) async {}

  @override
  Future<void> pauseRun(String runId) async {}

  @override
  Future<void> resumeRun(String runId) async {}

  @override
  Future<void> initialize(String projectId, String pipelineId) async {}

  @override
  Future<List<PipelineRun>> listRuns() async => [run];

  @override
  Future<DagSnapshot> getDag(String runId) async =>
      DagSnapshot(runId: run.id, nodes: nodes, edges: const []);

  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async =>
      const {};

  @override
  Future<void> triggerRun() async {}

  @override
  Future<List<Incident>> listIncidents({String? runId}) async => const [];

  @override
  Future<Incident> resolveIncident(int incidentId) =>
      throw UnimplementedError();

  @override
  Stream<Incident> get incidentCreated => _incidentCreated.stream;

  @override
  Future<List<ChatThread>> listChatThreads(String runId) async => threads;

  @override
  Future<NodeThreadHistory> fetchThreadHistory(
    String runId,
    String nodeId,
  ) async => const NodeThreadHistory(nodeRunId: null, turns: []);

  @override
  Future<void> fetchPrompt(String runId, String nodeRunId) async {}

  @override
  Future<void> respondToHitlMessage(
    String runId,
    String nodeRunId,
    String response, {
    int turnIndex = 0,
  }) async {}

  @override
  Future<void> respondToHitlAccept(
    String runId,
    String nodeRunId, {
    int turnIndex = 0,
  }) async {}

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
  Future<List<ChatMessage>> getGlobalThread(
    String runId, {
    int cursor = 0,
  }) async => const [];

  @override
  Future<({int id, String createdAt})> postChatMessage(
    String runId,
    String body,
  ) => throw UnimplementedError();

  @override
  Future<void> markChatRead(
    String runId,
    String threadKey,
    int lastSeenMessageId,
  ) async {}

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
  void dispose() {
    _stateChanges.close();
    _outputChunks.close();
    _hitlPending.close();
    _hitlPromptChunks.close();
    _runStateChanges.close();
    _draftUpdates.close();
    _chatPosted.close();
    _incidentCreated.close();
  }
}

/// Pumps a full [ArtalizedApp] at [size], logs in and opens the run's monitor.
Future<void> _openMonitor(
  WidgetTester tester, {
  required Size size,
  Map<String, Object> savedPreferences = const <String, Object>{},
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(savedPreferences);
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  addTearDown(server.stop);
  final monitorService = _FakeMonitorService(
    run: _run,
    nodes: _nodes,
    threads: _threads,
  );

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
          RunningRunSummary(pipelineId: 'pipe-125', run: _run),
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
      editorApiService: _NoopEditorApiService(),
      monitorServiceFactory: (_, _) => monitorService,
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  if (size.width < AppBreakpoints.compactMax) {
    await waitForWorkbench(tester);
    await openCompactDestination(tester, 'runs');
    await pumpUntil(
      tester,
      () => find
          .byKey(CompactRunsView.activeRowKey(_run.id))
          .evaluate()
          .isNotEmpty,
      description: 'compact active run row',
    );
    await tester.tap(find.byKey(CompactRunsView.openKey(_run.id)));
  } else {
    await openProjectInShell(tester);
    await pumpUntil(
      tester,
      () => find
          .byKey(ProjectOverviewTab.lastRunCellKey(_pipeline.id))
          .evaluate()
          .isNotEmpty,
      description: 'last-run cell',
    );
    await tester.tap(
      find.byKey(ProjectOverviewTab.lastRunCellKey(_pipeline.id)),
    );
  }
  await tester.pumpAndSettle();
  await pumpUntil(
    tester,
    () => find.byKey(DagNodeWidget.nodeKey('start')).evaluate().isNotEmpty,
    description: 'DAG loaded',
    timeout: const Duration(seconds: 10),
  );
}

const _preferencesKey = 'workbench/proj-125';

// The monitor body: header, scope bar and the canvas/inspector row share this
// width, so its rect is the width the inspector is sized against.
double _bodyWidth(WidgetTester tester) =>
    tester.getRect(find.byType(MonitorCockpitBody)).width;

double _dagWidth(WidgetTester tester) =>
    tester.getRect(find.byKey(PipelineMonitorScreen.dagOverviewViewKey)).width;

double _inspectorWidth(WidgetTester tester) =>
    tester.getRect(find.byKey(MonitorCockpitBody.inspectorDockKey)).width;

Future<void> _selectNode(WidgetTester tester, String nodeId) async {
  await tester.tap(find.byKey(DagNodeWidget.nodeKey(nodeId)));
  await tester.pumpAndSettle();
}

// A drag in a few moves: Flutter's drag recognizer measures from the point
// it wins the arena, so a single big move would report no delta at all. The
// first move wins the arena, the rest carry the distance.
Future<void> _dragSplitter(WidgetTester tester, double dx) async {
  final gesture = await tester.startGesture(
    tester.getCenter(find.byKey(MonitorCockpitBody.inspectorSplitterKey)),
  );
  final direction = dx.sign;
  await gesture.moveBy(Offset(direction * 30, 0));
  await tester.pump();
  const carryMoves = 4;
  final remaining = dx - direction * 30;
  for (var i = 0; i < carryMoves; i++) {
    await gesture.moveBy(Offset(remaining / carryMoves, 0));
    await tester.pump();
  }
  await gesture.up();
  await tester.pumpAndSettle();
}

Future<Map<String, dynamic>> _savedBlob() async {
  final preferences = await SharedPreferences.getInstance();
  final raw = preferences.getString(_preferencesKey);
  return raw == null
      ? <String, dynamic>{}
      : jsonDecode(raw) as Map<String, dynamic>;
}

void _expectNoInspectorChrome() {
  expect(find.byKey(PipelineMonitorScreen.nodeDetailViewKey), findsNothing);
  expect(find.byKey(MonitorCockpitBody.inspectorDockKey), findsNothing);
  expect(find.byKey(MonitorCockpitBody.inspectorSplitterKey), findsNothing);
  expect(find.byKey(MonitorCockpitBody.inspectorDividerKey), findsNothing);
  expect(find.byKey(MonitorCockpitBody.inspectorExpandKey), findsNothing);
  expect(
    find.text('Select a node in the pipeline to see its details.'),
    findsNothing,
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('AC-001 no selection: the canvas takes the full body width', () {
    testWidgets('no inspector pane, placeholder text or divider is shown', (
      tester,
    ) async {
      await _openMonitor(tester, size: _expandedSize);

      _expectNoInspectorChrome();
      expect(_dagWidth(tester), closeTo(_bodyWidth(tester), 1));
    });

    testWidgets('clearing the selection returns the canvas to the full width', (
      tester,
    ) async {
      await _openMonitor(tester, size: _expandedSize);
      await _selectNode(tester, 'build');
      expect(
        find.byKey(PipelineMonitorScreen.nodeDetailViewKey),
        findsOneWidget,
      );
      expect(_dagWidth(tester), lessThan(_bodyWidth(tester) - 200));

      final dag = tester.getRect(
        find.byKey(PipelineMonitorScreen.dagOverviewViewKey),
      );
      await tester.tapAt(dag.bottomLeft + const Offset(24, -24));
      await tester.pumpAndSettle();

      _expectNoInspectorChrome();
      expect(_dagWidth(tester), closeTo(_bodyWidth(tester), 1));
    });
  });

  group('AC-002 selecting a node opens the inspector beside the canvas', () {
    testWidgets('first time: one third of the body, the canvas keeps at '
        'least half', (tester) async {
      await _openMonitor(tester, size: _expandedSize);
      await _selectNode(tester, 'build');

      final body = _bodyWidth(tester);
      expect(
        find.byKey(PipelineMonitorScreen.nodeDetailViewKey),
        findsOneWidget,
      );
      expect(
        find.byKey(MonitorCockpitBody.inspectorSplitterKey),
        findsOneWidget,
      );
      expect(_inspectorWidth(tester), closeTo(body / 3, 1));
      expect(_dagWidth(tester), greaterThanOrEqualTo(body / 2));
    });

    testWidgets('the canvas stays mounted through select, collapse and '
        'expand, so its pan and zoom survive', (tester) async {
      await _openMonitor(tester, size: _expandedSize);
      final canvas = tester.element(
        find.byKey(PipelineMonitorScreen.dagOverviewViewKey),
      );

      await _selectNode(tester, 'build');
      await tester.tap(find.byKey(MonitorCockpitBody.inspectorCollapseKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(MonitorCockpitBody.inspectorExpandKey));
      await tester.pumpAndSettle();

      expect(
        identical(
          tester.element(find.byKey(PipelineMonitorScreen.dagOverviewViewKey)),
          canvas,
        ),
        isTrue,
      );
    });

    testWidgets('afterwards: the width the user last set for this project', (
      tester,
    ) async {
      await _openMonitor(
        tester,
        size: _expandedSize,
        savedPreferences: <String, Object>{
          _preferencesKey: jsonEncode(<String, Object?>{
            'monitorInspectorWidth': 420.0,
          }),
        },
      );
      await _selectNode(tester, 'build');

      expect(_inspectorWidth(tester), closeTo(420, 1));
    });

    testWidgets("another project's width does not apply here", (tester) async {
      await _openMonitor(
        tester,
        size: _expandedSize,
        savedPreferences: <String, Object>{
          'workbench/another-project': jsonEncode(<String, Object?>{
            'monitorInspectorWidth': 500.0,
          }),
        },
      );
      await _selectNode(tester, 'build');

      expect(_inspectorWidth(tester), closeTo(_bodyWidth(tester) / 3, 1));
    });
  });

  group(
    'AC-003 a drag handle resizes the inspector and the width persists',
    () {
      testWidgets('dragging left grows it, dragging right shrinks it', (
        tester,
      ) async {
        await _openMonitor(tester, size: _expandedSize);
        await _selectNode(tester, 'build');
        final start = _inspectorWidth(tester);

        await _dragSplitter(tester, -160);
        final grown = _inspectorWidth(tester);
        expect(grown, greaterThan(start + 60));

        await _dragSplitter(tester, 110);
        expect(_inspectorWidth(tester), lessThan(grown - 40));
      });

      testWidgets('clamps to the inspector minimum and the canvas minimum', (
        tester,
      ) async {
        await _openMonitor(tester, size: _expandedSize);
        await _selectNode(tester, 'build');

        await _dragSplitter(tester, 2000);
        expect(
          _inspectorWidth(tester),
          closeTo(MonitorCockpitBody.inspectorMinWidth, 1),
        );

        await _dragSplitter(tester, -2000);
        expect(
          _dagWidth(tester),
          closeTo(MonitorCockpitBody.canvasMinWidth, 1),
        );
      });

      testWidgets('persists per project on drag end and survives a restart', (
        tester,
      ) async {
        await _openMonitor(tester, size: _expandedSize);
        await _selectNode(tester, 'build');
        expect((await _savedBlob())['monitorInspectorWidth'], isNull);

        await _dragSplitter(tester, -120);

        final dragged = _inspectorWidth(tester);
        final saved = (await _savedBlob())['monitorInspectorWidth'];
        expect(saved, isA<num>());
        expect((saved as num).toDouble(), closeTo(dragged, 1));

        // A restart: a fresh app over the stored width alone.
        await tester.pumpWidget(const SizedBox.shrink());
        await _openMonitor(
          tester,
          size: _expandedSize,
          savedPreferences: <String, Object>{
            _preferencesKey: jsonEncode(<String, Object?>{
              'monitorInspectorWidth': saved.toDouble(),
            }),
          },
        );
        await _selectNode(tester, 'build');
        expect(_inspectorWidth(tester), closeTo(dragged, 1));
      });
    },
  );

  group('AC-004 the inspector collapses to an edge bar', () {
    testWidgets('the collapse control carries a tooltip', (tester) async {
      await _openMonitor(tester, size: _expandedSize);
      await _selectNode(tester, 'build');

      final collapse = tester.widget<IconButton>(
        find.byKey(MonitorCockpitBody.inspectorCollapseKey),
      );
      expect(collapse.tooltip, AppTooltips.monitor.collapseInspector);
      expect(collapse.tooltip, isNotEmpty);
    });

    testWidgets('collapsing gives the canvas the full width while the node '
        'stays selected; the Inspector edge bar re-expands it', (tester) async {
      await _openMonitor(tester, size: _expandedSize);
      await _selectNode(tester, 'build');
      final width = _inspectorWidth(tester);

      await tester.tap(find.byKey(MonitorCockpitBody.inspectorCollapseKey));
      await tester.pumpAndSettle();

      expect(find.byKey(PipelineMonitorScreen.nodeDetailViewKey), findsNothing);
      expect(find.byKey(MonitorCockpitBody.inspectorExpandKey), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(MonitorCockpitBody.inspectorExpandKey),
          matching: find.text('Inspector'),
        ),
        findsOneWidget,
      );
      // The edge bar only exists while a node is selected.
      expect(_dagWidth(tester), closeTo(_bodyWidth(tester) - 28, 1));

      await tester.tap(find.byKey(MonitorCockpitBody.inspectorExpandKey));
      await tester.pumpAndSettle();

      expect(find.byKey(MonitorCockpitBody.inspectorExpandKey), findsNothing);
      expect(
        find.byKey(PipelineMonitorScreen.nodeDetailViewKey),
        findsOneWidget,
      );
      expect(_inspectorWidth(tester), closeTo(width, 1));
    });

    testWidgets('the Answer action re-expands a collapsed inspector', (
      tester,
    ) async {
      await _openMonitor(tester, size: _expandedSize);
      await _selectNode(tester, 'build');
      await tester.tap(find.byKey(MonitorCockpitBody.inspectorCollapseKey));
      await tester.pumpAndSettle();
      expect(find.byKey(PipelineMonitorScreen.nodeDetailViewKey), findsNothing);

      await tester.tap(find.byKey(MonitorRunHeader.answerButtonKey));
      await tester.pumpAndSettle();

      expect(find.byKey(MonitorCockpitBody.inspectorExpandKey), findsNothing);
      expect(
        find.byKey(PipelineMonitorScreen.nodeDetailViewKey),
        findsOneWidget,
      );
    });

    testWidgets('tapping another node keeps it collapsed; clearing the '
        'selection hides the edge bar and the next selection opens expanded', (
      tester,
    ) async {
      await _openMonitor(tester, size: _expandedSize);
      await _selectNode(tester, 'build');
      await tester.tap(find.byKey(MonitorCockpitBody.inspectorCollapseKey));
      await tester.pumpAndSettle();

      await _selectNode(tester, 'start');
      expect(find.byKey(MonitorCockpitBody.inspectorExpandKey), findsOneWidget);
      expect(find.byKey(PipelineMonitorScreen.nodeDetailViewKey), findsNothing);

      final dag = tester.getRect(
        find.byKey(PipelineMonitorScreen.dagOverviewViewKey),
      );
      await tester.tapAt(dag.bottomLeft + const Offset(24, -24));
      await tester.pumpAndSettle();
      _expectNoInspectorChrome();

      await _selectNode(tester, 'build');
      expect(
        find.byKey(PipelineMonitorScreen.nodeDetailViewKey),
        findsOneWidget,
      );
      expect(find.byKey(MonitorCockpitBody.inspectorExpandKey), findsNothing);
    });

    testWidgets('the collapsed state is not persisted', (tester) async {
      await _openMonitor(tester, size: _expandedSize);
      await _selectNode(tester, 'build');
      await tester.tap(find.byKey(MonitorCockpitBody.inspectorCollapseKey));
      await tester.pumpAndSettle();

      expect(
        (await _savedBlob()).keys.where(
          (key) => key.toLowerCase().contains('inspectorcollapsed'),
        ),
        isEmpty,
      );
    });
  });

  group('REQ-UI-100 scope: the medium and compact layouts are unchanged', () {
    testWidgets('medium width still opens the end-side sheet, with no splitter '
        'or collapse control', (tester) async {
      await _openMonitor(tester, size: _mediumSize);
      await _selectNode(tester, 'build');

      expect(find.byKey(MonitorCockpitBody.inspectorSheetKey), findsOneWidget);
      expect(find.byKey(MonitorCockpitBody.inspectorSplitterKey), findsNothing);
      expect(find.byKey(MonitorCockpitBody.inspectorCollapseKey), findsNothing);
    });
  });
}
