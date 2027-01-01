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

import '../models/pipeline.dart';
import '../models/run_fix.dart';

/// What a helper run is doing, read from its node runs.
enum RunFixStep { starting, readingFailure, explaining, preparing, applying }

// REQ-UI-134: progress of one helper run, as the panel consumes it.
sealed class RunFixEvent {
  const RunFixEvent();
}

/// The helper is at work.
class RunFixProgress extends RunFixEvent {
  const RunFixProgress(this.step);

  /// Null between two steps, when no node of the helper is running.
  final RunFixStep? step;
}

/// The connection dropped; the watch keeps trying to get it back.
class RunFixReconnecting extends RunFixEvent {
  const RunFixReconnecting();
}

class RunFixProposalReady extends RunFixEvent {
  const RunFixProposalReady({required this.proposal, required this.nodeRunId});

  /// Null when the gate's output could not be read.
  final RunFixDocument? proposal;

  /// The gate's node run id, needed to decide it.
  final String nodeRunId;
}

/// The helper run completed: the gate was approved and the remedy handled.
class RunFixCompleted extends RunFixEvent {
  const RunFixCompleted(this.result);

  /// Null when the run's result could not be read.
  final RunFixDocument? result;
}

class RunFixFailed extends RunFixEvent {
  const RunFixFailed(this.reason);

  final String reason;
}

class RunFixCancelled extends RunFixEvent {
  const RunFixCancelled();
}

/// Drives the platform's failed-run helper over the public API. The client
/// holds no fix logic: the helper proposes, the server applies.
abstract class RunFixApiService {
  /// The helper pipeline registered in [projectId], or null when the server
  /// has none, in which case the helper is not offered.
  Future<Pipeline?> findHelper(String projectId);

  /// Hands the failed run to the helper (`runs.fix`). [nodeId] may be null when
  /// the run has one failed node; otherwise the refusal lists them.
  Future<({String helperRunId, String nodeId})> start({
    required String projectId,
    required String runId,
    String? nodeId,
  });

  /// Events of the helper run. Ends after a completed, failed or cancelled
  /// event.
  Stream<RunFixEvent> watch({
    required String projectId,
    required String helperRunId,
  });

  Future<void> approve(String helperRunId, String nodeRunId);

  /// Rejects the proposal with [editedContent] as the file's new text; the gate
  /// opens again on the edited proposal.
  Future<void> submitEdit(
    String helperRunId,
    String nodeRunId,
    String editedContent,
  );

  /// Cancels the helper run, so nothing is applied.
  Future<void> cancel({required String projectId, required String helperRunId});

  /// Continues the failed run, accepting the workspace as it is now, and
  /// returns the continuation's run id.
  Future<String> continueRun({
    required String projectId,
    required String runId,
  });

  /// Starts a new run as [trigger] describes it.
  Future<({Pipeline pipeline, String runId})> startNewRun({
    required String projectId,
    required RunFixNewTrigger trigger,
    String? bindingProfile,
  });
}

class RunFixApiException implements Exception {
  RunFixApiException(this.message, {this.code, this.failedNodes = const []});

  final String message;
  final String? code;

  /// The nodes to choose from, on a `node_required` refusal.
  final List<String> failedNodes;

  static const codeNodeRequired = 'node_required';
  static const codeHelperUnavailable = 'helper_unavailable';

  /// Set by the client for a server that predates `runs.fix`.
  static const codeUnsupported = 'unsupported';

  @override
  String toString() => 'RunFixApiException: $message';
}
