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

import 'package:artalized_ui/src/editor/fix_helper_api_service.dart';
import 'package:artalized_ui/src/editor/fix_helper_controller.dart';
import 'package:artalized_ui/src/editor/fix_helper_diff.dart';
import 'package:artalized_ui/src/editor/fix_helper_preferences.dart';
import 'package:artalized_ui/src/editor/fix_helper_requests.dart';
import 'package:artalized_ui/src/editor/pipeline_editor_api_service.dart';
import 'package:artalized_ui/src/editor/pipeline_editor_controller.dart';
import 'package:artalized_ui/src/models/fix_helper.dart';
import 'package:artalized_ui/src/models/review_report.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _yaml = '''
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

class _EditorService extends Fake implements PipelineEditorApiService {
  String stored = _yaml;
  PipelineValidationResult validation =
      const PipelineValidationResult(valid: true);
  ReviewReport? report = const ReviewReport(
      rootPipeline: 'p', pipelinesVisited: [], findings: [], fatalCount: 0, warningCount: 0, infoCount: 0);
  final List<(String, String)> writes = [];
  final List<String> validated = [];
  int readCount = 0;
  bool readOnly = false;

  @override
  Future<PipelineReadResult> readPipeline(String w, String c) async {
    readCount++;
    return PipelineReadResult(yaml: stored, readOnly: readOnly);
  }

  @override
  Future<String?> writePipeline(String w, String c, String yaml) async {
    writes.add((c, yaml));
    stored = yaml;
    return null;
  }

  // REQ-UI-107: copyIntoWorkspace copies the pack's bindings before it
  // writes the pipeline; this pack ships none.
  @override
  Future<List<BindingCopyTarget>> bindingCopyTargets(String w, String c) async =>
      const <BindingCopyTarget>[];

  @override
  Future<List<String>> copyBindings(String w, String c) async => const <String>[];

  @override
  Future<PipelineValidationResult> validatePipeline(
      String w, String c, String yaml) async {
    validated.add(yaml);
    return validation;
  }

  @override
  Future<ReviewReport?> reviewPipeline(String w, String c) async => report;
}

class _HelperService implements FixHelperApiService {
  final events = StreamController<FixHelperRunEvent>();
  final List<String> calls = [];
  Object? startError;

  @override
  Future<String?> findHelperPipelineId(String projectId) async => 'helper';

  @override
  Future<String> start(String pipelineId, FixHelperRequest request) async {
    calls.add('start');
    if (startError != null) throw startError!;
    return 'run-1';
  }

  @override
  Stream<FixHelperRunEvent> watch(String runId) => events.stream;

  @override
  Future<void> approve(String runId, String nodeRunId) async =>
      calls.add('approve:$nodeRunId');

  @override
  Future<void> submitEdit(String runId, String nodeRunId, String content) async =>
      calls.add('edit:$content');

  @override
  Future<void> cancel(String runId) async => calls.add('cancel');
}

const _proposal = FixProposal(
  errorClass: 'schema_validation',
  error: 'Schema validation failed: bad',
  file: 'a.yaml',
  field: '',
  summary: 'fix it',
  rationale: 'because',
  diff: '-a\n+b',
  writeDiff: '-a\n+b',
  proposedContent: 'b',
  baseSha256: 'x',
  edited: false,
);

Future<void> _pump() => Future<void>.delayed(Duration.zero);

void main() {
  late _EditorService editorService;
  late PipelineEditorController editor;
  late _HelperService helperService;
  late FixHelperController helper;

  setUp(() async {
    editorService = _EditorService();
    editor = PipelineEditorController(
        service: editorService,
        workspace: '/w',
        pipelineConfig: '.artalized/pipelines/dev.yaml');
    await editor.initialize();
    helperService = _HelperService();
    helper = FixHelperController(
        service: helperService, pipelineId: 'helper', editor: editor);
  });

  tearDown(() {
    helper.dispose();
    editor.dispose();
  });

  FixHelperRequest schemaRequest() => const FixHelperRequest(
        errorClass: FixHelperErrorClass.schemaValidation,
        errorMessage: 'Schema validation failed: bad',
        targetPath: '.artalized/pipelines/dev.yaml',
        document: _yaml,
      );

  Future<void> reachProposal(FixHelperRequest request,
      {String category = ''}) async {
    await helper.open(request, findingCategory: category);
    helperService.events
        .add(const FixProposalReady(proposal: _proposal, nodeRunId: 'n1'));
    await _pump();
  }

  group('FixHelperController', () {
    test('nothing starts until open is called', () async {
      expect(helper.state, FixHelperState.idle);
      expect(helperService.calls, isEmpty);
    });

    test('open starts a run and reaches proposalReady with the buffer seeded',
        () async {
      await reachProposal(schemaRequest());
      expect(helper.state, FixHelperState.proposalReady);
      expect(helper.editedContent, 'b');
      expect(helperService.calls, ['start']);
    });

    test('cancel while a proposal is pending writes nothing', () async {
      await reachProposal(schemaRequest());
      await helper.cancel();
      expect(helper.state, FixHelperState.cancelled);
      expect(helperService.calls, ['start', 'cancel']);
      expect(editorService.writes, isEmpty);
    });

    test('submitEdit sends the edit buffer and re-opens on the new proposal',
        () async {
      await reachProposal(schemaRequest());
      helper.updateEditedContent('edited');
      await helper.submitEdit();
      expect(helperService.calls.last, 'edit:edited');
      expect(helper.state, FixHelperState.proposing);
      helperService.events.add(const FixProposalReady(
          proposal: _proposal, nodeRunId: 'n2'));
      await _pump();
      expect(helper.state, FixHelperState.proposalReady);
    });

    test('schema fix reports resolved only when pipeline.validate passes',
        () async {
      await reachProposal(schemaRequest());
      await helper.approve();
      expect(helperService.calls.last, 'approve:n1');
      helperService.events
          .add(const FixApplied(FixApplyOutcome(applied: true, file: 'a.yaml')));
      await _pump();
      await _pump();
      expect(helper.state, FixHelperState.resolved);
      expect(editorService.validated, isNotEmpty);
    });

    test('schema fix that still fails is notResolved with the new message',
        () async {
      editorService.validation = const PipelineValidationResult(
          valid: false, message: 'Schema validation failed: still bad');
      await reachProposal(schemaRequest());
      await helper.approve();
      helperService.events
          .add(const FixApplied(FixApplyOutcome(applied: true, file: 'a.yaml')));
      await _pump();
      await _pump();
      expect(helper.state, FixHelperState.notResolved);
      expect(helper.message, 'Schema validation failed: still bad');
    });

    test('edge fix is notResolved while the same fatal finding remains',
        () async {
      const finding = ReviewFinding(
        severity: ReviewSeverity.fatal,
        category: 'broken-reference',
        message: "node 'a' references unknown node 'zz'",
        path: 'pipeline.nodes.a',
        nodeId: 'a',
      );
      editorService.report = const ReviewReport(
          rootPipeline: 'p', pipelinesVisited: [],
          findings: [finding],
          fatalCount: 1,
          warningCount: 0,
          infoCount: 0);
      final request = fixHelperRequestForFinding(finding,
          pipelineConfig: '.artalized/pipelines/dev.yaml')!;
      await reachProposal(request, category: finding.category);
      await helper.approve();
      helperService.events
          .add(const FixApplied(FixApplyOutcome(applied: true, file: 'a.yaml')));
      await _pump();
      await _pump();
      await _pump();
      expect(helper.state, FixHelperState.notResolved);

      editorService.report = const ReviewReport(
          rootPipeline: 'p', pipelinesVisited: [], findings: [], fatalCount: 0, warningCount: 0, infoCount: 0);
    });

    test('an unavailable review is never reported as resolved', () async {
      editorService.report = null;
      const request = FixHelperRequest(
        errorClass: FixHelperErrorClass.invalidEdgeTarget,
        errorMessage: 'm',
        targetPath: '.artalized/pipelines/dev.yaml',
        fieldHint: 'a',
      );
      await reachProposal(request);
      await helper.approve();
      helperService.events
          .add(const FixApplied(FixApplyOutcome(applied: true, file: 'f')));
      await _pump();
      await _pump();
      await _pump();
      expect(helper.state, FixHelperState.notResolved);
    });

    test('a failed start surfaces as failed', () async {
      helperService.startError = FixHelperApiException('boom');
      await helper.open(schemaRequest());
      expect(helper.state, FixHelperState.failed);
      expect(helper.message, 'boom');
    });

    test('a run failure event surfaces as failed', () async {
      await reachProposal(schemaRequest());
      helperService.events.add(const FixRunFailed('target changed'));
      await _pump();
      expect(helper.state, FixHelperState.failed);
      expect(helper.message, 'target changed');
    });
  });

  group('PipelineEditorController.copyIntoWorkspace(content)', () {
    test('writes the supplied content, byte for byte, to the copy', () async {
      final service = _EditorService()..readOnly = true;
      final readOnlyEditor = PipelineEditorController(
        service: service,
        workspace: '/w',
        pipelineConfig: 'reference:pipelines/demo.yaml',
        projectId: 'proj',
      );
      await readOnlyEditor.initialize();
      expect(readOnlyEditor.canCopyIntoWorkspace, isTrue);
      final baseline = readOnlyEditor.baselineText!;

      await readOnlyEditor.copyIntoWorkspace(content: baseline);

      expect(service.writes.single.$1, '.artalized/pipelines/demo.yaml');
      expect(service.writes.single.$2, baseline);
      expect(readOnlyEditor.pipelineConfig, '.artalized/pipelines/demo.yaml');
      expect(readOnlyEditor.readOnly, isFalse);
      readOnlyEditor.dispose();
    });
  });

  group('request mapping', () {
    test('schema failure maps only for the save-time rejection', () {
      final ok = fixHelperRequestForSchemaError(
        PipelineEditorApiException('Schema validation failed: x'),
        pipelineConfig: 'p.yaml',
        document: 'doc',
      );
      expect(ok!.errorClass, FixHelperErrorClass.schemaValidation);
      expect(ok.targetPath, 'p.yaml');
      expect(ok.document, 'doc');
      expect(
        fixHelperRequestForSchemaError(PipelineEditorApiException('other'),
            pipelineConfig: 'p.yaml', document: 'doc'),
        isNull,
      );
      expect(
        fixHelperRequestForSchemaError(null,
            pipelineConfig: 'p.yaml', document: 'doc'),
        isNull,
      );
    });

    test('llm_model_mapping.json finding targets the artalized mapping file',
        () {
      const finding = ReviewFinding(
        severity: ReviewSeverity.fatal,
        category: 'validation',
        message: 'Invalid llm_model_mapping.json: Expecting value',
        path: 'pipeline',
      );
      final request =
          fixHelperRequestForFinding(finding, pipelineConfig: 'p.yaml')!;
      expect(request.errorClass, FixHelperErrorClass.malformedMappingJson);
      expect(request.targetPath, '.artalized/llm_model_mapping.json');
      expect(request.document, isEmpty);
    });

    test('broken-reference finding maps to an edge target request', () {
      const finding = ReviewFinding(
        severity: ReviewSeverity.fatal,
        category: 'broken-reference',
        message: "node 'a' references unknown node 'zz'",
        path: 'pipeline.nodes.a',
        nodeId: 'a',
      );
      final request =
          fixHelperRequestForFinding(finding, pipelineConfig: 'p.yaml')!;
      expect(request.errorClass, FixHelperErrorClass.invalidEdgeTarget);
      expect(request.targetPath, 'p.yaml');
      expect(request.fieldHint, 'a');
      expect(request.document, isEmpty);
    });

    test('non-fatal and unrelated findings are not handled', () {
      const warning = ReviewFinding(
        severity: ReviewSeverity.warning,
        category: 'broken-reference',
        message: 'references unknown node',
        path: 'x',
      );
      const other = ReviewFinding(
        severity: ReviewSeverity.fatal,
        category: 'cycle',
        message: 'cycle detected',
        path: 'x',
      );
      expect(fixHelperRequestForFinding(warning, pipelineConfig: 'p'), isNull);
      expect(fixHelperRequestForFinding(other, pipelineConfig: 'p'), isNull);
    });

    test('read-only pack request carries the copy target and document', () {
      final request = fixHelperRequestForReadOnlyPack(
        message: 'read-only',
        copyTargetPath: '.artalized/pipelines/d.yaml',
        document: 'doc',
      );
      expect(request.errorClass, FixHelperErrorClass.readOnlyPack);
      expect(request.targetPath, '.artalized/pipelines/d.yaml');
      expect(request.document, 'doc');
    });
  });

  group('diff', () {
    test('parseUnifiedDiff drops file headers and classifies lines', () {
      final lines =
          parseUnifiedDiff('--- a\n+++ b\n@@ -1 +1 @@\n-old\n+new\n same\n');
      expect(lines, [
        const DiffLine(DiffLineKind.hunk, '@@ -1 +1 @@'),
        const DiffLine(DiffLineKind.removed, 'old'),
        const DiffLine(DiffLineKind.added, 'new'),
        const DiffLine(DiffLineKind.context, 'same'),
      ]);
    });

    test('lineDiff marks changed lines and keeps shared context', () {
      expect(lineDiff('a\nb\nc', 'a\nx\nc'), [
        const DiffLine(DiffLineKind.context, 'a'),
        const DiffLine(DiffLineKind.removed, 'b'),
        const DiffLine(DiffLineKind.added, 'x'),
        const DiffLine(DiffLineKind.context, 'c'),
      ]);
    });

    test('lineDiff handles empty sides', () {
      expect(lineDiff('', 'a'), [const DiffLine(DiffLineKind.added, 'a')]);
      expect(lineDiff('a', ''), [const DiffLine(DiffLineKind.removed, 'a')]);
      expect(lineDiff('', ''), isEmpty);
    });
  });

  group('FixHelperPreferences', () {
    test('defaults to on and persists a change', () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = FixHelperPreferences();
      expect(await preferences.load(), isTrue);
      await preferences.save(false);
      expect(await preferences.load(), isFalse);
    });
  });
}
