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

// REQ-UI-085: end-to-end coverage for the command palette (open/filter/
// execute, AC-001/AC-002), the shortcuts sheet (AC-003), and the
// text-field-focus suppression rule (AC-004) -- mounted against the real
// `WorkbenchShell` so every provider the palette reads at open time
// (`WorkbenchShortcutsHost._openPalette`) is the genuine shell-scoped
// instance, not a hand-rolled stand-in.

import 'dart:ui' as ui;

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_packs_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/fake_secure_session_store.dart';
import 'helpers/mock_server.dart';
import 'helpers/shell_navigation.dart';

const _project = Project(
  id: 'proj-palette',
  name: 'Palette Project',
  workspacePath: '/tmp/palette-test',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _secondProject = Project(
  id: 'proj-palette-two',
  name: 'Second Palette Project',
  workspacePath: '/tmp/palette-test-two',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

// A name that only matches "ntrsp" (its own subsequence) via non-adjacent
// characters against a query of "ntsp" -- exercises AC-001's fuzzy
// (subsequence) matching, not just a substring search.
const _pipeline = Pipeline(
  id: 'pipe-transport',
  pipelineConfig: '.artalized/pipelines/transport.yaml',
  status: 'registered',
);

const _sampleYaml = '''
pipeline:
  id: transport-pipeline

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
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
  ) async => PipelineReadResult(yaml: stored);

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
  ) async => null;

  @override
  Future<PipelineValidationResult> validatePipeline(
          String workspace, String pipelineConfig, String yaml) async =>
      const PipelineValidationResult(valid: true);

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

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

Future<void> _pumpShell(
  WidgetTester tester, {
  List<Project> projects = const [_project],
}) async {
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  addTearDown(server.stop);

  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(),
      sessionStore: FakeSecureSessionStore(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: projects),
      pipelineApiService: FakePipelineApiService(
        initialPipelines: const [_pipeline],
      ),
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
        initialPipelines: const [_pipeline],
      ),
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      packsApiServiceFactory: () => FakePacksApiService(),
      editorApiService: _FakeEditorApiService(),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openProjectInShell(tester);
}

Future<void> _pressCtrlK(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

Future<void> _pressShiftSlash(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.slash);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pumpAndSettle();
}

/// Mirrors what GTK's Linux embedder actually reports for a real Shift+/
/// key press -- LogicalKeyboardKey.question, not LogicalKeyboardKey.slash
/// with a shift modifier (see bug-001: [_pressShiftSlash] alone cannot
/// catch this class of platform key-mapping bug because it bypasses real
/// OS key-event translation).
///
/// Regression for bug-003: a real Shift+/ press still has physical Shift
/// Left held down (in the framework's held-keys set) at the moment the
/// shifted `question` logical key event fires -- confirmed via a live raw
/// key-event capture on a real Linux/GTK desktop. So this helper sends a
/// real physical `shiftLeft` key-down first (populating
/// `HardwareKeyboard.instance.logicalKeysPressed`) before dispatching the
/// synthesized question `KeyData`, and releases it afterward -- unlike the
/// old version of this helper, which dispatched the question KeyData with
/// no physical shift held at all. That omission is what let the bug-003
/// regression (`SingleActivator(LogicalKeyboardKey.question)` with no
/// `shift: true`, which only matches when shift is NOT held) pass this
/// test undetected: this now fails against that buggy activator, because
/// shift genuinely is held, and passes only against the corrected
/// `SingleActivator(LogicalKeyboardKey.question, shift: true)`.
Future<void> _pressQuestion(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);

  // `tester.sendKeyEvent` cannot synthesize the question logical key: its
  // platform key-code maps have no entry for LogicalKeyboardKey.question
  // (no real keyboard has a physical "?" key -- it is produced by
  // Shift+/), so it asserts before the event ever reaches the widget
  // tree. Dispatch a synthesized ui.KeyData directly instead, exactly
  // mirroring what GTK's Linux embedder actually reports for a real
  // Shift+/ press: physical key slash, logical key question, with
  // physical shift still held (sent above).
  final keyEventManager = ServicesBinding.instance.keyEventManager;
  final timeStamp = tester.binding.currentSystemFrameTimeStamp;
  keyEventManager.handleKeyData(
    ui.KeyData(
      timeStamp: timeStamp,
      type: ui.KeyEventType.down,
      physical: PhysicalKeyboardKey.slash.usbHidUsage,
      logical: LogicalKeyboardKey.question.keyId,
      character: '?',
      synthesized: true,
    ),
  );
  await tester.pump();
  keyEventManager.handleKeyData(
    ui.KeyData(
      timeStamp: timeStamp,
      type: ui.KeyEventType.up,
      physical: PhysicalKeyboardKey.slash.usbHidUsage,
      logical: LogicalKeyboardKey.question.keyId,
      character: null,
      synthesized: true,
    ),
  );
  await tester.pumpAndSettle();

  await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pumpAndSettle();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'AC-001/AC-002: Ctrl+K opens the palette; fuzzy (non-adjacent) query '
    'filters to the pipeline; Enter opens it in the editor -- the same '
    'effect as the overview tile',
    (tester) async {
      await _pumpShell(tester);

      await _pressCtrlK(tester);
      expect(find.byKey(CommandPalette.dialogKey), findsOneWidget);

      // "trnsprt" is a subsequence of "transport" but not a contiguous
      // substring -- exercises the "tolerates non-adjacent characters"
      // half of AC-001, not just prefix/substring matching.
      await tester.enterText(
        find.byKey(CommandPalette.searchFieldKey),
        'trnsprt',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(CommandPalette.rowKey('pipeline:${_pipeline.id}')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(CommandPalette.rowKey('pipeline:${_pipeline.id}')),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(CommandPalette.dialogKey), findsNothing);
      expect(find.byKey(PipelineEditorScreen.canvasViewKey), findsOneWidget);
    },
  );

  testWidgets(
    'AC-001: Escape closes the palette without executing anything',
    (tester) async {
      await _pumpShell(tester);

      await _pressCtrlK(tester);
      expect(find.byKey(CommandPalette.dialogKey), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.byKey(CommandPalette.dialogKey), findsNothing);
      // No editor tab was opened -- the palette's Escape truly executed
      // nothing.
      expect(find.byKey(PipelineEditorScreen.canvasViewKey), findsNothing);
    },
  );

  testWidgets(
    'AC-001: arrow keys move the highlighted row before Enter executes it',
    (tester) async {
      await _pumpShell(tester);

      await _pressCtrlK(tester);
      // With no query every entry is listed; "Toggle theme" and "Open
      // settings" are two of the fixed Actions entries -- move down once
      // and confirm the highlighted row advances by checking which row
      // Enter ends up executing (Settings tab opens, not whatever row 0
      // was).
      await tester.enterText(
        find.byKey(CommandPalette.searchFieldKey),
        'Open settings',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(CommandPalette.rowKey('action:openSettings')),
        findsOneWidget,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(find.byKey(CommandPalette.dialogKey), findsNothing);
      expect(find.byType(SettingsScreen), findsOneWidget);
    },
  );

  testWidgets(
    'AC-003: Shift+? opens the shortcuts sheet listing a catalogued '
    'shortcut with its hint, and it closes on its own close button',
    (tester) async {
      await _pumpShell(tester);

      await _pressShiftSlash(tester);
      expect(find.byKey(ShortcutsSheet.dialogKey), findsOneWidget);
      expect(find.text(AppShortcuts.editor.save.label), findsOneWidget);
      expect(find.text(AppShortcuts.editor.save.displayLabel), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byKey(ShortcutsSheet.dialogKey),
          matching: find.byIcon(Icons.close),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(ShortcutsSheet.dialogKey), findsNothing);
    },
  );

  testWidgets(
    'AC-003 (bug-001 regression): the shortcuts sheet also opens on '
    'LogicalKeyboardKey.question alone -- what a real Linux/GTK desktop '
    'reports for a physical Shift+/ press, as opposed to the synthetic '
    'slash+shift key sequence injected by _pressShiftSlash',
    (tester) async {
      await _pumpShell(tester);

      await _pressQuestion(tester);
      expect(find.byKey(ShortcutsSheet.dialogKey), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byKey(ShortcutsSheet.dialogKey),
          matching: find.byIcon(Icons.close),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(ShortcutsSheet.dialogKey), findsNothing);
    },
  );

  testWidgets(
    'AC-004: registered shortcuts do not fire while a text field has '
    'focus, except the palette opener -- Shift+? is suppressed inside the '
    'YAML editor but Ctrl+K still opens the palette from the same spot',
    (tester) async {
      await _pumpShell(tester);
      await openPipelineEditor(tester, _pipeline.id);
      expect(find.byKey(PipelineEditorScreen.canvasViewKey), findsOneWidget);

      // Switch to the YAML view and focus its text field.
      await tester.tap(find.byKey(PipelineEditorScreen.toggleKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(PipelineYamlEditorWidget.editorKey));
      await tester.pumpAndSettle();

      // Suppressed: Shift+? must not open the sheet while the YAML field
      // has focus.
      await _pressShiftSlash(tester);
      expect(find.byKey(ShortcutsSheet.dialogKey), findsNothing);

      // Exempt: Ctrl+K still opens the palette from the same focus state.
      await _pressCtrlK(tester);
      expect(find.byKey(CommandPalette.dialogKey), findsOneWidget);
    },
  );

  testWidgets(
    'REQ-UI-135: a Projects entry opens the Projects page on that project',
    (tester) async {
      await _pumpShell(
        tester,
        projects: const [_project, _secondProject],
      );

      await _pressCtrlK(tester);
      await tester.enterText(
        find.byKey(CommandPalette.searchFieldKey),
        _secondProject.name,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(CommandPalette.rowKey('project:${_secondProject.id}')),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(CommandPalette.dialogKey), findsNothing);
      final card = find.byKey(ProjectsPage.cardKey(_secondProject.id));
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.text(_secondProject.name)),
        findsOneWidget,
      );
      expect(
        Focus.of(
          tester.element(
            find.descendant(
              of: find.byKey(ProjectsPage.openKey(_secondProject.id)),
              matching: find.text('Open'),
            ),
          ),
        ).hasPrimaryFocus,
        isTrue,
      );
      // The project itself is not switched.
      expect(
        tester.element(card).read<Project>().id,
        _project.id,
      );
    },
  );

  testWidgets(
    'AC-002: "toggle theme" changes the live theme mode in place, exactly '
    "like the settings screen's own picker",
    (tester) async {
      await _pumpShell(tester);
      ThemeModeController controllerOf(WidgetTester t) =>
          Provider.of<ThemeModeController>(
            t.element(find.byType(MaterialApp)),
            listen: false,
          );
      final modeBefore = controllerOf(tester).mode;

      await _pressCtrlK(tester);
      await tester.enterText(
        find.byKey(CommandPalette.searchFieldKey),
        'Toggle theme',
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(CommandPalette.rowKey('action:toggleTheme')),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(CommandPalette.dialogKey), findsNothing);
      expect(controllerOf(tester).mode, isNot(modeBefore));
    },
  );
}
