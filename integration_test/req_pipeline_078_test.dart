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

// REQ-PIPELINE-078: the editor surfaces a `shared`-context agent node's
// base_session as a chained control set -- context mode, then (only when
// shared) base-session kind, then (only when specific) a dropdown of valid
// upstream agent nodes -- with no free-text fallback, and round-trips a
// declared base_session through save unchanged (AC-006/AC-007/AC-009).

import 'package:artalized_ui/artalized_ui.dart';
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

const _testProject = Project(
  id: 'proj-1',
  name: 'Editor Project',
  workspacePath: '/tmp/test-editor',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'pipe-1',
  pipelineConfig: '.artalized/pipelines/development.yaml',
  status: 'registered',
);

// `base` -> `sibling` -> `consumer`; `consumer` already declares
// `base_session: base` (AC-009 round-trip fixture).
const _namedBaseYaml = '''
pipeline:
  id: dev-pipeline

  nodes:
    base:
      uuid: base
      name: 'Base'
      type: agent
      contract: base-contract
    sibling:
      uuid: sibling
      name: 'Sibling'
      type: agent
      contract: sibling-contract
      context: shared
      input: base.output
    consumer:
      uuid: consumer
      name: 'Consumer'
      type: agent
      contract: consumer-contract
      context: shared
      base_session: base
      input: sibling.output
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
  Future<PipelineReadResult> readPipeline(
      String workspace, String pipelineConfig) async {
    return PipelineReadResult(yaml: stored);
  }

  @override
  Future<String?> writePipeline(
      String workspace, String pipelineConfig, String yaml) async {
    lastWrittenYaml = yaml;
    stored = yaml;
    return null;
  }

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
      String workspace, String pipelineConfig) async {
    return null;
  }

  @override
  Future<WorkspaceBrowseResult> browseWorkspace(
      String projectId, String path) async {
    return WorkspaceBrowseResult(path: path, entries: const []);
  }

  @override
  Future<Map<String, String>> readArtializedModels(String workspace) async =>
      {};

  @override
  Future<Map<String, String>> readArtializedConfigKeys(
          String workspace) async =>
      const {};

  @override
  Future<List<ContractInfo>> readWorkspaceContracts(String workspace) async =>
      const [];
}

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

Future<_FakeEditorApiService> _pumpEditor(
  WidgetTester tester,
  String yaml,
) async {
  final fakeEditor = _FakeEditorApiService(yaml);
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  addTearDown(server.stop);

  await tester.pumpWidget(
    ArtalizedApp(
      runningPipelinesApiServiceFactory: () =>
          FakeRunningPipelinesApiService(),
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
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
        initialPipelines: [_testPipeline],
      ),
      editorApiService: fakeEditor,
    ),
  );
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await waitForWorkbench(tester);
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
  return fakeEditor;
}

Future<void> _selectNode(WidgetTester tester, String nodeId) async {
  await tester.tap(find.byKey(EditorDagCanvas.nodeKey(nodeId)));
  await tester.pumpAndSettle();
  expect(find.byKey(NodePropertyPanel.panelKey), findsOneWidget);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // A relaunch restores the project's last shown tab (REQ-UI-128), so each
  // case starts from an empty store to land on the Overview destination
  // instead of the editor tab an earlier case left open.
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-PIPELINE-078: named base_session in the editor', () {
    testWidgets(
        'AC-006: the three controls render in chained order, the specific '
        'dropdown lists the valid upstream agent nodes, and no node-id text '
        'field exists', (tester) async {
      await _pumpEditor(tester, _namedBaseYaml);
      await _selectNode(tester, 'consumer');

      // The chain: Context -> Base session -> Base node, in that order.
      final contextFinder = find.byKey(NodePropertyPanel.contextModeDropdownKey);
      final kindFinder =
          find.byKey(NodePropertyPanel.baseSessionKindDropdownKey);
      final nodeFinder =
          find.byKey(NodePropertyPanel.baseSessionNodeDropdownKey);
      expect(contextFinder, findsOneWidget);
      expect(kindFinder, findsOneWidget);
      expect(nodeFinder, findsOneWidget);

      final contextY = tester.getTopLeft(contextFinder).dy;
      final kindY = tester.getTopLeft(kindFinder).dy;
      final nodeY = tester.getTopLeft(nodeFinder).dy;
      expect(contextY, lessThan(kindY));
      expect(kindY, lessThan(nodeY));

      // The dropdown offers both valid upstream agent nodes ('base' and
      // 'sibling' -- both are transitively upstream agent nodes of
      // 'consumer'); tapping it opens the menu with both options visible.
      await tester.tap(nodeFinder);
      await tester.pumpAndSettle();
      expect(find.text('Base').hitTestable(), findsWidgets);
      expect(find.text('Sibling').hitTestable(), findsWidgets);
      // Dismiss the menu.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // No free-text field exists for authoring the base node id -- the
      // 'specific' choice is dropdown-only (AC-006's stated absence).
      expect(find.widgetWithText(TextField, 'Base node'), findsNothing);
      expect(find.widgetWithText(TextField, 'Base session'), findsNothing);
    });

    testWidgets(
        'AC-007: saving with an invalid named base is refused, naming both '
        'nodes', (tester) async {
      // 'consumer' names 'sibling' as its base, but 'sibling' is a script
      // node (records no session) -- an invalid base by AC-002's own rule,
      // which the editor's save validation also enforces.
      const invalidYaml = '''
pipeline:
  id: dev-pipeline

  nodes:
    sibling:
      uuid: sibling
      name: 'Sibling'
      type: script
      script: echo hi
    consumer:
      uuid: consumer
      name: 'Consumer'
      type: agent
      contract: consumer-contract
      context: shared
      base_session: sibling
      input: sibling.output
''';
      await _pumpEditor(tester, invalidYaml);

      await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
      await tester.pumpAndSettle();

      expect(
        find.byKey(PipelineEditorScreen.saveValidationErrorBannerKey),
        findsOneWidget,
      );
      expect(find.textContaining('Consumer'), findsWidgets);
      expect(find.textContaining('sibling'), findsWidgets);
    });

    testWidgets(
        'AC-009: opening a pipeline with a declared base_session and saving '
        'it untouched preserves the field', (tester) async {
      final fakeEditor = await _pumpEditor(tester, _namedBaseYaml);

      await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
      await tester.pumpAndSettle();

      expect(fakeEditor.lastWrittenYaml, isNotNull);
      expect(fakeEditor.lastWrittenYaml, contains('base_session: base'));
    });
  });
}
