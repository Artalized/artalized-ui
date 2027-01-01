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

import '../editor/fix_helper_api_service.dart';
import '../editor/fix_helper_diff.dart';
import '../models/fix_helper.dart';
import 'demo_editor_errors.dart';

// REQ-UI-104: the offline stand-in for the `editor-fix-helper` pack pipeline.
// It answers each error class with the same canned fix the pipeline's mock
// propose step gives (packs/artalized/mock-workflows/fix-helper-propose.yaml),
// holds the proposal until the user decides, loops an edit back to a re-opened
// proposal, and on approval writes straight into the files the demo editor
// serves. Nothing is written before approval, and a cancel writes nothing.

const String _demoGateNodeRunId = 'demo-fix-helper-gate';
const Duration _demoLatency = Duration(milliseconds: 400);

class DemoFixHelperApiService implements FixHelperApiService {
  DemoFixHelperApiService({
    required Map<String, String> files,
    Duration latency = _demoLatency,
  })  : _files = files,
        _latency = latency;

  final Map<String, String> _files;
  final Duration _latency;
  final Map<String, _DemoRun> _runs = {};
  int _runCounter = 0;

  @override
  Future<String?> findHelperPipelineId(String projectId) async =>
      projectId == 'demo-project' ? demoFixHelperPipelineId : null;

  @override
  Future<String> start(String pipelineId, FixHelperRequest request) async {
    final runId = 'demo-fix-run-${++_runCounter}';
    _runs[runId] = _DemoRun(request);
    return runId;
  }

  @override
  Stream<FixHelperRunEvent> watch(String runId) {
    final run = _runs[runId];
    if (run == null) {
      return Stream.value(const FixRunFailed('Unknown demo run'));
    }
    run.events = StreamController<FixHelperRunEvent>(
      onListen: () => _emitProposal(run),
    );
    return run.events.stream;
  }

  @override
  Future<void> approve(String runId, String nodeRunId) async {
    final run = _runs[runId];
    if (run == null || run.finished) return;
    final proposal = _proposalFor(run);
    await Future<void>.delayed(_latency);
    if (run.finished) return;
    _files[proposal.file] = proposal.proposedContent;
    _finish(run, FixApplied(FixApplyOutcome(applied: true, file: proposal.file)));
  }

  @override
  Future<void> submitEdit(
      String runId, String nodeRunId, String editedContent) async {
    final run = _runs[runId];
    if (run == null || run.finished) return;
    run.editedContent = editedContent;
    _emitProposal(run);
  }

  @override
  Future<void> cancel(String runId) async {
    final run = _runs[runId];
    if (run == null || run.finished) return;
    _finish(run, const FixRunCancelled());
  }

  void _emitProposal(_DemoRun run) {
    unawaited(Future<void>.delayed(_latency, () {
      if (run.finished) return;
      run.events.add(FixProposalReady(
        proposal: _proposalFor(run),
        nodeRunId: _demoGateNodeRunId,
      ));
    }));
  }

  void _finish(_DemoRun run, FixHelperRunEvent event) {
    run.finished = true;
    run.events.add(event);
    unawaited(run.events.close());
  }

  FixProposal _proposalFor(_DemoRun run) {
    final request = run.request;
    final onDisk = _files[request.targetPath] ?? '';
    final base = request.document.isNotEmpty ? request.document : onDisk;
    final fix = _cannedFix(request);
    final edited = run.editedContent;
    final proposed = edited ?? _replaceOnce(base, fix.old, fix.replacement);
    return FixProposal(
      errorClass: request.errorClass.wireValue,
      error: request.errorMessage,
      file: request.targetPath,
      field: fix.field,
      summary: edited == null ? fix.summary : 'Your edited fix',
      rationale: edited == null
          ? fix.rationale
          : 'The proposal now carries the text you submitted.',
      diff: demoUnifiedDiff(request.targetPath, base, proposed),
      writeDiff: demoUnifiedDiff(request.targetPath, onDisk, proposed),
      proposedContent: proposed,
      baseSha256: 'demo',
      edited: edited != null,
    );
  }

  _CannedFix _cannedFix(FixHelperRequest request) {
    switch (request.errorClass) {
      case FixHelperErrorClass.schemaValidation:
        if (request.errorMessage.contains(demoNonClearingMarker)) {
          return const _CannedFix(
            field: 'pipeline.demo',
            summary: 'Rename a marker token (does not clear the error)',
            rationale: 'Deliberately edits a marker without clearing the '
                'reported error, so the editor\'s re-check still reports it.',
            old: 'DEMO-NONCLEARING-OLD',
            replacement: 'DEMO-NONCLEARING-NEW',
          );
        }
        return const _CannedFix(
          field: 'pipeline.variables.tags',
          summary: 'Replace the null value with an empty list',
          rationale: 'The schema requires an array here; an empty list '
              'satisfies it without inventing content.',
          old: 'tags: null',
          replacement: 'tags: []',
        );
      case FixHelperErrorClass.malformedMappingJson:
        return const _CannedFix(
          field: 'mapping.json',
          summary: 'Remove the trailing comma that makes the JSON malformed',
          rationale: 'A trailing comma before the closing brace is not valid '
              'JSON.',
          old: ',\n}',
          replacement: '\n}',
        );
      case FixHelperErrorClass.invalidEdgeTarget:
        return const _CannedFix(
          field: 'pipeline.nodes.finish.input.upstream_output',
          summary: 'Point the reference at the start node',
          rationale: 'The reference names a node that does not exist; the '
              'start node is the nearest valid producer.',
          old: '\${nodes.ghost.output}',
          replacement: '\${nodes.begin.output}',
        );
      case FixHelperErrorClass.readOnlyPack:
        return const _CannedFix(
          field: 'pipeline',
          summary: 'No change proposed for the read-only pack copy',
          rationale: 'The editable copy is already in place; no content '
              'change is needed to clear this error.',
          old: '',
          replacement: '',
        );
    }
  }

  String _replaceOnce(String text, String old, String replacement) =>
      old.isEmpty || !text.contains(old)
          ? text
          : text.replaceFirst(old, replacement);
}

class _DemoRun {
  _DemoRun(this.request);

  final FixHelperRequest request;
  late StreamController<FixHelperRunEvent> events;
  String? editedContent;
  bool finished = false;
}

class _CannedFix {
  const _CannedFix({
    required this.field,
    required this.summary,
    required this.rationale,
    required this.old,
    required this.replacement,
  });

  final String field;
  final String summary;
  final String rationale;
  final String old;
  final String replacement;
}

/// The unified diff of one demo file, as one hunk; empty when nothing changed.
String demoUnifiedDiff(String file, String before, String after) {
  final lines = lineDiff(before, after);
  if (lines.every((line) => line.kind == DiffLineKind.context)) return '';
  final beforeCount =
      lines.where((l) => l.kind != DiffLineKind.added).length;
  final afterCount =
      lines.where((l) => l.kind != DiffLineKind.removed).length;
  final body = lines.map((line) => switch (line.kind) {
        DiffLineKind.added => '+${line.text}',
        DiffLineKind.removed => '-${line.text}',
        _ => ' ${line.text}',
      });
  return [
    '--- a/$file',
    '+++ b/$file',
    '@@ -1,$beforeCount +1,$afterCount @@',
    ...body,
  ].join('\n');
}
