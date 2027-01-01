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

import 'package:flutter/foundation.dart';

import '../models/fix_helper.dart';
import '../models/review_report.dart';
import 'fix_helper_api_service.dart';
import 'pipeline_editor_controller.dart';

// REQ-UI-104: drives one fix-helper session. It is a supervision layer only:
// every proposal and every write goes through the `editor-fix-helper` pack
// pipeline over the public API. A run starts only from an explicit [open]
// call (AC-005) and the controller listens to nothing in the editor.

enum FixHelperState {
  idle,
  starting,
  proposing,
  proposalReady,
  applying,
  revalidating,
  resolved,
  notResolved,
  failed,
  cancelled,
  unavailable,
}

class FixHelperController extends ChangeNotifier {
  FixHelperController({
    required FixHelperApiService service,
    required this.pipelineId,
    required PipelineEditorController editor,
  })  : _service = service,
        _editor = editor;

  final FixHelperApiService _service;
  final PipelineEditorController _editor;
  final String pipelineId;

  FixHelperState _state = FixHelperState.idle;
  FixHelperRequest? _request;
  String _findingCategory = '';
  FixProposal? _proposal;
  String _editedContent = '';
  String? _runId;
  String? _nodeRunId;
  String? _message;
  StreamSubscription<FixHelperRunEvent>? _subscription;
  bool _disposed = false;

  FixHelperState get state => _state;
  FixHelperRequest? get request => _request;
  FixProposal? get proposal => _proposal;
  String get editedContent => _editedContent;

  /// The failure reason, or the re-check's own message when the fix applied
  /// but the error is still reported.
  String? get message => _message;

  /// True while a run exists that has not reached a terminal state.
  bool get active => switch (_state) {
        FixHelperState.starting ||
        FixHelperState.proposing ||
        FixHelperState.proposalReady ||
        FixHelperState.applying ||
        FixHelperState.revalidating =>
          true,
        _ => false,
      };

  /// Starts a run for [request]. [findingCategory] is the review finding's
  /// category, used to recognise the same finding after the apply.
  Future<void> open(FixHelperRequest request,
      {String findingCategory = ''}) async {
    if (active) return;
    _request = request;
    _findingCategory = findingCategory;
    _proposal = null;
    _editedContent = '';
    _message = null;
    _runId = null;
    _nodeRunId = null;
    _transition(FixHelperState.starting);
    try {
      final runId = await _service.start(pipelineId, request);
      if (_disposed) return;
      _runId = runId;
      if (_state == FixHelperState.cancelled) {
        await _cancelRun(runId);
        return;
      }
      _transition(FixHelperState.proposing);
      _subscription = _service.watch(runId).listen(
            (event) => unawaited(_onEvent(event)),
            onError: (Object error) => _fail(error.toString()),
          );
    } catch (error) {
      _fail(error is FixHelperApiException ? error.message : '$error');
    }
  }

  /// Updates the edit buffer behind the panel's Edit mode.
  void updateEditedContent(String content) {
    if (_state != FixHelperState.proposalReady) return;
    _editedContent = content;
    notifyListeners();
  }

  /// Approves the open proposal; the pipeline then writes it.
  Future<void> approve() async {
    final runId = _runId;
    final nodeRunId = _nodeRunId;
    if (_state != FixHelperState.proposalReady ||
        runId == null ||
        nodeRunId == null) {
      return;
    }
    _transition(FixHelperState.applying);
    try {
      await _service.approve(runId, nodeRunId);
    } catch (error) {
      _fail(_describe(error));
    }
  }

  /// Submits the edit buffer; the gate re-opens on the edited proposal.
  Future<void> submitEdit() async {
    final runId = _runId;
    final nodeRunId = _nodeRunId;
    if (_state != FixHelperState.proposalReady ||
        runId == null ||
        nodeRunId == null) {
      return;
    }
    _transition(FixHelperState.proposing);
    try {
      await _service.submitEdit(runId, nodeRunId, _editedContent);
    } catch (error) {
      _fail(_describe(error));
    }
  }

  /// Reject and abandon both land here: the run is cancelled and nothing is
  /// written (AC-002). A no-op once the apply has begun or the run is over.
  Future<void> cancel() async {
    if (_state != FixHelperState.starting &&
        _state != FixHelperState.proposing &&
        _state != FixHelperState.proposalReady) {
      return;
    }
    final runId = _runId;
    _transition(FixHelperState.cancelled);
    await _subscription?.cancel();
    _subscription = null;
    if (runId != null) await _cancelRun(runId);
  }

  /// Returns a finished session to idle so the next [open] starts clean.
  void reset() {
    if (active) return;
    _state = FixHelperState.idle;
    _message = null;
    notifyListeners();
  }

  Future<void> _cancelRun(String runId) async {
    try {
      await _service.cancel(runId);
    } catch (_) {
      // The run is abandoned either way; nothing was written.
    }
  }

  Future<void> _onEvent(FixHelperRunEvent event) async {
    if (_disposed || _state == FixHelperState.cancelled) return;
    switch (event) {
      case FixProposalReady():
        _proposal = event.proposal;
        _nodeRunId = event.nodeRunId;
        _editedContent = event.proposal.proposedContent;
        _transition(FixHelperState.proposalReady);
      case FixApplied():
        await _revalidate();
      case FixRunFailed():
        _fail(event.reason);
      case FixRunCancelled():
        _transition(FixHelperState.cancelled);
    }
  }

  // AC-004: reload what is on disk, then re-run the check that raised the
  // error. "Resolved" is reported only when that check passes.
  Future<void> _revalidate() async {
    final request = _request;
    if (request == null) return;
    _transition(FixHelperState.revalidating);
    try {
      if (request.targetPath == _editor.pipelineConfig) {
        await _editor.initialize();
      }
      final stillReported = await _stillReported(request);
      if (_disposed) return;
      _message = stillReported;
      _transition(stillReported == null
          ? FixHelperState.resolved
          : FixHelperState.notResolved);
    } catch (error) {
      _fail('Fix applied, but it could not be re-checked: ${_describe(error)}');
    }
  }

  /// The message the original check still reports, or null when it passes.
  Future<String?> _stillReported(FixHelperRequest request) async {
    switch (request.errorClass) {
      case FixHelperErrorClass.schemaValidation:
        final result = await _editor.validateCurrentDocument();
        return result.valid
            ? null
            : (result.message ?? 'Schema validation still fails.');
      case FixHelperErrorClass.readOnlyPack:
        await _editor.runReview();
        return _editor.pipelineConfig == request.targetPath &&
                !_editor.readOnly
            ? null
            : 'The workspace copy is not the active editable document.';
      case FixHelperErrorClass.malformedMappingJson:
      case FixHelperErrorClass.invalidEdgeTarget:
        await _editor.runReview();
        final report = _editor.reviewReport;
        if (report == null) {
          return 'The review could not be re-run, so the fix is unverified.';
        }
        return _remainingFinding(report, request)?.message;
    }
  }

  ReviewFinding? _remainingFinding(
      ReviewReport report, FixHelperRequest request) {
    for (final finding in report.findings) {
      if (finding.severity != ReviewSeverity.fatal) continue;
      final sameMessage = finding.message == request.errorMessage;
      final sameLocation = request.fieldHint.isNotEmpty &&
          finding.category == _findingCategory &&
          (finding.nodeId == request.fieldHint ||
              finding.path == request.fieldHint);
      if (sameMessage || sameLocation) return finding;
    }
    return null;
  }

  String _describe(Object error) =>
      error is FixHelperApiException ? error.message : '$error';

  void _fail(String reason) {
    if (_disposed) return;
    _message = reason;
    _transition(FixHelperState.failed);
  }

  void _transition(FixHelperState next) {
    if (_disposed) return;
    _state = next;
    notifyListeners();
  }

  @override
  void dispose() {
    // Closing the editor while a proposal is pending is the abandon case.
    final pendingRunId = _runId;
    if (pendingRunId != null &&
        (_state == FixHelperState.proposing ||
            _state == FixHelperState.proposalReady)) {
      unawaited(_cancelRun(pendingRunId));
    }
    _disposed = true;
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}
