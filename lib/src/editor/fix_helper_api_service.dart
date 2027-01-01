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

import '../models/fix_helper.dart';

// REQ-UI-104: the client side of the editor fix helper. Every verb here is a
// public server API call (`list_pipelines`, `trigger_pipeline`, `hitl.get`,
// `hitl.review.decide`, `runs.cancel`); the client never fixes anything
// itself, so an add-on can drive the same flow (AC-006 parity).

/// Events a fix-helper run produces, in the order the flow reaches them.
sealed class FixHelperRunEvent {
  const FixHelperRunEvent();
}

/// The `review` gate opened on a proposal; nothing has been written yet.
class FixProposalReady extends FixHelperRunEvent {
  const FixProposalReady({required this.proposal, required this.nodeRunId});

  final FixProposal proposal;

  /// The gate's node run id, needed to approve or submit an edit.
  final String nodeRunId;
}

/// The run completed: the approved fix has been written.
class FixApplied extends FixHelperRunEvent {
  const FixApplied(this.outcome);

  final FixApplyOutcome outcome;
}

/// The run failed, for example a refused target or a changed file.
class FixRunFailed extends FixHelperRunEvent {
  const FixRunFailed(this.reason);

  final String reason;
}

/// The run was cancelled (reject or abandon); nothing was written.
class FixRunCancelled extends FixHelperRunEvent {
  const FixRunCancelled();
}

abstract class FixHelperApiService {
  /// Id of the registered `editor-fix-helper` pipeline in [projectId], or
  /// null when it is not registered; null means the helper is unavailable
  /// and the editor must not offer it (AC-005). Also remembers [projectId]
  /// for the project-scoped verbs below.
  Future<String?> findHelperPipelineId(String projectId);

  /// Triggers the helper with [request] and returns the run id.
  Future<String> start(String pipelineId, FixHelperRequest request);

  /// Events of [runId]. Completes after the first terminal event.
  Stream<FixHelperRunEvent> watch(String runId);

  /// Approves the proposal open at the gate; the run then applies it.
  Future<void> approve(String runId, String nodeRunId);

  /// Rejects the proposal with [editedContent] as the edited file text; the
  /// gate re-opens on the edited proposal.
  Future<void> submitEdit(
      String runId, String nodeRunId, String editedContent);

  /// Cancels the run. Reject and abandon both end here, so nothing is
  /// written (AC-002).
  Future<void> cancel(String runId);
}

class FixHelperApiException implements Exception {
  FixHelperApiException(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => 'FixHelperApiException: $message';
}
