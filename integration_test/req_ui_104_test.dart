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

// REQ-UI-104 AC-001 to AC-005, AC-007 -- the editor's AI fix helper, one flow
// per error class.
//
// Driven through the REAL WebSocketFixHelperApiService and
// WebSocketPipelineEditorApiService (no service override for either) against a
// MockServer whose payloads come from `fixtures/fix_helper_*_wire.json`. Those
// fixtures carry the helper pipeline's real gate output: the review gate's
// `in_band_output` is the render node's whole stored output, so the proposal
// arrives wrapped as `{"proposal": "<json>"}` -- a shape a hand-written
// fixture would not have had, and the one the client had to unwrap.
//
// Needs no live server, so it never skips.

import 'dart:convert';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/editor/fix_helper_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'helpers/token_wire_fixtures.dart';

const _testProject = Project(
  id: 'proj-1',
  name: 'Test Project',
  workspacePath: '/tmp/test-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _schemaPath = '.artalized/pipelines/broken-schema.yaml';
const _edgePath = '.artalized/pipelines/broken-edge.yaml';
const _mappingPath = '.artalized/pipelines/demo.mapping.json';
const _demoPath = '.artalized/pipelines/demo.yaml';
const _packConfig = 'reference:pipelines/copied-pack-pipeline.yaml';
const _copyPath = '.artalized/pipelines/copied-pack-pipeline.yaml';

// The exact seed bytes of the helper's own end-to-end test
// (pipeline/tests/test_editor_fix_helper_e2e.py), so the captured proposals
// describe the files the editor opens here.
// Every node carries a uuid so the editor does not run its legacy-format
// migration, whose auto-save would write over the files under test.
const _startNode =
    '  nodes:\n    begin:\n      uuid: 00000000-0000-4000-8000-000000000001\n'
    '      type: start\n      run_lane: main\n';
const _schemaBroken =
    'pipeline:\n  id: broken-schema\n  variables:\n    tags: null\n$_startNode';
const _mappingBroken = '{\n  "opus": "model-a",\n  "haiku": "model-b",\n}\n';
const _edgeBroken =
    'pipeline:\n  id: broken-edge\n  pack: artalized/reference\n'
    '  user_invocable: true\n  nodes:\n'
    '    begin:\n      uuid: 00000000-0000-4000-8000-000000000001\n'
    '      type: start\n      run_lane: main\n'
    '    finish:\n      uuid: 00000000-0000-4000-8000-000000000002\n'
    '      type: script\n      script: \'echo hi\'\n'
    '      input:\n        upstream_output: "\${nodes.ghost.output}"\n';
const _packYaml =
    'pipeline:\n  id: copied-pack-pipeline\n  note: belongs to pack\n$_startNode';
const _demoYaml = 'pipeline:\n  id: demo\n$_startNode';
// `variables:` is a block the editor round-trips verbatim, so the broken value
// survives the editor's own serialisation on save.
const _handEdited =
    'pipeline:\n  id: broken-schema\n  variables:\n    tags:\n      - hand-edited\n$_startNode';

const _schemaMessage = "Schema validation failed: None is not of type 'array'";

Map<String, dynamic> _fixture(String name) => loadTokenWireFixture(name);

/// The server side of one test: serves the editor's calls and the helper's
/// calls over the same WebSocket, records every frame, and keeps the
/// workspace files so a write is observable.
class _Wire {
  _Wire({
    required this.files,
    this.helperRegistered = true,
    this.reviewBefore,
    this.reviewAfter,
  })  : proposals = _fixture('fix_helper_proposals_wire.json'),
        run = _fixture('fix_helper_run_wire.json'),
        validate = _fixture('fix_helper_validate_wire.json');

  final Map<String, String> files;
  final bool helperRegistered;

  /// The review report served until a fix is approved, and after it. Null
  /// means the clean report.
  final Map<String, dynamic>? reviewBefore;
  final Map<String, dynamic>? reviewAfter;

  final Map<String, dynamic> proposals;
  final Map<String, dynamic> run;
  final Map<String, dynamic> validate;

  final List<(String, String)> writes = [];
  final List<Map<String, dynamic>> received = [];
  final List<MockWebSocketSession> _subscribers = [];
  String _errorClass = 'schema_validation';
  int _gateTurn = 0;
  bool fixApproved = false;

  List<Map<String, dynamic>> framesOf(String type) =>
      received.where((m) => m['type'] == type).toList();

  bool get anyTrigger => framesOf('trigger_pipeline').isNotEmpty;

  Map<String, dynamic> get _gateChunk => _gateTurn == 0
      ? (proposals['hitl_get_chunk'] as Map<String, dynamic>)[_errorClass]
          as Map<String, dynamic>
      : proposals['hitl_get_chunk_edited'] as Map<String, dynamic>;

  Map<String, dynamic> get _openProposal {
    final blocks = _gateChunk['content_blocks'] as List<dynamic>;
    final inBand = (blocks.single as Map<String, dynamic>)['in_band_output']
        as String;
    final wrapped = jsonDecode(inBand) as Map<String, dynamic>;
    return jsonDecode(wrapped['proposal'] as String) as Map<String, dynamic>;
  }

  Map<String, dynamic> _report(Map<String, dynamic>? report) =>
      report ?? validate['review_clean'] as Map<String, dynamic>;

  void _push(Map<String, dynamic> message) {
    for (final session in List.of(_subscribers)) {
      try {
        session.sendJson(message);
      } catch (_) {
        _subscribers.remove(session);
      }
    }
  }

  void install(MockServer server) {
    server.respondToWebSocket('/', (session) async {
      try {
        while (true) {
          final msg = await session.receiveJson();
          received.add(msg);
          _answer(session, msg);
        }
      } on StateError {
        // Socket closed: the end of one request, or test teardown.
      } finally {
        _subscribers.remove(session);
      }
    });
  }

  void _answer(MockWebSocketSession session, Map<String, dynamic> msg) {
    switch (msg['type']) {
      case 'resume':
        session.sendJson({'type': 'auth_ok'});
      case 'pipeline.read':
        final config = msg['pipeline_config'] as String;
        final yaml = files[config];
        session.sendJson(yaml == null
            ? {'type': 'error', 'message': 'Pipeline file not found: $config'}
            : {
                'type': 'pipeline.read_ok',
                'workspace': msg['workspace'],
                'pipeline_config': config,
                'yaml': yaml,
              });
      // REQ-UI-107: the copy flow probes and copies the pack pipeline's
      // bindings before it writes the copy; this pack ships none.
      case 'pipeline.bindings.copy_targets':
        session.sendJson({
          'type': 'pipeline.bindings.copy_targets',
          'pipeline_config': msg['pipeline_config'],
          'targets': <Map<String, dynamic>>[],
        });
      case 'pipeline.bindings.copy':
        session.sendJson({
          'type': 'pipeline.bindings.copy_ok',
          'pipeline_config': msg['pipeline_config'],
          'written': <String>[],
        });
      case 'pipeline.write':
        _answerWrite(session, msg);
      case 'pipeline.validate':
        final stillBroken = (msg['yaml'] as String).contains('tags: null');
        session.sendJson(stillBroken
            ? validate['pipeline_validate_error'] as Map<String, dynamic>
            : {
                ...(validate['pipeline_validate_ok'] as Map<String, dynamic>),
                'pipeline_config': msg['pipeline_config'],
              });
      case 'review_pipeline':
        session.sendJson({
          'type': 'review_pipeline',
          'workspace': msg['workspace'],
          'pipeline_config': msg['pipeline_config'],
          'report': _report(fixApproved ? reviewAfter : reviewBefore),
        });
      case 'workspace.browse':
        _answerBrowse(session, msg);
      case 'list_pipelines':
        session.sendJson({
          'type': 'pipelines_list',
          'pipelines': [
            if (helperRegistered) run['pipelines_list_entry'],
          ],
        });
      case 'trigger_pipeline':
        _errorClass =
            (msg['inputs'] as Map<String, dynamic>)['error_class'] as String;
        _gateTurn = 0;
        session.sendJson(run['pipeline_triggered'] as Map<String, dynamic>);
      case 'runs.subscribe':
        session.sendJson(run['runs_subscribed'] as Map<String, dynamic>);
        _subscribers.add(session);
        session.sendJson(run['hitl_pending'] as Map<String, dynamic>);
      case 'hitl.get':
        session.sendJson(_gateChunk);
      case 'hitl.review.decide':
        _answerDecision(session, msg);
      case 'runs.get':
        session.sendJson(run['run'] as Map<String, dynamic>);
      case 'runs.cancel':
        session.sendJson(run['runs_cancel_ok'] as Map<String, dynamic>);
        _push(run['run_state_changed_cancelled'] as Map<String, dynamic>);
    }
  }

  void _answerWrite(MockWebSocketSession session, Map<String, dynamic> msg) {
    final config = msg['pipeline_config'] as String;
    final yaml = msg['yaml'] as String;
    writes.add((config, yaml));
    if (config.startsWith('reference:')) {
      session.sendJson({
        'type': 'pipeline.write_error',
        'code': 'pack_is_first_party',
        'message': "Pipeline '$config' belongs to pack 'reference', which "
            'ships with the platform and is not editable in this project. '
            'Copy the pipeline into .artalized/pipelines/ and edit that copy '
            'instead.',
        'field': 'pipeline_config',
      });
    } else if (yaml.contains('tags: null')) {
      session.sendJson(
          validate['pipeline_write_error_schema'] as Map<String, dynamic>);
    } else {
      files[config] = yaml;
      session.sendJson({
        'type': 'pipeline.write_ok',
        'workspace': msg['workspace'],
        'pipeline_config': config,
      });
    }
  }

  void _answerBrowse(MockWebSocketSession session, Map<String, dynamic> msg) {
    final path = msg['path'] as String;
    final prefix = '$path/';
    final matches =
        files.keys.where((k) => !k.contains(':') && k.startsWith(prefix));
    session.sendJson(matches.isEmpty
        ? {
            'type': 'error',
            'message': 'path is not a directory',
            'field': 'path',
          }
        : {
            'type': 'workspace.browse',
            'path': path,
            'entries': [
              for (final key in matches)
                {'name': key.substring(prefix.length), 'kind': 'file'},
            ],
          });
  }

  void _answerDecision(
      MockWebSocketSession session, Map<String, dynamic> msg) {
    if (msg['decision'] == 'approved') {
      // The apply step: the pipeline writes the proposal it just showed.
      final proposal = _openProposal;
      files[proposal['file'] as String] =
          proposal['proposed_content'] as String;
      fixApproved = true;
      session.sendJson(run['hitl_review_decide_ok'] as Map<String, dynamic>);
      _push(run['run_state_changed_completed'] as Map<String, dynamic>);
    } else {
      _gateTurn = 1;
      session.sendJson(
          run['hitl_review_decide_ok_rejected'] as Map<String, dynamic>);
      _push({
        ...(run['hitl_pending'] as Map<String, dynamic>),
        'turn_index': 1,
      });
    }
  }
}

Future<void> _pumpEditor(
  WidgetTester tester,
  _Wire wire, {
  required String openConfig,
}) async {
  final server = await MockServer.start();
  server.respondTo('/health', (_) => const MockResponse(body: '{"status":"ok"}'));
  wire.install(server);
  addTearDown(server.stop);

  final pipeline = Pipeline(
    id: 'pipe-1',
    pipelineConfig: openConfig,
    status: 'registered',
  );
  await tester.pumpWidget(
    ArtalizedApp(
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: [_testProject]),
      pipelineApiService: FakePipelineApiService(initialPipelines: [pipeline]),
      pipelineOverviewApiServiceFactory: () =>
          FakePipelineOverviewApiService(initialPipelines: [pipeline]),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      // REQ-UI-104: deliberately no `editorService` / `fixHelperApiService`
      // override -- both run on their real WebSocket implementations.
    ),
  );
  await tester.pumpAndSettle();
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
    () => find.byKey(PipelineEditorScreen.canvasViewKey).evaluate().isNotEmpty ||
        find.byKey(PipelineEditorScreen.yamlViewKey).evaluate().isNotEmpty,
    description: 'editor loaded',
    timeout: const Duration(seconds: 10),
  );
  // The helper lookup is one more round trip behind the editor load.
  await pumpUntil(
    tester,
    () => wire.framesOf('list_pipelines').isNotEmpty,
    description: 'helper lookup',
  );
  await tester.pumpAndSettle();
}

Future<void> _saveExpectingError(WidgetTester tester, _Wire wire) async {
  final before = wire.writes.length;
  await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
  await pumpUntil(
    tester,
    () => wire.writes.length > before,
    description: 'refused pipeline.write',
  );
  await tester.pumpAndSettle();
}

// The banner renders one frame after the refused write is recorded.
Future<void> _saveExpectingSchemaError(WidgetTester tester, _Wire wire) async {
  await _saveExpectingError(tester, wire);
  await pumpUntil(
    tester,
    () => find
        .byKey(PipelineEditorScreen.saveErrorBannerKey)
        .evaluate()
        .isNotEmpty,
    description: 'save error banner',
  );
  await tester.pumpAndSettle();
}

Future<void> _tapAndWaitFor(
  WidgetTester tester,
  Key tapKey,
  Finder until, {
  String? description,
}) async {
  await tester.tap(find.byKey(tapKey));
  await pumpUntil(
    tester,
    () => until.evaluate().isNotEmpty,
    description: description ?? 'result of tapping $tapKey',
    timeout: const Duration(seconds: 10),
  );
  await tester.pump(const Duration(milliseconds: 100));
}

Finder _inDiff(String text) => find.descendant(
      of: find.byKey(FixHelperPanel.diffKey),
      matching: find.textContaining(text),
    );

// The panel keys the Text itself, so match on the keyed widget's own data.
Finder _keyedText(Key key, String text) => find.byWidgetPredicate((widget) {
      if (widget.key != key) return false;
      final data = widget is Text
          ? widget.data
          : widget is SelectableText
              ? widget.data
              : null;
      return data != null && data.contains(text);
    });

Future<void> _waitForOutcome(WidgetTester tester, String text) async {
  await pumpUntil(
    tester,
    () => _keyedText(FixHelperPanel.outcomeKey, text).evaluate().isNotEmpty,
    description: 'outcome "$text"',
    timeout: const Duration(seconds: 10),
  );
}

Map<String, dynamic> _inputsOfTrigger(_Wire wire) =>
    wire.framesOf('trigger_pipeline').single['inputs'] as Map<String, dynamic>;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-UI-104: schema validation failure', () {
    testWidgets(
      'AC-001/002/004: the banner opens the helper, nothing is written '
      'before approval, and approving re-runs pipeline.validate',
      (tester) async {
        final wire = _Wire(files: {_schemaPath: _schemaBroken});
        await _pumpEditor(tester, wire, openConfig: _schemaPath);

        // AC-005: loading the editor started nothing.
        expect(wire.anyTrigger, isFalse);

        await _saveExpectingSchemaError(tester, wire);
        expect(find.byKey(PipelineEditorScreen.saveErrorBannerKey),
            findsOneWidget);
        expect(wire.anyTrigger, isFalse,
            reason: 'a refused save never hands the error to the helper');
        final writesBeforeOpen = wire.writes.length;

        await _tapAndWaitFor(
          tester,
          PipelineEditorScreen.askHelperSchemaKey,
          find.byKey(FixHelperPanel.diffKey),
          description: 'proposal diff',
        );

        expect(_keyedText(FixHelperPanel.errorKey, _schemaMessage),
            findsOneWidget);
        expect(find.text('File: $_schemaPath'), findsOneWidget);
        expect(find.text('Field: pipeline.tags'), findsOneWidget);
        expect(_inDiff('tags: null'), findsOneWidget);
        expect(_inDiff('tags: []'), findsOneWidget);
        expect(_inputsOfTrigger(wire), {
          'error_class': 'schema_validation',
          'error_message': _schemaMessage,
          'target_path': _schemaPath,
          'document': _schemaBroken,
          'field_hint': '',
        });
        expect(wire.writes.length, writesBeforeOpen,
            reason: 'opening the helper must not write');
        expect(wire.files[_schemaPath], _schemaBroken);

        await tester.tap(find.byKey(FixHelperPanel.approveKey));
        await _waitForOutcome(tester, 'Resolved');

        final decisions = wire.framesOf('hitl.review.decide');
        expect(decisions.single['decision'], 'approved');
        expect(wire.framesOf('pipeline.validate'), isNotEmpty,
            reason: 'the check that raised the error is re-run');
        expect(wire.files[_schemaPath], contains('tags: []'));
      },
    );
  });

  group('REQ-UI-104: malformed mapping.json', () {
    testWidgets(
      'AC-001/004: the finding tile opens the helper on the mapping file and '
      'a clean re-review reads resolved',
      (tester) async {
        final wire = _Wire(
          files: {_demoPath: _demoYaml, _mappingPath: _mappingBroken},
          reviewBefore: _fixture('fix_helper_validate_wire.json')
              ['review_mapping_before'] as Map<String, dynamic>,
        );
        await _pumpEditor(tester, wire, openConfig: _demoPath);
        await pumpUntil(
          tester,
          () => find
              .byKey(ReviewFindingsPanel.askHelperKey(0))
              .evaluate()
              .isNotEmpty,
          description: 'mapping finding tile',
        );
        expect(wire.anyTrigger, isFalse);

        await _tapAndWaitFor(
          tester,
          ReviewFindingsPanel.askHelperKey(0),
          find.byKey(FixHelperPanel.diffKey),
          description: 'proposal diff',
        );

        final inputs = _inputsOfTrigger(wire);
        expect(inputs['error_class'], 'malformed_mapping_json');
        expect(inputs['target_path'], _mappingPath);
        expect(inputs['document'], '');
        expect(find.text('File: $_mappingPath'), findsOneWidget);
        expect(_inDiff('"haiku": "model-b"'), findsWidgets);
        expect(wire.files[_mappingPath], _mappingBroken);

        await tester.tap(find.byKey(FixHelperPanel.approveKey));
        await _waitForOutcome(tester, 'Resolved');

        expect(wire.files[_mappingPath], isNot(contains(',\n}')));
        expect(
          wire.framesOf('review_pipeline').length,
          greaterThanOrEqualTo(2),
          reason: 'the review is re-run after the apply',
        );
      },
    );
  });

  group('REQ-UI-104: invalid edge target', () {
    for (final cleared in [true, false]) {
      testWidgets(
        cleared
            ? 'AC-001/004: a fix that clears the finding reads resolved'
            : 'AC-004 negative: a fix that leaves the finding is reported as '
                'still reported, never resolved',
        (tester) async {
          final wire = _Wire(
            files: {_edgePath: _edgeBroken},
            reviewBefore:
                _fixture('fix_helper_validate_wire.json')['review_edge_before']
                    as Map<String, dynamic>,
            reviewAfter: cleared
                ? _fixture('fix_helper_validate_wire.json')['review_edge_after']
                    as Map<String, dynamic>
                : _fixture('fix_helper_validate_wire.json')['review_edge_before']
                    as Map<String, dynamic>,
          );
          await _pumpEditor(tester, wire, openConfig: _edgePath);
          await pumpUntil(
            tester,
            () => find
                .byKey(ReviewFindingsPanel.askHelperKey(0))
                .evaluate()
                .isNotEmpty,
            description: 'edge finding tile',
          );

          await _tapAndWaitFor(
            tester,
            ReviewFindingsPanel.askHelperKey(0),
            find.byKey(FixHelperPanel.diffKey),
            description: 'proposal diff',
          );
          final inputs = _inputsOfTrigger(wire);
          expect(inputs['error_class'], 'invalid_edge_target');
          expect(inputs['target_path'], _edgePath);
          expect(inputs['error_message'], contains('references unknown node'));
          expect(_inDiff('nodes.ghost.output'), findsOneWidget);
          expect(_inDiff('nodes.begin.output'), findsOneWidget);

          await tester.tap(find.byKey(FixHelperPanel.approveKey));
          await _waitForOutcome(
            tester,
            cleared ? 'Resolved' : 'still reported',
          );

          expect(
            _keyedText(FixHelperPanel.outcomeKey, 'Resolved'),
            cleared ? findsOneWidget : findsNothing,
          );
          expect(wire.files[_edgePath], contains('nodes.begin.output'));
        },
      );
    }
  });

  group('REQ-UI-104: read-only pack guard', () {
    testWidgets(
      'AC-003: the copy step runs first, the helper targets the copy and the '
      'pack address is never a write target',
      (tester) async {
        final wire = _Wire(files: {_packConfig: _packYaml});
        await _pumpEditor(tester, wire, openConfig: _packConfig);

        await _saveExpectingError(tester, wire);
        expect(find.byKey(PipelineEditorScreen.firstPartyCopyBannerKey),
            findsOneWidget);
        final writesBeforeHelper = wire.writes.length;

        await _tapAndWaitFor(
          tester,
          PipelineEditorScreen.askHelperReadOnlyKey,
          find.byKey(FixHelperPanel.panelKey),
          description: 'helper panel',
        );
        await pumpUntil(
          tester,
          () => find.byKey(FixHelperPanel.diffKey).evaluate().isNotEmpty ||
              find.byKey(FixHelperPanel.outcomeKey).evaluate().isNotEmpty,
          description: 'proposal',
          timeout: const Duration(seconds: 10),
        );

        final afterHelperTap = wire.writes.skip(writesBeforeHelper).toList();
        expect(afterHelperTap, hasLength(1), reason: 'exactly the copy');
        expect(afterHelperTap.single.$1, _copyPath);
        expect(afterHelperTap.single.$2, _packYaml,
            reason: 'the copy carries the pack baseline bytes');
        expect(_inputsOfTrigger(wire)['target_path'], _copyPath);
        expect(_inputsOfTrigger(wire)['error_class'], 'read_only_pack');
        expect(find.text('File: $_copyPath'), findsOneWidget);

        await tester.tap(find.byKey(FixHelperPanel.approveKey));
        await _waitForOutcome(tester, 'Resolved');

        expect(
          wire.writes.skip(writesBeforeHelper).where(
              (w) => w.$1.startsWith('reference:')),
          isEmpty,
          reason: 'the pack address is never a write target',
        );
        final frames = jsonEncode(wire.received
            .skip(wire.received.indexWhere((m) => m['type'] == 'trigger_pipeline'))
            .toList());
        expect(frames, isNot(contains('"target_path":"reference:')));
      },
    );
  });

  group('REQ-UI-104: edit, reject and abandon', () {
    testWidgets(
      'AC-002: Edit sends the edited content through the gate, then approve '
      'applies it',
      (tester) async {
        final wire = _Wire(files: {_schemaPath: _schemaBroken});
        await _pumpEditor(tester, wire, openConfig: _schemaPath);
        await _saveExpectingSchemaError(tester, wire);
        await _tapAndWaitFor(
          tester,
          PipelineEditorScreen.askHelperSchemaKey,
          find.byKey(FixHelperPanel.diffKey),
        );

        await tester.tap(find.byKey(FixHelperPanel.editKey));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byKey(FixHelperPanel.editFieldKey), _handEdited);
        await tester.pump();
        await tester.tap(find.byKey(FixHelperPanel.submitEditKey));
        await pumpUntil(
          tester,
          () => _inDiff('hand-edited').evaluate().isNotEmpty,
          description: 'edited proposal',
          timeout: const Duration(seconds: 10),
        );

        final rejection = wire.framesOf('hitl.review.decide').single;
        expect(rejection['decision'], 'rejected');
        expect(jsonDecode(rejection['feedback'] as String),
            {'edited_content': _handEdited});
        expect(wire.files[_schemaPath], _schemaBroken,
            reason: 'the edit loop writes nothing');

        await tester.tap(find.byKey(FixHelperPanel.approveKey));
        await _waitForOutcome(tester, 'Resolved');
        expect(wire.files[_schemaPath], _handEdited);
      },
    );

    testWidgets(
      'AC-002: Reject cancels the run and leaves the workspace '
      'byte-identical',
      (tester) async {
        final wire = _Wire(files: {_schemaPath: _schemaBroken});
        await _pumpEditor(tester, wire, openConfig: _schemaPath);
        await _saveExpectingSchemaError(tester, wire);
        final snapshot = Map<String, String>.of(wire.files);
        final writesBefore = wire.writes.length;
        await _tapAndWaitFor(
          tester,
          PipelineEditorScreen.askHelperSchemaKey,
          find.byKey(FixHelperPanel.diffKey),
        );

        await tester.tap(find.byKey(FixHelperPanel.rejectKey));
        await pumpUntil(
          tester,
          () => wire.framesOf('runs.cancel').isNotEmpty,
          description: 'runs.cancel',
        );
        await tester.pumpAndSettle();

        expect(wire.framesOf('runs.cancel'), hasLength(1));
        expect(wire.framesOf('hitl.review.decide'), isEmpty);
        expect(wire.writes.length, writesBefore);
        expect(wire.files, snapshot);
        expect(find.byKey(FixHelperPanel.panelKey), findsNothing);
      },
    );

    testWidgets(
      'AC-002: closing the panel mid-proposal also cancels the run',
      (tester) async {
        final wire = _Wire(files: {_schemaPath: _schemaBroken});
        await _pumpEditor(tester, wire, openConfig: _schemaPath);
        await _saveExpectingSchemaError(tester, wire);
        final snapshot = Map<String, String>.of(wire.files);
        await _tapAndWaitFor(
          tester,
          PipelineEditorScreen.askHelperSchemaKey,
          find.byKey(FixHelperPanel.diffKey),
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await pumpUntil(
          tester,
          () => wire.framesOf('runs.cancel').isNotEmpty,
          description: 'runs.cancel after abandon',
        );
        await tester.pumpAndSettle();

        expect(wire.framesOf('hitl.review.decide'), isEmpty);
        expect(wire.files, snapshot);
      },
    );
  });

  group('REQ-UI-104: optional and never unprompted', () {
    final unavailable = <String, ({bool enabled, bool registered})>{
      'the setting is off': (enabled: false, registered: true),
      'the pipeline is not registered': (enabled: true, registered: false),
    };

    for (final entry in unavailable.entries) {
      testWidgets(
        'AC-005: when ${entry.key}, no affordance renders and save, copy and '
        'review still work',
        (tester) async {
          SharedPreferences.setMockInitialValues(<String, Object>{
            'editor/fix_helper_enabled': entry.value.enabled,
          });
          final wire = _Wire(
            files: {_schemaPath: _schemaBroken, _mappingPath: _mappingBroken},
            helperRegistered: entry.value.registered,
            reviewBefore: _fixture('fix_helper_validate_wire.json')
                ['review_mapping_before'] as Map<String, dynamic>,
          );
          await _pumpEditor(tester, wire, openConfig: _schemaPath);
          // The mapping finding is reviewed on open and rendered...
          await pumpUntil(
            tester,
            () => find
                .textContaining('Malformed $_mappingPath')
                .evaluate()
                .isNotEmpty,
            description: 'review finding',
          );
          // ...and the refused save raises the schema banner.
          await _saveExpectingSchemaError(tester, wire);

          expect(find.byKey(PipelineEditorScreen.saveErrorBannerKey),
              findsOneWidget);
          expect(find.byKey(PipelineEditorScreen.askHelperSchemaKey),
              findsNothing);
          expect(find.byKey(ReviewFindingsPanel.askHelperKey(0)), findsNothing);
          expect(wire.anyTrigger, isFalse);
        },
      );

      testWidgets(
        'AC-005: when ${entry.key}, the read-only guard still offers the '
        'plain copy and nothing else',
        (tester) async {
          SharedPreferences.setMockInitialValues(<String, Object>{
            'editor/fix_helper_enabled': entry.value.enabled,
          });
          final wire = _Wire(
            files: {_packConfig: _packYaml},
            helperRegistered: entry.value.registered,
          );
          await _pumpEditor(tester, wire, openConfig: _packConfig);
          await _saveExpectingError(tester, wire);

          expect(find.byKey(PipelineEditorScreen.firstPartyCopyBannerKey),
              findsOneWidget);
          expect(find.byKey(PipelineEditorScreen.askHelperReadOnlyKey),
              findsNothing);

          await tester
              .tap(find.byKey(PipelineEditorScreen.copyIntoWorkspaceButtonKey));
          await pumpUntil(
            tester,
            () => wire.writes.any((w) => w.$1 == _copyPath),
            description: 'plain copy write',
          );
          // The copy chains a fire-and-forget review; let it land before the
          // test tears the socket down.
          await pumpUntil(
            tester,
            () => wire.framesOf('review_pipeline').length >= 2,
            description: 'review after the copy',
          );
          await tester.pumpAndSettle();

          expect(wire.anyTrigger, isFalse);
        },
      );
    }
  });
}
