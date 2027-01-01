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

// REQ-UI-101: the design-token scan test (`test/design_token_scan_test.dart`)
// proves the source never spells a chrome/surface/card colour, a font
// family, a font size, a padding or a radius as a literal -- but it cannot
// prove which *ramp step* a live region actually paints, because that
// depends on `context.tokens` resolving through the real widget tree at
// runtime. This test is the live half, modeled on
// `req_ui_081_test.dart` (fake auth + fake API services + `MockServer`,
// live `MaterialApp` through the real app entry, `_currentTokens` helper),
// and exercised in both themes so a ramp regression that only shows up
// under one theme (e.g. a hard-coded dark-mode hex) is still caught.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/editor/yaml_syntax_highlighter.dart';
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

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

const _testProject = Project(
  id: 'proj-ui-101',
  name: 'House Style Project',
  workspacePath: '/tmp/house-style-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _testPipeline = Pipeline(
  id: 'pipe-ui-101',
  pipelineConfig: '.artalized/pipelines/house-style.yaml',
  status: 'registered',
);

const _recentRun = PipelineRun(
  id: 'run-ui-101-recent',
  runNumber: 1,
  branch: 'main',
  status: 'completed',
  startedAt: '2026-01-01T00:00:00Z',
  endedAt: '2026-01-01T00:05:00Z',
);

// Explicit uuid+name fields (as `pipeline_editor_test.dart` also does) so
// the parser does not trigger a node-key-rewriting migration that would
// invalidate the `EditorDagCanvas.nodeKey` lookup below.
const _sampleYaml = '''
pipeline:
  id: house-style-pipeline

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

  @override
  Future<PipelineReadResult> readPipeline(
    String workspace,
    String pipelineConfig,
  ) async =>
      PipelineReadResult(yaml: stored);

  @override
  Future<String?> writePipeline(
    String workspace,
    String pipelineConfig,
    String yaml,
  ) async {
    stored = yaml;
    return null;
  }

  @override
  Future<StubRunReport?> stubRunPipeline(
    String workspace,
    String pipelineConfig,
  ) async =>
      null;

  @override
  Future<PipelineValidationResult> validatePipeline(
          String workspace, String pipelineConfig, String yaml) async =>
      const PipelineValidationResult(valid: true);

  @override
  Future<ReviewReport?> reviewPipeline(
    String workspace,
    String pipelineConfig,
  ) async =>
      null;

  @override
  Future<WorkspaceBrowseResult> browseWorkspace(
    String projectId,
    String path,
  ) async =>
      WorkspaceBrowseResult(path: path, entries: const []);

  @override
  Future<Map<String, String>> readArtializedModels(String workspace) async =>
      const {};

  @override
  Future<Map<String, String>> readArtializedConfigKeys(
    String workspace,
  ) async =>
      const {};

  @override
  Future<List<ContractInfo>> readWorkspaceContracts(String workspace) async =>
      const [];
}

AppTokens _currentTokens(WidgetTester tester, Type type) =>
    Theme.of(tester.element(find.byType(type))).extension<AppTokens>()!;

/// Reads whichever of `Container.color` / `Material.color` a widget exposes,
/// or `null` for a widget type this test does not need to read.
Color? _paintedColor(Widget widget) {
  if (widget is Material) return widget.color;
  if (widget is Container) return widget.color;
  return null;
}

/// The colour painting [keyed]'s own region -- read off the keyed widget
/// itself when it is a `Container`/`Material`, otherwise the first
/// `Container`/`Material` descendant that has a non-null colour (a region
/// widget almost always paints its background via an internal
/// `Container`/`Material`/`NavigationRail`/`Card`, not by being one
/// itself). A region's ramp-step colour is on the *first* such descendant
/// closest to the root of its own subtree, which `find.descendant`'s
/// breadth-first evaluation order already returns first.
Color _regionColor(Key keyed) {
  final selfElement = find.byKey(keyed).evaluate().single;
  final self = _paintedColor(selfElement.widget);
  if (self != null) return self;

  final descendants = find
      .descendant(
        of: find.byKey(keyed),
        matching: find.byWidgetPredicate((w) => w is Container || w is Material),
      )
      .evaluate();
  for (final element in descendants) {
    final color = _paintedColor(element.widget);
    if (color != null) return color;
  }
  throw StateError('no Container/Material with a non-null colour found under $keyed');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// AC-002: after sign-in into the workbench shell, the rail and status
  /// bar resolve to [tokens.colors.chrome] and the sidebar resolves to
  /// [tokens.colors.surface], in [themeMode].
  Future<void> checkShellRegions(WidgetTester tester, Key themeToggleKey) async {
    final server = await MockServer.start();
    server.respondTo('/health', _okHealth);
    addTearDown(server.stop);

    await tester.pumpWidget(
      ArtalizedApp(
        runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
        authClient: FakeAuthClient(),
        initialServerUrl: server.url,
        connectionPollInterval: const Duration(milliseconds: 200),
        connectionRequestTimeout: const Duration(seconds: 1),
        projectApiService: FakeProjectApiService(initialProjects: [_testProject]),
        pipelineApiService: FakePipelineApiService(initialPipelines: [_testPipeline]),
        pipelineOverviewApiServiceFactory: () =>
            FakePipelineOverviewApiService(initialPipelines: [_testPipeline]),
        incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(LoginScreen.loginButtonKey));
    await tester.pumpAndSettle();
    await waitForWorkbench(tester);
    await openRailDestination(tester, WorkbenchRail.settingsKey);
    await tester.tap(find.byKey(themeToggleKey));
    await tester.pumpAndSettle();

    await openProjectInShell(tester);
    final tokens = _currentTokens(tester, WorkbenchShell);

    expect(
      _regionColor(WorkbenchShell.railSlotKey),
      tokens.colors.chrome,
      reason: 'AC-002: the rail must sit on the chrome ramp step',
    );
    expect(
      _regionColor(WorkbenchShell.statusBarSlotKey),
      tokens.colors.chrome,
      reason: 'AC-002: the status bar must sit on the chrome ramp step',
    );
    expect(
      _regionColor(WorkbenchShell.sidebarSlotKey),
      tokens.colors.surface,
      reason: 'AC-002: the sidebar must sit on the surface ramp step',
    );
  }

  testWidgets('AC-002: shell regions sit on their ramp steps (dark)', (tester) async {
    await checkShellRegions(tester, SettingsScreen.themeModeDarkKey);
  });

  testWidgets('AC-002: shell regions sit on their ramp steps (light)', (tester) async {
    await checkShellRegions(tester, SettingsScreen.themeModeLightKey);
  });

  /// AC-002 (card ramp step): a compact Recent runs tile is wrapped in a
  /// `Card`, which paints from `CardThemeData.color` (== `tokens.colors.card`
  /// -- see `app_theme.dart`), never a literal.
  Future<void> checkCompactCardTile(WidgetTester tester) async {
    final server = await MockServer.start();
    server.respondTo('/health', _okHealth);
    addTearDown(server.stop);

    final app = ArtalizedApp(
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: [_testProject]),
      pipelineApiService: FakePipelineApiService(initialPipelines: [_testPipeline]),
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
        initialPipelines: [_testPipeline],
        initialTerminal: [
          RunningRunSummary(pipelineId: _testPipeline.id, run: _recentRun),
        ],
      ),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
    );
    await pumpCompactApp(tester, app);

    await openCompactDestination(tester, 'runs');
    final rowFinder = find.byKey(CompactRunsView.recentRowKey(_recentRun.id));
    await pumpUntil(
      tester,
      () => rowFinder.evaluate().isNotEmpty,
      description: 'compact recent-run tile for "${_recentRun.id}"',
    );

    final tokens = _currentTokens(tester, CompactShell);
    final cardMaterial = tester.widget<Material>(
      find
          .descendant(
            of: find.ancestor(of: rowFinder, matching: find.byType(Card)),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(
      cardMaterial.color,
      tokens.colors.card,
      reason: 'AC-002: a compact tile must sit on the card ramp step',
    );
  }

  testWidgets('AC-002: a compact recent-run tile sits on the card ramp step',
      (tester) async {
    await checkCompactCardTile(tester);
  });

  /// AC-003 (accent-free syntax colouring) and AC-004 (identifier font), in
  /// [themeToggleKey]'s theme: open a pipeline's YAML view and inspect the
  /// live `YamlHighlightingController`'s rendered spans, then inspect the
  /// editor canvas's own node card for the identifier font.
  Future<void> checkEditorTokens(WidgetTester tester, Key themeToggleKey) async {
    final fakeEditor = _FakeEditorApiService();
    final server = await MockServer.start();
    server.respondTo('/health', _okHealth);
    addTearDown(server.stop);

    await tester.pumpWidget(
      ArtalizedApp(
        runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
        incidentsApiServiceFactory: () => FakeIncidentsApiService(),
        authClient: FakeAuthClient(),
        initialServerUrl: server.url,
        connectionPollInterval: const Duration(milliseconds: 200),
        connectionRequestTimeout: const Duration(seconds: 1),
        projectApiService: FakeProjectApiService(initialProjects: [_testProject]),
        pipelineApiService: FakePipelineApiService(initialPipelines: [_testPipeline]),
        pipelineOverviewApiServiceFactory: () =>
            FakePipelineOverviewApiService(initialPipelines: [_testPipeline]),
        editorApiService: fakeEditor,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(LoginScreen.loginButtonKey));
    await tester.pumpAndSettle();
    await waitForWorkbench(tester);
    await openRailDestination(tester, WorkbenchRail.settingsKey);
    await tester.tap(find.byKey(themeToggleKey));
    await tester.pumpAndSettle();

    await openProjectInShell(tester);
    await openPipelineEditor(tester, _testPipeline.id);
    await pumpUntil(
      tester,
      () =>
          find.byKey(PipelineEditorScreen.canvasViewKey).evaluate().isNotEmpty ||
          find.byKey(PipelineEditorScreen.yamlViewKey).evaluate().isNotEmpty,
      description: 'editor loaded',
      timeout: const Duration(seconds: 10),
    );

    final tokens = _currentTokens(tester, PipelineEditorScreen);

    // AC-004: the editor canvas's own node card renders the node's
    // identifier-styled lines in JetBrains Mono.
    final nodeCardText = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(EditorDagCanvas.nodeKey('build')),
            matching: find.byType(Text),
          ),
        )
        .where((t) => t.style?.fontFamily == 'JetBrains Mono')
        .toList();
    expect(
      nodeCardText,
      isNotEmpty,
      reason: 'AC-004: a node card must render its identifier-styled text '
          "in the 'JetBrains Mono' font family",
    );

    // AC-003: switch to the YAML view and inspect the live highlighting
    // controller's rendered spans -- no span may use the brand accent.
    await tester.tap(find.byKey(PipelineEditorScreen.toggleKey));
    await tester.pumpAndSettle();
    expect(find.byKey(PipelineEditorScreen.yamlViewKey), findsOneWidget);

    final textField = tester.widget<TextField>(
      find.descendant(
        of: find.byKey(PipelineEditorScreen.yamlViewKey),
        matching: find.byType(TextField),
      ),
    );
    final controller = textField.controller! as YamlHighlightingController;
    final rendered = controller.buildTextSpan(
      context: tester.element(find.byKey(PipelineEditorScreen.yamlViewKey)),
      withComposing: false,
    );

    final spanColors = <Color>[];
    void collect(InlineSpan span) {
      if (span is TextSpan) {
        if (span.style?.color != null) spanColors.add(span.style!.color!);
        span.children?.forEach(collect);
      }
    }

    collect(rendered);

    expect(
      spanColors,
      isNot(anyElement(tokens.colors.accent)),
      reason: 'AC-003: no YAML span may use the brand accent colour',
    );
    expect(
      spanColors,
      isNot(anyElement(tokens.colors.accentText)),
      reason: 'AC-003: no YAML span may use the brand accent-text colour',
    );

    // A mapping key span exists and is coloured from the code palette --
    // the positive half of the AC-003 assertion.
    final keySpans = <TextSpan>[];
    void collectKeySpans(InlineSpan span) {
      if (span is TextSpan) {
        if (span.text == 'build:' || span.text == 'name:') {
          keySpans.add(span);
        }
        span.children?.forEach(collectKeySpans);
      }
    }

    collectKeySpans(rendered);
    expect(keySpans, isNotEmpty, reason: 'expected at least one mapping-key span');
    for (final span in keySpans) {
      expect(span.style?.color, tokens.code.key);
    }
  }

  testWidgets('AC-003/AC-004: the YAML view and node cards use tokenized '
      'syntax colours and the identifier font (dark)', (tester) async {
    await checkEditorTokens(tester, SettingsScreen.themeModeDarkKey);
  });

  testWidgets('AC-003/AC-004: the YAML view and node cards use tokenized '
      'syntax colours and the identifier font (light)', (tester) async {
    await checkEditorTokens(tester, SettingsScreen.themeModeLightKey);
  });
}
