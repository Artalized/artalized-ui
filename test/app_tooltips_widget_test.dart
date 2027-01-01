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

// REQ-UI-066 AC-005: widget tests asserting tooltip presence and exact text
// for a representative interactive control on each screen the requirement
// covers (login, projects, pipeline overview, pipeline editor, run monitor),
// plus the pipeline editor's properties panel (AC-002). Every expected string
// is read from the shared `AppTooltips` registry rather than duplicated as a
// literal here, so a wording change in the registry cannot silently desync
// from what these tests assert.

import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/tooltips/app_tooltips.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../integration_test/helpers/fake_auth_client.dart';
import '../integration_test/helpers/fake_editor_launch_service.dart';
import '../integration_test/helpers/fake_pipeline_overview_api_service.dart';
import '../integration_test/helpers/fake_project_api_service.dart';

const _testProject = Project(
  id: 'proj-1',
  name: 'Test Project',
  workspacePath: '/tmp/test',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

/// `LoginScreen` reads `AuthController` and (REQ-UI-073 AC-004)
/// `AppVersionInfo` via `Provider` — every direct `LoginScreen` harness in
/// this file needs both, not just the former.
Widget _loginScreenHarness(AuthController auth, {ThemeData? theme}) {
  return MaterialApp(
    theme: theme,
    home: MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthController>.value(value: auth),
        ChangeNotifierProvider<AppVersionInfo>(create: (_) => AppVersionInfo()),
        ChangeNotifierProvider<ServerConfig>(
          create: (_) => ServerConfig(initialUrl: 'http://localhost:8765'),
        ),
        Provider<QrScanner>.value(value: const UnsupportedQrScanner()),
      ],
      child: const LoginScreen(),
    ),
  );
}

void main() {
  group('CanvasTooltips.kindTooltip label consistency (bug-003/bug-005)', () {
    test('every kind tooltip starts with its own nodeKindLabel', () {
      for (final kind in DagNodeKind.values) {
        final label = nodeKindLabel(kind);
        expect(
          AppTooltips.canvas.kindTooltip(kind),
          startsWith(label),
          reason: 'kindTooltip($kind) must start with "$label"',
        );
      }
    });

    test(
        'an interactive agent/script kind tooltip starts with its '
        '"Interactive ..." label, matching the card kind label', () {
      for (final kind in [DagNodeKind.agent, DagNodeKind.script]) {
        final label = nodeKindLabel(kind, interactive: true);
        expect(
          AppTooltips.canvas.kindTooltip(kind, interactive: true),
          startsWith(label),
          reason: 'kindTooltip($kind, interactive: true) must start with '
              '"$label"',
        );
      }
    });
  });

  group('Tooltip timing and pointer behavior (AC-004)', () {
    testWidgets(
        'sign-in tooltip stays hidden before the hover delay, shows after '
        'it, and hides again once the pointer leaves', (tester) async {
      await tester.pumpWidget(
        _loginScreenHarness(
          AuthController(FakeAuthClient()),
          theme: buildAppTheme(),
        ),
      );
      await tester.pumpAndSettle();

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(gesture.removePointer);
      await gesture.addPointer(location: Offset.zero);
      await tester.pump();

      // Move the pointer onto the button but stop short of the theme's
      // configured 500ms waitDuration — the tooltip must not have appeared
      // yet (never intercepts a click before the delay either).
      await gesture.moveTo(
        tester.getCenter(find.byKey(LoginScreen.loginButtonKey)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text(AppTooltips.login.signIn), findsNothing);

      // Advance past the full 500ms wait: the tooltip now renders.
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(AppTooltips.login.signIn), findsOneWidget);

      // Moving the pointer off the control dismisses the tooltip.
      await gesture.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      expect(find.text(AppTooltips.login.signIn), findsNothing);
    });

    testWidgets(
        'the wrapped button remains tappable through its Tooltip wrapper',
        (tester) async {
      final auth = AuthController(FakeAuthClient());
      await tester.pumpWidget(
        _loginScreenHarness(auth, theme: buildAppTheme()),
      );
      await tester.pumpAndSettle();

      // A plain tester.tap() drives the same hit-test path a real click
      // does; if Tooltip intercepted pointer events this would find nothing
      // hittable at the button's center instead of firing onPressed.
      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pumpAndSettle();

      expect(auth.token, 'fake-token-abc');
    });
  });

  group('Login screen tooltips', () {
    testWidgets('sign-in button exposes AppTooltips.login.signIn',
        (tester) async {
      await tester.pumpWidget(
        _loginScreenHarness(AuthController(FakeAuthClient())),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(LoginScreen.loginButtonKey), findsOneWidget);
      expect(find.byTooltip(AppTooltips.login.signIn), findsOneWidget);
    });
  });

  group('Project management tooltips', () {
    const ownedProject = Project(
      id: '1',
      name: 'Owned Project',
      workspacePath: '/tmp/owned',
      createdAt: '2026-01-01T00:00:00Z',
      updatedAt: '2026-01-01T00:00:00Z',
      status: 'idle',
      ownerId: 'test-user',
    );

    Widget providers(
      Widget child, {
      required AuthController authController,
      List<Project> projects = const [],
    }) {
      return MaterialApp(
        home: MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthController>.value(value: authController),
            ChangeNotifierProvider<ConnectionController>(
              create: (context) => ConnectionController(
                serverConfig: ServerConfig(initialUrl: 'http://127.0.0.1:0'),
                authController: context.read<AuthController>(),
                // REQ-BUG-011: Add project is only offered while the server
                // is reachable, so the harness reports a healthy one.
                httpClient: http_testing.MockClient(
                  (_) async => http.Response('{"status":"ok"}', 200),
                ),
              ),
            ),
            ChangeNotifierProvider<ProjectListController>(
              create: (_) => ProjectListController(
                FakeProjectApiService(initialProjects: projects),
              ),
            ),
          ],
          child: child,
        ),
      );
    }

    /// Hosts a button that opens a dialog from the shared management dialogs,
    /// the way the workbench's project actions do.
    Widget dialogHarness(
      AuthController auth,
      Future<void> Function(BuildContext context) open,
    ) {
      return providers(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              key: const Key('open-dialog'),
              onPressed: () => open(context),
              child: const Text('open'),
            ),
          ),
        ),
        authController: auth,
      );
    }

    Future<AuthController> loggedInAuth() async {
      final auth = AuthController(FakeAuthClient());
      await auth.login();
      return auth;
    }

    testWidgets(
        'the no-project workbench exposes Settings, Sign out and Add project '
        'tooltips', (tester) async {
      await tester.pumpWidget(
        providers(
          WorkbenchNoProjectShell(onProjectAvailable: (_) {}),
          authController: await loggedInAuth(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(WorkbenchNoProjectShell.settingsKey), findsOneWidget);
      expect(find.byTooltip(AppTooltips.projects.settings), findsOneWidget);
      expect(find.byKey(WorkbenchNoProjectShell.signOutKey), findsOneWidget);
      expect(find.byTooltip(AppTooltips.projects.signOut), findsOneWidget);
      expect(
        find.byKey(WorkbenchNoProjectShell.addProjectKey),
        findsOneWidget,
      );
      expect(find.byTooltip(AppTooltips.projects.addProject), findsOneWidget);
    });

    testWidgets(
        'add-project dialog Browse/Cancel/Create buttons expose their '
        'tooltips', (tester) async {
      final auth = await loggedInAuth();
      await tester.pumpWidget(
        dialogHarness(auth, (context) => showAddProjectDialog(context)),
      );
      await tester.tap(find.byKey(const Key('open-dialog')));
      await tester.pumpAndSettle();

      expect(
        find.byTooltip(AppTooltips.projects.browseWorkspacePath),
        findsOneWidget,
      );
      expect(
        find.byTooltip(AppTooltips.projects.cancelCreateProject),
        findsOneWidget,
      );
      expect(
        find.byTooltip(AppTooltips.projects.createProject),
        findsOneWidget,
      );
      expect(
        find.byTooltip(AppTooltips.projects.untrackedOption),
        findsOneWidget,
      );
      expect(
        find.byTooltip(AppTooltips.projects.externalConfigRoot),
        findsOneWidget,
      );
    });

    testWidgets('rename dialog Cancel/Rename buttons expose their tooltips',
        (tester) async {
      final auth = await loggedInAuth();
      await tester.pumpWidget(
        dialogHarness(
          auth,
          (context) => showRenameProjectDialog(context, ownedProject),
        ),
      );
      await tester.tap(find.byKey(const Key('open-dialog')));
      await tester.pumpAndSettle();

      expect(
        find.byTooltip(AppTooltips.projects.cancelRenameProject),
        findsOneWidget,
      );
      expect(
        find.byTooltip(AppTooltips.projects.confirmRenameProject),
        findsOneWidget,
      );
    });

    testWidgets('remove dialog Cancel/Remove buttons expose their tooltips',
        (tester) async {
      final auth = await loggedInAuth();
      await tester.pumpWidget(
        dialogHarness(
          auth,
          (context) => showRemoveProjectDialog(context, ownedProject),
        ),
      );
      await tester.tap(find.byKey(const Key('open-dialog')));
      await tester.pumpAndSettle();

      expect(
        find.byTooltip(AppTooltips.projects.cancelRemoveProject),
        findsOneWidget,
      );
      expect(
        find.byTooltip(AppTooltips.projects.confirmRemoveProject),
        findsOneWidget,
      );
    });
  });

  group('Pipeline overview screen tooltips', () {
    setUp(() {
      // PipelineOverviewController persists sort/visibility prefs via
      // SharedPreferences; without a mocked backend the real platform
      // channel call never resolves in the test harness, hanging
      // pumpAndSettle indefinitely.
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    testWidgets(
        'sort-mode toggle exposes AppTooltips.overview.sortAlphabetically '
        'in the default manual mode', (tester) async {
      final controller = PipelineOverviewController(
        projectId: _testProject.id,
        api: FakePipelineOverviewApiService(
          initialPipelines: const [
            Pipeline(id: 'p1', pipelineConfig: 'p1.yaml', status: 'registered'),
          ],
        ),
      );
      addTearDown(controller.dispose);
      await controller.initialize();

      await tester.pumpWidget(MaterialApp(
        home: Provider<EditorLaunchServiceFactory>.value(
          value: () => FakeEditorLaunchService(available: false),
          child: ChangeNotifierProvider<PipelineOverviewController>.value(
            value: controller,
            child: ProjectOverviewTab(project: _testProject),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(ProjectOverviewTab.sortToggleKey), findsOneWidget);
      // Default sort mode is manual, so the toggle's action (and tooltip)
      // offers to switch to alphabetical.
      expect(
        find.byTooltip(AppTooltips.overview.sortAlphabetically),
        findsOneWidget,
      );
    });

    testWidgets(
        'run button on an invocable pipeline exposes '
        'AppTooltips.overview.runPipeline', (tester) async {
      final controller = PipelineOverviewController(
        projectId: _testProject.id,
        api: FakePipelineOverviewApiService(
          initialPipelines: const [
            Pipeline(
              id: 'p1',
              pipelineConfig: 'p1.yaml',
              status: 'registered',
              userInvocable: true,
            ),
          ],
        ),
      );
      addTearDown(controller.dispose);
      await controller.initialize();

      await tester.pumpWidget(MaterialApp(
        home: Provider<EditorLaunchServiceFactory>.value(
          value: () => FakeEditorLaunchService(available: false),
          child: ChangeNotifierProvider<PipelineOverviewController>.value(
            value: controller,
            child: ProjectOverviewTab(project: _testProject),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(
        find.byKey(ProjectOverviewTab.runPipelineKey),
        findsOneWidget,
      );
      expect(
        find.byTooltip(AppTooltips.overview.runPipeline),
        findsOneWidget,
      );
    });

    testWidgets(
        'pack chip exposes the composed AppTooltips.overview.packBadge text',
        (tester) async {
      final controller = PipelineOverviewController(
        projectId: _testProject.id,
        api: FakePipelineOverviewApiService(
          initialPipelines: const [
            Pipeline(
              id: 'p1',
              pipelineConfig: 'p1.yaml',
              status: 'registered',
              pack: 'artalized/demo',
            ),
          ],
        ),
      );
      addTearDown(controller.dispose);
      await controller.initialize();

      await tester.pumpWidget(MaterialApp(
        home: Provider<EditorLaunchServiceFactory>.value(
          value: () => FakeEditorLaunchService(available: false),
          child: ChangeNotifierProvider<PipelineOverviewController>.value(
            value: controller,
            child: ProjectOverviewTab(project: _testProject),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(
        find.byTooltip('${AppTooltips.overview.packBadge} (artalized/demo)'),
        findsOneWidget,
      );
    });

    // REQ-UI-062: the overflow menu that opens the worktree picker.
    testWidgets(
        'overflow menu exposes AppTooltips.overview.openInEditor once the '
        'gate resolves available', (tester) async {
      final controller = PipelineOverviewController(
        projectId: _testProject.id,
        api: FakePipelineOverviewApiService(),
      );
      addTearDown(controller.dispose);
      await controller.initialize();

      await tester.pumpWidget(MaterialApp(
        home: MultiProvider(
          providers: [
            Provider<EditorLaunchServiceFactory>.value(
              value: () => FakeEditorLaunchService(available: true),
            ),
          ],
          child: ChangeNotifierProvider<PipelineOverviewController>.value(
            value: controller,
            child: ProjectOverviewTab(project: _testProject),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(
        find.byKey(ProjectOverviewTab.openInEditorMenuKey),
        findsOneWidget,
      );
      expect(
        find.byTooltip(AppTooltips.overview.openInEditor),
        findsOneWidget,
      );
    });
  });

  group('Pipeline editor screen tooltips', () {
    const sampleYaml = '''
pipeline:
  id: test-pipeline
  next_node_index: 1

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
''';

    late _FakeEditorApiService editorService;

    setUp(() {
      editorService = _FakeEditorApiService(sampleYaml);
    });

    testWidgets('save button exposes AppTooltips.editor.save once loaded',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: PipelineEditorScreen(
          project: _testProject,
          pipelineConfig: '.artalized/pipelines/dev.yaml',
          editorService: editorService,
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(PipelineEditorScreen.saveButtonKey), findsOneWidget);
      expect(find.byTooltip(AppTooltips.editor.save), findsOneWidget);
    });

    testWidgets('add-node button exposes AppTooltips.editor.addNode',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: PipelineEditorScreen(
          project: _testProject,
          pipelineConfig: '.artalized/pipelines/dev.yaml',
          editorService: editorService,
        ),
      ));
      await tester.pumpAndSettle();

      expect(
        find.byKey(PipelineEditorScreen.addNodeButtonKey),
        findsOneWidget,
      );
      expect(find.byTooltip(AppTooltips.editor.addNode), findsOneWidget);
    });

    // REQ-PIPELINE-071 AC-011 (UI surface): the on-demand stub run action is
    // reachable from the editor toolbar, invokes the service, and shows the
    // result in a dialog.
    testWidgets('stub-run button exposes AppTooltips.editor.stubRun and is '
        'enabled once the pipeline is loaded', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: PipelineEditorScreen(
          project: _testProject,
          pipelineConfig: '.artalized/pipelines/dev.yaml',
          editorService: editorService,
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(PipelineEditorScreen.stubRunButtonKey), findsOneWidget);
      expect(find.byTooltip(AppTooltips.editor.stubRun), findsOneWidget);
      final button = tester.widget<IconButton>(
        find.byKey(PipelineEditorScreen.stubRunButtonKey),
      );
      expect(button.onPressed, isNotNull);
    });

    testWidgets('stub-run button is disabled for an unsaved pipeline',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: PipelineEditorScreen(
          project: _testProject,
          editorService: editorService,
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byTooltip(AppTooltips.editor.stubRunDisabled), findsOneWidget);
      final button = tester.widget<IconButton>(
        find.byKey(PipelineEditorScreen.stubRunButtonKey),
      );
      expect(button.onPressed, isNull);
    });

    testWidgets(
        'tapping stub-run invokes the service and shows a clean-run dialog',
        (tester) async {
      editorService.nextStubRunReport = const StubRunReport(
        ok: true,
        pathCount: 1,
        coveredPathCount: 1,
        paths: [
          StubRunPathResult(
              pathId: 'default', forcedNodeId: '', status: 'pass'),
        ],
        unreachableBranches: [],
        nonDerivableFanouts: [],
      );
      await tester.pumpWidget(MaterialApp(
        home: PipelineEditorScreen(
          project: _testProject,
          pipelineConfig: '.artalized/pipelines/dev.yaml',
          editorService: editorService,
        ),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(PipelineEditorScreen.stubRunButtonKey));
      await tester.pumpAndSettle();

      expect(editorService.stubRunCount, 1);
      expect(find.byKey(PipelineEditorScreen.stubRunResultDialogKey),
          findsOneWidget);
      expect(find.text('1/1 paths covered'), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byKey(PipelineEditorScreen.stubRunResultDialogKey),
          findsNothing);
    });

    testWidgets('tapping stub-run with a failing path surfaces the error',
        (tester) async {
      editorService.nextStubRunReport = const StubRunReport(
        ok: false,
        pathCount: 1,
        coveredPathCount: 1,
        paths: [
          StubRunPathResult(
            pathId: 'default',
            forcedNodeId: 'build',
            status: 'fail',
            error: 'boom',
          ),
        ],
        unreachableBranches: [],
        nonDerivableFanouts: [],
      );
      await tester.pumpWidget(MaterialApp(
        home: PipelineEditorScreen(
          project: _testProject,
          pipelineConfig: '.artalized/pipelines/dev.yaml',
          editorService: editorService,
        ),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(PipelineEditorScreen.stubRunButtonKey));
      await tester.pumpAndSettle();

      expect(find.textContaining('default: boom'), findsOneWidget);
    });

    testWidgets(
        'the implicit open-trigger stub-run warning banner is dismissible',
        (tester) async {
      editorService.nextReadStubRunWarning = "path 'default' failed";
      await tester.pumpWidget(MaterialApp(
        home: PipelineEditorScreen(
          project: _testProject,
          pipelineConfig: '.artalized/pipelines/dev.yaml',
          editorService: editorService,
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(PipelineEditorScreen.stubRunWarningBannerKey),
          findsOneWidget);
      expect(find.text("path 'default' failed"), findsOneWidget);

      await tester.tap(
          find.byKey(PipelineEditorScreen.stubRunWarningBannerKey));
      await tester.pumpAndSettle();

      expect(find.byKey(PipelineEditorScreen.stubRunWarningBannerKey),
          findsNothing);
    });
  });

  group('Properties panel field tooltips (AC-002)', () {
    Widget wrapPanel(EditorNode node) {
      return MaterialApp(
        home: Scaffold(
          body: NodePropertyPanel(
            node: node,
            onUpdate: (_, {coalesceKey}) {},
          ),
        ),
      );
    }

    testWidgets('Name field exposes AppTooltips.propertiesPanel.name',
        (tester) async {
      await tester.pumpWidget(
        wrapPanel(const EditorNode(id: 'build', type: DagNodeKind.agent)),
      );
      await tester.pumpAndSettle();

      expect(
        find.byTooltip(AppTooltips.propertiesPanel.name),
        findsOneWidget,
      );
    });

    testWidgets(
        'Contract / Prompt text / Prompt file segments expose their own tooltips',
        (tester) async {
      await tester.pumpWidget(
        wrapPanel(const EditorNode(id: 'build', type: DagNodeKind.agent)),
      );
      await tester.pumpAndSettle();

      expect(
        find.byTooltip(AppTooltips.propertiesPanel.contractMode),
        findsOneWidget,
      );
      expect(
        find.byTooltip(AppTooltips.propertiesPanel.promptTextMode),
        findsOneWidget,
      );
      expect(
        find.byTooltip(AppTooltips.propertiesPanel.promptFileMode),
        findsOneWidget,
      );
    });

    testWidgets(
        'Contract field shows AppTooltips.propertiesPanel.contract as its '
        'always-visible caption (no redundant hover Tooltip — same '
        'precedent as the Interactive switch)', (tester) async {
      // A populated contract, so the required-error does not pre-empt the
      // helper caption (InputDecorator shows one or the other, never both).
      await tester.pumpWidget(
        wrapPanel(const EditorNode(
          id: 'build',
          type: DagNodeKind.agent,
          contract: 'analyse',
        )),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(AppTooltips.propertiesPanel.contract),
        findsOneWidget,
      );
    });
  });

  group('Run monitor screen tooltips', () {
    testWidgets(
        'Edit pipeline toolbar button exposes AppTooltips.monitor.editPipeline',
        (tester) async {
      final service = _FakeMonitorApiService();
      addTearDown(service.dispose);

      await tester.pumpWidget(MaterialApp(
        home: MultiProvider(
          providers: [
            ChangeNotifierProvider<FeatureFlags>(create: (_) => FeatureFlags()),
            ChangeNotifierProvider<AuthController>(
              create: (_) => AuthController(FakeAuthClient()),
            ),
          ],
          child: PipelineMonitorScreen(
            project: _testProject,
            pipeline: const Pipeline(
              id: 'pipe-1',
              pipelineConfig: 'pipeline.yaml',
              status: 'registered',
            ),
            monitorService: service,
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byTooltip(AppTooltips.monitor.editPipeline), findsOneWidget);
    });

    testWidgets('run selector exposes AppTooltips.monitor.runSelector',
        (tester) async {
      final service = _FakeMonitorApiService();
      addTearDown(service.dispose);

      await tester.pumpWidget(MaterialApp(
        home: MultiProvider(
          providers: [
            ChangeNotifierProvider<FeatureFlags>(create: (_) => FeatureFlags()),
            ChangeNotifierProvider<AuthController>(
              create: (_) => AuthController(FakeAuthClient()),
            ),
          ],
          child: PipelineMonitorScreen(
            project: _testProject,
            pipeline: const Pipeline(
              id: 'pipe-1',
              pipelineConfig: 'pipeline.yaml',
              status: 'registered',
            ),
            monitorService: service,
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(
        find.byKey(PipelineMonitorScreen.runSelectorKey),
        findsOneWidget,
      );
      expect(
        find.byTooltip(AppTooltips.monitor.runSelector),
        findsOneWidget,
      );
    });

    // REQ-UI-083 AC-001: the canvas renderer is now the monitor's default
    // (FeatureFlags() with no override), so its fit-to-view control and
    // minimap overlay are reachable through the same default harness the
    // two tests above use.
    testWidgets(
        'Canvas fit-to-view control exposes AppTooltips.canvas.fitToView',
        (tester) async {
      final service = _FakeMonitorApiService();
      addTearDown(service.dispose);

      await tester.pumpWidget(MaterialApp(
        home: MultiProvider(
          providers: [
            ChangeNotifierProvider<FeatureFlags>(create: (_) => FeatureFlags()),
            ChangeNotifierProvider<AuthController>(
              create: (_) => AuthController(FakeAuthClient()),
            ),
          ],
          child: PipelineMonitorScreen(
            project: _testProject,
            pipeline: const Pipeline(
              id: 'pipe-1',
              pipelineConfig: 'pipeline.yaml',
              status: 'registered',
            ),
            monitorService: service,
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(CanvasDagRenderer.fitToViewKey), findsOneWidget);
      expect(find.byTooltip(AppTooltips.canvas.fitToView), findsOneWidget);
    });

    testWidgets('Canvas minimap exposes AppTooltips.canvas.minimap',
        (tester) async {
      final service = _FakeMonitorApiService();
      addTearDown(service.dispose);

      await tester.pumpWidget(MaterialApp(
        home: MultiProvider(
          providers: [
            ChangeNotifierProvider<FeatureFlags>(create: (_) => FeatureFlags()),
            ChangeNotifierProvider<AuthController>(
              create: (_) => AuthController(FakeAuthClient()),
            ),
          ],
          child: PipelineMonitorScreen(
            project: _testProject,
            pipeline: const Pipeline(
              id: 'pipe-1',
              pipelineConfig: 'pipeline.yaml',
              status: 'registered',
            ),
            monitorService: service,
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(CanvasDagRenderer.minimapKey), findsOneWidget);
      expect(find.byTooltip(AppTooltips.canvas.minimap), findsOneWidget);
    });
  });
}

// Minimal fake mirroring the one PipelineEditorController's own test suite
// uses (ui/test/pipeline_editor_controller_test.dart) — kept private and
// duplicated here rather than shared, matching that file's convention of a
// small per-test-file fake.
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
  // REQ-PIPELINE-071 AC-011/AC-012: the open trigger's best-effort
  // `stub_run_warning`, threaded back by [readPipeline].
  String? nextReadStubRunWarning;
  // Report/error returned by the on-demand [stubRunPipeline] action; tests
  // configure this to exercise the toolbar button's result dialog
  // independently of the implicit-trigger warning above.
  StubRunReport? nextStubRunReport;
  Object? nextStubRunError;
  int stubRunCount = 0;

  @override
  Future<PipelineReadResult> readPipeline(
          String workspace, String pipelineConfig) async =>
      PipelineReadResult(yaml: stored, stubRunWarning: nextReadStubRunWarning);

  @override
  Future<String?> writePipeline(
      String workspace, String pipelineConfig, String yaml) async {
    stored = yaml;
    return null;
  }

  @override
  Future<StubRunReport?> stubRunPipeline(
      String workspace, String pipelineConfig) async {
    stubRunCount++;
    final error = nextStubRunError;
    if (error != null) throw error;
    return nextStubRunReport;
  }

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
  Future<Map<String, String>> readArtializedConfigKeys(
          String workspace) async =>
      const {};

  @override
  Future<List<ContractInfo>> readWorkspaceContracts(String workspace) async =>
      const [];
}

// Minimal fake mirroring _FakeMonitorService in
// pipeline_monitor_screen_failure_banner_test.dart — kept private and
// duplicated here per that file's own established per-test-file convention.
class _FakeMonitorApiService implements PipelineMonitorApiService {
  static const List<PipelineRun> runs = [
    PipelineRun(
      id: 'run-1',
      runNumber: 1,
      branch: 'main',
      status: 'running',
      startedAt: '2026-05-16T10:00:00Z',
    ),
  ];

  final _stateChanges = StreamController<DagNodeStateChange>.broadcast();
  final _outputChunks = StreamController<NodeOutputChunk>.broadcast();
  final _hitlPending = StreamController<HitlPendingItem>.broadcast();
  final _hitlPromptChunks = StreamController<HitlPromptChunk>.broadcast();
  final _runStateChanges = StreamController<RunStatusChange>.broadcast();
  final _draftUpdates = StreamController<HitlDraft>.broadcast();
  final _chatPosted = StreamController<ChatMessagePosted>.broadcast();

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
  Future<void> initialize(String projectId, String pipelineId) async {}

  @override
  Future<List<PipelineRun>> listRuns() async => runs;

  @override
  Future<DagSnapshot> getDag(String runId) async => DagSnapshot.fromJson({
        'run_id': 'run-1',
        'nodes': const [
          {'id': 'a', 'type': 'start', 'name': 'A', 'run_state': null},
        ],
        'edges': const [],
      });

  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async =>
      const {};

  @override
  Future<void> triggerRun() async {}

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
    _stateChanges.close();
    _outputChunks.close();
    _hitlPending.close();
    _hitlPromptChunks.close();
    _runStateChanges.close();
    _draftUpdates.close();
    _chatPosted.close();
  }
}
