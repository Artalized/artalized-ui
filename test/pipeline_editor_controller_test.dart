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
import 'dart:io';

import 'package:artalized_ui/src/editor/pipeline_editor_api_service.dart';
import 'package:artalized_ui/src/editor/pipeline_editor_controller.dart';
import 'package:artalized_ui/src/models/dag_snapshot.dart';
import 'package:artalized_ui/src/models/editor_pipeline.dart';
import 'package:artalized_ui/src/models/review_report.dart';
import 'package:artalized_ui/src/models/stub_run_report.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';
import 'support/platform_corpus.dart';

// New canonical format with uuid and name fields — no migration triggered.
const _sampleYaml = '''
pipeline:
  id: test-pipeline
  next_node_index: 2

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
      contract: build
      input: start.output
''';

// Legacy format without uuid fields — triggers migration on initialize.
const _legacyYaml = '''
pipeline:
  id: test-pipeline

  nodes:
    start:
      type: start
      run_lane: main
    build:
      type: agent
      contract: build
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
  int writeCount = 0;
  int reviewCount = 0;
  ReviewReport? nextReviewReport;
  // bug-004: when set, reviewPipeline blocks until the completer resolves so
  // tests can hold a review in flight while issuing concurrent requests.
  Completer<void>? reviewGate;

  // REQ-PIPELINE-071 AC-011/AC-012: best-effort stub-run warnings the
  // implicit open/save triggers carry back, and the on-demand report/error
  // the toolbar action's `stubRunPipeline` call returns. Tests set these to
  // exercise the controller's handling of each surface independently.
  String? nextReadStubRunWarning;
  String? nextWriteStubRunWarning;
  StubRunReport? nextStubRunReport;
  Object? nextStubRunError;
  int stubRunCount = 0;

  // REQ-UI-079: when the write target equals [failWriteForConfig], throw a
  // [PipelineEditorApiException] carrying [failWriteCode] instead of storing
  // the yaml — the fake's way of simulating the server's `pack_is_first_party`
  // (or any other) write refusal.
  String? failWriteForConfig;

  // REQ-BUG-022: resolved prefab kinds the next read carries.
  Map<String, String> nextReadPrefabTypes = const {};
  String? failWriteCode;

  // REQ-UI-079: every write attempt, successful or refused, as
  // (pipelineConfig, yaml) — so a test can assert both the target path and
  // the exact bytes of an attempt that never landed in [stored].
  final List<(String, String)> writes = [];

  // REQ-UI-079: configurable `workspace.browse` fixture for the
  // copy-into-workspace probe. [browseThrows] simulates the server's "path is
  // not a directory" miss (a workspace with no `.artalized/pipelines` yet)
  // without having to model a real exception type.
  List<WorkspaceEntry> browseEntries = const [];
  bool browseThrows = false;
  final List<(String, String)> browseCalls = [];

  @override
  Future<PipelineReadResult> readPipeline(
          String workspace, String pipelineConfig) async =>
      PipelineReadResult(
        yaml: stored,
        stubRunWarning: nextReadStubRunWarning,
        prefabTypes: nextReadPrefabTypes,
      );

  @override
  Future<String?> writePipeline(
      String workspace, String pipelineConfig, String yaml) async {
    writes.add((pipelineConfig, yaml));
    if (pipelineConfig == failWriteForConfig) {
      throw PipelineEditorApiException(
        "Pipeline '$pipelineConfig' belongs to pack 'reference', which ships "
        'with the platform and is not editable in this project. Copy the '
        'pipeline into .artalized/pipelines/ and edit that copy instead.',
        code: failWriteCode,
      );
    }
    stored = yaml;
    writeCount++;
    return nextWriteStubRunWarning;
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
      String workspace, String pipelineConfig) async {
    reviewCount++;
    // Capture at request time: a review held in flight returns the report
    // that was current when it STARTED, mirroring the real reviewer reading
    // the file as it was at invocation.
    final result = nextReviewReport;
    final gate = reviewGate;
    if (gate != null) await gate.future;
    return result;
  }

  @override
  Future<WorkspaceBrowseResult> browseWorkspace(
      String projectId, String path) async {
    browseCalls.add((projectId, path));
    if (browseThrows) {
      throw PipelineEditorApiException('path is not a directory');
    }
    return WorkspaceBrowseResult(path: path, entries: browseEntries);
  }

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

void main() {
  late _FakeEditorApiService fakeService;
  late PipelineEditorController controller;

  setUp(() {
    fakeService = _FakeEditorApiService();
    controller = PipelineEditorController(
      service: fakeService,
      workspace: '/tmp/test',
      pipelineConfig: '.artalized/pipelines/dev.yaml',
    );
  });

  tearDown(() => controller.dispose());

  group('PipelineEditorController', () {
    test('initialize loads YAML and parses into nodes', () async {
      await controller.initialize();

      expect(controller.loading, isFalse);
      expect(controller.error, isNull);
      expect(controller.parseError, isNull);
      expect(controller.nodes.length, 2);
      expect(controller.nodes.map((n) => n.id), containsAll(['start', 'build']));
    });

    test('addNode adds a node and marks dirty', () async {
      await controller.initialize();

      controller.addNode(const EditorNode(id: 'deploy', type: DagNodeKind.agent));

      expect(controller.nodes.length, 3);
      expect(controller.nodes.any((n) => n.id == 'deploy'), isTrue);
      expect(controller.dirty, isTrue);
    });

    test('addNode assigns default name based on type and nextNodeIndex', () async {
      // _sampleYaml has next_node_index: 2, so the third node gets index 3.
      await controller.initialize();

      controller.addNode(const EditorNode(id: 'deploy', type: DagNodeKind.agent));

      final node = controller.nodes.firstWhere((n) => n.id == 'deploy');
      expect(node.name, 'Agent #3');
      expect(node.displayName, 'Agent #3');
    });

    test('removeNode removes node and related edges', () async {
      await controller.initialize();

      controller.removeNode('build');

      expect(controller.nodes.length, 1);
      expect(controller.nodes.first.id, 'start');
      expect(controller.edges.where((e) => e.source == 'start' && e.target == 'build'), isEmpty);
    });

    test('toYaml serialises graph back to YAML string', () async {
      await controller.initialize();

      final yaml = controller.toYaml();

      expect(yaml, contains('start'));
      expect(yaml, contains('build'));
      expect(controller.dirty, isFalse,
          reason: 'REQ-BUG-009: serialising an unedited graph is a read, not an edit');
    });

    test('fromYaml parses valid YAML into graph', () async {
      await controller.initialize();

      final error = controller.fromYaml(_sampleYaml);

      expect(error, isNull);
      expect(controller.parseError, isNull);
      expect(controller.nodes.length, 2);
    });

    test('fromYaml returns error for invalid YAML', () async {
      await controller.initialize();

      final error = controller.fromYaml('not: [valid yaml');

      expect(error, isNotNull);
      expect(controller.parseError, isNotNull);
    });

    test('save writes to service and clears dirty', () async {
      await controller.initialize();

      controller.addNode(const EditorNode(id: 'deploy', type: DagNodeKind.agent));
      expect(controller.dirty, isTrue);

      await controller.save();

      expect(controller.dirty, isFalse);
      expect(fakeService.writeCount, 1);
    });

    group('REQ-BUG-009: dirty means content differs', () {
      test('Canvas -> YAML -> Canvas toggle with no edits leaves dirty false', () async {
        await controller.initialize();

        final yaml = controller.toYaml();
        final error = controller.fromYaml(yaml);

        expect(error, isNull);
        expect(controller.dirty, isFalse,
            reason: 'REQ-BUG-009: toggling views without editing must not dirty the editor');
      });

      test(
          'Canvas -> YAML -> Canvas toggle on a migrated legacy document leaves dirty false',
          () async {
        fakeService.stored = _legacyYaml;
        await controller.initialize();

        final yaml = controller.toYaml();
        final error = controller.fromYaml(yaml);

        expect(error, isNull);
        expect(controller.dirty, isFalse,
            reason: 'REQ-BUG-009: the migrated document is the one the bug was reported on');
      });

      test('updateYamlText marks dirty on an edit and clean on retyping back', () async {
        await controller.initialize();
        final displayed = controller.yamlText;

        controller.updateYamlText('$displayed\n# edited');
        expect(controller.dirty, isTrue);

        controller.updateYamlText(displayed);
        expect(controller.dirty, isFalse,
            reason: 'REQ-BUG-009: retyping back to the displayed text must go clean');
      });

      test('undo after a real edit leaves dirty false, redo makes it dirty again', () async {
        await controller.initialize();
        expect(controller.dirty, isFalse);

        controller.addNode(const EditorNode(id: 'deploy', type: DagNodeKind.agent));
        expect(controller.dirty, isTrue);

        controller.undo();
        expect(controller.dirty, isFalse,
            reason: 'REQ-BUG-009: undoing back to the loaded state must go clean');

        controller.redo();
        expect(controller.dirty, isTrue);
      });

      test("updateNodeProperties with the node's current value leaves dirty false", () async {
        await controller.initialize();
        final startNode = controller.nodes.firstWhere((n) => n.id == 'start');

        controller.updateNodeProperties('start', startNode);

        expect(controller.dirty, isFalse,
            reason: 'REQ-BUG-009 AC-004: an idempotent setter must not mark the editor dirty');
      });

      test('updateNodeName to the name already displayed leaves dirty false', () async {
        await controller.initialize();

        controller.updateNodeName('build', 'Agent #2');

        expect(controller.dirty, isFalse,
            reason: 'REQ-BUG-009: renaming to the value already displayed (REQ-UI-077) '
                'must not dirty the editor');
      });

      test('legacy document auto-saves the migration and leaves dirty false', () async {
        fakeService.stored = _legacyYaml;

        await controller.initialize();

        expect(controller.dirty, isFalse);
        expect(fakeService.writeCount, 1,
            reason: 'REQ-BUG-009 AC-004: the migration auto-save keeps its current behaviour');
      });
    });

    test('round-trip: add node, toYaml, fromYaml preserves graph', () async {
      await controller.initialize();

      controller.addNode(const EditorNode(id: 'deploy', type: DagNodeKind.agent));
      final yaml = controller.toYaml();
      final error = controller.fromYaml(yaml);

      expect(error, isNull);
      expect(controller.nodes.length, 3);
      expect(controller.nodes.map((n) => n.id), containsAll(['start', 'build', 'deploy']));
    });

    test('updateNodeProperties replaces node properties', () async {
      await controller.initialize();

      final startNode = controller.nodes.firstWhere((n) => n.id == 'start');
      controller.updateNodeProperties(
        'start',
        startNode.copyWith(runLane: () => 'develop'),
      );

      final updated = controller.nodes.firstWhere((n) => n.id == 'start');
      expect(updated.runLane, 'develop');
    });

    // TC-003: updateNodeName updates label without altering edges.
    test('TC-003: updateNodeName sets displayName without changing node id', () async {
      await controller.initialize();

      controller.updateNodeName('start', 'Trigger Node');

      final node = controller.nodes.firstWhere((n) => n.id == 'start');
      expect(node.name, 'Trigger Node');
      expect(node.displayName, 'Trigger Node');
      expect(node.id, 'start');
    });

    test('TC-003: updateNodeName leaves edge references intact', () async {
      await controller.initialize();

      controller.updateNodeName('start', 'My Start');

      // Edge from start → build must still use uuid 'start', not the display name.
      final edge = controller.edges.firstWhere((e) => e.target == 'build');
      expect(edge.source, 'start');
    });

    test('TC-003: updateNodeName with id-equal text keeps name (valid custom name)', () async {
      // Setting a name equal to the node id is no longer treated as "no custom name".
      await controller.initialize();

      controller.updateNodeName('start', 'Custom Name');
      controller.updateNodeName('start', 'start');

      final node = controller.nodes.firstWhere((n) => n.id == 'start');
      expect(node.name, 'start');
      expect(node.displayName, 'start');
    });

    test('TC-003: updateNodeName with empty string clears name', () async {
      await controller.initialize();

      controller.updateNodeName('start', 'Custom');
      controller.updateNodeName('start', '');

      final node = controller.nodes.firstWhere((n) => n.id == 'start');
      expect(node.name, isNull);
    });

    test('migration: legacy YAML triggers auto-save on initialize', () async {
      fakeService.stored = _legacyYaml;

      await controller.initialize();

      // Auto-save must have been called exactly once for the migration.
      expect(fakeService.writeCount, 1,
          reason: 'initialize should auto-save when migration is detected');
      // Migration injects uuid sidecars (UUID v4) and default names without
      // changing the YAML dict keys (REQ-PIPELINE-029 / FB-008: dict keys
      // must remain author-chosen short IDs, not uuids).
      expect(fakeService.stored, contains('uuid:'));
      expect(fakeService.stored, isNot(contains('uuid: start')));
      expect(fakeService.stored, isNot(contains('uuid: build')));
      // REQ-UI-025: an unnamed legacy node inherits its human-readable YAML
      // map key as the name, not the synthetic "Type #N" default.
      expect(fakeService.stored, contains('name: start'));
      expect(fakeService.stored, contains('name: build'));
      // FB-008: input refs round-trip in their short-ID form (`start.output`,
      // not `<uuid>.output`). The parser canonicalises to uuid in memory for
      // edge resolution; the serializer converts back so the saved YAML
      // matches REQ-PIPELINE-029 short-ID grammar in every reference site.
      // Migration also lifts legacy string-form `input:` into the
      // REQ-PIPELINE-028 map form (FB-003) — the engine rejects bare strings,
      // and the migrated node has no original `inputMapParam` so the
      // serializer wraps it under the canonical `upstream_output` key.
      expect(fakeService.stored,
          contains('upstream_output: \${nodes.start.output}'));
      final uuidPattern = RegExp(
          r'\$\{nodes\.[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\.output\}');
      expect(fakeService.stored, isNot(matches(uuidPattern)),
          reason: 'input ref must not retain the canonical uuid form on save');
    });

    test('migration: node ids are UUID v4 after migration', () async {
      fakeService.stored = _legacyYaml;

      await controller.initialize();

      final uuidV4 = RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
      for (final node in controller.nodes) {
        expect(node.id, matches(uuidV4),
            reason: 'Migrated node id should be UUID v4, not the YAML map key');
      }
    });

    test('save rejects duplicate node names', () async {
      await controller.initialize();

      // Give both nodes the same name.
      controller.updateNodeName('start', 'Shared Name');
      controller.updateNodeName('build', 'Shared Name');

      await controller.save();

      expect(controller.error, 'Duplicate name values within pipeline are not allowed');
      expect(fakeService.writeCount, 0,
          reason: 'Nothing should be written when validation fails');
    });

    // REQ-PIPELINE-015 AC-006: pipeline-level auto_start toggle.
    test('setAutoStart(true) updates state and marks dirty', () async {
      await controller.initialize();
      expect(controller.state!.autoStart, isFalse);
      expect(controller.dirty, isFalse);

      controller.setAutoStart(true);

      expect(controller.state!.autoStart, isTrue);
      expect(controller.dirty, isTrue,
          reason: 'toggling auto_start should require a save');
    });

    test('setAutoStart writes auto_start: true to YAML on save', () async {
      await controller.initialize();
      controller.setAutoStart(true);

      await controller.save();

      expect(controller.dirty, isFalse);
      expect(fakeService.stored, contains('auto_start: true'));
    });

    test('setAutoStart(false) round-trips: field is omitted (default)', () async {
      await controller.initialize();
      controller.setAutoStart(true);
      await controller.save();
      expect(fakeService.stored, contains('auto_start: true'));

      controller.setAutoStart(false);
      await controller.save();

      expect(fakeService.stored, isNot(contains('auto_start')),
          reason: 'omit-if-default keeps the manual-start YAML clean');
    });

    test('setAutoStart no-ops when value matches current state', () async {
      await controller.initialize();
      // Sample YAML has no auto_start field, so initial state is false.
      expect(controller.dirty, isFalse);

      controller.setAutoStart(false);

      expect(controller.dirty, isFalse,
          reason: 'idempotent setter must not mark the editor dirty');
    });

    // FB-011: renaming an output name on a script node should cascade
    // through every downstream node's `input` reference and recompute the
    // affected edges' `outputChannel`. Without the cascade the canvas
    // continues to show the old channel name, downstream inputs dangle,
    // and the AC-004 save-block rejects the save.
    test('FB-011: renaming an output name cascades to downstream inputs',
        () async {
      fakeService.stored = '''
pipeline:
  id: cascade-test

  nodes:
    src:
      uuid: src
      type: script
      script: x.sh
      outputs:
        mode: return_code
        map:
          "0": validated
        default: validation_failed
    sink:
      uuid: sink
      type: agent
      contract: noop
      input: src.validated
    fail_sink:
      uuid: fail_sink
      type: agent
      contract: noop
      input: src.validation_failed
''';
      await controller.initialize();
      final src = controller.nodes.firstWhere((n) => n.id == 'src');
      final renamedOutputs = ScriptOutputs(
        mode: src.outputs!.mode,
        map: const {'0': 'success'},
        defaultName: src.outputs!.defaultName,
      );
      controller.updateNodeProperties(
        'src',
        src.copyWith(outputs: () => renamedOutputs),
      );

      // Downstream sink's input now references the new channel name.
      final sink = controller.nodes.firstWhere((n) => n.id == 'sink');
      expect(sink.input, 'src.success',
          reason: 'rename validated → success must cascade');
      // The default-channel sink is untouched (its channel was not renamed).
      final failSink =
          controller.nodes.firstWhere((n) => n.id == 'fail_sink');
      expect(failSink.input, 'src.validation_failed');
      // Edge for sink now carries the new channel label so the canvas
      // redraws in place.
      final sinkEdge =
          controller.edges.firstWhere((e) => e.target == 'sink');
      expect(sinkEdge.outputChannel, 'success');
      expect(sinkEdge.isDefault, isFalse);
    });

    test('FB-011: renaming the default output cascades through downstream inputs',
        () async {
      fakeService.stored = '''
pipeline:
  id: cascade-default-test

  nodes:
    src:
      uuid: src
      type: script
      script: x.sh
      outputs:
        mode: return_code
        map:
          "0": validated
        default: validation_failed
    fail_sink:
      uuid: fail_sink
      type: agent
      contract: noop
      input: src.validation_failed
''';
      await controller.initialize();
      final src = controller.nodes.firstWhere((n) => n.id == 'src');
      final renamedOutputs = ScriptOutputs(
        mode: src.outputs!.mode,
        map: src.outputs!.map,
        defaultName: 'failed_run',
      );
      controller.updateNodeProperties(
        'src',
        src.copyWith(outputs: () => renamedOutputs),
      );

      final sink =
          controller.nodes.firstWhere((n) => n.id == 'fail_sink');
      expect(sink.input, 'src.failed_run');
      final edge = controller.edges.firstWhere((e) => e.target == 'fail_sink');
      expect(edge.outputChannel, 'failed_run');
      expect(edge.isDefault, isTrue,
          reason: 'edge for the (renamed) default channel must stay dashed');
    });

    test(
        'FB-012: cascade survives an empty-string intermediate emit '
        '(user clears the output name field mid-edit then retypes)',
        () async {
      fakeService.stored = '''
pipeline:
  id: empty-intermediate

  nodes:
    src:
      uuid: src
      type: script
      script: x.sh
      outputs:
        mode: return_code
        map:
          "0": validated
        default: validation_failed
    sink:
      uuid: sink
      type: agent
      contract: noop
      input: src.validated
''';
      await controller.initialize();
      final src = controller.nodes.firstWhere((n) => n.id == 'src');

      // Step 1: user clears the output name field. The OutputsSection
      // drops the empty row from `_composeOutputs`, so updated.outputs.map
      // is empty even though the user intends to keep the row.
      final clearedOutputs = ScriptOutputs(
        mode: src.outputs!.mode,
        map: const {},
        defaultName: src.outputs!.defaultName,
      );
      controller.updateNodeProperties(
        'src',
        src.copyWith(outputs: () => clearedOutputs),
      );
      // Downstream is untouched while the rename baseline waits for the
      // user to type a non-empty value.
      expect(
        controller.nodes.firstWhere((n) => n.id == 'sink').input,
        'src.validated',
        reason: 'empty intermediate must not break the cascade chain',
      );

      // Step 2: user types a new non-empty value. The baseline still
      // remembers `validated` (the last non-empty channel name), so the
      // cascade fires across the empty intermediate.
      final retypedOutputs = ScriptOutputs(
        mode: src.outputs!.mode,
        map: const {'0': 'aha'},
        defaultName: src.outputs!.defaultName,
      );
      controller.updateNodeProperties(
        'src',
        src.copyWith(outputs: () => retypedOutputs),
      );

      expect(
        controller.nodes.firstWhere((n) => n.id == 'sink').input,
        'src.aha',
        reason: 'rename from validated → aha must cascade across the gap',
      );
      final edge = controller.edges.firstWhere((e) => e.target == 'sink');
      expect(edge.outputChannel, 'aha');
    });

    test(
        'FB-012: chain of edits across multiple empty intermediates still '
        'cascades (validated → "" → ddddd → "" → aha)',
        () async {
      fakeService.stored = '''
pipeline:
  id: chained-empty

  nodes:
    src:
      uuid: src
      type: script
      script: x.sh
      outputs:
        mode: return_code
        map:
          "0": validated
        default: validation_failed
    sink:
      uuid: sink
      type: agent
      contract: noop
      input: src.validated
''';
      await controller.initialize();
      final src = controller.nodes.firstWhere((n) => n.id == 'src');

      ScriptOutputs withMap(Map<String, String> map) => ScriptOutputs(
            mode: src.outputs!.mode,
            map: map,
            defaultName: src.outputs!.defaultName,
          );

      // validated → "" → ddddd: cascade should land at sink.input = src.ddddd
      controller.updateNodeProperties(
          'src', src.copyWith(outputs: () => withMap(const {})));
      controller.updateNodeProperties(
          'src', src.copyWith(outputs: () => withMap(const {'0': 'ddddd'})));
      expect(controller.nodes.firstWhere((n) => n.id == 'sink').input,
          'src.ddddd');

      // ddddd → "" → aha: cascade should land at sink.input = src.aha
      controller.updateNodeProperties(
          'src', src.copyWith(outputs: () => withMap(const {})));
      controller.updateNodeProperties(
          'src', src.copyWith(outputs: () => withMap(const {'0': 'aha'})));
      expect(controller.nodes.firstWhere((n) => n.id == 'sink').input,
          'src.aha');
      // Final edge label reflects the latest channel name.
      expect(
          controller.edges
              .firstWhere((e) => e.target == 'sink')
              .outputChannel,
          'aha');
    });

    test(
        'FB-012: empty intermediate on the default field preserves the '
        'baseline default channel name',
        () async {
      fakeService.stored = '''
pipeline:
  id: default-empty

  nodes:
    src:
      uuid: src
      type: script
      script: x.sh
      outputs:
        mode: return_code
        map:
          "0": validated
        default: validation_failed
    fail_sink:
      uuid: fail_sink
      type: agent
      contract: noop
      input: src.validation_failed
''';
      await controller.initialize();
      final src = controller.nodes.firstWhere((n) => n.id == 'src');

      // Clear the default field momentarily, then set a new default.
      controller.updateNodeProperties(
        'src',
        src.copyWith(
          outputs: () => ScriptOutputs(
            mode: src.outputs!.mode,
            map: src.outputs!.map,
            // null default — simulates the user clearing the field.
          ),
        ),
      );
      controller.updateNodeProperties(
        'src',
        src.copyWith(
          outputs: () => ScriptOutputs(
            mode: src.outputs!.mode,
            map: src.outputs!.map,
            defaultName: 'failed_run',
          ),
        ),
      );

      expect(
        controller.nodes.firstWhere((n) => n.id == 'fail_sink').input,
        'src.failed_run',
        reason: 'default-channel rename must cascade across an empty '
            'intermediate value',
      );
    });

    test(
        'FB-014: clearing the output name hides the canvas edge label '
        'immediately (without waiting for a retype)',
        () async {
      fakeService.stored = '''
pipeline:
  id: hide-label

  nodes:
    src:
      uuid: src
      type: script
      script: x.sh
      outputs:
        mode: return_code
        map:
          "0": validated
        default: validation_failed
    sink:
      uuid: sink
      type: agent
      contract: noop
      input: src.validated
''';
      await controller.initialize();
      final src = controller.nodes.firstWhere((n) => n.id == 'src');

      // Pre-condition: edge carries the declared channel label.
      final edgeBefore =
          controller.edges.firstWhere((e) => e.target == 'sink');
      expect(edgeBefore.outputChannel, 'validated');

      // User clears the output name row entirely (OutputsSection drops
      // the empty row from `_composeOutputs` so map becomes {}).
      controller.updateNodeProperties(
        'src',
        src.copyWith(
          outputs: () => ScriptOutputs(
            mode: src.outputs!.mode,
            map: const {},
            defaultName: src.outputs!.defaultName,
          ),
        ),
      );

      // FB-014: edge label is suppressed (outputChannel = null) so the
      // canvas no longer paints the stale `validated` label.
      final edgeAfter =
          controller.edges.firstWhere((e) => e.target == 'sink');
      expect(edgeAfter.outputChannel, isNull,
          reason: 'channel removed from source → canvas label suppressed');
      expect(edgeAfter.isDefault, isFalse);
      // FB-012 invariant: downstream input ref is preserved so a retype
      // can re-cascade.
      final sink = controller.nodes.firstWhere((n) => n.id == 'sink');
      expect(sink.input, 'src.validated');
    });

    test(
        'FB-014: typing a new value after clearing restores the canvas label '
        '(FB-012 baseline + FB-014 derive-from-input combined)',
        () async {
      fakeService.stored = '''
pipeline:
  id: clear-then-retype

  nodes:
    src:
      uuid: src
      type: script
      script: x.sh
      outputs:
        mode: return_code
        map:
          "0": validated
        default: validation_failed
    sink:
      uuid: sink
      type: agent
      contract: noop
      input: src.validated
''';
      await controller.initialize();
      final src = controller.nodes.firstWhere((n) => n.id == 'src');

      // Step 1: clear the row → edge label suppressed (FB-014).
      controller.updateNodeProperties(
        'src',
        src.copyWith(
          outputs: () => ScriptOutputs(
            mode: src.outputs!.mode,
            map: const {},
            defaultName: src.outputs!.defaultName,
          ),
        ),
      );
      expect(
          controller.edges
              .firstWhere((e) => e.target == 'sink')
              .outputChannel,
          isNull);

      // Step 2: type a new value → FB-012 baseline cascades the rename,
      // FB-014 derive-from-input gives the edge its new label.
      controller.updateNodeProperties(
        'src',
        src.copyWith(
          outputs: () => ScriptOutputs(
            mode: src.outputs!.mode,
            map: const {'0': 'aha'},
            defaultName: src.outputs!.defaultName,
          ),
        ),
      );
      expect(controller.nodes.firstWhere((n) => n.id == 'sink').input,
          'src.aha');
      expect(
          controller.edges
              .firstWhere((e) => e.target == 'sink')
              .outputChannel,
          'aha');
    });

    test(
        'FB-014: clearing the default field hides the default-edge dashed '
        'label too',
        () async {
      fakeService.stored = '''
pipeline:
  id: clear-default

  nodes:
    src:
      uuid: src
      type: script
      script: x.sh
      outputs:
        mode: return_code
        map:
          "0": validated
        default: validation_failed
    fail_sink:
      uuid: fail_sink
      type: agent
      contract: noop
      input: src.validation_failed
''';
      await controller.initialize();
      final src = controller.nodes.firstWhere((n) => n.id == 'src');
      final edgeBefore = controller.edges
          .firstWhere((e) => e.target == 'fail_sink');
      expect(edgeBefore.outputChannel, 'validation_failed');
      expect(edgeBefore.isDefault, isTrue);

      // Clear the default field.
      controller.updateNodeProperties(
        'src',
        src.copyWith(
          outputs: () => ScriptOutputs(
            mode: src.outputs!.mode,
            map: src.outputs!.map,
            // null default — simulates user deleting the entire text.
          ),
        ),
      );

      final edgeAfter = controller.edges
          .firstWhere((e) => e.target == 'fail_sink');
      expect(edgeAfter.outputChannel, isNull);
      expect(edgeAfter.isDefault, isFalse,
          reason: 'cleared default channel must drop the dashed treatment');
    });

    test(
        'FB-011: removing an output (not a rename) is NOT cascaded — '
        'flows through the AC-004 save-block instead',
        () async {
      fakeService.stored = '''
pipeline:
  id: removal-test

  nodes:
    src:
      uuid: src
      type: script
      script: x.sh
      outputs:
        mode: return_code
        map:
          "0": validated
        default: validation_failed
    sink:
      uuid: sink
      type: agent
      contract: noop
      input: src.validated
''';
      await controller.initialize();
      final src = controller.nodes.firstWhere((n) => n.id == 'src');
      // Remove the `validated` channel entirely; not a rename.
      final removedOutputs = ScriptOutputs(
        mode: src.outputs!.mode,
        map: const {},
        defaultName: src.outputs!.defaultName,
      );
      controller.updateNodeProperties(
        'src',
        src.copyWith(outputs: () => removedOutputs),
      );

      // Sink input untouched — the dangling reference is intentional, the
      // AC-004 save-block will surface the error to the user.
      final sink = controller.nodes.firstWhere((n) => n.id == 'sink');
      expect(sink.input, 'src.validated');

      await controller.save();
      expect(controller.saveValidationError, isNotNull,
          reason:
              'removing a referenced channel must surface the AC-004 save-block');
    });
  });

  // REQ-UI-016 AC-001/AC-003: drag-to-link validation. The controller is the
  // single decision point for accept/reject — the canvas only reports the
  // gesture and surfaces the result.
  group('PipelineEditorController.tryCreateEdge (REQ-UI-016)', () {
    test('AC-001: links unconnected nodes and updates YAML', () async {
      // Seed: start → build, deploy unconnected. Link build → deploy.
      fakeService.stored = '''
pipeline:
  id: dev
  next_node_index: 3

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
      input: start.output
    deploy:
      uuid: deploy
      name: 'Agent #3'
      type: agent
''';
      await controller.initialize();
      expect(controller.edges.where((e) => e.target == 'deploy'), isEmpty);

      final result = controller.tryCreateEdge('build', 'deploy');

      expect(result, LinkResult.created);
      expect(
        controller.edges
            .any((e) => e.source == 'build' && e.target == 'deploy'),
        isTrue,
      );
      expect(controller.linkError, isNull);
      expect(controller.dirty, isTrue);
      expect(controller.yamlText,
          contains('upstream_output: \${nodes.build.output}'));
    });

    test('AC-001: replacing existing input drops the prior edge', () async {
      // Single-input-per-target invariant: if deploy already has input from
      // build, linking start → deploy must replace (not duplicate) the entry.
      await controller.initialize();
      controller.tryCreateEdge('build', 'start'); // unrelated link to test ordering
      // Reset by reloading the seed.
      fakeService.stored = _sampleYaml;
      controller.dispose();
      controller = PipelineEditorController(
        service: fakeService,
        workspace: '/tmp/test',
        pipelineConfig: '.artalized/pipelines/dev.yaml',
      );
      await controller.initialize();

      // Start with start → build. Now link start → build again is duplicate;
      // instead, simulate a fresh target with an existing input.
      // Sample has start → build. Add a third node: deploy with input start.
      controller.addNode(
        const EditorNode(id: 'deploy', type: DagNodeKind.agent),
      );
      controller.tryCreateEdge('start', 'deploy');
      expect(
        controller.edges.where((e) => e.target == 'deploy').length,
        1,
      );

      // Now replace deploy's input with build → deploy.
      final result = controller.tryCreateEdge('build', 'deploy');

      expect(result, LinkResult.created);
      expect(
        controller.edges.where((e) => e.target == 'deploy').length,
        1,
        reason: 'Single-input invariant: only one edge per target.',
      );
      expect(
        controller.edges
            .firstWhere((e) => e.target == 'deploy')
            .source,
        'build',
      );
      expect(controller.yamlText,
          contains('upstream_output: \${nodes.build.output}'));
    });

    test('AC-003: duplicate edge is silently rejected', () async {
      await controller.initialize();
      // Seed already has start → build.
      final beforeYaml = controller.yamlText;
      final beforeEdges = controller.edges.length;

      final result = controller.tryCreateEdge('start', 'build');

      expect(result, LinkResult.duplicate);
      expect(controller.edges.length, beforeEdges);
      expect(controller.linkError, isNull,
          reason: 'AC-003: duplicate must be silent — no banner.');
      expect(controller.yamlText, beforeYaml);
    });

    test('AC-003: cycle is rejected with linkError set', () async {
      // Seed: start → build. Add deploy. Link build → deploy → deploy → build
      // closes a cycle. Targeting start is now invalidTarget, not cycle.
      await controller.initialize();
      controller.addNode(
        const EditorNode(id: 'deploy', type: DagNodeKind.agent),
      );
      controller.tryCreateEdge('build', 'deploy');
      final beforeEdges = controller.edges.length;

      final result = controller.tryCreateEdge('deploy', 'build');

      expect(result, LinkResult.cycle);
      expect(controller.edges.length, beforeEdges,
          reason: 'Cycle must not add an edge.');
      expect(controller.linkError, linkCycleErrorMessage);
    });

    test('AC-003: longer cycle (3-node) is detected', () async {
      // start → build. Add deploy and extra. Link build → deploy → extra,
      // then extra → build closes a 3-cycle (build → deploy → extra → build).
      await controller.initialize();
      controller.addNode(
        const EditorNode(id: 'deploy', type: DagNodeKind.agent),
      );
      controller.addNode(
        const EditorNode(id: 'extra', type: DagNodeKind.agent),
      );
      controller.tryCreateEdge('build', 'deploy');
      controller.tryCreateEdge('deploy', 'extra');
      expect(controller.linkError, isNull);

      final result = controller.tryCreateEdge('extra', 'build');

      expect(result, LinkResult.cycle);
      expect(controller.linkError, linkCycleErrorMessage);
    });

    test('self-loop is treated as a cycle', () async {
      await controller.initialize();

      final result = controller.tryCreateEdge('start', 'start');

      expect(result, LinkResult.cycle);
      expect(controller.linkError, linkCycleErrorMessage);
      expect(
        controller.edges.any((e) => e.source == 'start' && e.target == 'start'),
        isFalse,
      );
    });

    test('successful link clears a previously-set cycle linkError', () async {
      await controller.initialize();
      controller.tryCreateEdge('build', 'build');
      expect(controller.linkError, isNotNull);

      // Add a fresh target and link to it: cycle banner must clear.
      controller.addNode(
        const EditorNode(id: 'deploy', type: DagNodeKind.agent),
      );
      final result = controller.tryCreateEdge('build', 'deploy');

      expect(result, LinkResult.created);
      expect(controller.linkError, isNull);
    });

    test('clearLinkError dismisses the banner', () async {
      await controller.initialize();
      controller.tryCreateEdge('build', 'build');
      expect(controller.linkError, isNotNull);

      controller.clearLinkError();

      expect(controller.linkError, isNull);
    });

    test('tryCreateEdge before initialize returns noState', () {
      // Fresh controller, never initialized.
      final fresh = PipelineEditorController(
        service: fakeService,
        workspace: '/tmp/test',
        pipelineConfig: '.artalized/pipelines/dev.yaml',
      );
      addTearDown(fresh.dispose);

      expect(
        fresh.tryCreateEdge('a', 'b'),
        LinkResult.noState,
      );
    });

    // REQ-UI-029 AC-002: start nodes are pipeline entry points and must never
    // accept incoming edges. The controller returns invalidTarget and does NOT
    // set a linkError banner (no user-facing message needed — the canvas
    // prevents the gesture from completing at all).
    test(
        'REQ-UI-029 AC-002: linking to a start node returns invalidTarget without setting linkError',
        () async {
      // Seed: start → build. Add a agent node with no upstream edge,
      // then try to link it to the start node.
      await controller.initialize();
      controller.addNode(
        const EditorNode(id: 'extra', type: DagNodeKind.agent),
      );
      final beforeEdges = controller.edges.length;

      final result = controller.tryCreateEdge('extra', 'start');

      expect(result, LinkResult.invalidTarget);
      expect(controller.edges.length, beforeEdges,
          reason: 'No edge must be created when targeting a start node.');
      expect(controller.linkError, isNull,
          reason: 'invalidTarget is a silent no-op — no error banner.');
    });

    // REQ-PIPELINE-013 AC-003' (UI surface): save and node-focus-loss are the
    // two declared review triggers. Each test below proves one trigger fires
    // the reviewer exactly once per user action.

    // REQ-UI-102 AC-2: an existing pipeline's findings load on open, without
    // the user having to save first.

    test('initialize on an existing pipeline triggers reviewPipeline exactly '
        'once without writing', () async {
      fakeService.nextReviewReport = const ReviewReport(
        rootPipeline: '.artalized/pipelines/dev.yaml',
        pipelinesVisited: [],
        findings: [],
        fatalCount: 0,
        warningCount: 0,
        infoCount: 0,
      );
      final reviewsBefore = fakeService.reviewCount;
      final writesBefore = fakeService.writeCount;

      await controller.initialize();
      await Future<void>.delayed(Duration.zero);

      expect(fakeService.reviewCount, reviewsBefore + 1);
      expect(fakeService.writeCount, writesBefore);
      expect(controller.reviewReport, isNotNull);
    });

    test('initialize on a new (unsaved) pipeline never triggers reviewPipeline',
        () async {
      final newController = PipelineEditorController(
        service: fakeService,
        workspace: '/tmp/test',
        pipelineConfig: null,
      );
      addTearDown(newController.dispose);
      final reviewsBefore = fakeService.reviewCount;

      await newController.initialize();
      await Future<void>.delayed(Duration.zero);

      expect(fakeService.reviewCount, reviewsBefore);
    });

    test('save triggers reviewPipeline after writing yaml', () async {
      await controller.initialize();
      final writesBefore = fakeService.writeCount;
      final reviewsBefore = fakeService.reviewCount;

      controller.addNode(
          const EditorNode(id: 'extra', type: DagNodeKind.script));
      await controller.save();
      // Let the fire-and-forget review microtask run.
      await Future<void>.delayed(Duration.zero);

      expect(fakeService.writeCount, writesBefore + 1);
      expect(fakeService.reviewCount, reviewsBefore + 1);
    });

    // REQ-PIPELINE-071 AC-011/AC-012 (UI surface): the implicit open/save
    // trigger's best-effort `stub_run_warning` threads straight through to
    // [PipelineEditorController.stubRunWarning].

    test('initialize surfaces the open trigger\'s stub-run warning',
        () async {
      fakeService.nextReadStubRunWarning =
          "path 'default': node 'build' failed";

      await controller.initialize();

      expect(controller.stubRunWarning,
          "path 'default': node 'build' failed");
    });

    test('save surfaces the save trigger\'s stub-run warning and overwrites '
        'the prior one', () async {
      fakeService.nextReadStubRunWarning = 'stale open-time warning';
      await controller.initialize();
      expect(controller.stubRunWarning, 'stale open-time warning');

      fakeService.nextWriteStubRunWarning = 'fresh save-time warning';
      await controller.save();

      expect(controller.stubRunWarning, 'fresh save-time warning');
    });

    test('save with a clean stub run clears a prior warning', () async {
      fakeService.nextReadStubRunWarning = 'stale open-time warning';
      await controller.initialize();
      expect(controller.stubRunWarning, isNotNull);

      fakeService.nextWriteStubRunWarning = null;
      await controller.save();

      expect(controller.stubRunWarning, isNull);
    });

    test('dismissStubRunWarning clears the banner', () async {
      fakeService.nextReadStubRunWarning = 'a warning';
      await controller.initialize();
      expect(controller.stubRunWarning, isNotNull);

      controller.dismissStubRunWarning();

      expect(controller.stubRunWarning, isNull);
    });

    // REQ-PIPELINE-071 AC-011 (UI surface): on-demand stub run, invoked from
    // the editor's toolbar action.

    test('runStubRun invokes the service and stores the report', () async {
      await controller.initialize();
      const report = StubRunReport(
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
      fakeService.nextStubRunReport = report;

      await controller.runStubRun();

      expect(fakeService.stubRunCount, 1);
      expect(controller.stubRunReport, report);
      expect(controller.stubRunActionError, isNull);
      expect(controller.stubRunInFlight, isFalse);
    });

    test('runStubRun captures a thrown error without crashing', () async {
      await controller.initialize();
      fakeService.nextStubRunError = Exception('stub run failed');

      await controller.runStubRun();

      expect(controller.stubRunActionError, contains('stub run failed'));
      expect(controller.stubRunReport, isNull);
      expect(controller.stubRunInFlight, isFalse);
    });

    test('runStubRun is a no-op when the pipeline has not been saved',
        () async {
      final unsavedController = PipelineEditorController(
        service: fakeService,
        workspace: '/tmp/test',
        pipelineConfig: null,
      );
      addTearDown(unsavedController.dispose);

      await unsavedController.runStubRun();

      expect(fakeService.stubRunCount, 0);
    });

    test('clearStubRunAction resets both the report and the error',
        () async {
      await controller.initialize();
      fakeService.nextStubRunReport = const StubRunReport(
        ok: true,
        pathCount: 1,
        coveredPathCount: 1,
        paths: [],
        unreachableBranches: [],
        nonDerivableFanouts: [],
      );
      await controller.runStubRun();
      expect(controller.stubRunReport, isNotNull);

      controller.clearStubRunAction();

      expect(controller.stubRunReport, isNull);
      expect(controller.stubRunActionError, isNull);
    });

    test('setSelectedNode fires review when selection changes', () async {
      await controller.initialize();
      final reviewsBefore = fakeService.reviewCount;

      controller.setSelectedNode('start');
      await Future<void>.delayed(Duration.zero);
      controller.setSelectedNode('build');
      await Future<void>.delayed(Duration.zero);

      // Two distinct selections -> two reviews.
      expect(fakeService.reviewCount, reviewsBefore + 2);
    });

    test('setSelectedNode is a no-op when the selection does not change',
        () async {
      await controller.initialize();
      controller.setSelectedNode('start');
      await Future<void>.delayed(Duration.zero);
      final reviewsBefore = fakeService.reviewCount;

      controller.setSelectedNode('start');
      await Future<void>.delayed(Duration.zero);

      expect(fakeService.reviewCount, reviewsBefore);
    });

    test('setSelectedNode(null) (focus loss to canvas) fires review',
        () async {
      await controller.initialize();
      controller.setSelectedNode('start');
      await Future<void>.delayed(Duration.zero);
      final reviewsBefore = fakeService.reviewCount;

      controller.setSelectedNode(null);
      await Future<void>.delayed(Duration.zero);

      expect(fakeService.reviewCount, reviewsBefore + 1);
    });

    test('runReview stores the report returned by the service', () async {
      await controller.initialize();
      fakeService.nextReviewReport = const ReviewReport(
        rootPipeline: '/p.yaml',
        pipelinesVisited: ['/p.yaml'],
        findings: [
          ReviewFinding(
            severity: ReviewSeverity.fatal,
            category: 'broken-reference',
            message: "Nested pipeline 'ghost' not found",
            path: 'p > ghost',
            nodeId: 'call_missing',
          ),
        ],
        fatalCount: 1,
        warningCount: 0,
        infoCount: 0,
      );

      await controller.runReview();

      expect(controller.reviewReport, isNotNull);
      expect(controller.reviewReport!.fatalCount, 1);
      expect(controller.reviewReport!.findings.first.nodeId, 'call_missing');
    });

    test(
        'bug-004: runReview requested mid-flight coalesces into a re-run '
        'instead of being dropped', () async {
      await controller.initialize();
      // Let the open-trigger review (REQ-UI-102 AC-2) settle before this
      // test's own mid-flight gate is put in place.
      await Future<void>.delayed(Duration.zero);
      final reviewsBefore = fakeService.reviewCount;
      final gate = Completer<void>();
      fakeService.reviewGate = gate;

      // First review is held in flight behind the gate.
      final first = controller.runReview();
      expect(controller.reviewInFlight, isTrue);

      // A second request while in flight must mark a pending re-run.
      final second = controller.runReview();

      fakeService.reviewGate = null;
      gate.complete();
      await first;
      await second;

      expect(fakeService.reviewCount, reviewsBefore + 2,
          reason: 'the mid-flight request must trigger a coalesced re-run');
      expect(controller.reviewInFlight, isFalse);
    });

    test(
        'bug-004: save-triggered review is not dropped while a '
        'selection-triggered review is in flight — the report converges on '
        'the just-written file', () async {
      await controller.initialize();
      final reviewsBefore = fakeService.reviewCount;

      // The pre-save file reviews clean ("No findings").
      fakeService.nextReviewReport = const ReviewReport(
        rootPipeline: '/p.yaml',
        pipelinesVisited: ['/p.yaml'],
        findings: [],
        fatalCount: 0,
        warningCount: 0,
        infoCount: 0,
      );

      // Hold the selection-triggered review in flight.
      final gate = Completer<void>();
      fakeService.reviewGate = gate;
      controller.setSelectedNode('build');
      expect(controller.reviewInFlight, isTrue);

      // Save while the selection review is in flight; the saved file now
      // reviews with one fatal finding.
      controller.addNode(
          const EditorNode(id: 'broken', type: DagNodeKind.agent));
      await controller.save();
      fakeService.nextReviewReport = const ReviewReport(
        rootPipeline: '/p.yaml',
        pipelinesVisited: ['/p.yaml'],
        findings: [
          ReviewFinding(
            severity: ReviewSeverity.fatal,
            category: 'agent-instruction-source',
            message: "'agent' node requires either 'contract' or 'prompt'",
            path: 'p > broken',
            nodeId: 'broken',
          ),
        ],
        fatalCount: 1,
        warningCount: 0,
        infoCount: 0,
      );

      // Release the stale in-flight review and wait for convergence.
      fakeService.reviewGate = null;
      gate.complete();
      await controller.reviewSettled;

      expect(fakeService.reviewCount, reviewsBefore + 2,
          reason: 'the save-triggered review must not be silently dropped');
      expect(controller.reviewReport!.fatalCount, 1,
          reason: 'the report must reflect the just-written file, not the '
              'stale pre-save review');
      expect(controller.reviewInFlight, isFalse);
    });

    test('reviewSettled is already settled when no review is in flight',
        () async {
      await controller.initialize();

      var settled = false;
      unawaited(controller.reviewSettled.then((_) => settled = true));
      await Future<void>.delayed(Duration.zero);

      expect(settled, isTrue);
    });
  });

  // REQ-UI-023 feedback Bug #1: drag-to-link must consume a declared output
  // channel when the source has an outputs block, instead of always writing
  // the implicit `output` channel (which would dangle).
  group('PipelineEditorController.addEdge channel-aware routing', () {
    const _outputsYaml = '''
pipeline:
  id: outputs-pipe
  next_node_index: 3

  nodes:
    src:
      uuid: src
      name: 'Script #1'
      type: script
      script: validate.py
      outputs:
        mode: return_code
        map:
          success: validated
        default: validation_failed
    sink:
      uuid: sink
      name: 'Agent #2'
      type: agent
      contract: noop
    other:
      uuid: other
      name: 'Agent #3'
      type: agent
      contract: noop
''';

    setUp(() {
      fakeService.stored = _outputsYaml;
    });

    test(
      'addEdge from a node with outputs.default routes to the default channel',
      () async {
        await controller.initialize();
        final result = controller.tryCreateEdge('src', 'sink');
        expect(result, LinkResult.created);
        final sink = controller.nodes.firstWhere((n) => n.id == 'sink');
        expect(sink.input, 'src.validation_failed',
            reason:
                'Source declared default=validation_failed; new edge must consume it');
        // The edge is flagged isDefault so the canvas renders it dashed.
        final edge = controller.edges
            .firstWhere((e) => e.source == 'src' && e.target == 'sink');
        expect(edge.outputChannel, 'validation_failed');
        expect(edge.isDefault, isTrue);
      },
    );

    test(
      'addEdge from a node with outputs but no default picks the first declared output',
      () async {
        const yaml = '''
pipeline:
  id: t
  next_node_index: 2

  nodes:
    src:
      uuid: src
      name: 'Script #1'
      type: script
      script: x.py
      outputs:
        mode: stdout
        map:
          YES: yes_branch
    sink:
      uuid: sink
      name: 'Agent #2'
      type: agent
      contract: noop
''';
        fakeService.stored = yaml;
        await controller.initialize();
        final result = controller.tryCreateEdge('src', 'sink');
        expect(result, LinkResult.created);
        final sink = controller.nodes.firstWhere((n) => n.id == 'sink');
        expect(sink.input, 'src.yes_branch',
            reason:
                'With no default, the first declared output must be used (not the implicit `output`)');
        final edge = controller.edges
            .firstWhere((e) => e.source == 'src' && e.target == 'sink');
        expect(edge.outputChannel, 'yes_branch');
        expect(edge.isDefault, isFalse);
      },
    );

    // REQ-UI-023 feedback Bug #3 (defensive): multiple drag-to-link
    // operations from the same outputs-declaring source must each produce
    // exactly one new edge to the correct target, all consuming the same
    // resolved default channel. Catches accidental fan-out where a single
    // gesture leaked into multiple addEdge calls.
    test(
      'multiple drags from a source with outputs land on distinct targets',
      () async {
        await controller.initialize();
        // Two consecutive drag-to-link gestures from src to two different
        // targets (sink and other). Each must:
        //   - succeed (LinkResult.created)
        //   - produce exactly one new edge
        //   - write the SAME default channel into the target's input
        final firstCount = controller.edges.length;
        final r1 = controller.tryCreateEdge('src', 'sink');
        expect(r1, LinkResult.created);
        expect(controller.edges.length, firstCount + 1);
        final r2 = controller.tryCreateEdge('src', 'other');
        expect(r2, LinkResult.created);
        expect(controller.edges.length, firstCount + 2);
        // Both targets reference the source's declared default channel —
        // not the implicit `output` that would dangle.
        final sink = controller.nodes.firstWhere((n) => n.id == 'sink');
        final other = controller.nodes.firstWhere((n) => n.id == 'other');
        expect(sink.input, 'src.validation_failed');
        expect(other.input, 'src.validation_failed');
        // Neither edge accidentally targets a third (unintended) node.
        final unintendedEdges = controller.edges.where(
          (e) => e.source == 'src' && e.target != 'sink' && e.target != 'other',
        );
        expect(unintendedEdges, isEmpty,
            reason:
                'Two drag operations must produce edges to the two intended targets only');
      },
    );

    // REQ-UI-023 AC-004: save() must block when a script node's outputs block
    // violates the cross-node schema invariants. The inline section error is
    // not enough — the controller is the authoritative gate before the YAML
    // hits the engine's Fail Fast registration check.
    group('PipelineEditorController.save outputs validation (AC-004)', () {
      const _wiredYaml = '''
pipeline:
  id: outputs-pipe
  next_node_index: 2

  nodes:
    src:
      uuid: src
      name: 'Script #1'
      type: script
      script: validate.py
      outputs:
        mode: return_code
        map:
          success: validated
        default: validation_failed
    sink:
      uuid: sink
      name: 'Agent #2'
      type: agent
      contract: noop
      input: src.validated
''';

      setUp(() {
        fakeService.stored = _wiredYaml;
      });

      test(
        'blocks save when a referenced output is removed from the declaring node',
        () async {
          await controller.initialize();
          final src = controller.nodes.firstWhere((n) => n.id == 'src');
          // Drop the `success → validated` row. `sink.input = src.validated`
          // still references `validated`, so save() must refuse.
          final mutated = src.copyWith(
            outputs: () => ScriptOutputs(
              mode: src.outputs!.mode,
              map: const {},
              defaultName: src.outputs!.defaultName,
            ),
          );
          controller.updateNodeProperties('src', mutated);
          await controller.save();
          expect(fakeService.writeCount, 0,
              reason:
                  'save() must not call writePipeline when an output is still referenced downstream');
          expect(controller.saveValidationError, isNotNull);
          expect(
            controller.saveValidationError,
            contains("'validated' is still referenced"),
          );
          // The save-block leaves the dirty flag intact so the UI keeps the
          // unsaved-changes affordance visible after the rejection.
          expect(controller.dirty, isTrue);
        },
      );

      test('blocks save on a duplicate output name within one node', () async {
        await controller.initialize();
        final src = controller.nodes.firstWhere((n) => n.id == 'src');
        // Set both the declared name and the default to the same string.
        // `_validate` flags it as a duplicate within this node.
        final mutated = src.copyWith(
          outputs: () => const ScriptOutputs(
            mode: 'return_code',
            map: {'success': 'duplicate'},
            defaultName: 'duplicate',
          ),
        );
        controller.updateNodeProperties('src', mutated);
        // Also realign sink's input so the dangling-reference rule doesn't
        // fire first.
        final sink = controller.nodes.firstWhere((n) => n.id == 'sink');
        controller.updateNodeProperties(
          'sink',
          sink.copyWith(input: () => 'src.duplicate'),
        );
        await controller.save();
        expect(fakeService.writeCount, 0);
        expect(controller.saveValidationError, isNotNull);
        expect(
          controller.saveValidationError,
          contains("duplicate output name 'duplicate'"),
        );
      });

      test(
        'blocks save on a reserved-word pattern under the wrong mode',
        () async {
          await controller.initialize();
          final src = controller.nodes.firstWhere((n) => n.id == 'src');
          // `success` is reserved for return_code mode — using it as a key
          // under `stdout` is a schema violation per REQ-PIPELINE-020 AC-006.
          final mutated = src.copyWith(
            outputs: () => const ScriptOutputs(
              mode: 'stdout',
              map: {'success': 'validated'},
              defaultName: 'fallback',
            ),
          );
          controller.updateNodeProperties('src', mutated);
          await controller.save();
          expect(fakeService.writeCount, 0);
          expect(controller.saveValidationError, isNotNull);
          expect(
            controller.saveValidationError,
            contains("reserved for return_code mode"),
          );
        },
      );

      test(
        'save succeeds once the violation is repaired; banner clears',
        () async {
          await controller.initialize();
          final src = controller.nodes.firstWhere((n) => n.id == 'src');
          // First attempt: remove the referenced output → save blocks.
          final broken = src.copyWith(
            outputs: () => ScriptOutputs(
              mode: src.outputs!.mode,
              map: const {},
              defaultName: src.outputs!.defaultName,
            ),
          );
          controller.updateNodeProperties('src', broken);
          await controller.save();
          expect(fakeService.writeCount, 0);
          expect(controller.saveValidationError, isNotNull);

          // Repair: re-declare the referenced output. Second save() should
          // succeed and clear the banner.
          final repaired = src.copyWith(
            outputs: () => ScriptOutputs(
              mode: src.outputs!.mode,
              map: const {'success': 'validated'},
              defaultName: src.outputs!.defaultName,
            ),
          );
          controller.updateNodeProperties('src', repaired);
          await controller.save();
          expect(fakeService.writeCount, 1);
          expect(controller.saveValidationError, isNull);
          expect(controller.dirty, isFalse);
        },
      );

      // REQ-UI-023 feedback Bug #5: under `return_code` the runtime only
      // selects integer-literal keys or the reserved words `success`/`failure`.
      // Free-form strings parse fine but the runtime never fires them —
      // silently dead branch. The save-block guards externally-edited YAML
      // and free-form typing alike from sneaking past the editor.
      test(
        'blocks save on an unreachable return_code pattern',
        () async {
          await controller.initialize();
          final src = controller.nodes.firstWhere((n) => n.id == 'src');
          final mutated = src.copyWith(
            outputs: () => const ScriptOutputs(
              mode: 'return_code',
              map: {'xyzzy': 'validated'},
              defaultName: 'validation_failed',
            ),
          );
          controller.updateNodeProperties('src', mutated);
          await controller.save();
          expect(fakeService.writeCount, 0);
          expect(controller.saveValidationError, isNotNull);
          expect(
            controller.saveValidationError,
            contains("'xyzzy' is unreachable"),
          );
        },
      );

      test(
        'integer-literal patterns clear the unreachable-pattern save block',
        () async {
          await controller.initialize();
          final src = controller.nodes.firstWhere((n) => n.id == 'src');
          // Realign sink so its input lines up with the new declared channel.
          final sink = controller.nodes.firstWhere((n) => n.id == 'sink');
          controller.updateNodeProperties(
            'sink',
            sink.copyWith(input: () => 'src.special'),
          );
          final mutated = src.copyWith(
            outputs: () => const ScriptOutputs(
              mode: 'return_code',
              map: {'42': 'special'},
              defaultName: 'validation_failed',
            ),
          );
          controller.updateNodeProperties('src', mutated);
          await controller.save();
          expect(fakeService.writeCount, 1);
          expect(controller.saveValidationError, isNull);
        },
      );

      test('clearSaveValidationError dismisses the banner', () async {
        await controller.initialize();
        final src = controller.nodes.firstWhere((n) => n.id == 'src');
        final broken = src.copyWith(
          outputs: () => ScriptOutputs(
            mode: src.outputs!.mode,
            map: const {},
            defaultName: src.outputs!.defaultName,
          ),
        );
        controller.updateNodeProperties('src', broken);
        await controller.save();
        expect(controller.saveValidationError, isNotNull);
        controller.clearSaveValidationError();
        expect(controller.saveValidationError, isNull);
      });

      // bug-014: a later save() that fails on an earlier early-return guard
      // (e.g. duplicate name) must not leave the previous attempt's
      // saveValidationError banner visible — otherwise two banners stack, one
      // stale and misleading about the current failure.
      test(
        'a subsequent early-return failure clears the stale validation banner',
        () async {
          await controller.initialize();
          // First: trigger an outputs-validation error → banner set.
          final src = controller.nodes.firstWhere((n) => n.id == 'src');
          controller.updateNodeProperties(
            'src',
            src.copyWith(
              outputs: () => ScriptOutputs(
                mode: src.outputs!.mode,
                map: const {},
                defaultName: src.outputs!.defaultName,
              ),
            ),
          );
          await controller.save();
          expect(controller.saveValidationError, isNotNull);

          // Now introduce a duplicate name so the duplicate-name guard (which
          // runs before the outputs check) short-circuits save().
          controller.updateNodeName('sink', 'Script #1');
          await controller.save();

          expect(controller.error, isNotNull,
              reason: 'duplicate-name guard sets error');
          expect(controller.saveValidationError, isNull,
              reason:
                  'the earlier outputs-validation banner must be cleared, not left stale');
        },
      );
    });

    // bug-013: with no parsed graph (parse failed on load), save() must be a
    // no-op — re-writing the raw, still-invalid YAML only re-triggers the
    // server rejection and wedges the editor on the non-dismissible error
    // screen (bug-011). Recovery is the YAML view + Canvas toggle (fromYaml).
    group('PipelineEditorController.save with null state (bug-013)', () {
      test('save is a no-op when the pipeline failed to parse on load',
          () async {
        fakeService.stored = 'not: [valid yaml';
        await controller.initialize();
        expect(controller.state, isNull);
        expect(controller.parseError, isNotNull);
        final writesBefore = fakeService.writeCount;

        await controller.save();

        expect(fakeService.writeCount, writesBefore,
            reason: 'save() must not write when there is no parsed graph');
        expect(controller.error, isNull,
            reason: 'no-op save must not produce the dead-end error state');
      });
    });

    test(
      'addEdge from a node without outputs keeps today behaviour (implicit `output`)',
      () async {
        // _sampleYaml-equivalent: start has no outputs block.
        const yaml = '''
pipeline:
  id: t
  next_node_index: 2

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
    sink:
      uuid: sink
      name: 'Agent #2'
      type: agent
      contract: noop
''';
        fakeService.stored = yaml;
        await controller.initialize();
        final result = controller.tryCreateEdge('start', 'sink');
        expect(result, LinkResult.created);
        final sink = controller.nodes.firstWhere((n) => n.id == 'sink');
        expect(sink.input, 'start.output');
        final edge = controller.edges
            .firstWhere((e) => e.source == 'start' && e.target == 'sink');
        // No outputs declared → outputChannel is null so the canvas renders
        // the implicit unlabelled edge as today (AC-003 regression).
        expect(edge.outputChannel, isNull);
        expect(edge.isDefault, isFalse);
      },
    );
  });

  // REQ-UI-048: undo/redo command-stack semantics. These tests cover the
  // canvas-independent rules — push, undo, redo, redo-stack invalidation
  // on new mutation, depth cap, per-document isolation, coalescing — and
  // round-trip each AC-001 mutation type through undo/redo to confirm the
  // in-memory state and serialised YAML both restore to byte-equivalent
  // snapshots.
  group('PipelineEditorController undo/redo', () {
    // Builds a controller backed by a deterministic clock so the
    // 300ms coalescing window can be exercised without sleeps.
    PipelineEditorController buildWithClock(
      DateTime Function() clock, {
      _FakeEditorApiService? service,
      String? config = '.artalized/pipelines/dev.yaml',
    }) {
      final svc = service ?? _FakeEditorApiService();
      return PipelineEditorController(
        service: svc,
        workspace: '/tmp/test',
        pipelineConfig: config,
        clock: clock,
      );
    }

    test('AC-002: initialize() leaves both stacks empty', () async {
      await controller.initialize();
      expect(controller.canUndo, isFalse);
      expect(controller.canRedo, isFalse);
      expect(controller.undoStackDepth, 0);
      expect(controller.redoStackDepth, 0);
    });

    test('AC-002: setSelectedNode does not push onto the undo stack',
        () async {
      await controller.initialize();
      controller.setSelectedNode(controller.nodes.first.id);
      expect(controller.undoStackDepth, 0);
      expect(controller.canUndo, isFalse);
    });

    test('AC-002: updateYamlText does not push onto the undo stack',
        () async {
      await controller.initialize();
      controller.updateYamlText('# edited\n${controller.yamlText}');
      expect(controller.undoStackDepth, 0);
      expect(controller.canUndo, isFalse);
    });

    test('AC-002: save() does not change stack depth', () async {
      await controller.initialize();
      controller.addNode(const EditorNode(id: 'extra', type: DagNodeKind.script));
      final depthBeforeSave = controller.undoStackDepth;
      await controller.save();
      expect(controller.undoStackDepth, depthBeforeSave);
    });

    test('AC-001 round-trip: addNode undo restores prior state and YAML',
        () async {
      await controller.initialize();
      // Force canonical re-serialisation so the post-undo YAML compares
      // byte-for-byte against this baseline (the YAML loaded from the
      // service keeps the original key order; serialisation rewrites it
      // into the canonical order — undo then re-serialises so the
      // baseline must already be in canonical form).
      controller.toYaml();
      final priorState = controller.state!;
      final priorYaml = controller.yamlText;
      final priorNodeCount = controller.nodes.length;

      controller.addNode(const EditorNode(id: 'extra', type: DagNodeKind.script));
      expect(controller.nodes.length, priorNodeCount + 1);
      expect(controller.canUndo, isTrue);

      controller.undo();
      expect(controller.nodes.length, priorNodeCount);
      expect(controller.state, equals(priorState));
      expect(controller.yamlText, priorYaml);
      expect(controller.canRedo, isTrue);

      controller.redo();
      expect(controller.nodes.length, priorNodeCount + 1);
      expect(controller.canUndo, isTrue);
      expect(controller.canRedo, isFalse);
    });

    test('AC-001 round-trip: removeNode undo restores nodes and edges',
        () async {
      await controller.initialize();
      controller.toYaml();
      final priorYaml = controller.yamlText;
      final priorState = controller.state!;
      controller.removeNode('build');
      expect(controller.nodes.any((n) => n.id == 'build'), isFalse);
      controller.undo();
      expect(controller.state, equals(priorState));
      expect(controller.yamlText, priorYaml);
    });

    test('AC-001 round-trip: addEdge / removeEdge undo restores edges',
        () async {
      const yaml = '''
pipeline:
  id: edge-rt
  next_node_index: 2

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
    sink:
      uuid: sink
      name: 'Agent #2'
      type: agent
      contract: noop
''';
      fakeService.stored = yaml;
      await controller.initialize();
      controller.toYaml();
      final beforeAddYaml = controller.yamlText;

      controller.addEdge(const EditorEdge(source: 'start', target: 'sink'));
      expect(controller.edges, hasLength(1));
      final afterAddYaml = controller.yamlText;

      controller.undo();
      expect(controller.edges, isEmpty);
      expect(controller.yamlText, beforeAddYaml);

      controller.redo();
      expect(controller.edges, hasLength(1));
      expect(controller.yamlText, afterAddYaml);

      controller.removeEdge('start', 'sink');
      expect(controller.edges, isEmpty);
      controller.undo();
      expect(controller.edges, hasLength(1));
      expect(controller.yamlText, afterAddYaml);
    });

    test('AC-001 round-trip: updateNodeProperties undo restores prior props',
        () async {
      await controller.initialize();
      controller.toYaml();
      final original = controller.nodes.firstWhere((n) => n.id == 'build');
      final originalYaml = controller.yamlText;

      controller.updateNodeProperties(
        'build',
        original.copyWith(contract: () => 'verify-renamed'),
      );
      expect(
        controller.nodes.firstWhere((n) => n.id == 'build').contract,
        'verify-renamed',
      );

      controller.undo();
      expect(
        controller.nodes.firstWhere((n) => n.id == 'build').contract,
        original.contract,
      );
      expect(controller.yamlText, originalYaml);

      controller.redo();
      expect(
        controller.nodes.firstWhere((n) => n.id == 'build').contract,
        'verify-renamed',
      );
    });

    test('AC-001 round-trip: updateNodeName undo restores prior name',
        () async {
      await controller.initialize();
      final original = controller.nodes.firstWhere((n) => n.id == 'build');
      controller.updateNodeName('build', 'Renamed Build');
      expect(
        controller.nodes.firstWhere((n) => n.id == 'build').name,
        'Renamed Build',
      );
      controller.undo();
      expect(
        controller.nodes.firstWhere((n) => n.id == 'build').name,
        original.name,
      );
      controller.redo();
      expect(
        controller.nodes.firstWhere((n) => n.id == 'build').name,
        'Renamed Build',
      );
    });

    test('AC-001 round-trip: setAutoStart undo restores prior value',
        () async {
      await controller.initialize();
      expect(controller.state!.autoStart, isFalse);
      controller.setAutoStart(true);
      expect(controller.state!.autoStart, isTrue);
      controller.undo();
      expect(controller.state!.autoStart, isFalse);
      controller.redo();
      expect(controller.state!.autoStart, isTrue);
    });

    test('AC-006: redo stack is invalidated when a new mutation is recorded',
        () async {
      await controller.initialize();
      controller.addNode(
          const EditorNode(id: 'first', type: DagNodeKind.script));
      controller.undo();
      expect(controller.canRedo, isTrue);

      controller.addNode(
          const EditorNode(id: 'second', type: DagNodeKind.script));
      expect(controller.canRedo, isFalse);
      expect(controller.redoStackDepth, 0);
    });

    test('AC-005: undo stack is capped at 100 entries (oldest evicted)',
        () async {
      await controller.initialize();
      for (var i = 0; i < 150; i++) {
        controller.addNode(EditorNode(id: 'n$i', type: DagNodeKind.script));
      }
      expect(controller.undoStackDepth,
          PipelineEditorController.undoStackCap);
      // Drain the entire stack; afterwards canUndo must be false. The
      // resulting node count is the post-eviction floor — i.e. the state
      // captured by the oldest surviving entry's `before` snapshot.
      while (controller.canUndo) {
        controller.undo();
      }
      expect(controller.canUndo, isFalse);
    });

    test('AC-005: per-document isolation — separate controllers, separate stacks',
        () async {
      final svcA = _FakeEditorApiService()..stored = _sampleYaml;
      final svcB = _FakeEditorApiService()..stored = _sampleYaml;
      DateTime clock() => DateTime.utc(2026, 1, 1);
      final ctrlA = buildWithClock(clock, service: svcA);
      final ctrlB = buildWithClock(clock, service: svcB);
      addTearDown(ctrlA.dispose);
      addTearDown(ctrlB.dispose);
      await ctrlA.initialize();
      await ctrlB.initialize();

      ctrlA.addNode(const EditorNode(id: 'a1', type: DagNodeKind.script));
      expect(ctrlA.undoStackDepth, 1);
      expect(ctrlB.undoStackDepth, 0);

      ctrlB.addNode(const EditorNode(id: 'b1', type: DagNodeKind.script));
      ctrlB.addNode(const EditorNode(id: 'b2', type: DagNodeKind.script));
      expect(ctrlA.undoStackDepth, 1);
      expect(ctrlB.undoStackDepth, 2);
    });

    test('AC-005: document load clears both stacks (initialize again)',
        () async {
      await controller.initialize();
      controller.addNode(const EditorNode(id: 'one', type: DagNodeKind.script));
      controller.addNode(const EditorNode(id: 'two', type: DagNodeKind.script));
      expect(controller.undoStackDepth, 2);
      await controller.initialize();
      expect(controller.undoStackDepth, 0);
      expect(controller.redoStackDepth, 0);
      expect(controller.canUndo, isFalse);
    });

    test('AC-005: fromYaml() clears both stacks', () async {
      await controller.initialize();
      controller.addNode(const EditorNode(id: 'one', type: DagNodeKind.script));
      final freshYaml = '''
pipeline:
  id: reloaded
  next_node_index: 1

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
''';
      final err = controller.fromYaml(freshYaml);
      expect(err, isNull);
      expect(controller.undoStackDepth, 0);
      expect(controller.redoStackDepth, 0);
    });

    test('AC-005: same-field edits within 300ms coalesce into one entry',
        () async {
      var now = DateTime.utc(2026, 1, 1, 12, 0, 0);
      final ctrl = buildWithClock(() => now);
      addTearDown(ctrl.dispose);
      await ctrl.initialize();
      final originalContract =
          ctrl.nodes.firstWhere((n) => n.id == 'build').contract;
      EditorNode buildNodeWithContract(String contract) =>
          ctrl.nodes.firstWhere((n) => n.id == 'build').copyWith(
                contract: () => contract,
              );

      ctrl.updateNodeProperties('build', buildNodeWithContract('b'),
          coalesceKey: 'node-build-contract');
      now = now.add(const Duration(milliseconds: 100));
      ctrl.updateNodeProperties('build', buildNodeWithContract('bu'),
          coalesceKey: 'node-build-contract');
      now = now.add(const Duration(milliseconds: 100));
      ctrl.updateNodeProperties('build', buildNodeWithContract('bui'),
          coalesceKey: 'node-build-contract');

      expect(ctrl.undoStackDepth, 1,
          reason: 'three coalescing edits collapse into one undo step');
      ctrl.undo();
      expect(
        ctrl.nodes.firstWhere((n) => n.id == 'build').contract,
        originalContract,
        reason: 'single undo restores the pre-burst state',
      );
    });

    test('AC-005: edits spaced >300ms apart produce separate undo entries',
        () async {
      var now = DateTime.utc(2026, 1, 1, 12, 0, 0);
      final ctrl = buildWithClock(() => now);
      addTearDown(ctrl.dispose);
      await ctrl.initialize();
      EditorNode buildNodeWithContract(String contract) =>
          ctrl.nodes.firstWhere((n) => n.id == 'build').copyWith(
                contract: () => contract,
              );

      ctrl.updateNodeProperties('build', buildNodeWithContract('first'),
          coalesceKey: 'node-build-contract');
      now = now.add(const Duration(milliseconds: 400));
      ctrl.updateNodeProperties('build', buildNodeWithContract('second'),
          coalesceKey: 'node-build-contract');

      expect(ctrl.undoStackDepth, 2);
    });

    test('AC-005: different coalesce keys never merge', () async {
      var now = DateTime.utc(2026, 1, 1, 12, 0, 0);
      final ctrl = buildWithClock(() => now);
      addTearDown(ctrl.dispose);
      await ctrl.initialize();
      EditorNode buildNodeWithContract(String contract) =>
          ctrl.nodes.firstWhere((n) => n.id == 'build').copyWith(
                contract: () => contract,
              );
      EditorNode buildNodeWithModel(String model) =>
          ctrl.nodes.firstWhere((n) => n.id == 'build').copyWith(
                model: () => model,
              );

      ctrl.updateNodeProperties('build', buildNodeWithContract('s1'),
          coalesceKey: 'node-build-contract');
      now = now.add(const Duration(milliseconds: 100));
      ctrl.updateNodeProperties('build', buildNodeWithModel('m1'),
          coalesceKey: 'node-build-model');
      now = now.add(const Duration(milliseconds: 100));
      ctrl.updateNodeProperties('build', buildNodeWithContract('s2'),
          coalesceKey: 'node-build-contract');

      expect(ctrl.undoStackDepth, 3,
          reason: 'switching coalesce keys breaks the burst');
    });

    test('AC-005: undo/redo breaks any in-progress coalescing window',
        () async {
      var now = DateTime.utc(2026, 1, 1, 12, 0, 0);
      final ctrl = buildWithClock(() => now);
      addTearDown(ctrl.dispose);
      await ctrl.initialize();
      EditorNode withContract(String s) =>
          ctrl.nodes.firstWhere((n) => n.id == 'build').copyWith(
                contract: () => s,
              );

      ctrl.updateNodeProperties('build', withContract('a'),
          coalesceKey: 'node-build-contract');
      now = now.add(const Duration(milliseconds: 100));
      ctrl.updateNodeProperties('build', withContract('ab'),
          coalesceKey: 'node-build-contract');
      expect(ctrl.undoStackDepth, 1);

      ctrl.undo();
      // Within 300ms of the last burst but separated by undo — the next
      // edit must start a fresh entry.
      now = now.add(const Duration(milliseconds: 50));
      ctrl.redo();
      now = now.add(const Duration(milliseconds: 50));
      ctrl.updateNodeProperties('build', withContract('abc'),
          coalesceKey: 'node-build-contract');
      expect(ctrl.undoStackDepth, 2,
          reason: 'redo + new edit must not coalesce with the pre-undo entry');
    });

    test('selection is cleared on undo when the selected node disappears',
        () async {
      await controller.initialize();
      controller.addNode(
          const EditorNode(id: 'new-one', type: DagNodeKind.script));
      controller.setSelectedNode('new-one');
      expect(controller.selectedNodeId, 'new-one');
      controller.undo();
      expect(controller.selectedNodeId, isNull,
          reason: 'restored state has no such node');
    });
  });

  // REQ-UI-038: connected downstream quick-add semantics.
  group('addConnectedNode', () {
    // A source (`start`) that already fans out to two downstream siblings, so
    // "existing downstream edges preserved / no splicing" is observable.
    const siblingsYaml = '''
pipeline:
  id: quick-add-siblings
  next_node_index: 3
  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      branch: main
    build:
      uuid: build
      name: 'Workflow #2'
      type: agent
      contract: build
      input: start.output
    check:
      uuid: check
      name: 'Script #3'
      type: script
      script: check.sh
      input: start.output
''';

    // An agent router node with two declared branch consumers (`approved` first).
    const logicYaml = '''
pipeline:
  id: quick-add-logic
  next_node_index: 4
  nodes:
    start:
      uuid: start
      type: start
      branch: main
    gate:
      uuid: gate
      type: agent_router
      contract: example-gate
      input:
        upstream_output: "\${nodes.start.output}"
    approved:
      uuid: approved
      type: script
      script: echo approved
      input:
        routed_output: "\${nodes.gate.approved}"
    rejected:
      uuid: rejected
      type: script
      script: echo rejected
      input:
        routed_output: "\${nodes.gate.rejected}"
''';

    // A fan-out with an in-branch worker feeding a merge.
    const fanOutYaml = '''
pipeline:
  id: quick-add-fanout
  next_node_index: 5
  nodes:
    start:
      uuid: start
      type: start
      branch: main
    regions:
      uuid: regions
      type: fan-out
      items:
        - alpha
        - beta
      input:
        upstream_output: "\${nodes.start.output}"
    worker:
      uuid: worker
      type: script
      script: work.sh
      input:
        upstream_output: "\${nodes.regions.output}"
    sync:
      uuid: sync
      type: merge
      input:
        upstream_output: "\${nodes.worker.output}"
    report:
      uuid: report
      type: script
      script: report.sh
      input:
        upstream_output: "\${nodes.sync.output}"
''';

    Future<PipelineEditorController> load(String yaml) async {
      final svc = _FakeEditorApiService()..stored = yaml;
      final ctrl = PipelineEditorController(
        service: svc,
        workspace: '/tmp/test',
        pipelineConfig: '.artalized/pipelines/dev.yaml',
      );
      addTearDown(ctrl.dispose);
      await ctrl.initialize();
      return ctrl;
    }

    test('AC-003: single inbound edge, existing downstream edges preserved',
        () async {
      final ctrl = await load(siblingsYaml);

      ctrl.addConnectedNode(
          sourceId: 'start', kind: DagNodeKind.agent);

      final newNode = ctrl.nodes.last;
      // Source keeps both prior downstream edges and gains exactly the new one.
      final fromStart =
          ctrl.edges.where((e) => e.source == 'start').map((e) => e.target);
      expect(fromStart, containsAll(['build', 'check', newNode.id]));
      expect(fromStart.length, 3);
      // The new node has exactly one inbound edge (from the source).
      final intoNew =
          ctrl.edges.where((e) => e.target == newNode.id).toList();
      expect(intoNew, hasLength(1));
      expect(intoNew.single.source, 'start');
    });

    test('AC-002: new node gets default name, empty config, and auto-selects',
        () async {
      final ctrl = await load(siblingsYaml);

      ctrl.addConnectedNode(sourceId: 'start', kind: DagNodeKind.script);

      final newNode = ctrl.nodes.last;
      // next_node_index was 3 -> the new node is index 4.
      expect(newNode.name, 'Script #4');
      expect(newNode.type, DagNodeKind.script);
      expect(newNode.contract, isNull);
      expect(newNode.script, isNull);
      // AC-002: auto-selected so the property panel surfaces its empty config.
      expect(ctrl.selectedNodeId, newNode.id);
    });

    test('AC-004: logic source attaches to its first-declared branch',
        () async {
      final ctrl = await load(logicYaml);

      ctrl.addConnectedNode(sourceId: 'gate', kind: DagNodeKind.script);

      final newNode = ctrl.nodes.last;
      expect(newNode.input, 'gate.approved');
      final edge = ctrl.edges.singleWhere((e) => e.target == newNode.id);
      expect(edge.source, 'gate');
      expect(edge.outputChannel, 'approved');
      // Existing branch consumers are untouched.
      expect(ctrl.edges.any((e) => e.target == 'approved'), isTrue);
      expect(ctrl.edges.any((e) => e.target == 'rejected'), isTrue);
    });

    test('AC-004: logic source with no branches yet falls back to output',
        () async {
      const bareLogicYaml = '''
pipeline:
  id: quick-add-bare-logic
  next_node_index: 2
  nodes:
    start:
      uuid: start
      type: start
      branch: main
    gate:
      uuid: gate
      type: agent_router
      contract: example-gate
      input:
        upstream_output: "\${nodes.start.output}"
''';
      final ctrl = await load(bareLogicYaml);

      ctrl.addConnectedNode(sourceId: 'gate', kind: DagNodeKind.script);

      final newNode = ctrl.nodes.last;
      expect(newNode.input, 'gate.output');
    });

    test('AC-005: fan-out node source attaches after the merge', () async {
      final ctrl = await load(fanOutYaml);

      ctrl.addConnectedNode(sourceId: 'regions', kind: DagNodeKind.script);

      final newNode = ctrl.nodes.last;
      expect(newNode.input, 'sync.output',
          reason: 'right-click on the fan-out adds a post-merge sibling');
      final edge = ctrl.edges.singleWhere((e) => e.target == newNode.id);
      expect(edge.source, 'sync');
    });

    test('AC-005: in-branch node source adds within the same branch',
        () async {
      final ctrl = await load(fanOutYaml);

      ctrl.addConnectedNode(sourceId: 'worker', kind: DagNodeKind.script);

      final newNode = ctrl.nodes.last;
      expect(newNode.input, 'worker.output',
          reason: 'right-click inside the branch stays in the fan-out scope');
      final edge = ctrl.edges.singleWhere((e) => e.target == newNode.id);
      expect(edge.source, 'worker');
    });

    test('quick-add is a single atomic undo entry', () async {
      final ctrl = await load(siblingsYaml);
      final nodeCountBefore = ctrl.nodes.length;
      final edgeCountBefore = ctrl.edges.length;

      ctrl.addConnectedNode(sourceId: 'start', kind: DagNodeKind.script);
      expect(ctrl.nodes.length, nodeCountBefore + 1);
      expect(ctrl.edges.length, edgeCountBefore + 1);

      ctrl.undo();
      expect(ctrl.nodes.length, nodeCountBefore);
      expect(ctrl.edges.length, edgeCountBefore);
    });

    test('unknown source id is a no-op', () async {
      final ctrl = await load(siblingsYaml);
      final nodeCountBefore = ctrl.nodes.length;

      ctrl.addConnectedNode(sourceId: 'nope', kind: DagNodeKind.script);

      expect(ctrl.nodes.length, nodeCountBefore);
    });

    test('new node id survives a removal without colliding', () async {
      final ctrl = await load(siblingsYaml);

      // siblingsYaml declares next_node_index 3 (start, build, check), so the
      // first quick-add takes id new_node_4.
      ctrl.addConnectedNode(sourceId: 'start', kind: DagNodeKind.script);
      final firstAdded = ctrl.nodes.last;
      expect(firstAdded.id, 'new_node_4');

      // Remove a node so the node COUNT drops below the monotonic index. A
      // count-based id would now recompute new_node_4 and collide.
      ctrl.removeNode('build');

      ctrl.addConnectedNode(sourceId: 'start', kind: DagNodeKind.script);
      final secondAdded = ctrl.nodes.last;

      final ids = ctrl.nodes.map((n) => n.id).toList();
      expect(ids.toSet(), hasLength(ids.length),
          reason: 'every node id stays unique after a removal + quick-add');
      expect(secondAdded.id, isNot(firstAdded.id),
          reason: 'id derives from the monotonic index, not the node count');
      // The new edge and the selection target the fresh node, unambiguously.
      expect(ctrl.selectedNodeId, secondAdded.id);
      expect(ctrl.edges.where((e) => e.target == secondAdded.id), hasLength(1));
    });
  });

  test('leaving the editor during a load, save or copy throws nothing', () async {
    const packConfig = 'reference:pipelines/example-fan-out-static.yaml';
    final actions = <Future<void> Function(PipelineEditorController)>[
      (editor) => editor.initialize(),
      (editor) => editor.save(),
      (editor) => editor.copyIntoWorkspace(),
    ];
    for (final action in actions) {
      final editor = PipelineEditorController(
        service: _FakeEditorApiService()
          ..stored = _sampleYaml
          ..failWriteForConfig = packConfig
          ..failWriteCode = packIsFirstPartyWriteErrorCode,
        workspace: '/tmp/test',
        pipelineConfig: packConfig,
        projectId: 'proj-1',
      );
      await editor.initialize();
      await editor.save();
      final pending = action(editor);
      editor.dispose();
      await expectLater(pending, completes);
    }
  });

  // REQ-UI-079: state-machine branches, path derivation, probe outcomes and
  // the negative cases (dismiss, no-code failure, no project id) for the
  // copy-into-workspace flow. These are deliberately NOT the AC evidence for
  // AC-001/AC-003 — a fake service cannot demonstrate a rendered banner or a
  // modal — see integration_test/req_ui_079_test.dart for that.
  group('REQ-UI-079 copy into workspace', () {
    const packConfig = 'reference:pipelines/example-fan-out-static.yaml';
    const copyTarget = '.artalized/pipelines/example-fan-out-static.yaml';

    late _FakeEditorApiService svc;
    late PipelineEditorController ctrl;

    setUp(() {
      svc = _FakeEditorApiService()
        ..stored = _sampleYaml
        ..failWriteForConfig = packConfig
        ..failWriteCode = packIsFirstPartyWriteErrorCode;
      ctrl = PipelineEditorController(
        service: svc,
        workspace: '/tmp/test',
        pipelineConfig: packConfig,
        projectId: 'proj-1',
      );
    });

    tearDown(() => ctrl.dispose());

    test(
        'refusal state: one banner (not two), offer available, target path '
        'derived', () async {
      await ctrl.initialize();
      await ctrl.save();

      expect(ctrl.firstPartyWriteRefusal, isNotNull);
      expect(
        ctrl.firstPartyWriteRefusal,
        contains("belongs to pack 'reference'"),
      );
      expect(ctrl.error, isNull,
          reason: 'the refusal replaces the generic error, not alongside it');
      expect(ctrl.canCopyIntoWorkspace, isTrue);
      expect(ctrl.workspaceCopyTargetPath, copyTarget);
    });

    test(
        'target-path derivation: a plain-path config and a nested pack '
        'relative path both reduce to the basename under '
        '.artalized/pipelines/', () async {
      final plainSvc = _FakeEditorApiService()
        ..stored = _sampleYaml
        ..failWriteForConfig = '.artalized/pipelines/subdir/plain.yaml'
        ..failWriteCode = packIsFirstPartyWriteErrorCode;
      final plainCtrl = PipelineEditorController(
        service: plainSvc,
        workspace: '/tmp/test',
        pipelineConfig: '.artalized/pipelines/subdir/plain.yaml',
        projectId: 'proj-1',
      );
      addTearDown(plainCtrl.dispose);
      await plainCtrl.initialize();
      await plainCtrl.save();
      expect(plainCtrl.workspaceCopyTargetPath,
          '.artalized/pipelines/plain.yaml');

      final nestedSvc = _FakeEditorApiService()
        ..stored = _sampleYaml
        ..failWriteForConfig = 'reference:pipelines/nested/thing.yaml'
        ..failWriteCode = packIsFirstPartyWriteErrorCode;
      final nestedCtrl = PipelineEditorController(
        service: nestedSvc,
        workspace: '/tmp/test',
        pipelineConfig: 'reference:pipelines/nested/thing.yaml',
        projectId: 'proj-1',
      );
      addTearDown(nestedCtrl.dispose);
      await nestedCtrl.initialize();
      await nestedCtrl.save();
      expect(nestedCtrl.workspaceCopyTargetPath,
          '.artalized/pipelines/thing.yaml');
    });

    test(
        'probe absent: an empty browse listing means the target does not '
        'exist; the browse is asked for (proj-1, .artalized/pipelines)',
        () async {
      await ctrl.initialize();
      await ctrl.save();
      svc.browseEntries = const [];

      final exists = (await ctrl.existingWorkspaceCopyTargets()).isNotEmpty;

      expect(exists, isFalse);
      expect(svc.browseCalls, contains(('proj-1', '.artalized/pipelines')));
    });

    test(
        'probe present: a same-named file entry means the target exists; a '
        'same-named dir entry does not', () async {
      await ctrl.initialize();
      await ctrl.save();

      svc.browseEntries = const [
        WorkspaceEntry(name: 'example-fan-out-static.yaml', kind: 'file'),
      ];
      expect((await ctrl.existingWorkspaceCopyTargets()).isNotEmpty, isTrue);

      svc.browseEntries = const [
        WorkspaceEntry(name: 'example-fan-out-static.yaml', kind: 'dir'),
      ];
      expect((await ctrl.existingWorkspaceCopyTargets()).isNotEmpty, isFalse);
    });

    test(
        'probe on a missing directory: a browse failure answers false, no '
        'rethrow', () async {
      await ctrl.initialize();
      await ctrl.save();
      svc.browseThrows = true;

      expect((await ctrl.existingWorkspaceCopyTargets()).isNotEmpty, isFalse);
    });

    test('copy writes the loaded content unchanged (AC-002)', () async {
      await ctrl.initialize();
      ctrl.updateNodeName('start', 'Renamed Start');
      await ctrl.save();
      final refusedYaml = svc.writes.last.$2;

      await ctrl.copyIntoWorkspace();

      expect(svc.writes.last.$1, copyTarget);
      expect(svc.writes.last.$2, refusedYaml,
          reason: 'the copy must carry exactly what Save would have written');
    });

    test(
        'retarget: pipelineConfig switches to the copy, dirty clears, the '
        'refusal clears, and a subsequent save lands on the copy with no '
        'refusal (AC-004)', () async {
      await ctrl.initialize();
      await ctrl.save();

      await ctrl.copyIntoWorkspace();

      expect(ctrl.pipelineConfig, copyTarget);
      expect(ctrl.dirty, isFalse);
      expect(ctrl.firstPartyWriteRefusal, isNull);
      expect(ctrl.retargetedToWorkspaceCopy, isTrue);

      final writesBefore = svc.writes.length;
      await ctrl.save();

      expect(svc.writes.length, writesBefore + 1);
      expect(svc.writes.last.$1, copyTarget);
      expect(ctrl.firstPartyWriteRefusal, isNull);
      expect(ctrl.error, isNull);
    });

    test(
        'dismiss: leaves only the one refused attempt, the pack address, and '
        'the state untouched (AC-005)', () async {
      await ctrl.initialize();
      await ctrl.save();
      final yamlBeforeDismiss = ctrl.yamlText;

      ctrl.dismissFirstPartyWriteRefusal();

      expect(svc.writes, hasLength(1));
      expect(ctrl.pipelineConfig, packConfig);
      expect(ctrl.yamlText, yamlBeforeDismiss);
      expect(ctrl.firstPartyWriteRefusal, isNull);
    });

    test(
        'copy failure is recoverable: error is set and the refusal stays so '
        'the offer can be retried', () async {
      await ctrl.initialize();
      await ctrl.save();
      // The workspace copy target itself now also fails to write.
      svc.failWriteForConfig = copyTarget;
      svc.failWriteCode = null;

      await ctrl.copyIntoWorkspace();

      expect(ctrl.error, isNotNull);
      expect(ctrl.firstPartyWriteRefusal, isNotNull,
          reason: 'the offer must stay so the user can retry the copy');
    });

    test(
        'an unrelated write failure (no code) raises no copy offer — the '
        'existing generic error banner path is preserved', () async {
      final noCodeSvc = _FakeEditorApiService()
        ..stored = _sampleYaml
        ..failWriteForConfig = '.artalized/pipelines/dev.yaml';
      final noCodeCtrl = PipelineEditorController(
        service: noCodeSvc,
        workspace: '/tmp/test',
        pipelineConfig: '.artalized/pipelines/dev.yaml',
        projectId: 'proj-1',
      );
      addTearDown(noCodeCtrl.dispose);
      await noCodeCtrl.initialize();

      await noCodeCtrl.save();

      expect(noCodeCtrl.firstPartyWriteRefusal, isNull);
      expect(noCodeCtrl.error, isNotNull);
    });

    test(
        'no project id: the copy offer is suppressed rather than '
        'half-working', () async {
      final noProjectCtrl = PipelineEditorController(
        service: svc,
        workspace: '/tmp/test',
        pipelineConfig: packConfig,
      );
      addTearDown(noProjectCtrl.dispose);
      await noProjectCtrl.initialize();

      await noProjectCtrl.save();

      expect(noProjectCtrl.firstPartyWriteRefusal, isNotNull);
      expect(noProjectCtrl.canCopyIntoWorkspace, isFalse);
    });
  });

  _reqUi077ControllerGroup();
}

// REQ-UI-077: the shape every shipped pipeline actually has -- `uuid:` on each
// node, `name:` on none. The pre-existing `_sampleYaml` hand-writes both fields
// on every node, so no controller test could observe the open-time rewrite.
// REQ-UI-077 bug-002: the number of genuine pipeline files the platform ships
// today (every `*.yaml` under `packs/`, `packs-dist/` and `demo/pipelines/`
// whose path contains `pipelines/`, excluding the `/tests/` scenario scripts).
// Asserted as a floor so the corpus can grow but never silently shrink.
const _shippedPipelineCorpusSize = 85;

const _canonicalNoNamesYaml = '''
pipeline:
  id: test-pipeline
  next_node_index: 2

  nodes:
    start:
      uuid: 6f1c0f5e-1a2b-4c3d-8e9f-0a1b2c3d4e5f
      type: start
      run_lane: main
    build:
      uuid: 7a2d1e6f-2b3c-4d4e-9f0a-1b2c3d4e5f60
      type: agent
      contract: build
      input:
        upstream_output: "\${nodes.start.output}"
''';

void _reqUi077ControllerGroup() {
  group('REQ-UI-077: opening a pipeline issues no write', () {
    // AC-001: a reader who opens and does not edit must leave the file
    // byte-identical. The fake service is the write boundary: writeCount stays
    // at zero and `stored` is unchanged, for every address class.
    Future<void> expectNoWriteOnOpen(String pipelineConfig) async {
      final service = _FakeEditorApiService();
      service.stored = _canonicalNoNamesYaml;
      final ctrl = PipelineEditorController(
        service: service,
        workspace: '/tmp/test',
        pipelineConfig: pipelineConfig,
      );
      addTearDown(ctrl.dispose);

      await ctrl.initialize();

      expect(ctrl.parseError, isNull);
      expect(ctrl.nodes, hasLength(2));
      expect(service.writeCount, 0,
          reason: 'opening $pipelineConfig must not write the file');
      expect(service.stored, _canonicalNoNamesYaml,
          reason: 'the file must stay byte-identical on disk');
    }

    test('AC-001: a workspace-owned pipeline is not rewritten on open',
        () async {
      await expectNoWriteOnOpen('.artalized/pipelines/dev.yaml');
    });

    test('AC-001: a pack-owned pipeline is not rewritten on open', () async {
      await expectNoWriteOnOpen(
          '.artalized/packs/reference/pipelines/example-hitl.yaml');
    });

    // AC-001 corpus at the controller boundary: each pipeline the platform
    // ships, opened through the real load path, must issue no write. Files are
    // read relative to the `ui/` package root (`Directory.current` during
    // `flutter test`).
    test('AC-001: no shipped pipeline is rewritten when opened',
        skip: platformCorpusSkip, () async {
      final roots = [
        Directory(platformCorpusPath('packs')),
        Directory(platformCorpusPath('packs-dist')),
        Directory(platformCorpusPath('demo/pipelines')),
      ].where((d) => d.existsSync());

      final shipped = [
        for (final root in roots)
          ...root
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.yaml'))
              .where((f) => f.path.contains('pipelines/'))
              // REQ-UI-077 bug-002: `demo/pipelines/development/tests/` holds
              // scenario scripts, not pipelines (no top-level `pipeline:`
              // key). Excluding them by construction keeps the corpus made of
              // files that must genuinely parse.
              .where((f) => !f.path.contains('/tests/')),
      ];
      // REQ-UI-077 bug-002: assert the corpus size so a glob that stops
      // matching cannot silently shrink the regression surface.
      expect(shipped.length, greaterThanOrEqualTo(_shippedPipelineCorpusSize),
          reason: 'the shipped-pipeline corpus shrank unexpectedly');

      // REQ-UI-077 bug-002: a file that fails to load must fail the test
      // rather than scoring a pass by issuing no write.
      final unparseable = <String>[];
      final rewritten = <String>[];
      for (final file in shipped) {
        final original = file.readAsStringSync();
        final service = _FakeEditorApiService();
        service.stored = original;
        final ctrl = PipelineEditorController(
          service: service,
          workspace: '/tmp/test',
          pipelineConfig: file.path,
        );
        await ctrl.initialize();
        final parseError = ctrl.parseError;
        ctrl.dispose();
        if (parseError != null) {
          unparseable.add('${file.path}: $parseError');
          continue;
        }
        if (service.writeCount != 0 || service.stored != original) {
          rewritten.add(file.path);
        }
      }

      expect(unparseable, isEmpty,
          reason: 'these shipped pipelines failed to parse: '
              '${unparseable.join(", ")}');
      expect(rewritten, isEmpty,
          reason: 'opening these rewrote them: ${rewritten.join(", ")}');
    });

    // AC-003: REQ-UI-025 is unchanged -- a genuinely legacy pipeline (no
    // `uuid:`) still migrates on open and the migration is still persisted.
    test('AC-003: a legacy pipeline is still migrated and saved on open',
        () async {
      final service = _FakeEditorApiService();
      service.stored = _legacyYaml;
      final ctrl = PipelineEditorController(
        service: service,
        workspace: '/tmp/test',
        pipelineConfig: '.artalized/pipelines/dev.yaml',
      );
      addTearDown(ctrl.dispose);

      await ctrl.initialize();

      expect(service.writeCount, 1);
      expect(service.stored, isNot(_legacyYaml));
      expect(service.stored, contains('uuid:'));
    });
  });

  // REQ-BUG-022 AC-002 seam: the server's resolved prefab kind reaches the
  // editor state, and a save never writes `type:` onto the prefab instance.
  group('REQ-BUG-022 prefab instance round trip', () {
    const prefabYaml = '''
pipeline:
  id: prefab-pipeline
  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
    translate:
      uuid: translate
      name: 'Translate'
      prefab: extended/translate
      input:
        upstream_output: "\${nodes.start.output}"
''';

    Future<(_FakeEditorApiService, PipelineEditorController)> open(
      Map<String, String> prefabTypes,
    ) async {
      final service = _FakeEditorApiService()
        ..stored = prefabYaml
        ..nextReadPrefabTypes = prefabTypes;
      final ctrl = PipelineEditorController(
        service: service,
        workspace: '/tmp/test',
        pipelineConfig: '.artalized/pipelines/dev.yaml',
      );
      addTearDown(ctrl.dispose);
      await ctrl.initialize();
      return (service, ctrl);
    }

    test('resolved kind is shown and save writes no type onto the prefab',
        () async {
      final (service, ctrl) = await open({'translate': 'script'});
      final node =
          ctrl.state!.nodes.firstWhere((n) => n.mapKey == 'translate');
      expect(node.type, DagNodeKind.script);

      // Re-parse after a YAML-text edit keeps the resolved kind.
      expect(ctrl.fromYaml(ctrl.toYaml()), isNull);
      expect(
        ctrl.state!.nodes.firstWhere((n) => n.mapKey == 'translate').type,
        DagNodeKind.script,
      );

      await ctrl.save();
      final saved = (loadYaml(service.writes.last.$2) as Map)['pipeline']
          ['nodes']['translate'] as Map;
      expect(saved.containsKey('type'), isFalse);
      expect(saved['prefab'], 'extended/translate');
    });

    test('without a resolved map the node loads as an unresolved prefab',
        () async {
      final (service, ctrl) = await open(const {});
      final node =
          ctrl.state!.nodes.firstWhere((n) => n.mapKey == 'translate');
      expect(node.prefabUnresolved, isTrue);

      await ctrl.save();
      final saved = (loadYaml(service.writes.last.$2) as Map)['pipeline']
          ['nodes']['translate'] as Map;
      expect(saved.containsKey('type'), isFalse);
    });
  });
}
