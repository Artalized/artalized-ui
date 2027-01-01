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

// REQ-UI-104 demo surface: the offline editor raises each error class the fix
// helper handles and the offline helper repairs it, so the demo build shows
// the full propose / approve / re-check loop without a server.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/demo/demo_editor_errors.dart';
import 'package:artalized_ui/src/demo/demo_fix_helper_api_service.dart';
import 'package:artalized_ui/src/editor/fix_helper_api_service.dart';
import 'package:artalized_ui/src/models/fix_helper.dart';
import 'package:flutter_test/flutter_test.dart';

const _noLatency = Duration.zero;

FixHelperRequest _request(
  FixHelperErrorClass errorClass,
  String message,
  String path, {
  String fieldHint = '',
}) =>
    FixHelperRequest(
      errorClass: errorClass,
      errorMessage: message,
      targetPath: path,
      fieldHint: fieldHint,
    );

Future<FixProposalReady> _nextProposal(Stream<FixHelperRunEvent> events) async =>
    (await events.firstWhere((event) => event is FixProposalReady))
        as FixProposalReady;

List<String> _fatalMessages(ReviewReport? report) => report!.findings
    .where((f) => f.severity == ReviewSeverity.fatal)
    .map((f) => f.message)
    .toList();

void main() {
  late DemoPipelineEditorApiService editor;
  late DemoFixHelperApiService helper;

  setUp(() {
    editor = DemoPipelineEditorApiService();
    helper = DemoFixHelperApiService(
        files: editor.workspaceFiles, latency: _noLatency);
  });

  test('the helper is offered in the demo project only', () async {
    expect(await helper.findHelperPipelineId('demo-project'),
        demoFixHelperPipelineId);
    expect(await helper.findHelperPipelineId('demo-project-sandbox'), isNull);
  });

  group('schema validation', () {
    test('saving the example is refused with the real message', () async {
      final yaml = editor.workspaceFiles[demoSchemaExamplePath]!;
      await expectLater(
        editor.writePipeline('/demo', demoSchemaExamplePath, yaml),
        throwsA(isA<PipelineEditorApiException>()
            .having((e) => e.message, 'message', demoSchemaMessage)
            .having((e) => e.code, 'code', isNull)),
      );
    });

    test('approving the proposal writes the fix and validation then passes',
        () async {
      final runId = await helper.start(
          demoFixHelperPipelineId,
          _request(FixHelperErrorClass.schemaValidation, demoSchemaMessage,
              demoSchemaExamplePath));
      final events = helper.watch(runId).asBroadcastStream();
      final ready = await _nextProposal(events);

      expect(ready.proposal.diff, contains('-    tags: null'));
      expect(ready.proposal.diff, contains('+    tags: []'));
      expect(editor.workspaceFiles[demoSchemaExamplePath],
          contains('tags: null'),
          reason: 'nothing is written before approval');

      final applied = events.firstWhere((e) => e is FixApplied);
      await helper.approve(runId, ready.nodeRunId);
      expect(await applied, isA<FixApplied>());

      final fixed = editor.workspaceFiles[demoSchemaExamplePath]!;
      final result = await editor.validatePipeline(
          '/demo', demoSchemaExamplePath, fixed);
      expect(result.valid, isTrue);
    });

    test('the non-clearing example applies but is still rejected', () async {
      final runId = await helper.start(
          demoFixHelperPipelineId,
          _request(FixHelperErrorClass.schemaValidation,
              '$demoSchemaMessage $demoNonClearingMarker',
              demoNonClearingExamplePath));
      final events = helper.watch(runId).asBroadcastStream();
      final ready = await _nextProposal(events);
      final applied = events.firstWhere((e) => e is FixApplied);
      await helper.approve(runId, ready.nodeRunId);
      await applied;

      final after = editor.workspaceFiles[demoNonClearingExamplePath]!;
      expect(after, contains('DEMO-NONCLEARING-NEW'));
      final result = await editor.validatePipeline(
          '/demo', demoNonClearingExamplePath, after);
      expect(result.valid, isFalse);
    });
  });

  group('review findings', () {
    test('the edge example reports both fatal findings until fixed', () async {
      final yaml = editor.workspaceFiles[demoEdgeExamplePath]!;
      final before = await editor.reviewPipeline('/demo', demoEdgeExamplePath);
      expect(_fatalMessages(before), [demoEdgeMessage, demoMappingMessage]);
      expect(yaml, contains('nodes.ghost.output'));
    });

    test('approving the edge fix clears its finding and not the mapping one',
        () async {
      final runId = await helper.start(
          demoFixHelperPipelineId,
          _request(FixHelperErrorClass.invalidEdgeTarget, demoEdgeMessage,
              demoEdgeExamplePath,
              fieldHint: 'fix-helper-edge-example'));
      final events = helper.watch(runId).asBroadcastStream();
      final ready = await _nextProposal(events);
      final applied = events.firstWhere((e) => e is FixApplied);
      await helper.approve(runId, ready.nodeRunId);
      await applied;

      final after = await editor.reviewPipeline('/demo', demoEdgeExamplePath);
      expect(_fatalMessages(after), [demoMappingMessage]);
    });

    test('approving the mapping fix makes the file valid JSON', () async {
      final runId = await helper.start(
          demoFixHelperPipelineId,
          _request(FixHelperErrorClass.malformedMappingJson,
              demoMappingMessage, demoMappingPath));
      final events = helper.watch(runId).asBroadcastStream();
      final ready = await _nextProposal(events);
      final applied = events.firstWhere((e) => e is FixApplied);
      await helper.approve(runId, ready.nodeRunId);
      await applied;

      final after = await editor.reviewPipeline('/demo', demoEdgeExamplePath);
      expect(_fatalMessages(after), [demoEdgeMessage]);
    });
  });

  group('edit and cancel', () {
    test('an edit loops back to a re-opened proposal carrying the edit',
        () async {
      final runId = await helper.start(
          demoFixHelperPipelineId,
          _request(FixHelperErrorClass.schemaValidation, demoSchemaMessage,
              demoSchemaExamplePath));
      final events = helper.watch(runId).asBroadcastStream();
      final first = await _nextProposal(events);
      final reopened = events
          .where((e) => e is FixProposalReady)
          .cast<FixProposalReady>()
          .first;

      await helper.submitEdit(runId, first.nodeRunId, 'pipeline:\n  id: x\n');
      final second = await reopened;

      expect(second.proposal.edited, isTrue);
      expect(second.proposal.proposedContent, 'pipeline:\n  id: x\n');
      expect(editor.workspaceFiles[demoSchemaExamplePath],
          contains('tags: null'));
    });

    test('cancel ends the run and writes nothing', () async {
      final before = Map<String, String>.of(editor.workspaceFiles);
      final runId = await helper.start(
          demoFixHelperPipelineId,
          _request(FixHelperErrorClass.schemaValidation, demoSchemaMessage,
              demoSchemaExamplePath));
      final events = helper.watch(runId).asBroadcastStream();
      final ready = await _nextProposal(events);
      final cancelled = events.firstWhere((e) => e is FixRunCancelled);

      await helper.cancel(runId);
      await helper.approve(runId, ready.nodeRunId);

      expect(await cancelled, isA<FixRunCancelled>());
      expect(editor.workspaceFiles, before);
    });
  });
}
