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

import 'server_update_status.dart';

/// A run that an upgrade would interrupt.
class ActiveRun {
  const ActiveRun({required this.name, required this.workspacePath});

  final String name;
  final String workspacePath;
}

/// What the server answered to `server.upgrade`, other than a refusal.
sealed class ServerUpgradeReply {
  const ServerUpgradeReply();
}

/// Nothing was started: these runs need the owner's confirmation first.
class ServerUpgradeWarning extends ServerUpgradeReply {
  const ServerUpgradeWarning(this.activeRuns);

  final List<ActiveRun> activeRuns;
}

class ServerUpgradeStarted extends ServerUpgradeReply {
  const ServerUpgradeStarted({
    required this.attemptId,
    required this.targetVersion,
  });

  final String attemptId;
  final String targetVersion;
}

/// A refusal by the server, or no answer from it.
class ServerUpdateException implements Exception {
  const ServerUpdateException(this.message, {this.code});

  final String message;

  /// The server's error code, when it gave one.
  final String? code;

  @override
  String toString() => message;
}

/// The two update calls. They keep their shape across API majors, so they are
/// also sent to a server whose major this client does not support otherwise.
abstract interface class ServerUpdateApiService {
  /// Sends `update.check`. A server too old to know it gives a status with
  /// [ServerUpdateStatus.isTooOld]; no answer throws a
  /// [ServerUpdateException].
  Future<ServerUpdateStatus> check();

  /// Sends `server.upgrade`; a refusal throws a [ServerUpdateException].
  Future<ServerUpgradeReply> upgrade({
    required String targetVersion,
    required int clientPublicApiMajor,
    required bool confirm,
  });
}
