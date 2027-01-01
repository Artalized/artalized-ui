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

// REQ-UI-136: leaving a pipeline editor with unsaved changes, by any route, asks
// to save, discard or stay. Mounts the real `WorkbenchShell` with a real
// `PipelineEditorScreen`, so the question, the save handler and the controller
// are exercised together.

import 'dart:ui' show AppExitResponse;

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../integration_test/helpers/fake_auth_client.dart';
import 'support/shell_keyboard_harness.dart';

const _otherProject = Project(
  id: 'proj-other',
  name: 'Other Project',
  workspacePath: '/tmp/other-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _sampleYaml = '''
pipeline:
  id: dev-pipeline

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
''';

// Minimal fake mirroring the one `pipeline_editor_undo_redo_test.dart` uses
// (bug-011's `failNextWriteWith` pattern) -- kept private and duplicated
// here rather than shared, per that file's own per-test-file convention.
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
  Object? failNextWriteWith;
  int writeCount = 0;

  @override
  Future<PipelineReadResult> readPipeline(
          String workspace, String pipelineConfig) async =>
      PipelineReadResult(yaml: stored);

  @override
  Future<String?> writePipeline(
      String workspace, String pipelineConfig, String yaml) async {
    writeCount++;
    final failure = failNextWriteWith;
    if (failure != null) {
      failNextWriteWith = null;
      throw failure;
    }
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

const _wide = Size(1440, 1400);

WorkbenchPageController _pages(WidgetTester tester) =>
    Provider.of<WorkbenchPageController>(
      tester.element(find.byType(WorkbenchShortcutScope)),
      listen: false,
    );

Project _project(WidgetTester tester) => Provider.of<Project>(
  tester.element(find.byType(WorkbenchShortcutScope)),
  listen: false,
);

Finder get _question => find.byKey(UnsavedChangesDialog.dialogKey);

/// Opens the harness pipeline's editor from the Overview and adds a node.
Future<_FakeEditorApiService> _pumpDirtyEditor(
  WidgetTester tester, {
  EndpointListController? endpoints,
  AuthController? auth,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = _wide;
  addTearDown(tester.view.reset);
  final service = _FakeEditorApiService();
  await tester.pumpWidget(
    shellHarness(
      editorService: service,
      projects: const [keyboardProject, _otherProject],
      endpoints: endpoints,
      authController: auth,
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('available-${keyboardPipeline.id}')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(PipelineEditorScreen.addNodeButtonKey));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(ListTile, 'Agent'));
  await tester.pumpAndSettle();
  expect(_pages(tester).hasUnsavedChanges, isTrue);
  return service;
}

Future<void> _answer(WidgetTester tester, Key key) async {
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

Future<void> _altArrow(WidgetTester tester, LogicalKeyboardKey arrow) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
  await tester.sendKeyEvent(arrow);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
}

typedef _Route = ({
  String name,
  Future<void> Function(WidgetTester tester) take,
  bool Function(WidgetTester tester) left,
});

final List<_Route> _routes = [
  (
    name: 'a rail destination',
    take: (tester) => tester.tap(find.byKey(WorkbenchRail.incidentsKey)),
    left: (tester) =>
        _pages(tester).activeDestination == WorkbenchDestination.incidents,
  ),
  (
    name: 'a run in the sidebar',
    take: (tester) => tester.tap(
      find.byKey(WorkbenchSidebar.runRowKey(keyboardRunningRun.id)),
    ),
    left: (tester) => _pages(tester).activePage?.runId == keyboardRunningRun.id,
  ),
  (
    name: 'the project breadcrumb',
    take: (tester) =>
        tester.tap(find.byKey(WorkbenchBreadcrumbs.projectCrumbKey)),
    left: (tester) =>
        _pages(tester).activeDestination == WorkbenchDestination.overview,
  ),
  (
    name: 'Alt+Left',
    take: (tester) => _altArrow(tester, LogicalKeyboardKey.arrowLeft),
    left: (tester) =>
        _pages(tester).activeDestination == WorkbenchDestination.overview,
  ),
  (
    name: 'the mouse back button',
    take: (tester) async {
      final gesture = await tester.startGesture(
        const Offset(700, 600),
        kind: PointerDeviceKind.mouse,
        buttons: kBackMouseButton,
      );
      await gesture.up();
    },
    left: (tester) =>
        _pages(tester).activeDestination == WorkbenchDestination.overview,
  ),
  (
    name: 'the settings shortcut',
    take: (tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.comma);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    },
    left: (tester) =>
        _pages(tester).activeDestination == WorkbenchDestination.settings,
  ),
  (
    name: 'the project switcher',
    take: (tester) async {
      await tester.tap(find.byKey(WorkbenchSidebar.switcherKey));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(WorkbenchSidebar.switcherItemKey(_otherProject.id)),
      );
    },
    left: (tester) => _project(tester).id == _otherProject.id,
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final route in _routes) {
    testWidgets('leaving through ${route.name} asks; Stay keeps the edits, '
        'Discard leaves', (tester) async {
      final service = await _pumpDirtyEditor(tester);

      await route.take(tester);
      await tester.pumpAndSettle();
      expect(_question, findsOneWidget);
      expect(route.left(tester), isFalse);

      await _answer(tester, UnsavedChangesDialog.stayKey);
      expect(route.left(tester), isFalse);
      expect(find.byType(PipelineEditorScreen), findsOneWidget);
      expect(_pages(tester).hasUnsavedChanges, isTrue);

      await route.take(tester);
      await tester.pumpAndSettle();
      await _answer(tester, UnsavedChangesDialog.discardKey);
      expect(route.left(tester), isTrue);
      expect(find.byType(PipelineEditorScreen), findsNothing);
      expect(service.writeCount, 0);
    });
  }

  testWidgets('Save writes the pipeline, then leaves', (tester) async {
    final service = await _pumpDirtyEditor(tester);
    await tester.tap(find.byKey(WorkbenchRail.incidentsKey));
    await tester.pumpAndSettle();
    await _answer(tester, UnsavedChangesDialog.saveKey);

    expect(service.writeCount, 1);
    expect(
      _pages(tester).activeDestination,
      WorkbenchDestination.incidents,
    );
  });

  testWidgets('a failed save stays on the editor, which says why', (
    tester,
  ) async {
    final service = await _pumpDirtyEditor(tester);
    service.failNextWriteWith = Exception('server rejected save');
    await tester.tap(find.byKey(WorkbenchRail.incidentsKey));
    await tester.pumpAndSettle();
    await _answer(tester, UnsavedChangesDialog.saveKey);

    expect(tester.takeException(), isNull);
    expect(service.writeCount, 1);
    expect(_pages(tester).hasUnsavedChanges, isTrue);
    expect(find.byKey(PipelineEditorScreen.saveErrorBannerKey), findsOneWidget);
  });

  testWidgets('dismissing the question stays', (tester) async {
    await _pumpDirtyEditor(tester);
    await tester.tap(find.byKey(WorkbenchRail.incidentsKey));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(_question, findsNothing);
    expect(_pages(tester).hasUnsavedChanges, isTrue);
  });

  testWidgets('a clean editor is left without a question', (tester) async {
    await _pumpDirtyEditor(tester);
    await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
    await tester.pumpAndSettle();
    expect(find.byKey(WorkbenchBreadcrumbs.unsavedMarkerKey), findsNothing);
    await tester.tap(find.byKey(WorkbenchRail.incidentsKey));
    await tester.pumpAndSettle();
    expect(_question, findsNothing);
    expect(
      _pages(tester).activeDestination,
      WorkbenchDestination.incidents,
    );
  });

  testWidgets('the breadcrumbs mark unsaved changes', (tester) async {
    await _pumpDirtyEditor(tester);
    expect(find.byKey(WorkbenchBreadcrumbs.unsavedMarkerKey), findsOneWidget);
  });

  testWidgets('closing the app asks first', (tester) async {
    await _pumpDirtyEditor(tester);

    var response = tester.binding.handleRequestAppExit();
    await tester.pumpAndSettle();
    expect(_question, findsOneWidget);
    await _answer(tester, UnsavedChangesDialog.stayKey);
    expect(await response, AppExitResponse.cancel);

    response = tester.binding.handleRequestAppExit();
    await tester.pumpAndSettle();
    await _answer(tester, UnsavedChangesDialog.discardKey);
    expect(await response, AppExitResponse.exit);
  });

  testWidgets('narrowing to a phone and back keeps the edits, and leaving '
      'there can still save them', (tester) async {
    final service = await _pumpDirtyEditor(tester);
    final editor = tester.state(find.byType(PipelineEditorScreen));

    tester.view.physicalSize = const Size(400, 800);
    await tester.pumpAndSettle();
    expect(find.byType(CompactShell), findsOneWidget);
    expect(
      find.byKey(WorkbenchPageBodyBuilder.desktopOnlyBodyKey),
      findsOneWidget,
    );
    expect(_pages(tester).hasUnsavedChanges, isTrue);

    tester.view.physicalSize = _wide;
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(PipelineEditorScreen)), same(editor));

    tester.view.physicalSize = const Size(400, 800);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(CompactShell.destinationKey('runs')));
    await tester.pumpAndSettle();
    expect(_question, findsOneWidget);
    await _answer(tester, UnsavedChangesDialog.saveKey);
    expect(service.writeCount, 1);
    expect(_pages(tester).activeDestination, WorkbenchDestination.runs);
    expect(tester.takeException(), isNull);
  });

  testWidgets('switching server, or removing the one in use, asks first', (
    tester,
  ) async {
    final endpoints = EndpointListController(
      store: InMemoryEndpointListStore(),
      probe: EndpointProbe(),
    );
    addTearDown(endpoints.dispose);
    await endpoints.bootstrap(
      migrationSeedUrl: 'http://localhost:8765',
      seedEndpoints: const [
        ServerEndpoint(
          id: 'ep-a',
          url: 'http://localhost:8765',
          name: 'A',
          colorValue: 0xFF1565C0,
        ),
        ServerEndpoint(
          id: 'ep-b',
          url: 'http://localhost:8766',
          name: 'B',
          colorValue: 0xFF1565C0,
        ),
      ],
    );
    await _pumpDirtyEditor(tester, endpoints: endpoints);

    await tester.tap(find.byKey(EndpointChip.chipKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(endpointRowKey('ep-b')));
    await tester.pumpAndSettle();
    expect(_question, findsOneWidget);
    await _answer(tester, UnsavedChangesDialog.stayKey);
    expect(endpoints.active?.id, 'ep-a');

    await tester.tap(find.byKey(EndpointChip.chipKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(endpointRowMenuKey('ep-a')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove').last);
    await tester.pumpAndSettle();
    expect(_question, findsOneWidget);
    await _answer(tester, UnsavedChangesDialog.stayKey);
    expect(endpoints.endpoints, hasLength(2));
  });

  testWidgets('signing out from the phone asks first', (tester) async {
    final auth = AuthController(FakeAuthClient());
    await auth.login();
    await _pumpDirtyEditor(tester, auth: auth);
    tester.view.physicalSize = const Size(400, 800);
    await tester.pumpAndSettle();

    Future<void> signOut() async {
      await tester.tap(find.byKey(CompactShell.overflowMenuKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(CompactShell.overflowSignOutKey));
      await tester.pumpAndSettle();
      expect(_question, findsOneWidget);
    }

    await signOut();
    await _answer(tester, UnsavedChangesDialog.stayKey);
    expect(auth.isAuthenticated, isTrue);
    await signOut();
    await _answer(tester, UnsavedChangesDialog.discardKey);
    expect(auth.isAuthenticated, isFalse);
  });

  testWidgets('a page opened again leaves a collapsed bottom panel collapsed', (
    tester,
  ) async {
    await _pumpDirtyEditor(tester);
    await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
    await tester.pumpAndSettle();
    // The editor's review pane expanded the panel the first time.
    await tester.tap(find.byKey(WorkbenchBottomPanel.collapseToggleKey));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(WorkbenchRail.incidentsKey));
    await tester.pumpAndSettle();
    await _altArrow(tester, LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.byType(PipelineEditorScreen), findsOneWidget);
    expect(find.byKey(WorkbenchBottomPanel.expandToggleKey), findsOneWidget);
    expect(find.byKey(WorkbenchBottomPanel.collapseToggleKey), findsNothing);
  });

  testWidgets('no tab strip is rendered over an open page', (tester) async {
    await _pumpDirtyEditor(tester);
    expect(
      find.byKey(const Key('workbench-tab-host-strip')),
      findsNothing,
    );
    expect(find.byTooltip('Close tab'), findsNothing);
  });
}
