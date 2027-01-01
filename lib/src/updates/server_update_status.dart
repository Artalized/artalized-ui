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

/// How the server's own update check ended.
enum ServerCheckState { ok, disabled, unavailable }

/// How an upgrade attempt ended, by the server's name for it.
enum ServerUpgradeOutcome {
  succeeded('succeeded'),
  rolledBack('rolled_back'),
  rollbackFailed('rollback_failed'),
  notStarted('not_started'),

  /// An outcome this client does not know.
  unknown(null);

  const ServerUpgradeOutcome(this.wireName);

  final String? wireName;

  static ServerUpgradeOutcome parse(Object? value) => values.firstWhere(
    (outcome) => value != null && outcome.wireName == value,
    orElse: () => unknown,
  );
}

/// An upgrade the server is working on.
class ServerUpgradeProgress {
  const ServerUpgradeProgress({
    required this.attemptId,
    required this.targetVersion,
    this.phase,
  });

  final String attemptId;
  final String targetVersion;
  final String? phase;

  static ServerUpgradeProgress? tryParse(Object? json) => switch (json) {
    {
      'attempt_id': final String attemptId,
      'target_version': final String targetVersion,
    } =>
      ServerUpgradeProgress(
        attemptId: attemptId,
        targetVersion: targetVersion,
        phase: _string(json['phase']),
      ),
    _ => null,
  };
}

/// The last upgrade attempt the server recorded.
class ServerUpgradeResult {
  const ServerUpgradeResult({
    required this.attemptId,
    required this.targetVersion,
    required this.outcome,
    this.previousVersion,
    this.error,
    this.rollbackError,
    this.manualSteps = const [],
    this.finishedAt,
  });

  final String attemptId;
  final String? previousVersion;
  final String targetVersion;
  final ServerUpgradeOutcome outcome;
  final String? error;
  final String? rollbackError;
  final List<String> manualSteps;
  final DateTime? finishedAt;

  static ServerUpgradeResult? tryParse(Object? json) => switch (json) {
    {
      'attempt_id': final String attemptId,
      'target_version': final String targetVersion,
    } =>
      ServerUpgradeResult(
        attemptId: attemptId,
        targetVersion: targetVersion,
        outcome: ServerUpgradeOutcome.parse(json['outcome']),
        previousVersion: _string(json['previous_version']),
        error: _string(json['error']),
        rollbackError: _string(json['rollback_error']),
        manualSteps: _strings(json['manual_steps']),
        finishedAt: DateTime.tryParse(_string(json['finished_at']) ?? ''),
      ),
    _ => null,
  };
}

/// The server half of a check: what the connected server answered to
/// `update.check`.
class ServerUpdateStatus {
  const ServerUpdateStatus({
    required this.state,
    this.isTooOld = false,
    this.unavailableReason,
    this.runningVersion,
    this.runningPublicApiMajor,
    this.newestVersion,
    this.newestPublicApiMajor,
    this.newestPublicApiMajorReason,
    this.canUpgrade = false,
    this.cannotUpgradeReason,
    this.cannotUpgradeMessage,
    this.manualSteps = const [],
    this.upgradeInProgress,
    this.lastUpgrade,
  });

  /// No usable answer. The running version and major can still be known from
  /// the server's discovery document. [isTooOld] marks a server released
  /// before `update.check` existed.
  const ServerUpdateStatus.unavailable({
    String? reason,
    bool isTooOld = false,
    String? runningVersion,
    int? runningPublicApiMajor,
  }) : this(
         state: ServerCheckState.unavailable,
         unavailableReason: reason,
         isTooOld: isTooOld,
         runningVersion: runningVersion,
         runningPublicApiMajor: runningPublicApiMajor,
       );

  /// Reads an `update.check_ok` reply. Its shape only ever gains fields, also
  /// across API majors, so unknown ones are ignored.
  factory ServerUpdateStatus.fromJson(Map<String, dynamic> json) =>
      ServerUpdateStatus(
        state: switch (json['check']) {
          'ok' => ServerCheckState.ok,
          'disabled' => ServerCheckState.disabled,
          _ => ServerCheckState.unavailable,
        },
        unavailableReason: _string(json['unavailable_reason']),
        runningVersion: _string(json['running_version']),
        runningPublicApiMajor: _int(json['running_public_api_major']),
        newestVersion: _string(json['newest_version']),
        newestPublicApiMajor: _int(json['newest_public_api_major']),
        newestPublicApiMajorReason: _string(
          json['newest_public_api_major_reason'],
        ),
        canUpgrade: json['can_upgrade'] == true,
        cannotUpgradeReason: _string(json['cannot_upgrade_reason']),
        cannotUpgradeMessage: _string(json['cannot_upgrade_message']),
        manualSteps: _strings(json['manual_steps']),
        upgradeInProgress: ServerUpgradeProgress.tryParse(
          json['upgrade_in_progress'],
        ),
        lastUpgrade: ServerUpgradeResult.tryParse(json['last_upgrade']),
      );

  final ServerCheckState state;
  final bool isTooOld;
  final String? unavailableReason;
  final String? runningVersion;
  final int? runningPublicApiMajor;
  final String? newestVersion;

  /// Null when the signed platform manifest does not vouch for one.
  final int? newestPublicApiMajor;
  final String? newestPublicApiMajorReason;

  /// Whether this user can install [newestVersion] on that server from here.
  /// The server decides it, and it is false when nothing newer exists.
  final bool canUpgrade;

  /// The server's code for why not, e.g. `not_registered`.
  final String? cannotUpgradeReason;
  final String? cannotUpgradeMessage;

  /// How to upgrade that server by hand, in order.
  final List<String> manualSteps;
  final ServerUpgradeProgress? upgradeInProgress;
  final ServerUpgradeResult? lastUpgrade;

  /// Whether the user has to upgrade the server by hand to get further: it
  /// cannot be upgraded from here, for a reason that does not pass by itself.
  bool get needsManualUpgrade =>
      !canUpgrade &&
      cannotUpgradeReason != 'no_newer_version' &&
      cannotUpgradeReason != 'upgrade_in_progress';
}

String? _string(Object? value) => value is String ? value : null;

int? _int(Object? value) => value is int ? value : null;

List<String> _strings(Object? value) =>
    value is List ? List.unmodifiable(value.whereType<String>()) : const [];
