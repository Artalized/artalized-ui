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
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_launcher_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';
import 'package:shared_preferences/shared_preferences.dart';

// REQ-UI-056 integration test: active-run navigation shortcut in the pipeline
// editor (AC-001 through AC-005, AC-007), as test cases TC-001 through TC-005
// and TC-007.
//
// AC-006 (demo surfaces) is validated manually by hand.

const _testProject = Project(
  id: 'proj-1',
  name: 'Editor Project',
  workspacePath: '/tmp/test-editor-active-run',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'pipe-1',
  pipelineConfig: '.artalized/pipelines/development.yaml',
  status: 'registered',
);

// A second pipeline whose runs must NOT appear in the indicator for pipe-1.
const _otherPipeline = Pipeline(
  id: 'pipe-other',
  pipelineConfig: '.artalized/pipelines/other.yaml',
  status: 'registered',
);

const _sampleYaml = '''
pipeline:
  id: sample-pipeline

  nodes:
    start:
      uuid: start
      name: 'Start'
      type: start
      run_lane: main
    build:
      uuid: build
      name: 'Build'
      type: agent
      skill: build
      input: start.output
''';

class _FakeEditorApiService implements PipelineEditorApiService {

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
  String stored = _sampleYaml;

  @override
  Future<PipelineReadResult> readPipeline(String workspace, String pipelineConfig) async =>
      PipelineReadResult(yaml: stored);

  @override
  Future<String?> writePipeline(
      String workspace, String pipelineConfig, String yaml) async {
    stored = yaml;
    return null;
  }

  // REQ-PIPELINE-071 AC-011: on-demand stub run -- not exercised by
  // this fixture's tests, so a null report is sufficient.
  @override
  Future<StubRunReport?> stubRunPipeline(
          String workspace, String pipelineConfig) async =>
      null;

  @override
  Future<PipelineValidationResult> validatePipeline(
          String workspace, String pipelineConfig, String yaml) async =>
      const PipelineValidationResult(valid: true);

  @override
  Future<ReviewReport?> reviewPipeline(
          String workspace, String pipelineConfig) async =>
      null;

  @override
  Future<WorkspaceBrowseResult> browseWorkspace(
          String projectId, String path) async =>
      WorkspaceBrowseResult(path: path, entries: const []);

  @override
  Future<Map<String, String>> readArtializedModels(String workspace) async =>
      const {};

  @override
  Future<Map<String, String>> readArtializedConfigKeys(String workspace) async =>
      const {};

  @override
  Future<List<ContractInfo>> readWorkspaceContracts(String workspace) async =>
      const [];
}

// Noop monitor service — avoids WebSocket I/O while the editor test navigates
// through the launcher to the monitor screen in TC-002/TC-003.
class _NoopMonitorService implements PipelineMonitorApiService {
  @override
  Future<void> initialize(String projectId, String pipelineId) async {}

  @override
  Future<List<PipelineRun>> listRuns() async => const [];

  @override
  Future<DagSnapshot> getDag(String runId) async =>
      DagSnapshot(runId: runId, nodes: const [], edges: const []);

  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async =>
      const {};

  @override
  Future<void> triggerRun() async {}

  @override
  Stream<DagNodeStateChange> get stateChanges => const Stream.empty();

  @override
  Stream<NodeOutputChunk> get outputChunks => const Stream.empty();

  @override
  Stream<HitlPendingItem> get hitlPending => const Stream.empty();

  @override
  Stream<HitlPromptChunk> get hitlPromptChunks => const Stream.empty();

  @override
  Future<void> fetchPrompt(String runId, String nodeRunId) async {}

  @override
  Future<NodeThreadHistory> fetchThreadHistory(
          String runId, String nodeId) async =>
      const NodeThreadHistory(nodeRunId: null, turns: []);

  @override
  Future<void> respondToHitlMessage(String runId, String nodeRunId,
      String response, {int turnIndex = 0}) async {}

  @override
  Future<void> respondToHitlAccept(String runId, String nodeRunId,
      {int turnIndex = 0}) async {}

  @override
  Future<void> respondToHitlReviewDecide(String runId, String nodeRunId,
      {required String decision,
          String? feedback,
          Object? editedOutput}) async {}

  @override
  Future<void> fetchDraft(String runId, String nodeRunId) async {}

  @override
  Future<void> subscribeRun(String runId) async {}

  @override
  Future<void> unsubscribeRun(String runId) async {}

  @override
  Stream<RunStatusChange> get runStateChanges => const Stream.empty();

  @override
  Stream<HitlDraft> get draftUpdates => const Stream.empty();

  @override
  Stream<ChatMessagePosted> get chatMessagePosted => const Stream.empty();

  @override
  Future<List<ChatMessage>> getGlobalThread(String runId,
          {int cursor = 0}) async =>
      const [];

  @override
  Future<({int id, String createdAt})> postChatMessage(
          String runId, String body) =>
      throw UnimplementedError();

  @override
  Future<void> markChatRead(
      String runId, String threadKey, int lastSeenMessageId) async {}

  @override
  Future<List<ChatThread>> listChatThreads(String runId) async => const [];

  @override
  void dispose() {}
}

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

// Pumps the full app harness and returns the fakes for assertions.
Future<void> _pumpHarness(
  WidgetTester tester, {
  required _FakeEditorApiService editor,
  required FakePipelineOverviewApiService overview,
  required MockServer server,
  List<Pipeline> pipelines = const [_testPipeline],
}) async {
  await tester.pumpWidget(
    ArtalizedApp(
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(
        initialProjects: [_testProject],
      ),
      pipelineApiService: FakePipelineApiService(
        initialPipelines: pipelines,
      ),
      pipelineLauncherApiService: FakePipelineLauncherApiService(),
      pipelineOverviewApiServiceFactory: () => overview,
      monitorServiceFactory: (_, _) => _NoopMonitorService(),
      editorApiService: editor,
    ),
  );
  await tester.pumpAndSettle();
}

// Navigates from the login screen to the pipeline editor for the first
// available pipeline tile (`.first` — safe when exactly one tile exists).
Future<void> _navigateToEditor(WidgetTester tester) async {
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();

  await openProjectInShell(tester);

  await pumpUntil(
    tester,
    () =>
        find.byKey(ProjectOverviewTab.availableTileKey).evaluate().isNotEmpty,
    description: 'available pipeline tile',
  );

  await tester.tap(find.byKey(ProjectOverviewTab.availableTileKey));
  await tester.pumpAndSettle();

  await pumpUntil(
    tester,
    () =>
        find.byKey(PipelineEditorScreen.canvasViewKey).evaluate().isNotEmpty ||
        find.byKey(PipelineEditorScreen.yamlViewKey).evaluate().isNotEmpty,
    description: 'editor loaded',
    timeout: const Duration(seconds: 10),
  );
}

// Variant of [_navigateToEditor] that explicitly taps the first available
// tile. Used when more than one pipeline tile exists so the tap is unambiguous.
Future<void> _navigateToEditorFirst(WidgetTester tester) async {
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();

  await openProjectInShell(tester);

  await pumpUntil(
    tester,
    () =>
        find.byKey(ProjectOverviewTab.availableTileKey).evaluate().isNotEmpty,
    description: 'available pipeline tile',
  );

  await tester
      .tap(find.byKey(ProjectOverviewTab.availableTileKey).first);
  await tester.pumpAndSettle();

  await pumpUntil(
    tester,
    () =>
        find.byKey(PipelineEditorScreen.canvasViewKey).evaluate().isNotEmpty ||
        find.byKey(PipelineEditorScreen.yamlViewKey).evaluate().isNotEmpty,
    description: 'editor loaded',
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

  group('PipelineEditorScreen active-run indicator (REQ-UI-056)', () {
    // TC-001 / AC-001: indicator appears with correct label when one active run
    // exists for the pipeline being edited.
    testWidgets(
      'TC-001 AC-001: indicator appears with "1 active" when one active run '
      'exists for the edited pipeline',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        final overview = FakePipelineOverviewApiService(
          initialPipelines: [_testPipeline],
          initialRunning: [
            RunningRunSummary(
              pipelineId: _testPipeline.id,
              run: const PipelineRun(
                id: 'run-a1b2c3d4',
                runNumber: 1,
                branch: 'main',
                status: 'running',
                startedAt: '2026-01-01T00:00:00Z',
              ),
            ),
          ],
        );

        await _pumpHarness(
          tester,
          editor: _FakeEditorApiService(),
          overview: overview,
          server: server,
        );
        await _navigateToEditor(tester);

        final indicator =
            find.byKey(PipelineEditorScreen.activeRunIndicatorKey);
        expect(indicator, findsOneWidget,
            reason: 'active-run indicator must be visible with one active run');

        // Label reads "1 active" (accurate for both running and paused states).
        expect(
          find.descendant(of: indicator, matching: find.text('1 active')),
          findsOneWidget,
        );
      },
    );

    // TC-001-paused / AC-001: indicator appears for a paused run (paused is an
    // active/non-terminal status per spec). Covers the _isRunning predicate fix
    // for bug-001 (both controller and API service).
    testWidgets(
      'TC-001-paused AC-001: indicator appears with "1 active" when one paused '
      'run exists for the edited pipeline',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        final overview = FakePipelineOverviewApiService(
          initialPipelines: [_testPipeline],
          initialRunning: [
            RunningRunSummary(
              pipelineId: _testPipeline.id,
              run: const PipelineRun(
                id: 'run-paused-11223344',
                runNumber: 1,
                branch: 'main',
                status: 'paused',
                startedAt: '2026-01-01T00:00:00Z',
              ),
            ),
          ],
        );

        await _pumpHarness(
          tester,
          editor: _FakeEditorApiService(),
          overview: overview,
          server: server,
        );
        await _navigateToEditor(tester);

        final indicator =
            find.byKey(PipelineEditorScreen.activeRunIndicatorKey);
        expect(indicator, findsOneWidget,
            reason: 'active-run indicator must be visible for a paused run');

        // Paused runs are active; label reads "1 active" (accurate for paused state).
        expect(
          find.descendant(of: indicator, matching: find.text('1 active')),
          findsOneWidget,
        );
      },
    );

    // TC-004 / AC-004: indicator is absent when no active runs exist.
    testWidgets(
      'TC-004 AC-004: indicator is absent and no residual state when no active '
      'runs exist for the edited pipeline',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        final overview = FakePipelineOverviewApiService(
          initialPipelines: [_testPipeline],
        );

        await _pumpHarness(
          tester,
          editor: _FakeEditorApiService(),
          overview: overview,
          server: server,
        );
        await _navigateToEditor(tester);

        expect(
          find.byKey(PipelineEditorScreen.activeRunIndicatorKey),
          findsNothing,
          reason: 'indicator must be absent when no runs are active',
        );
      },
    );

    // TC-004 (isolation) / AC-004: runs for a different pipeline must not
    // cause the indicator to appear for the pipeline being edited.
    testWidgets(
      'TC-004 (isolation): runs for a different pipeline do not affect the '
      'indicator for the pipeline being edited',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        final overview = FakePipelineOverviewApiService(
          initialPipelines: [_testPipeline, _otherPipeline],
          initialRunning: [
            RunningRunSummary(
              pipelineId: _otherPipeline.id,
              run: const PipelineRun(
                id: 'run-other-99887766',
                runNumber: 1,
                branch: 'main',
                status: 'running',
                startedAt: '2026-01-01T00:00:00Z',
              ),
            ),
          ],
        );

        await _pumpHarness(
          tester,
          editor: _FakeEditorApiService(),
          overview: overview,
          server: server,
          pipelines: [_testPipeline, _otherPipeline],
        );
        // Navigate to pipe-1's editor. Two available tiles exist; use first to
        // land on pipe-1 (which has no active runs — only pipe-other does).
        await _navigateToEditorFirst(tester);

        expect(
          find.byKey(PipelineEditorScreen.activeRunIndicatorKey),
          findsNothing,
          reason: 'indicator must not appear for a different pipeline\'s runs',
        );
      },
    );

    // TC-002 / AC-002: tapping the indicator with exactly one active run
    // navigates directly to the run detail (monitor) screen — no picker shown.
    testWidgets(
      'TC-002 AC-002: tapping indicator with one active run navigates directly '
      'to the run detail screen without a picker',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        final overview = FakePipelineOverviewApiService(
          initialPipelines: [_testPipeline],
          initialRunning: [
            RunningRunSummary(
              pipelineId: _testPipeline.id,
              run: const PipelineRun(
                id: 'run-a1b2c3d4',
                runNumber: 1,
                branch: 'main',
                status: 'running',
                startedAt: '2026-01-01T00:00:00Z',
              ),
            ),
          ],
        );

        await _pumpHarness(
          tester,
          editor: _FakeEditorApiService(),
          overview: overview,
          server: server,
        );
        await _navigateToEditor(tester);

        // Picker must not be visible before the tap.
        expect(find.byKey(PipelineEditorScreen.activeRunPickerKey), findsNothing,
            reason: 'picker must not appear before the indicator is tapped');

        // Tap the indicator.
        await tester.tap(find.byKey(PipelineEditorScreen.activeRunIndicatorKey));
        await tester.pumpAndSettle();

        // The picker must NOT appear — navigation goes direct (AC-002).
        expect(find.byKey(PipelineEditorScreen.activeRunPickerKey), findsNothing,
            reason: 'no picker for a single active run');

        // The monitor screen must be in view (it renders a CircularProgress
        // or the run list; the scaffold is the reliable anchor).
        expect(find.byType(PipelineMonitorScreen), findsOneWidget,
            reason:
                'should navigate directly to the run detail (monitor) screen');
      },
    );

    // TC-003 / AC-003: tapping the indicator with two or more active runs
    // opens a picker listing run identifiers; selecting one navigates to that
    // run's detail screen.
    testWidgets(
      'TC-003 AC-003: tapping indicator with two active runs opens a picker; '
      'selecting an entry navigates to the run detail screen',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        // Start times sit within the relative-time window (7 days) so the
        // picker renders "Xd ago" whatever the wall-clock date the suite
        // runs on; a fixed calendar date ages out into an absolute date.
        final now = DateTime.now().toUtc();
        final twoDaysAgo =
            now.subtract(const Duration(days: 2)).toIso8601String();
        final oneDayAgo =
            now.subtract(const Duration(days: 1)).toIso8601String();
        final overview = FakePipelineOverviewApiService(
          initialPipelines: [_testPipeline],
          initialRunning: [
            RunningRunSummary(
              pipelineId: _testPipeline.id,
              run: PipelineRun(
                id: 'run-aaaabbbb',
                runNumber: 1,
                branch: 'main',
                status: 'running',
                startedAt: twoDaysAgo,
              ),
            ),
            RunningRunSummary(
              pipelineId: _testPipeline.id,
              run: PipelineRun(
                id: 'run-ccccdddd',
                runNumber: 2,
                branch: 'main',
                status: 'running',
                startedAt: oneDayAgo,
              ),
            ),
          ],
        );

        await _pumpHarness(
          tester,
          editor: _FakeEditorApiService(),
          overview: overview,
          server: server,
        );
        await _navigateToEditor(tester);

        // Indicator shows "2 active".
        final indicator =
            find.byKey(PipelineEditorScreen.activeRunIndicatorKey);
        expect(indicator, findsOneWidget);
        expect(
          find.descendant(of: indicator, matching: find.text('2 active')),
          findsOneWidget,
        );

        // Tap the indicator to open the picker.
        await tester.tap(indicator);
        await tester.pumpAndSettle();

        final picker = find.byKey(PipelineEditorScreen.activeRunPickerKey);
        expect(picker, findsOneWidget,
            reason: 'picker dialog must open with two active runs');

        // Both short run IDs must be listed (last 8 chars of the run IDs).
        expect(find.text('aaaabbbb'), findsOneWidget,
            reason: 'first run short ID must appear in the picker');
        expect(find.text('ccccdddd'), findsOneWidget,
            reason: 'second run short ID must appear in the picker');

        // AC-003 requires "at minimum: run identifier and start timestamp".
        // The startedAt values are a day or two in the past, so the picker
        // renders "Xd ago".
        expect(
          find.descendant(of: picker, matching: find.textContaining('ago')),
          findsWidgets,
          reason: 'picker must show a start timestamp for each active run (AC-003)',
        );

        // Select the first entry and verify navigation to the monitor screen.
        await tester.tap(find.text('aaaabbbb'));
        await tester.pumpAndSettle();

        expect(find.byKey(PipelineEditorScreen.activeRunPickerKey), findsNothing,
            reason: 'picker must close after selection');
        expect(find.byType(PipelineMonitorScreen), findsOneWidget,
            reason: 'selecting a picker entry navigates to the run detail screen');
      },
    );

    // TC-005 / AC-005: the indicator updates reactively via ListenableBuilder —
    // when a run starts the indicator appears without a reload; when a run
    // ends (terminal status) the indicator disappears without a reload.
    testWidgets(
      'TC-005 AC-005: indicator appears when a run starts and disappears when '
      'it ends — reactively without reload',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        // Start with no active runs.
        final overview = FakePipelineOverviewApiService(
          initialPipelines: [_testPipeline],
        );

        await _pumpHarness(
          tester,
          editor: _FakeEditorApiService(),
          overview: overview,
          server: server,
        );
        await _navigateToEditor(tester);

        // No indicator initially.
        expect(
          find.byKey(PipelineEditorScreen.activeRunIndicatorKey),
          findsNothing,
          reason: 'no indicator before any run starts',
        );

        // Emit a run-started broadcast — this drives the controller's
        // _onRunStateChange which adds to _runningById and calls notifyListeners,
        // causing the ListenableBuilder to rebuild the indicator.
        overview.emitRunState(const RunStateChange(
          runId: 'run-reactive-11223344',
          pipelineId: 'pipe-1',
          status: 'running',
        ));
        await tester.pumpAndSettle();

        expect(
          find.byKey(PipelineEditorScreen.activeRunIndicatorKey),
          findsOneWidget,
          reason: 'indicator must appear reactively after run starts',
        );
        expect(
          find.text('1 active'),
          findsOneWidget,
        );

        // Emit a terminal status for the same run — controller drops it from
        // _runningById and notifies; indicator should disappear. 'completed'
        // is the real terminal pipeline-run status (server/artalized_server/
        // api.py _TERMINAL_RUN_STATUSES via isTerminalRunStatus());
        // 'succeeded' is only ever emitted for node-run status, a separate
        // vocabulary, so using it here would never satisfy the isTerminal
        // branch in PipelineOverviewController._onRunStateChange.
        overview.emitRunState(const RunStateChange(
          runId: 'run-reactive-11223344',
          pipelineId: 'pipe-1',
          status: 'completed',
        ));
        await tester.pumpAndSettle();

        expect(
          find.byKey(PipelineEditorScreen.activeRunIndicatorKey),
          findsNothing,
          reason:
              'indicator must disappear reactively after the run completes',
        );
      },
    );
  });
}
