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

import 'package:flutter/foundation.dart';

import 'node_replay.dart';

// REQ-UI-071 arch-001: single shared predicate for the terminal run-status
// vocabulary (completed/failed/cancelled/incomplete). `incomplete`
// (REQ-PIPELINE-112) is a run whose declared deciding node reported that the
// work did not meet its bar, though no node errored. Both
// `WebSocketPipelineOverviewApiService._isTerminal` and
// `PipelineOverviewController._onRunStateChange` call this instead of each
// carrying their own copy of the status list, so a future change to the
// server's terminal-status set (server/artalized_server/api.py
// _TERMINAL_RUN_STATUSES) only needs to be reflected in one place.
bool isTerminalRunStatus(String status) =>
    status == 'completed' ||
    status == 'failed' ||
    status == 'cancelled' ||
    status == 'incomplete';

/// REQ-UI-099 bug-003: how a run is named wherever a run list or a run
/// toast identifies it -- `#N` from its per-pipeline [runNumber], falling
/// back to the last 8 characters of [runId] only when the number is unknown
/// (`0`), so the one rule cannot drift between the run row and the toast.
String runIdentityLabel({required int runNumber, required String runId}) {
  if (runNumber > 0) return '#$runNumber';
  return runId.length > 8 ? runId.substring(runId.length - 8) : runId;
}

// REQ-PLATFORM-075 AC 3 and AC 4: one startup-validation refusal reason paired
// with the action that fixes it. The server records these as structured data
// at the point the cause is known, so no consumer parses `failureReason`.
@immutable
class StartupValidationError {
  const StartupValidationError({required this.reason, required this.remedy});

  final String reason;
  final String remedy;

  // Reads one `validation_errors` entry; null when it is not a reason/remedy
  // object, so a malformed entry is skipped rather than failing the run.
  static StartupValidationError? tryParse(Object? json) {
    if (json is! Map) {
      return null;
    }
    final reason = json['reason'];
    final remedy = json['remedy'];
    if (reason is! String || remedy is! String) {
      return null;
    }
    return StartupValidationError(reason: reason, remedy: remedy);
  }

  @override
  bool operator ==(Object other) =>
      other is StartupValidationError &&
      other.reason == reason &&
      other.remedy == remedy;

  @override
  int get hashCode => Object.hash(reason, remedy);
}

@immutable
class PipelineRun {
  const PipelineRun({
    required this.id,
    required this.runNumber,
    required this.branch,
    required this.status,
    required this.startedAt,
    this.endedAt,
    this.failureReason,
    this.failureKind,
    this.validationErrors = const [],
    this.endStatus,
    this.endMessage,
    this.bindingProfile,
    this.replayOf,
    this.replayComparisonId,
  });

  final String id;
  final int runNumber;
  final String branch;
  final String status;
  final String startedAt;
  final String? endedAt;
  // REQ-UI-023 FB-009: populated for runs that reached the terminal
  // `failed` status. Carries the engine's failure text
  // (e.g. `config_error: schema validation failed`) so the monitor view
  // can render a failure banner without re-fetching the run row.
  final String? failureReason;
  // REQ-PIPELINE-056: the machine-readable classification accompanying
  // `failureReason` (`configuration_error`, `node_failure`,
  // `subprocess_died`, or `verdict_failed` / `halted` for an `incomplete` run). Null for runs recorded before the classification
  // existed, and for any run that has not failed.
  final String? failureKind;
  // REQ-PLATFORM-075: the structured form of a startup refusal, one reason and
  // remedy per validation error. Empty for every run that was not refused at
  // startup, and for a run recorded before the field existed.
  final List<StartupValidationError> validationErrors;
  // REQ-PIPELINE-126 AC-004: the status (`completed`, `halted` or `failed`)
  // and message a node ended the run with. Both null when no node ended the
  // run; the message is the run's own account of why it stopped.
  final String? endStatus;
  final String? endMessage;
  // REQ-UI-064 AC-003/AC-004: the binding profile (`mock`, `default`, or a
  // further named profile) this run was actually triggered with, from server
  // truth. Null for a run that predates the column, or that was triggered
  // with no explicit override -- both render as unknown/absent, never a
  // wrong value.
  final String? bindingProfile;
  // REQ-PIPELINE-108: set only on a replay run -- the execution it replays.
  // Null for every other run.
  final ReplayOf? replayOf;
  // REQ-PIPELINE-108: the stored comparison the replay run produced, once
  // created; null for every other run.
  final String? replayComparisonId;

  bool get isReplay => replayOf != null;

  String get displayLabel => '#$runNumber · $branch';

  factory PipelineRun.fromJson(Map<String, dynamic> json) {
    return PipelineRun(
      id: json['id'] as String,
      runNumber: json['run_number'] as int,
      branch: (json['branch'] ?? json['branch_name'] ?? '') as String,
      status: json['status'] as String,
      startedAt:
          (json['started_at'] ?? json['start_timestamp'] ?? '') as String,
      endedAt: (json['ended_at'] ?? json['end_timestamp']) as String?,
      failureReason: json['failure_reason'] as String?,
      failureKind: json['failure_kind'] as String?,
      validationErrors: _parseValidationErrors(json['validation_errors']),
      endStatus: json['end_status'] as String?,
      endMessage: json['end_message'] as String?,
      bindingProfile: json['binding_profile'] as String?,
      replayOf: ReplayOf.tryParse(json['replay_of']),
      replayComparisonId: json['replay_comparison_id'] as String?,
    );
  }
}

List<StartupValidationError> _parseValidationErrors(Object? raw) {
  if (raw is! List) {
    return const [];
  }
  return [
    for (final entry in raw)
      ?StartupValidationError.tryParse(entry),
  ];
}

// REQ-UI-064 AC-003: display label for a run's binding profile badge.
// "mock" -> "Mock", "default" -> "Real", any further named profile -> the
// raw name (matching AC-001's launcher-selector labelling convention).
// Null (predates the column, or no explicit override at trigger time) has
// no label -- the caller omits the badge entirely rather than guessing.
String? bindingProfileBadgeLabel(String? bindingProfile) {
  switch (bindingProfile) {
    case null:
      return null;
    case 'mock':
      return 'Mock';
    case 'default':
      return 'Real';
    default:
      return bindingProfile;
  }
}
