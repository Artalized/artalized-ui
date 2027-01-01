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

// REQ-UI-032 AC-005 — cross-target consolidated flow for the workflow -> agent
// rename. One integration file exercises the full acceptance checklist:
//   1. the new-node palette lists "Agent" and never "Workflow" (AC-001/AC-002);
//   2. creating an agent node, saving, and reloading persists `type: agent`
//      (and never `type: workflow`) in the round-tripped YAML (AC-001);
//   3. loading a pipeline with an agent node into the monitor renders the
//      node's transcript in the detail pane (AC-003).
//
// Per the project's Flutter integration-first strategy this file runs
// unmodified via `flutter test integration_test/req_ui_032_test.dart -d
// <device>` on each supported target (web, Linux, Android). In this
// environment `flutter devices` reports `linux` and `chrome`; Android
// verification is documented as a manual step in the REQ-UI-032 test plan
// (TC-005) rather than silently skipped.

const _testProject = Project(
  id: 'proj-1',
  name: 'REQ-UI-032 Project',
  workspacePath: '/tmp/test-req-ui-032',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'pipe-1',
  pipelineConfig: '.artalized/pipelines/req-ui-032.yaml',
  status: 'registered',
);

const _testRunningRun = PipelineRun(
  id: 'run-1',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

// Editor fixture: a start -> agent -> script pipeline whose middle node uses the
// canonical `type: agent` token.
const _agentYaml = '''
pipeline:
  id: req-ui-032-pipeline

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      branch: main
    analyse:
      uuid: analyse
      name: 'Agent #2'
      type: agent
      contract: analyse
      input: start.output
    build:
      uuid: build
      name: 'Script #3'
      type: script
      script: build.sh
      input: analyse.output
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
  _FakeEditorApiService(this.stored);

  String stored;
  String? lastWrittenYaml;

  @override
  Future<PipelineReadResult> readPipeline(String workspace, String pipelineConfig) async =>
      PipelineReadResult(yaml: stored);

  @override
  Future<String?> writePipeline(
      String workspace, String pipelineConfig, String yaml) async {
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

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

// Monitor fixture: a single completed agent node carrying a transcript.
final _dagResponse = {
  'type': 'run_dag',
  'dag': {
    'run_id': 'run-1',
    'nodes': [
      {
        'id': 'node-agent',
        'label': 'Analyse',
        'kind': 'agent',
        'state': 'completed',
      },
    ],
    'edges': [],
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
  'node_runs': [],
};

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

Widget _editorApp({
  required PipelineEditorApiService editorApiService,
  required String serverUrl,
}) {
  return ArtalizedApp(
    runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
    incidentsApiServiceFactory: () => FakeIncidentsApiService(),
    authClient: FakeAuthClient(),
    initialServerUrl: serverUrl,
    connectionPollInterval: const Duration(milliseconds: 200),
    connectionRequestTimeout: const Duration(seconds: 1),
    projectApiService: FakeProjectApiService(initialProjects: [_testProject]),
    pipelineApiService:
        FakePipelineApiService(initialPipelines: [_testPipeline]),
    pipelineOverviewApiServiceFactory: () =>
        FakePipelineOverviewApiService(initialPipelines: [_testPipeline]),
    editorApiService: editorApiService,
  );
}

Widget _monitorApp(String serverUrl) {
  return ArtalizedApp(
    runningPipelinesApiServiceFactory: _runningPipelinesFactory(),
    incidentsApiServiceFactory: () => FakeIncidentsApiService(),
    authClient: FakeAuthClient(),
    initialServerUrl: serverUrl,
    connectionPollInterval: const Duration(milliseconds: 200),
    connectionRequestTimeout: const Duration(seconds: 1),
    projectApiService: FakeProjectApiService(initialProjects: [_testProject]),
    pipelineApiService:
        FakePipelineApiService(initialPipelines: [_testPipeline]),
    pipelineLauncherApiService: FakePipelineLauncherApiService(),
    pipelineOverviewApiServiceFactory: _overviewFactory(),
  );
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
    () => find.byKey(PipelineEditorScreen.canvasViewKey).evaluate().isNotEmpty,
    description: 'editor loaded',
    timeout: const Duration(seconds: 10),
  );
}

Future<void> _navigateToMonitor(WidgetTester tester) async {
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openProjectInShell(tester);
  // REQ-UI-086: the running pipeline's doorway to its monitor is now the
  // workbench sidebar's Runs section, not a `ProjectOverviewTab` tile.
  await openRunMonitorFromSidebar(tester, _testRunningRun.id);
  await pumpUntil(
    tester,
    () => find.byKey(PipelineMonitorScreen.dagOverviewViewKey).evaluate().isNotEmpty
        || find.byKey(PipelineMonitorScreen.errorKey).evaluate().isNotEmpty,
    description: 'monitor loaded',
    timeout: const Duration(seconds: 10),
  );
}

Future<void> _installAgentWsHandler(MockServer server) async {
  server.respondToWebSocket('/', (session) async {
    await session.receiveJson();
    session.sendJson({'type': 'auth_ok'});

    // REQ-UI-086: seeding the fixture's running run into
    // `FakeRunningPipelinesApiService` (so it appears in the sidebar) also
    // makes `WorkbenchShell`'s `RunningPipelinesThreadUnreadSource` open its
    // own real monitor connection for it (to seed the unread-thread badge),
    // entirely independent of the connection this test drives through to
    // the monitor tab (see req_ui_064_test.dart's own rationale for the same
    // pattern). That second connection only ever asks for a project
    // subscribe and a chat thread list, never a DAG, so it stalls partway
    // through this fixed sequence and closes at test teardown -- wrap the
    // sequence so that expected close never surfaces as an uncaught
    // exception on the wrong connection.
    try {
      final projectSub = await session.receiveJson();
      session.sendJson({
        'type': 'runs_subscribed',
        'scope': projectSub['scope'],
        'scope_id': projectSub['scope_id'],
      });

      await session.receiveJson();
      session.sendJson(_runsListResponse);

      await session.receiveJson();
      session.sendJson(_dagResponse);

      await session.receiveJson();
      session.sendJson(_nodeOutputsResponse);

      final runSub = await session.receiveJson();
      session.sendJson({
        'type': 'runs_subscribed',
        'scope': runSub['scope'],
        'scope_id': runSub['scope_id'],
      });
    } on StateError {
      return;
    }

    // Transcript for the completed agent node — the detail pane renders this
    // via the AgentNodeOutput branch (the former workflow branch).
    session.sendJson({
      'type': 'node.output_chunk',
      'run_id': 'run-1',
      'node_id': 'node-agent',
      'content': 'Analysing the request...\nComplete.',
    });

    await session.done.catchError((_) {});
  });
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

  group('REQ-UI-032 AC-005: agent rename cross-target flow', () {
    testWidgets(
      'palette lists Agent (not Workflow); creating + saving an agent node '
      'persists type: agent and round-trips',
      (tester) async {
        final fakeEditor = _FakeEditorApiService(_agentYaml);
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        addTearDown(server.stop);

        await tester.pumpWidget(_editorApp(
          editorApiService: fakeEditor,
          serverUrl: server.url,
        ));
        await tester.pumpAndSettle();
        await _navigateToEditor(tester);

        // AC-001 / AC-002: the new-node palette offers "Agent" and never
        // "Workflow".
        await tester.tap(find.byKey(PipelineEditorScreen.addNodeButtonKey));
        await tester.pumpAndSettle();
        expect(find.widgetWithText(ListTile, 'Agent'), findsOneWidget);
        expect(find.widgetWithText(ListTile, 'Workflow'), findsNothing);

        // Create an agent node from the palette.
        await tester.tap(find.widgetWithText(ListTile, 'Agent'));
        await tester.pumpAndSettle();

        // Save and inspect the persisted YAML (AC-001): the newly created node
        // serializes to `type: agent`, and the hard cutover means the retired
        // `type: workflow` token appears nowhere.
        await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
        await tester.pumpAndSettle();

        final written = fakeEditor.lastWrittenYaml;
        expect(written, isNotNull);
        expect(written, contains('type: agent'));
        expect(written, isNot(contains('type: workflow')));

        // Reload: re-parsing the saved YAML yields agent-kind nodes and no
        // node collapses onto a stale workflow token.
        final reparsed = parsePipelineYaml(written!);
        expect(reparsed.isSuccess, isTrue);
        final agentNodes = reparsed.state!.nodes
            .where((n) => n.type == DagNodeKind.agent)
            .toList();
        expect(agentNodes.length, greaterThanOrEqualTo(2),
            reason: 'the seeded analyse node plus the newly created agent node');
      },
    );

    testWidgets(
      'monitor detail pane renders an agent node transcript (AC-003)',
      (tester) async {
        final server = await MockServer.start();
        server.respondTo('/health', _okHealth);
        await _installAgentWsHandler(server);
        addTearDown(server.stop);

        await tester.pumpWidget(_monitorApp(server.url));
        await tester.pumpAndSettle();
        await _navigateToMonitor(tester);

        // The agent node renders on the DAG overview.
        expect(
          find.byKey(DagNodeWidget.nodeKey('node-agent')),
          findsOneWidget,
        );

        // Selecting it opens the node detail pane with the agent transcript.
        await tester.tap(find.byKey(DagNodeWidget.nodeKey('node-agent')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(PipelineMonitorScreen.nodeDetailViewKey),
          findsOneWidget,
        );
        expect(find.textContaining('Analysing'), findsOneWidget);
      },
    );
  });
}
