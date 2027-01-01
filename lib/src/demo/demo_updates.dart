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

import '../config/app_version_info.dart';
import '../config/public_api_version.dart';
import '../updates/client_build.dart';
import '../updates/client_installer.dart';
import '../updates/client_manifest_source.dart';
import '../updates/client_release.dart';
import '../updates/server_update_api_service.dart';
import '../updates/server_update_status.dart';
import 'demo_endpoints.dart';

/// The client half of Check for updates in the demo (REQ-PLATFORM-081): a newer
/// client until [DemoClientInstaller] has run, then none. Contacts nothing.
class DemoClientManifestSource extends ClientManifestSource {
  DemoClientManifestSource(this._versionInfo);

  final AppVersionInfo _versionInfo;
  bool isInstalled = false;

  @override
  Future<ClientRelease> fetch() async {
    final running = ClientBuild.tryParse(_versionInfo.version ?? '');
    if (running == null) {
      throw const ClientManifestException(ClientManifestProblem.unreachable);
    }
    final buildNumber = int.tryParse(_versionInfo.buildNumber ?? '') ?? 0;
    final newest = isInstalled
        ? ClientBuild(running.major, running.minor, running.patch, buildNumber)
        : ClientBuild(running.major, running.minor + 1, 0, buildNumber + 1);
    return ClientRelease(
      version: '${newest.major}.${newest.minor}.${newest.patch}',
      build: newest,
      publicApiMajor: kClientPublicApiMajor,
      assets: [
        for (final platform in ['linux', 'web', 'android'])
          ClientReleaseAsset(
            platform: platform,
            name: 'demo-$platform',
            url: Uri.parse('https://artalized.example/demo-$platform'),
            sha256: '0' * 64,
            size: 1,
          ),
      ],
    );
  }
}

/// Plays the download and replaces nothing.
class DemoClientInstaller implements ClientInstaller {
  DemoClientInstaller(
    this._manifest, {
    this.stepDelay = const Duration(milliseconds: 400),
  });

  final DemoClientManifestSource _manifest;
  final Duration stepDelay;

  @override
  String? get failedVersion => null;

  @override
  Future<bool> canDeliver(ClientReleaseAsset asset) async => true;

  @override
  Future<void> install(
    ClientReleaseAsset asset, {
    void Function(double share)? onProgress,
    bool Function()? isCancelled,
  }) async {
    for (final share in [0.25, 0.5, 0.75, 1.0]) {
      await Future<void>.delayed(stepDelay);
      if (isCancelled?.call() ?? false) {
        throw installCancelled;
      }
      onProgress?.call(share);
    }
    _manifest.isInstalled = true;
    throw const ClientInstallException(
      'The demo does not replace itself. Choose Check again to go on as if the '
      'newer client had started.',
    );
  }
}

/// The server half, for each demo endpoint: the laptop has a newer version and
/// active runs, and its first upgrade fails; the team server is too old for
/// `update.check`; the colleague's server serves another API major and belongs
/// to someone else.
class DemoServerUpdateApiService implements ServerUpdateApiService {
  DemoServerUpdateApiService(this._activeEndpoint);

  static const String oldVersion = '0.4.0';
  static const String newVersion = '0.5.0';

  static const List<String> _manualSteps = [
    'uv tool install --upgrade artalized',
    'artalized server restart',
  ];

  /// One for each question the client asks during an upgrade.
  static const List<String> _phases = ['install', 'restart', 'wait'];

  final DemoActiveEndpoint _activeEndpoint;
  String _laptopVersion = oldVersion;
  int _attempts = 0;

  /// The index in [_phases]; null while no upgrade runs.
  int? _phase;
  ServerUpgradeResult? _lastUpgrade;

  String get _attemptId => 'demo-upgrade-$_attempts';

  @override
  Future<ServerUpdateStatus> check() async => switch (_activeEndpoint.id) {
    DemoActiveEndpoint.teamId => const ServerUpdateStatus.unavailable(
      isTooOld: true,
      runningVersion: '0.3.0',
      runningPublicApiMajor: kClientPublicApiMajor,
    ),
    DemoActiveEndpoint.colleagueId => const ServerUpdateStatus(
      state: ServerCheckState.ok,
      runningVersion: '99.0.0',
      runningPublicApiMajor: 99,
      newestVersion: '99.1.0',
      newestPublicApiMajor: 99,
      cannotUpgradeReason: 'not_owner',
      cannotUpgradeMessage: 'Only the owner of this server can upgrade it.',
      manualSteps: _manualSteps,
    ),
    _ => _checkLaptop(),
  };

  @override
  Future<ServerUpgradeReply> upgrade({
    required String targetVersion,
    required int clientPublicApiMajor,
    required bool confirm,
  }) async {
    if (!confirm) {
      return const ServerUpgradeWarning([
        ActiveRun(name: 'nightly-build', workspacePath: '/demo/workspace'),
        ActiveRun(name: 'release-notes', workspacePath: '/demo/website'),
      ]);
    }
    _attempts++;
    _phase = 0;
    return ServerUpgradeStarted(
      attemptId: _attemptId,
      targetVersion: targetVersion,
    );
  }

  ServerUpdateStatus _checkLaptop() {
    final progress = _nextProgress();
    final isNewest = _laptopVersion == newVersion;
    return ServerUpdateStatus(
      state: ServerCheckState.ok,
      runningVersion: _laptopVersion,
      runningPublicApiMajor: kClientPublicApiMajor,
      newestVersion: newVersion,
      newestPublicApiMajor: kClientPublicApiMajor,
      canUpgrade: progress == null && !isNewest,
      cannotUpgradeReason: progress != null
          ? 'upgrade_in_progress'
          : isNewest
          ? 'no_newer_version'
          : null,
      manualSteps: _manualSteps,
      upgradeInProgress: progress,
      lastUpgrade: _lastUpgrade,
    );
  }

  /// Moves a running upgrade on by one phase, and records its end.
  ServerUpgradeProgress? _nextProgress() {
    final phase = _phase;
    if (phase == null) {
      return null;
    }
    if (phase < _phases.length) {
      _phase = phase + 1;
      return ServerUpgradeProgress(
        attemptId: _attemptId,
        targetVersion: newVersion,
        phase: _phases[phase],
      );
    }
    _phase = null;
    final succeeds = _attempts > 1;
    _lastUpgrade = ServerUpgradeResult(
      attemptId: _attemptId,
      previousVersion: oldVersion,
      targetVersion: newVersion,
      outcome: succeeds
          ? ServerUpgradeOutcome.succeeded
          : ServerUpgradeOutcome.rolledBack,
      error: succeeds
          ? null
          : 'The new version did not answer within 120 seconds.',
      finishedAt: DateTime.now(),
    );
    if (succeeds) {
      _laptopVersion = newVersion;
    }
    return null;
  }
}
