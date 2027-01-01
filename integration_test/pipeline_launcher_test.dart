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

// Integration tests for REQ-UI-034:
// Launcher form renders unified input descriptors (external + HITL).
//
// Covers: AC-001 scanInputs on mount, AC-002 field types, AC-003 dynamic rows,
// AC-005 empty scan → immediate trigger, AC-006 persistence, AC-007 inputs map,
// AC-009 client-side validation.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_pipeline_launcher_api_service.dart';
import 'helpers/pump_helpers.dart';

const _project = Project(
  id: 'proj-launcher',
  name: 'Launcher Test',
  workspacePath: '/tmp/launcher-test',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'pipe-launcher',
  pipelineConfig: '.artalized/pipelines/test.yaml',
  status: 'registered',
);

// In-memory preferences that track load/save calls for AC-006 assertions.
class _FakePipelineLauncherPreferences extends PipelineLauncherPreferences {
  _FakePipelineLauncherPreferences({Map<String, String>? initial})
      : _data = Map<String, String>.from(initial ?? const {});

  Map<String, String> _data;
  Map<String, String>? lastSaved;
  int loadCount = 0;
  int saveCount = 0;

  @override
  Future<Map<String, String>> load(
      String projectId, String pipelineId) async {
    loadCount++;
    return Map<String, String>.from(_data);
  }

  @override
  Future<void> save(
      String projectId, String pipelineId, Map<String, String> values) async {
    saveCount++;
    lastSaved = Map<String, String>.from(values);
    _data = Map<String, String>.from(values);
  }
}

// Minimal monitor service so PipelineMonitorScreen builds without Provider
// errors when PipelineLauncherScreen navigates there on success.
class _FakeMonitorService implements PipelineMonitorApiService {
  @override
  Future<void> initialize(String projectId, String pipelineId) async {}

  @override
  Future<List<PipelineRun>> listRuns() async => const [];

  @override
  Future<DagSnapshot> getDag(String runId) async =>
      const DagSnapshot(runId: '', nodes: [], edges: []);

  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async =>
      const {};

  @override
  Future<void> triggerRun() async {}

  @override
  Stream<DagNodeStateChange> get stateChanges => Stream.empty();

  @override
  Stream<NodeOutputChunk> get outputChunks => Stream.empty();

  @override
  Stream<RunStatusChange> get runStateChanges => Stream.empty();

  @override
  Stream<HitlPendingItem> get hitlPending => Stream.empty();

  @override
  Stream<HitlPromptChunk> get hitlPromptChunks => Stream.empty();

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
  Stream<HitlDraft> get draftUpdates => Stream.empty();

  @override
  Future<void> fetchDraft(String runId, String nodeRunId) async {}

  @override
  Future<List<ChatThread>> listChatThreads(String runId) async => const [];

  @override
  Future<List<ChatMessage>> getGlobalThread(String runId,
      {int cursor = 0}) async => const [];

  @override
  Future<({int id, String createdAt})> postChatMessage(
      String runId, String body) async => (id: 0, createdAt: '');

  @override
  Future<void> markChatRead(
      String runId, String threadKey, int lastSeenMessageId) async {}

  @override
  Stream<ChatMessagePosted> get chatMessagePosted => Stream.empty();

  @override
  Future<void> subscribeRun(String runId) async {}

  @override
  Future<void> unsubscribeRun(String runId) async {}

  @override
  void dispose() {}
}

Widget _buildTestApp({
  required FakePipelineLauncherApiService launcher,
  _FakePipelineLauncherPreferences? prefs,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthController>(
        create: (_) => AuthController(FakeAuthClient()),
      ),
      Provider<MonitorServiceFactory>(
        create: (_) => (projectId, pipelineId) => _FakeMonitorService(),
      ),
      ChangeNotifierProvider<FeatureFlags>(
        create: (_) => FeatureFlags(),
      ),
      Provider<LaunchedRunsRegistry>(
        create: (_) => LaunchedRunsRegistry(),
      ),
    ],
    child: MaterialApp(
      home: PipelineLauncherScreen(
        project: _project,
        pipeline: _pipeline,
        launcherService: launcher,
        preferencesOverride: prefs ?? _FakePipelineLauncherPreferences(),
      ),
    ),
  );
}

// Mounts the launcher and waits for the initial scanInputs call to settle.
Future<void> _pumpLauncher(
  WidgetTester tester, {
  required FakePipelineLauncherApiService launcher,
  _FakePipelineLauncherPreferences? prefs,
}) async {
  await tester.pumpWidget(
      _buildTestApp(launcher: launcher, prefs: prefs));
  await tester.pump(); // resolve scanInputs future
  await tester.pump(); // apply setState
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('PipelineLauncherScreen (REQ-UI-034)', () {
    // ──────────────────────────────────────────────────────────────
    // AC-001: scanInputs called once on mount; descriptors render
    // ──────────────────────────────────────────────────────────────
    testWidgets(
      'TC-001 AC-001: scanInputs is called once on mount and form renders',
      (tester) async {
        final launcher = FakePipelineLauncherApiService(
          scan: const [
            InputDescriptor(
                inputId: 'name', label: 'Name', type: InputType.text),
          ],
        );
        await _pumpLauncher(tester, launcher: launcher);

        expect(
          find.byKey(PipelineLauncherScreen.fieldKey('name')),
          findsOneWidget,
          reason: 'descriptor must render as an input field',
        );
        expect(
          find.byKey(PipelineLauncherScreen.loadingKey),
          findsNothing,
          reason: 'loading indicator must be gone after scan',
        );
      },
    );

    // ──────────────────────────────────────────────────────────────
    // AC-002: correct widget per InputType
    // ──────────────────────────────────────────────────────────────
    testWidgets('TC-002 AC-002: text descriptor renders a TextField',
        (tester) async {
      final launcher = FakePipelineLauncherApiService(
        scan: const [
          InputDescriptor(
              inputId: 'notes', label: 'Notes', type: InputType.text),
        ],
      );
      await _pumpLauncher(tester, launcher: launcher);

      expect(find.byKey(PipelineLauncherScreen.fieldKey('notes')),
          findsOneWidget);
      expect(
        tester
            .widget<TextField>(
                find.byKey(PipelineLauncherScreen.fieldKey('notes')))
            .decoration!
            .labelText,
        'Notes',
      );
    });

    testWidgets('TC-003 AC-002: number descriptor renders a TextField',
        (tester) async {
      final launcher = FakePipelineLauncherApiService(
        scan: const [
          InputDescriptor(
              inputId: 'count',
              label: 'Count',
              type: InputType.number,
              min: 1,
              max: 100),
        ],
      );
      await _pumpLauncher(tester, launcher: launcher);

      expect(find.byKey(PipelineLauncherScreen.fieldKey('count')),
          findsOneWidget);
      expect(
        tester
            .widget<TextField>(
                find.byKey(PipelineLauncherScreen.fieldKey('count')))
            .keyboardType,
        const TextInputType.numberWithOptions(decimal: true, signed: true),
      );
    });

    testWidgets(
        'TC-004 AC-002: choice descriptor renders a DropdownButtonFormField',
        (tester) async {
      final launcher = FakePipelineLauncherApiService(
        scan: const [
          InputDescriptor(
            inputId: 'env',
            label: 'Environment',
            type: InputType.choice,
            choices: ['prod', 'staging'],
          ),
        ],
      );
      await _pumpLauncher(tester, launcher: launcher);

      expect(
        find.byKey(PipelineLauncherScreen.fieldKey('env')),
        findsOneWidget,
      );
      expect(
        tester.widget(find.byKey(PipelineLauncherScreen.fieldKey('env'))),
        isA<DropdownButtonFormField<String>>(),
      );
    });

    testWidgets(
        'bug-003: choice with a declared default preselects it and omits the '
        'redundant skip sentinel', (tester) async {
      final launcher = FakePipelineLauncherApiService(
        scan: const [
          InputDescriptor(
            inputId: 'mode',
            label: 'Optimization mode',
            type: InputType.choice,
            choices: ['default', '2-pass'],
            defaultValue: 'default',
          ),
        ],
      );
      await _pumpLauncher(tester, launcher: launcher);

      final dropdown = tester.widget<DropdownButtonFormField<String>>(
        find.byKey(PipelineLauncherScreen.fieldKey('mode')),
      );
      // The declared default is preselected rather than the null skip value.
      expect(dropdown.initialValue, 'default');
      // Open the menu and confirm the redundant skip sentinel is absent —
      // only the real choice values are offered.
      await tester.tap(find.byKey(PipelineLauncherScreen.fieldKey('mode')));
      await tester.pumpAndSettle();
      expect(find.text('— skip —'), findsNothing,
          reason: 'skip sentinel must be dropped when a default is declared');
      expect(find.text('2-pass'), findsWidgets);
    });

    testWidgets(
        'bug-003: choice without a default still offers the skip sentinel',
        (tester) async {
      final launcher = FakePipelineLauncherApiService(
        scan: const [
          InputDescriptor(
            inputId: 'env',
            label: 'Environment',
            type: InputType.choice,
            choices: ['prod', 'staging'],
          ),
        ],
      );
      await _pumpLauncher(tester, launcher: launcher);

      final dropdown = tester.widget<DropdownButtonFormField<String>>(
        find.byKey(PipelineLauncherScreen.fieldKey('env')),
      );
      expect(dropdown.initialValue, isNull);
      // Open the menu and confirm the skip sentinel is still offered for an
      // optional choice that declares no default.
      await tester.tap(find.byKey(PipelineLauncherScreen.fieldKey('env')));
      await tester.pumpAndSettle();
      expect(find.text('— skip —'), findsWidgets,
          reason: 'optional choice with no default keeps the skip sentinel');
    });

    testWidgets(
        'bug-003: a preselected choice default is forwarded in the inputs map '
        'on submit', (tester) async {
      final launcher = FakePipelineLauncherApiService(
        scan: const [
          InputDescriptor(
            inputId: 'mode',
            label: 'Optimization mode',
            type: InputType.choice,
            choices: ['default', '2-pass'],
            defaultValue: 'default',
          ),
        ],
      );
      await _pumpLauncher(tester, launcher: launcher);

      await tester.tap(find.byKey(PipelineLauncherScreen.submitButtonKey));
      await tester.pumpAndSettle();

      expect(launcher.triggerCalls, hasLength(1));
      expect(launcher.triggerCalls.single.inputs['mode'], 'default');
    });

    testWidgets('TC-005 AC-002: boolean descriptor renders a CheckboxListTile',
        (tester) async {
      final launcher = FakePipelineLauncherApiService(
        scan: const [
          InputDescriptor(
              inputId: 'dry_run', label: 'Dry run', type: InputType.boolean),
        ],
      );
      await _pumpLauncher(tester, launcher: launcher);

      expect(
        find.byKey(PipelineLauncherScreen.fieldKey('dry_run')),
        findsOneWidget,
      );
      expect(
        tester.widget(find.byKey(PipelineLauncherScreen.fieldKey('dry_run'))),
        isA<CheckboxListTile>(),
      );
    });

    testWidgets(
        'TC-005b branch: branch descriptor renders an autocomplete field, '
        'lists branches, filters on type, and forwards the value',
        (tester) async {
      final launcher = FakePipelineLauncherApiService(
        scan: const [
          InputDescriptor(
            inputId: 'source_branch',
            label: 'Source branch',
            type: InputType.branch,
            isRequired: true,
          ),
        ],
        branches: const ['main', 'develop', 'feature/login', 'feature/pay'],
      );
      await _pumpLauncher(tester, launcher: launcher);
      // Settle the best-effort listBranches future.
      await tester.pumpAndSettle();

      // The branch input renders as a TextField (autocomplete field view).
      final fieldFinder =
          find.byKey(PipelineLauncherScreen.fieldKey('source_branch'));
      expect(fieldFinder, findsOneWidget);
      expect(tester.widget(fieldFinder), isA<TextField>());
      expect(launcher.listBranchesCalls, 1,
          reason: 'branch field must request the workspace branch list');

      // Typing filters the options: 'feature' surfaces both feature/* branches
      // in the autocomplete overlay.
      await tester.enterText(fieldFinder, 'feature');
      await tester.pumpAndSettle();
      expect(find.text('feature/login'), findsOneWidget);
      expect(find.text('feature/pay'), findsOneWidget);

      // A free-typed value (even one not in the list) is forwarded on submit.
      await tester.enterText(fieldFinder, 'feature/login');
      await tester.pump();
      await tester.tap(find.byKey(PipelineLauncherScreen.submitButtonKey));
      await pumpUntil(
        tester,
        () => launcher.triggerCalls.isNotEmpty,
        description: 'trigger after branch submit',
      );
      expect(launcher.triggerCalls.single.inputs['source_branch'],
          'feature/login');
    });

    // ──────────────────────────────────────────────────────────────
    // AC-003: dynamic descriptors render as info rows, not inputs
    // ──────────────────────────────────────────────────────────────
    testWidgets(
        'TC-006 AC-003: dynamic descriptor renders info row, not input widget',
        (tester) async {
      final launcher = FakePipelineLauncherApiService(
        scan: const [
          InputDescriptor(
            inputId: 'review_node',
            label: 'Review',
            type: InputType.text,
            isDynamic: true,
          ),
        ],
      );
      await _pumpLauncher(tester, launcher: launcher);

      expect(
        find.byKey(PipelineLauncherScreen.dynamicRowKey('review_node')),
        findsOneWidget,
        reason: 'dynamic descriptor must have an info-row Card',
      );
      expect(
        find.text('(dynamic — set at runtime)'),
        findsOneWidget,
      );
      expect(
        find.byKey(PipelineLauncherScreen.fieldKey('review_node')),
        findsNothing,
        reason: 'dynamic descriptor must NOT render an editable input',
      );
    });

    // ──────────────────────────────────────────────────────────────
    // AC-005: empty scan → immediate trigger, no form shown
    // ──────────────────────────────────────────────────────────────
    testWidgets(
        'TC-007 AC-005: empty descriptor list triggers pipeline immediately',
        (tester) async {
      final launcher = FakePipelineLauncherApiService();
      await _pumpLauncher(tester, launcher: launcher);

      // After scanInputs returns [] the screen calls triggerPipeline and
      // navigates — wait until the trigger is recorded.
      await pumpUntil(
        tester,
        () => launcher.triggerCalls.isNotEmpty,
        description: 'immediate trigger after empty scan',
      );

      expect(launcher.triggerCalls, hasLength(1));
      expect(launcher.triggerCalls.single.pipelineId, _pipeline.id);
      expect(
        find.byKey(PipelineLauncherScreen.submitButtonKey),
        findsNothing,
        reason: 'submit button must not appear — form was skipped',
      );
    });

    testWidgets(
      'REQ-UI-064 bug-001: an empty descriptor list still renders the '
      'launcher when a binding-profile choice exists, and Run carries the '
      "pipeline's preselected declared profile",
      (tester) async {
        final launcher = FakePipelineLauncherApiService(
          bindingProfiles: const ['default', 'mock'],
        );
        // _pipeline (top of file) declares no binding_profile override, so
        // Pipeline.declaredBindingProfile defaults to 'default'.
        await _pumpLauncher(tester, launcher: launcher);

        await pumpUntil(
          tester,
          () => find
              .byKey(PipelineLauncherScreen.bindingProfileSelectorKey)
              .evaluate()
              .isNotEmpty,
          description: 'binding-profile selector on a no-input pipeline',
        );
        expect(
          launcher.triggerCalls,
          isEmpty,
          reason: 'bug-001: the immediate-trigger shortcut must not fire '
              'while a binding-profile choice is still unmade',
        );

        await tester.tap(find.byKey(PipelineLauncherScreen.submitButtonKey));
        await pumpUntil(
          tester,
          () => launcher.triggerCalls.isNotEmpty,
          description: 'trigger after explicit Run',
        );

        expect(launcher.triggerCalls, hasLength(1));
        expect(launcher.triggerCalls.single.inputs, isEmpty);
        expect(launcher.triggerCalls.single.bindingProfile, 'default');
      },
    );

    testWidgets(
      'REQ-UI-064 bug-001: a no-input pipeline can be switched to another '
      'profile before triggering (AC-002 second trigger path)',
      (tester) async {
        final launcher = FakePipelineLauncherApiService(
          bindingProfiles: const ['default', 'mock'],
        );
        await _pumpLauncher(tester, launcher: launcher);

        await pumpUntil(
          tester,
          () => find
              .byKey(PipelineLauncherScreen.bindingProfileSelectorKey)
              .evaluate()
              .isNotEmpty,
          description: 'binding-profile selector on a no-input pipeline',
        );

        await tester
            .tap(find.byKey(PipelineLauncherScreen.bindingProfileSelectorKey));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Mock (scripted)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(PipelineLauncherScreen.submitButtonKey));
        await pumpUntil(
          tester,
          () => launcher.triggerCalls.isNotEmpty,
          description: 'trigger after explicit Run',
        );

        expect(launcher.triggerCalls.single.bindingProfile, 'mock');
      },
    );

    // ──────────────────────────────────────────────────────────────
    // AC-006: value persistence (pre-fill + save on submit)
    // ──────────────────────────────────────────────────────────────
    testWidgets('TC-008 AC-006: pre-fills text field from saved preferences',
        (tester) async {
      final prefs =
          _FakePipelineLauncherPreferences(initial: {'topic': 'flutter'});
      final launcher = FakePipelineLauncherApiService(
        scan: const [
          InputDescriptor(
              inputId: 'topic', label: 'Topic', type: InputType.text),
        ],
      );
      await _pumpLauncher(tester, launcher: launcher, prefs: prefs);

      final controller = tester
          .widget<TextField>(
              find.byKey(PipelineLauncherScreen.fieldKey('topic')))
          .controller;
      expect(controller?.text, 'flutter',
          reason: 'saved value must pre-fill the text field');
      expect(prefs.loadCount, 1,
          reason: 'preferences must be loaded exactly once on mount');
    });

    testWidgets('TC-009 AC-006: saves entered values to preferences on submit',
        (tester) async {
      final prefs = _FakePipelineLauncherPreferences();
      final launcher = FakePipelineLauncherApiService(
        scan: const [
          InputDescriptor(
              inputId: 'topic', label: 'Topic', type: InputType.text),
        ],
      );
      await _pumpLauncher(tester, launcher: launcher, prefs: prefs);

      await tester.enterText(
          find.byKey(PipelineLauncherScreen.fieldKey('topic')), 'backend');
      await tester.pump();

      await tester.tap(find.byKey(PipelineLauncherScreen.submitButtonKey));
      await pumpUntil(
        tester,
        () => prefs.saveCount > 0,
        description: 'preferences saved after submit',
      );

      expect(prefs.lastSaved, containsPair('topic', 'backend'));
    });

    // ──────────────────────────────────────────────────────────────
    // AC-007: submit sends the correct inputs map
    // ──────────────────────────────────────────────────────────────
    testWidgets(
        'TC-010 AC-007: submit sends all non-dynamic values in inputs map',
        (tester) async {
      final launcher = FakePipelineLauncherApiService(
        scan: const [
          InputDescriptor(
              inputId: 'notes', label: 'Notes', type: InputType.text),
          InputDescriptor(
              inputId: 'dry_run', label: 'Dry run', type: InputType.boolean),
          InputDescriptor(
            inputId: 'review_node',
            label: 'Review',
            type: InputType.text,
            isDynamic: true,
          ),
        ],
      );
      await _pumpLauncher(tester, launcher: launcher);

      await tester.enterText(
          find.byKey(PipelineLauncherScreen.fieldKey('notes')), 'hello');
      await tester.pump();

      // Toggle the boolean on.
      await tester
          .tap(find.byKey(PipelineLauncherScreen.fieldKey('dry_run')));
      await tester.pump();

      await tester.tap(find.byKey(PipelineLauncherScreen.submitButtonKey));
      await pumpUntil(
        tester,
        () => launcher.triggerCalls.isNotEmpty,
        description: 'trigger call recorded after submit',
      );

      final call = launcher.triggerCalls.single;
      expect(call.pipelineId, _pipeline.id);
      expect(call.inputs['notes'], 'hello');
      expect(call.inputs['dry_run'], 'true');
      expect(call.inputs.containsKey('review_node'), isFalse,
          reason: 'dynamic descriptor must NOT appear in inputs map');
    });

    testWidgets('TC-011 AC-007: choice selection is forwarded in inputs map',
        (tester) async {
      final launcher = FakePipelineLauncherApiService(
        scan: const [
          InputDescriptor(
            inputId: 'env',
            label: 'Environment',
            type: InputType.choice,
            choices: ['prod', 'staging'],
            isRequired: true,
          ),
        ],
      );
      await _pumpLauncher(tester, launcher: launcher);

      await tester
          .tap(find.byKey(PipelineLauncherScreen.fieldKey('env')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('prod').last);
      await tester.pumpAndSettle();

      await tester
          .tap(find.byKey(PipelineLauncherScreen.submitButtonKey));
      await pumpUntil(
        tester,
        () => launcher.triggerCalls.isNotEmpty,
        description: 'trigger call recorded after choice submit',
      );

      expect(launcher.triggerCalls.single.inputs['env'], 'prod');
    });

    // ──────────────────────────────────────────────────────────────
    // AC-009: client-side validation
    // ──────────────────────────────────────────────────────────────
    testWidgets(
        'TC-012 AC-009/REQ-UI-086 AC-004: required text field empty disables '
        'the Run button and blocks trigger',
        (tester) async {
      final launcher = FakePipelineLauncherApiService(
        scan: const [
          InputDescriptor(
            inputId: 'topic',
            label: 'Topic',
            type: InputType.text,
            isRequired: true,
          ),
        ],
      );
      await _pumpLauncher(tester, launcher: launcher);

      // REQ-UI-086 AC-004: an empty required field now gates the Run button
      // itself (PipelineLauncherScreen._canLaunch) rather than letting the
      // tap through to a post-submit validation error -- tapping a disabled
      // button is a no-op in Flutter, so assert the gate directly.
      final submitButton = tester.widget<FilledButton>(
        find.byKey(PipelineLauncherScreen.submitButtonKey),
      );
      expect(
        submitButton.onPressed,
        isNull,
        reason: 'Run must be disabled while a required field is empty',
      );

      await tester
          .tap(find.byKey(PipelineLauncherScreen.submitButtonKey));
      await tester.pumpAndSettle();
      expect(launcher.triggerCalls, isEmpty,
          reason: 'trigger must not fire when the Run button is disabled');
    });

    testWidgets('TC-013 AC-009: number below min shows validation error',
        (tester) async {
      final launcher = FakePipelineLauncherApiService(
        scan: const [
          InputDescriptor(
            inputId: 'count',
            label: 'Count',
            type: InputType.number,
            min: 5,
            max: 50,
          ),
        ],
      );
      await _pumpLauncher(tester, launcher: launcher);

      await tester.enterText(
          find.byKey(PipelineLauncherScreen.fieldKey('count')), '2');
      await tester.pump();

      await tester
          .tap(find.byKey(PipelineLauncherScreen.submitButtonKey));
      await tester.pumpAndSettle();

      expect(
        find.byKey(PipelineLauncherScreen.validationErrorKey('count')),
        findsOneWidget,
      );
      expect(launcher.triggerCalls, isEmpty);
    });

    testWidgets('TC-014 AC-009: number above max shows validation error',
        (tester) async {
      final launcher = FakePipelineLauncherApiService(
        scan: const [
          InputDescriptor(
            inputId: 'count',
            label: 'Count',
            type: InputType.number,
            min: 1,
            max: 10,
          ),
        ],
      );
      await _pumpLauncher(tester, launcher: launcher);

      await tester.enterText(
          find.byKey(PipelineLauncherScreen.fieldKey('count')), '99');
      await tester.pump();

      await tester
          .tap(find.byKey(PipelineLauncherScreen.submitButtonKey));
      await tester.pumpAndSettle();

      expect(
        find.byKey(PipelineLauncherScreen.validationErrorKey('count')),
        findsOneWidget,
      );
      expect(launcher.triggerCalls, isEmpty);
    });

    testWidgets(
        'TC-015 AC-009: validation error clears when user edits the field',
        (tester) async {
      // REQ-UI-086 AC-004: an empty REQUIRED field no longer reaches
      // `_validate` at all (the Run button gates on it first, see TC-012),
      // so this exercises the clear-on-edit property through a range
      // violation instead -- a non-required field whose entered value fails
      // `_validate`'s min/max check, mirroring TC-013's own scenario.
      final launcher = FakePipelineLauncherApiService(
        scan: const [
          InputDescriptor(
            inputId: 'count',
            label: 'Count',
            type: InputType.number,
            min: 5,
            max: 50,
          ),
        ],
      );
      await _pumpLauncher(tester, launcher: launcher);

      // First submit with an out-of-range value → shows error.
      await tester.enterText(
          find.byKey(PipelineLauncherScreen.fieldKey('count')), '2');
      await tester.pump();
      await tester
          .tap(find.byKey(PipelineLauncherScreen.submitButtonKey));
      await tester.pumpAndSettle();
      expect(
        find.byKey(PipelineLauncherScreen.validationErrorKey('count')),
        findsOneWidget,
      );

      // Now edit to an in-range value → error clears. Unlike TC-012's plain
      // text field, this one needs an explicit tap to refocus first: the
      // preceding submit tap left focus elsewhere, and `enterText` alone
      // does not reliably drive this field's `onChanged` without it.
      await tester.tap(find.byKey(PipelineLauncherScreen.fieldKey('count')));
      await tester.pump();
      await tester.enterText(
          find.byKey(PipelineLauncherScreen.fieldKey('count')), '10');
      await tester.pumpAndSettle();
      expect(
        find.byKey(PipelineLauncherScreen.validationErrorKey('count')),
        findsNothing,
        reason: 'validation error must be removed as soon as user edits',
      );
    });

    testWidgets(
        'TC-016 AC-009: filling required field then submitting triggers pipeline',
        (tester) async {
      final launcher = FakePipelineLauncherApiService(
        scan: const [
          InputDescriptor(
            inputId: 'topic',
            label: 'Topic',
            type: InputType.text,
            isRequired: true,
          ),
        ],
      );
      await _pumpLauncher(tester, launcher: launcher);

      // First attempt fails validation.
      await tester
          .tap(find.byKey(PipelineLauncherScreen.submitButtonKey));
      await tester.pumpAndSettle();
      expect(launcher.triggerCalls, isEmpty);

      // Fill the field and retry.
      await tester.enterText(
          find.byKey(PipelineLauncherScreen.fieldKey('topic')), 'infra');
      await tester.pump();
      await tester
          .tap(find.byKey(PipelineLauncherScreen.submitButtonKey));
      await pumpUntil(
        tester,
        () => launcher.triggerCalls.isNotEmpty,
        description: 'trigger fires after required field is filled',
      );

      expect(launcher.triggerCalls.single.inputs['topic'], 'infra');
    });

    // ──────────────────────────────────────────────────────────────
    // Error states
    // ──────────────────────────────────────────────────────────────
    testWidgets(
        'TC-017: scan failure shows full-page error widget with retry button',
        (tester) async {
      final launcher =
          FakePipelineLauncherApiService(scanShouldFail: true);
      await _pumpLauncher(tester, launcher: launcher);

      expect(
        find.byKey(PipelineLauncherScreen.errorKey),
        findsOneWidget,
        reason: 'scan failure must show the error key widget',
      );
      expect(find.text('Retry'), findsOneWidget);
      expect(
        find.byKey(PipelineLauncherScreen.submitButtonKey),
        findsNothing,
      );
    });

    testWidgets(
        'TC-018: empty scan + trigger failure shows full-page error widget',
        (tester) async {
      final launcher = FakePipelineLauncherApiService(
        triggerShouldFail: true,
      );
      await _pumpLauncher(tester, launcher: launcher);

      // Wait for the immediate trigger attempt to fail.
      await pumpUntil(
        tester,
        () =>
            find.byKey(PipelineLauncherScreen.errorKey).evaluate().isNotEmpty,
        description: 'error widget after trigger failure',
      );

      expect(
        find.byKey(PipelineLauncherScreen.errorKey),
        findsOneWidget,
      );
    });
  });
}
