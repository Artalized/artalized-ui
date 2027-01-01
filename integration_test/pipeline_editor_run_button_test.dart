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

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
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

// REQ-UI-031 integration test: editor canvas toolbar Run button (AC-001
// through AC-005). The four `testWidgets` cases below correspond one-to-one
// with test cases TC-001 through TC-004;
// AC-005 (integration coverage on the integration runner) is satisfied by the
// existence of this file and its inclusion in `all_test.dart`.
//
// REQ-UI-102 AC-3: Run is no longer unconditionally a `FilledButton` --
// it is secondary (`OutlinedButton`) whenever Save is the toolbar's
// primary action (document dirty and writable). The `onPressed`
// assertions below read through the shared `ButtonStyleButton` base type
// instead of the concrete `FilledButton` type so they hold regardless of
// which one is currently rendered.

const _testProject = Project(
  id: 'proj-1',
  name: 'Editor Project',
  workspacePath: '/tmp/test-editor-run-button',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

// REQ-UI-031 AC-002: the YAML's local `pipeline.id` is intentionally
// DIFFERENT from the registered [Pipeline.id] below. The two can diverge
// (e.g. `conditional-watchdog.yaml` registers under the filename-derived id
// while its YAML carries `pipeline.id: conditional-watchdog-demo`), and the
// editor must dispatch `trigger_pipeline` against the registered id — not
// the YAML field — by reusing the [Pipeline] object the caller hands it.
const _testPipeline = Pipeline(
  id: 'pipe-1',
  pipelineConfig: '.artalized/pipelines/development.yaml',
  status: 'registered',
);

const _sampleYaml = '''
pipeline:
  id: yaml-local-id-differs-from-server

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
    build:
      uuid: build
      name: 'Agent #2'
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
  int readCount = 0;
  int writeCount = 0;
  String? lastWrittenYaml;
  // bug-003: report returned by [reviewPipeline]; null mimics a workspace
  // without the reviewer available.
  ReviewReport? nextReviewReport;

  @override
  Future<PipelineReadResult> readPipeline(String workspace, String pipelineConfig) async {
    readCount++;
    return PipelineReadResult(yaml: stored);
  }

  @override
  Future<String?> writePipeline(
      String workspace, String pipelineConfig, String yaml) async {
    writeCount++;
    lastWrittenYaml = yaml;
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
      nextReviewReport;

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

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

// Stub monitor used after the launcher submits and the app navigates to the
// monitor screen. The real WebSocket implementation would try to dial the
// server; this noop keeps streams open without I/O so the test can settle.
class _NoopMonitorService implements PipelineMonitorApiService {
  final _stateChanges = StreamController<DagNodeStateChange>.broadcast();
  final _outputChunks = StreamController<NodeOutputChunk>.broadcast();
  final _hitlPending = StreamController<HitlPendingItem>.broadcast();
  final _hitlPromptChunks = StreamController<HitlPromptChunk>.broadcast();
  final _runStateChanges = StreamController<RunStatusChange>.broadcast();
  final _draftUpdates = StreamController<HitlDraft>.broadcast();

  @override
  Future<void> initialize(String projectId, String pipelineId) async {}

  @override
  Future<List<PipelineRun>> listRuns() async => const [];

  @override
  Future<DagSnapshot> getDag(String runId) async =>
      DagSnapshot(runId: runId, nodes: const [], edges: const []);

  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async => const {};

  @override
  Future<void> triggerRun() async {}

  @override
  Stream<DagNodeStateChange> get stateChanges => _stateChanges.stream;

  @override
  Stream<NodeOutputChunk> get outputChunks => _outputChunks.stream;

  @override
  Stream<HitlPendingItem> get hitlPending => _hitlPending.stream;

  @override
  Stream<HitlPromptChunk> get hitlPromptChunks => _hitlPromptChunks.stream;

  @override
  Future<void> fetchPrompt(String runId, String nodeRunId) async {}

  @override
  Future<NodeThreadHistory> fetchThreadHistory(
          String runId, String nodeId) async =>
      const NodeThreadHistory(nodeRunId: null, turns: []);

  @override
  Future<void> respondToHitlMessage(
    String runId,
    String nodeRunId,
    String response, {
    int turnIndex = 0,
  }) async {}

  @override
  Future<void> respondToHitlAccept(String runId, String nodeRunId, {int turnIndex = 0}) async {}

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
  Stream<RunStatusChange> get runStateChanges => _runStateChanges.stream;

  @override
  Stream<HitlDraft> get draftUpdates => _draftUpdates.stream;

  final _chatPosted = StreamController<ChatMessagePosted>.broadcast();

  @override
  Stream<ChatMessagePosted> get chatMessagePosted => _chatPosted.stream;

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
  void dispose() {
    if (!_stateChanges.isClosed) _stateChanges.close();
    if (!_outputChunks.isClosed) _outputChunks.close();
    if (!_hitlPending.isClosed) _hitlPending.close();
    if (!_hitlPromptChunks.isClosed) _hitlPromptChunks.close();
    if (!_runStateChanges.isClosed) _runStateChanges.close();
    if (!_draftUpdates.isClosed) _draftUpdates.close();
    if (!_chatPosted.isClosed) _chatPosted.close();
  }
}

Future<void> _navigateToEditor(WidgetTester tester) async {
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();

  await openProjectInShell(tester);

  await pumpUntil(
    tester,
    () => find
        .byKey(ProjectOverviewTab.availableTileKey)
        .evaluate()
        .isNotEmpty,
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

Future<void> _pumpHarness(
  WidgetTester tester, {
  required _FakeEditorApiService editor,
  required FakePipelineLauncherApiService launcher,
  required FakePipelineOverviewApiService overview,
  required MockServer server,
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
        initialPipelines: [_testPipeline],
      ),
      pipelineLauncherApiService: launcher,
      pipelineOverviewApiServiceFactory: () => overview,
      monitorServiceFactory: (_, _) => _NoopMonitorService(),
      editorApiService: editor,
    ),
  );
  await tester.pumpAndSettle();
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

  group('PipelineEditorScreen Run button (REQ-UI-031)', () {
    testWidgets(
      'TC-001 AC-001: renders a primary-styled Run button in the editor toolbar',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        await _pumpHarness(
          tester,
          editor: _FakeEditorApiService(),
          launcher: FakePipelineLauncherApiService(),
          overview: FakePipelineOverviewApiService(
            initialPipelines: [_testPipeline],
          ),
          server: server,
        );
        await _navigateToEditor(tester);

        final runButton = find.byKey(PipelineEditorScreen.runButtonKey);
        expect(runButton, findsOneWidget);
        expect(
          tester.widget<ButtonStyleButton>(runButton).onPressed,
          isNotNull,
          reason: 'Run button should be enabled when no run is in flight',
        );
        // Label and icon are both present.
        expect(
          find.descendant(of: runButton, matching: find.text('Run')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: runButton,
            matching: find.byIcon(Icons.play_arrow),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'TC-002 AC-002: pressing Run with no unsaved edits routes through the '
      'launcher and dispatches trigger_pipeline',
      (tester) async {
        final editor = _FakeEditorApiService();
        final launcher = FakePipelineLauncherApiService();
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        await _pumpHarness(
          tester,
          editor: editor,
          launcher: launcher,
          overview: FakePipelineOverviewApiService(
            initialPipelines: [_testPipeline],
          ),
          server: server,
        );
        await _navigateToEditor(tester);

        // Press Run while clean.
        await tester.tap(find.byKey(PipelineEditorScreen.runButtonKey));
        await tester.pumpAndSettle();

        // Empty scan → launcher triggers immediately (AC-005), no form shown.
        expect(editor.writeCount, 0,
            reason: 'No save should occur when the editor is clean');

        expect(launcher.triggerCalls, hasLength(1));
        expect(launcher.triggerCalls.first.pipelineId, _testPipeline.id);
      },
    );

    testWidgets(
      'TC-003 AC-003: disabled with tooltip "Pipeline already running" '
      'when overview reports a live run for this pipeline',
      (tester) async {
        final launcher = FakePipelineLauncherApiService();
        final overview = FakePipelineOverviewApiService(
          initialPipelines: [_testPipeline],
          initialRunning: [
            RunningRunSummary(
              pipelineId: _testPipeline.id,
              run: const PipelineRun(
                id: 'run-1',
                runNumber: 1,
                branch: 'main',
                status: 'running',
                startedAt: '2026-01-01T00:00:00Z',
              ),
            ),
          ],
        );
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        await _pumpHarness(
          tester,
          editor: _FakeEditorApiService(),
          launcher: launcher,
          overview: overview,
          server: server,
        );
        await _navigateToEditor(tester);

        final runButton = find.byKey(PipelineEditorScreen.runButtonKey);
        expect(runButton, findsOneWidget);
        expect(
          tester.widget<ButtonStyleButton>(runButton).onPressed,
          isNull,
          reason: 'Run must be disabled while the pipeline has a live run',
        );

        // Tooltip wraps the button; assert its message verbatim against AC-003.
        final tooltip = find.ancestor(
          of: runButton,
          matching: find.byType(Tooltip),
        );
        expect(tooltip, findsOneWidget);
        expect(
          tester.widget<Tooltip>(tooltip).message,
          'Pipeline already running',
        );

        // Tapping a disabled FilledButton is a no-op; verify by asserting no
        // trigger was dispatched.
        await tester.tap(runButton, warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(launcher.triggerCalls, isEmpty);
      },
    );

    testWidgets(
      'TC-004 AC-004 accept: pressing Run while dirty opens "Save and run?", '
      'accepting saves the pipeline then triggers it',
      (tester) async {
        final editor = _FakeEditorApiService();
        final launcher = FakePipelineLauncherApiService();
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        await _pumpHarness(
          tester,
          editor: editor,
          launcher: launcher,
          overview: FakePipelineOverviewApiService(
            initialPipelines: [_testPipeline],
          ),
          server: server,
        );
        await _navigateToEditor(tester);

        // Dirty the editor by editing the build node's skill field. Tap the
        // node first to open the property panel, then edit the Skill TextField.
        await tester.tap(find.byKey(EditorDagCanvas.nodeKey('build')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(EditorRightPanel.contractTabKey));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Contract'),
          'edited-skill',
        );
        await tester.pump();

        // Press Run; the dialog should appear.
        await tester.tap(find.byKey(PipelineEditorScreen.runButtonKey));
        await tester.pumpAndSettle();

        expect(
          find.byKey(PipelineEditorScreen.saveAndRunDialogKey),
          findsOneWidget,
        );
        expect(find.text('Save and run?'), findsOneWidget);

        // Accept the dialog.
        await tester.tap(find.byKey(PipelineEditorScreen.saveAndRunConfirmKey));
        await tester.pumpAndSettle();

        // Save must have happened (writePipeline called once) and the
        // launcher screen must be in view.
        expect(editor.writeCount, 1);
        expect(editor.lastWrittenYaml, contains('edited-skill'));

        // Empty scan → launcher triggers immediately (AC-005), no form shown.
        expect(launcher.triggerCalls, hasLength(1));
        expect(launcher.triggerCalls.first.pipelineId, _testPipeline.id);
      },
    );

    testWidgets(
      'TC-004 AC-004 decline: pressing Run while dirty opens "Save and run?", '
      'declining cancels without saving or triggering',
      (tester) async {
        final editor = _FakeEditorApiService();
        final launcher = FakePipelineLauncherApiService();
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        await _pumpHarness(
          tester,
          editor: editor,
          launcher: launcher,
          overview: FakePipelineOverviewApiService(
            initialPipelines: [_testPipeline],
          ),
          server: server,
        );
        await _navigateToEditor(tester);

        await tester.tap(find.byKey(EditorDagCanvas.nodeKey('build')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(EditorRightPanel.contractTabKey));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Contract'),
          'edited-skill',
        );
        await tester.pump();

        await tester.tap(find.byKey(PipelineEditorScreen.runButtonKey));
        await tester.pumpAndSettle();
        expect(
          find.byKey(PipelineEditorScreen.saveAndRunDialogKey),
          findsOneWidget,
        );

        await tester.tap(find.byKey(PipelineEditorScreen.saveAndRunCancelKey));
        await tester.pumpAndSettle();

        expect(
          find.byKey(PipelineEditorScreen.saveAndRunDialogKey),
          findsNothing,
          reason: 'Dialog should dismiss on cancel',
        );
        expect(editor.writeCount, 0,
            reason: 'Cancel must not save the pipeline');
        expect(launcher.triggerCalls, isEmpty,
            reason: 'Cancel must not trigger the pipeline');
        // Editor remains in view (no navigation to the launcher).
        expect(
          find.byKey(PipelineEditorScreen.canvasViewKey),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'bug-003: Run is disabled with a tooltip when the latest review '
      'reports fatal findings',
      (tester) async {
        final editor = _FakeEditorApiService()
          ..nextReviewReport = _fatalReport;
        final launcher = FakePipelineLauncherApiService();
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        await _pumpHarness(
          tester,
          editor: editor,
          launcher: launcher,
          overview: FakePipelineOverviewApiService(
            initialPipelines: [_testPipeline],
          ),
          server: server,
        );
        await _navigateToEditor(tester);

        // Selecting a node fires the reviewer; the fatal report lands and
        // must disable the Run action.
        await tester.tap(find.byKey(EditorDagCanvas.nodeKey('build')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(EditorRightPanel.contractTabKey));
        await tester.pumpAndSettle();

        final runButton = find.byKey(PipelineEditorScreen.runButtonKey);
        expect(runButton, findsOneWidget);
        expect(
          tester.widget<ButtonStyleButton>(runButton).onPressed,
          isNull,
          reason: 'Run must be disabled while fatal review findings exist',
        );
        final tooltip = find.ancestor(
          of: runButton,
          matching: find.byType(Tooltip),
        );
        expect(
          tester.widget<Tooltip>(tooltip).message,
          'Fix fatal review findings before running',
        );

        await tester.tap(runButton, warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(launcher.triggerCalls, isEmpty);
      },
    );

    testWidgets(
      'bug-005: a stale fatal review disables Run only while the editor is '
      'clean; a dirty correction re-enables it and reaches "Save and run?"',
      (tester) async {
        final editor = _FakeEditorApiService()
          ..nextReviewReport = _fatalReport;
        final launcher = FakePipelineLauncherApiService();
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        await _pumpHarness(
          tester,
          editor: editor,
          launcher: launcher,
          overview: FakePipelineOverviewApiService(
            initialPipelines: [_testPipeline],
          ),
          server: server,
        );
        await _navigateToEditor(tester);

        // Selecting a node fires the reviewer; the fatal report lands while
        // the editor is CLEAN, so Run must be disabled with the tooltip.
        await tester.tap(find.byKey(EditorDagCanvas.nodeKey('build')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(EditorRightPanel.contractTabKey));
        await tester.pumpAndSettle();

        final runButton = find.byKey(PipelineEditorScreen.runButtonKey);
        expect(
          tester.widget<ButtonStyleButton>(runButton).onPressed,
          isNull,
          reason: 'clean editor + fatal report must disable Run',
        );

        // Correct the config in the property panel WITHOUT saving. The
        // report is now stale (it reflects the last-saved state), so Run
        // must re-enable and route through the save-and-run gate instead.
        await tester.enterText(
          find.widgetWithText(TextField, 'Contract'),
          'corrected-contract',
        );
        await tester.pump();

        expect(
          tester.widget<ButtonStyleButton>(runButton).onPressed,
          isNotNull,
          reason: 'dirty editor must keep Run enabled despite a stale '
              'fatal report — save-and-run re-reviews after save',
        );

        // Pressing Run reaches the "Save and run?" dialog (previously
        // unreachable because the button stayed disabled).
        await tester.tap(runButton);
        await tester.pumpAndSettle();
        expect(
          find.byKey(PipelineEditorScreen.saveAndRunDialogKey),
          findsOneWidget,
        );

        // Decline: nothing saved, nothing launched, editor stays in view.
        await tester.tap(find.byKey(PipelineEditorScreen.saveAndRunCancelKey));
        await tester.pumpAndSettle();
        expect(editor.writeCount, 0);
        expect(launcher.triggerCalls, isEmpty);
        expect(
          find.byKey(PipelineEditorScreen.canvasViewKey),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'bug-003: accepting "Save and run?" saves but does not launch when the '
      'just-saved pipeline reviews with fatal findings',
      (tester) async {
        final editor = _FakeEditorApiService();
        final launcher = FakePipelineLauncherApiService();
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        await _pumpHarness(
          tester,
          editor: editor,
          launcher: launcher,
          overview: FakePipelineOverviewApiService(
            initialPipelines: [_testPipeline],
          ),
          server: server,
        );
        await _navigateToEditor(tester);

        // Dirty the editor: clear the build node's contract so the saved
        // file will carry the neither-set fatal condition.
        await tester.tap(find.byKey(EditorDagCanvas.nodeKey('build')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(EditorRightPanel.contractTabKey));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Contract'),
          '',
        );
        await tester.pump();

        // The reviewer now reports the saved file as fatally broken.
        editor.nextReviewReport = _fatalReport;

        await tester.tap(find.byKey(PipelineEditorScreen.runButtonKey));
        await tester.pumpAndSettle();
        expect(
          find.byKey(PipelineEditorScreen.saveAndRunDialogKey),
          findsOneWidget,
        );
        await tester.tap(find.byKey(PipelineEditorScreen.saveAndRunConfirmKey));
        await tester.pumpAndSettle();

        // The save happened, but the fatal finding must block the launch.
        expect(editor.writeCount, 1);
        expect(launcher.triggerCalls, isEmpty,
            reason: 'a pipeline with fatal review findings must not launch');
        expect(
          find.byKey(PipelineEditorScreen.canvasViewKey),
          findsOneWidget,
          reason: 'the editor stays in view so the findings can be fixed',
        );
        // The Run button is now disabled with the explanatory tooltip.
        expect(
          tester
              .widget<ButtonStyleButton>(
                  find.byKey(PipelineEditorScreen.runButtonKey))
              .onPressed,
          isNull,
        );
      },
    );
  });
}

// bug-003: canonical fatal report mirroring the engine reviewer's
// neither-set finding for an agent node.
const _fatalReport = ReviewReport(
  rootPipeline: '.artalized/pipelines/development.yaml',
  pipelinesVisited: ['.artalized/pipelines/development.yaml'],
  findings: [
    ReviewFinding(
      severity: ReviewSeverity.fatal,
      category: 'agent-instruction-source',
      message:
          "'agent' node requires either 'contract' (agent contract name) or "
          "'prompt' (inline instruction string) (neither-set)",
      path: 'development > build',
      nodeId: 'build',
    ),
  ],
  fatalCount: 1,
  warningCount: 0,
  infoCount: 0,
);
