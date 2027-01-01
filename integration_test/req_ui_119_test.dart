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

// REQ-UI-119: the overlay marker at the real WebSocket boundary. The server
// replies are its own, captured by
// `server/tests/test_overlay_markers.py::test_ui_overlay_fixture_matches_real_wire`
// (`integration_test/fixtures/overlay_wire.json`). The run monitor's node
// detail and the editor's property panel mark the nodes an overlay changed,
// the editor shows a refused overlay in its findings panel on open, and a
// save writes no overlay value into the pipeline file.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/widgets/overlay_marker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/monitor_navigation.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';
import 'helpers/token_wire_fixtures.dart';

const _overlayFile = '.artalized/overlays/reference/example-project-overlay.yaml';

const _project = Project(
  id: 'project-overlay-1',
  name: 'Test Project',
  workspacePath: '/tmp/test-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'pipeline-overlay-1',
  pipelineConfig: 'reference:pipelines/example-project-overlay.yaml',
  status: 'registered',
);

const _runId = 'run-overlay-1';

const _listedRun = PipelineRun(
  id: _runId,
  runNumber: 1,
  branch: 'main',
  status: 'completed',
  startedAt: '2026-01-01T00:00:00Z',
  endedAt: '2026-01-01T00:00:01Z',
);

Map<String, dynamic> _runRow() => {
      'id': _runId,
      'pipeline_id': 'pipeline-overlay-1',
      'branch_id': 'branch-overlay-1',
      'branch_name': 'main',
      'run_number': 1,
      'trigger_source': 'api',
      'trigger_metadata': null,
      'dag_snapshot_id': 'snapshot-overlay-1',
      'parent_run_id': null,
      'status': 'completed',
      'start_timestamp': '2026-01-01T00:00:00Z',
      'end_timestamp': '2026-01-01T00:00:01Z',
      'failure_reason': null,
      'failure_kind': null,
      'validation_errors': <Map<String, dynamic>>[],
      'invocation_context': null,
      'result': null,
      'binding_profile': 'mock',
      'max_retries': null,
      'timeout_seconds': null,
      'audit_option': null,
      'non_interactive': false,
      'end_status': null,
      'end_message': null,
      'watchdog': null,
    };

Map<String, dynamic> get _fixture => loadTokenWireFixture('overlay_wire.json');

Future<void> _openMonitor(WidgetTester tester) async {
  final fixture = _fixture;
  final server = await MockServer.start();
  server.respondTo('/health', (_) => const MockResponse(body: '{"status":"ok"}'));
  server.respondToWebSocket('/', (session) async {
    await session.receiveJson(); // resume
    session.sendJson({'type': 'auth_ok'});
    try {
      while (true) {
        final msg = await session.receiveJson();
        switch (msg['type']) {
          case 'runs.subscribe':
            session.sendJson({
              'type': 'runs_subscribed',
              'scope': msg['scope'],
              'scope_id': msg['scope_id'],
            });
          case 'runs.list':
            session.sendJson({
              'type': 'runs_list',
              'runs': [_runRow()],
              'page': 0,
              'page_size': 20,
              'has_more': false,
            });
          case 'runs.dag':
            session.sendJson(fixture['runs_dag'] as Map<String, dynamic>);
          case 'runs.get':
            session.sendJson({
              'type': 'run',
              'run': {..._runRow(), 'audit': null, 'node_runs': [], 'usage_total': null},
            });
          default:
            break;
        }
      }
    } on StateError {
      // The socket closed: test teardown.
    }
  });
  addTearDown(server.stop);

  await tester.pumpWidget(
    ArtalizedApp(
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(
        pipelinesByProject: const {
          'project-overlay-1': [_pipeline],
        },
      ),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: [_project]),
      pipelineApiService: FakePipelineApiService(initialPipelines: [_pipeline]),
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
        initialPipelines: const [_pipeline],
        initialTerminal: const [
          RunningRunSummary(pipelineId: 'pipeline-overlay-1', run: _listedRun),
        ],
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openProjectInShell(tester);
  await openRunFromRunsPage(tester, _runId);
  await pumpUntil(
    tester,
    () => find.byKey(DagNodeWidget.nodeKey('step')).evaluate().isNotEmpty,
    description: 'the run DAG',
    timeout: const Duration(seconds: 15),
  );
}

/// The editor side: a loopback server speaking the captured `pipeline.read_ok`
/// (a workspace-owned copy of the pipeline so it is editable), a review report,
/// and a `pipeline.write` that records the YAML the client sent.
class _EditorWire {
  _EditorWire({this.report});

  final Map<String, dynamic>? report;
  final List<String> written = [];

  Map<String, dynamic> get readOk {
    final reply = Map<String, dynamic>.from(
      _fixture['pipeline_read_ok'] as Map<String, dynamic>,
    );
    reply
      ..['pipeline_config'] = '.artalized/pipelines/example-project-overlay.yaml'
      ..['read_only'] = false
      ..remove('read_only_reason');
    return reply;
  }

  Future<void> serve(MockWebSocketSession session) async {
    await session.receiveJson(); // resume
    session.sendJson({'type': 'auth_ok'});
    try {
      while (true) {
        final msg = await session.receiveJson();
        switch (msg['type']) {
          case 'pipeline.read':
            session.sendJson(readOk);
          case 'review_pipeline':
            session.sendJson({'type': 'review_pipeline', 'report': report});
          case 'pipeline.write':
            written.add(msg['yaml'] as String);
            session.sendJson({'type': 'pipeline.write_ok'});
          default:
            break;
        }
      }
    } on StateError {
      // The socket closed: test teardown.
    }
  }
}

class _StubAuthClient implements AuthClient {
  @override
  Future<AuthResult> login() async =>
      const AuthResult(token: 'test-token', userId: 'tester');

  @override
  Future<void> logout() async {}
}

Future<(_EditorWire, WebSocketPipelineEditorApiService)> _editorService({
  Map<String, dynamic>? report,
}) async {
  final wire = _EditorWire(report: report);
  final server = await MockServer.start();
  server.respondTo('/health', (_) => const MockResponse(body: '{"status":"ok"}'));
  server.respondToWebSocket('/', wire.serve);
  addTearDown(server.stop);
  final auth = AuthController(_StubAuthClient());
  await auth.login();
  return (
    wire,
    WebSocketPipelineEditorApiService(
      serverConfig: ServerConfig(initialUrl: server.url),
      authController: auth,
    ),
  );
}

const _editorPipeline = Pipeline(
  id: 'p-overlay',
  pipelineConfig: '.artalized/pipelines/example-project-overlay.yaml',
  status: 'registered',
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    Provider.debugCheckInvalidValueType = null;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'the run monitor marks the overlay-changed node in its detail and not an unchanged one',
    (tester) async {
      await _openMonitor(tester);

      await tester.tap(find.byKey(DagNodeWidget.nodeKey('step')));
      await tester.pumpAndSettle();
      await openInspectorTab(tester, 'Overview');

      expect(find.byKey(OverlayMarker.markerKey), findsOneWidget);
      expect(find.text('Overlay file: $_overlayFile'), findsOneWidget);
      expect(find.text('Set by tools (pipeline level)'), findsOneWidget);
      expect(find.text('Effective: [Read, Grep]'), findsOneWidget);

      await tester.tap(find.byKey(DagNodeWidget.nodeKey('override')));
      await tester.pumpAndSettle();
      expect(find.text('Set by nodes.override.tools (node level)'), findsOneWidget);
      expect(find.text('Effective: [Read]'), findsOneWidget);

      await tester.tap(find.byKey(DagNodeWidget.nodeKey('begin')));
      await tester.pumpAndSettle();
      expect(find.byKey(OverlayMarker.markerKey), findsNothing);
    },
  );

  testWidgets(
    'the editor marks the overlay-changed node and shows a refused overlay in the '
    'findings panel on open, with no write',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final (wire, service) = await _editorService(report: {
        'root_pipeline': '.artalized/pipelines/example-project-overlay.yaml',
        'pipelines_visited': ['.artalized/pipelines/example-project-overlay.yaml'],
        'findings': [
          {
            'severity': 'fatal',
            'category': 'parse-error',
            'message': "Project overlay $_overlayFile entry 'nodes.ghost.tools' "
                'names a node the pipeline does not have',
            'path': 'example-project-overlay',
            'node_id': 'step',
          },
        ],
        'summary': {'fatal': 1, 'warning': 0, 'info': 0},
      });
      final bottomPanel = WorkbenchBottomPanelController();
      final tabId = WorkbenchPage.idFor(
        kind: WorkbenchPageKind.pipelineEditor,
        pipelineId: _editorPipeline.id,
      );

      await tester.pumpWidget(MaterialApp(
        home: Provider<WorkbenchBottomPanelController>.value(
          value: bottomPanel,
          child: Column(children: [
            SizedBox(
              height: 700,
              child: PipelineEditorScreen(
                project: _project,
                pipeline: _editorPipeline,
                pipelineConfig: _editorPipeline.pipelineConfig,
                editorService: service,
              ),
            ),
            Expanded(
              child: ListenableBuilder(
                listenable: bottomPanel,
                builder: (context, _) {
                  final content = bottomPanel.contentFor(tabId);
                  return content == null
                      ? const SizedBox()
                      : Builder(builder: content.panes.first.builder);
                },
              ),
            ),
          ]),
        ),
      ));
      await pumpUntil(
        tester,
        () => find.textContaining(_overlayFile, findRichText: true).evaluate().isNotEmpty,
        description: 'the overlay refusal in the findings panel',
        timeout: const Duration(seconds: 20),
      );

      expect(wire.written, isEmpty);
      expect(find.byKey(OverlayMarker.markerKey), findsNothing,
          reason: 'nothing selected yet');
      await tester.tap(find.byKey(ReviewFindingsPanel.jumpToNodeKey(0)));
      await tester.pumpAndSettle();
      expect(find.byKey(OverlayMarker.markerKey), findsOneWidget);
      expect(find.byKey(OverlayMarker.effectiveKey('tools')), findsOneWidget);
    },
  );

  test('a save over the real service writes no overlay value into the pipeline file', () async {
    final (wire, service) = await _editorService();
    final controller = PipelineEditorController(
      service: service,
      workspace: '/tmp/test-project',
      pipelineConfig: '.artalized/pipelines/example-project-overlay.yaml',
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    final step = controller.state!.nodes.firstWhere((n) => n.mapKey == 'step');
    expect(controller.overlayFor('step'), isNotNull);

    controller.updateNodeName(step.id, 'Renamed agent');
    await controller.save();

    expect(wire.written, hasLength(1));
    final written = wire.written.single;
    expect(written, contains('Renamed agent'));
    for (final overlayValue in ['Grep', 'reference-tools', 'mcp_servers', 'tools:']) {
      expect(written, isNot(contains(overlayValue)), reason: overlayValue);
    }
  });
}
