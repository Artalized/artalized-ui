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

import '../config/app_version_info.dart';
import 'client_build.dart';
import 'client_installer.dart';
import 'client_manifest_source.dart';
import 'client_update_status.dart';
import 'server_update_api_service.dart';
import 'server_update_status.dart';
import 'update_check_preferences.dart';
import 'update_plan.dart';

/// Runs a check for updates when the user asks for one, never by itself, and
/// follows a server upgrade to its end.
class UpdateController extends ChangeNotifier {
  UpdateController({
    required AppVersionInfo versionInfo,
    required ServerUpdateApiService server,
    ClientManifestSource? manifestSource,
    ClientInstaller? clientInstaller,
    UpdateCheckPreferences? preferences,
    String? platform,
    this.upgradePollInterval = const Duration(seconds: 5),
    this.upgradeTimeLimit = const Duration(minutes: 30),
    this.onServerUpgradeEnded,
  })  : _versionInfo = versionInfo,
        _server = server,
        _manifestSource = manifestSource ?? ClientManifestSource(),
        _clientInstaller = clientInstaller,
        _preferences = preferences ?? UpdateCheckPreferences(),
        _platform = platform ?? _hostPlatform();

  final AppVersionInfo _versionInfo;
  final ServerUpdateApiService _server;
  final ClientManifestSource _manifestSource;
  final ClientInstaller? _clientInstaller;
  final UpdateCheckPreferences _preferences;
  final String? _platform;

  /// How often a running upgrade is asked for its state.
  final Duration upgradePollInterval;

  /// Longer than the server's own limits for an install and a rollback.
  final Duration upgradeTimeLimit;
  final VoidCallback? onServerUpgradeEnded;

  Future<void>? _running;
  UpdatePlan? _plan;
  bool _isHostOutdated = false;
  bool _isInstallingClient = false;
  double _clientDownload = 0;
  String? _clientInstallError;
  bool _isUpgrading = false;
  ServerUpgradeProgress? _upgrade;
  String? _upgradeError;
  Timer? _pollTimer;
  bool _disposed = false;

  /// Answers that know nothing of the followed attempt before it is given up:
  /// its marker is removed a moment before or after its result is written.
  static const int _maxUnknownAnswers = 5;

  static const String _lostTrackMessage =
      'The result of the upgrade is not known. Run "artalized server status" '
      'on the host of the server.';

  /// The result of the last finished check; null before the first one.
  UpdatePlan? get plan => _plan;

  bool get isChecking => _running != null;

  /// True from the request for an upgrade until its result is known.
  bool get isUpgrading => _isUpgrading;

  /// The upgrade being followed; null when there is none.
  ServerUpgradeProgress? get upgrade => _upgrade;

  /// Why the last upgrade was refused or lost track of.
  String? get upgradeError => _upgradeError;

  /// Whether the offered newer client can be installed from here.
  bool get canInstallClient =>
      _clientInstaller != null && _plan?.offer == UpdateOffer.client;

  bool get isInstallingClient => _isInstallingClient;

  /// The downloaded share of the client being installed, from 0 to 1.
  double get clientDownload => _clientDownload;

  /// Why the last install of a client failed.
  String? get clientInstallError => _clientInstallError;

  /// The newer version that did not start, so that this one was put back.
  String? get failedClientVersion => _clientInstaller?.failedVersion;

  /// Installs the offered client. Closing the dialog
  /// cancels the install.
  Future<void> installClient() async {
    if (_isInstallingClient || !canInstallClient) {
      return;
    }
    _isInstallingClient = true;
    _clientInstallError = null;
    _clientDownload = 0;
    _notify();
    try {
      // On Linux and on web the client ends in here. On Android it goes on
      // while the system installer asks the user, who can decline.
      await _clientInstaller!.install(
        _plan!.clientAsset!,
        onProgress: _onClientDownload,
        isCancelled: () => _disposed,
      );
    } on ClientInstallException catch (error) {
      _clientInstallError = error.message;
    }
    _isInstallingClient = false;
    _notify();
  }

  /// Tells the listeners once per percent, not for every piece.
  void _onClientDownload(double share) {
    final isNextPercent =
        (share * 100).floor() > (_clientDownload * 100).floor();
    _clientDownload = share;
    if (isNextPercent) {
      _notify();
    }
  }

  /// Starts the offered server upgrade. When it needs a confirmation first,
  /// nothing is started and the active runs are returned.
  Future<List<ActiveRun>> upgradeServer({bool confirm = false}) async {
    final offered = _plan;
    if (_isUpgrading || offered == null || offered.offer != UpdateOffer.server) {
      return const [];
    }
    _isUpgrading = true;
    _upgradeError = null;
    _notify();
    var activeRuns = const <ActiveRun>[];
    try {
      final reply = await _server.upgrade(
        targetVersion: offered.server.newestVersion!,
        clientPublicApiMajor: offered.clientPublicApiMajor,
        confirm: confirm,
      );
      switch (reply) {
        case ServerUpgradeWarning():
          activeRuns = reply.activeRuns;
          _isUpgrading = false;
        case ServerUpgradeStarted():
          _follow(
            ServerUpgradeProgress(
              attemptId: reply.attemptId,
              targetVersion: reply.targetVersion,
            ),
          );
      }
    } on ServerUpdateException catch (error) {
      await _onUpgradeRefused(error);
    }
    _notify();
    return activeRuns;
  }

  /// A refusal can mean that the shown plan is out of date, and a lost answer
  /// that the upgrade did start, so the server is asked again.
  Future<void> _onUpgradeRefused(ServerUpdateException error) async {
    final server = await _serverHalf();
    _replaceServerHalf(server);
    final progress = server.upgradeInProgress;
    if (progress == null) {
      _isUpgrading = false;
      _upgradeError = error.message;
    } else {
      _follow(progress);
    }
  }

  void _follow(ServerUpgradeProgress progress) {
    _isUpgrading = true;
    _upgradeError = null;
    _upgrade = progress;
    unawaited(_pollUntilEnded(progress.attemptId));
  }

  /// Asks the server for the attempt until it has a result. The server is
  /// away while it restarts, so no answer only means asking again.
  Future<void> _pollUntilEnded(String attemptId) async {
    final elapsed = Stopwatch()..start();
    var unknownAnswers = 0;
    ServerUpdateStatus? answer;
    var hasResult = false;
    while (!hasResult &&
        unknownAnswers < _maxUnknownAnswers &&
        elapsed.elapsed < upgradeTimeLimit) {
      await _waitForNextPoll();
      answer = await _answerOrNull();
      if (_disposed) {
        return;
      }
      final progress = answer?.upgradeInProgress;
      hasResult = answer?.lastUpgrade?.attemptId == attemptId;
      if (progress?.attemptId == attemptId) {
        _upgrade = progress;
        _notify();
      } else if (answer != null) {
        unknownAnswers++;
      }
    }
    if (answer != null) {
      _replaceServerHalf(answer);
    }
    _isUpgrading = false;
    _upgrade = null;
    _upgradeError = hasResult ? null : _lostTrackMessage;
    _notify();
    onServerUpgradeEnded?.call();
  }

  /// A cancellable wait, so that a closed dialog leaves no timer behind.
  Future<void> _waitForNextPoll() {
    final completer = Completer<void>();
    _pollTimer = Timer(upgradePollInterval, completer.complete);
    return completer.future;
  }

  Future<ServerUpdateStatus?> _answerOrNull() async {
    try {
      return await _server.check();
    } catch (_) {
      return null;
    }
  }

  void _replaceServerHalf(ServerUpdateStatus server) =>
      _plan = _planFor(_plan!.client, server);

  /// Checks both halves. A call during a check joins that check.
  Future<void> check() => _running ??= _runCheck();

  Future<void> _runCheck() async {
    _clientInstallError = null;
    _notify();
    final (client, server) = await (_clientHalf(), _serverHalf()).wait;
    _isHostOutdated = await _isHostOutdatedFor(client);
    _plan = _planFor(client, server);
    _running = null;
    final progress = server.upgradeInProgress;
    if (progress != null && !_isUpgrading && !_disposed) {
      _follow(progress);
    }
    _notify();
  }

  UpdatePlan _planFor(ClientUpdateStatus client, ServerUpdateStatus server) =>
      UpdatePlan(
        client: client,
        server: server,
        clientPublicApiMajor: _versionInfo.publicApiMajor,
        platform: _platform,
        isHostOutdated: _isHostOutdated,
      );

  Future<bool> _isHostOutdatedFor(ClientUpdateStatus client) async {
    final installer = _clientInstaller;
    final asset = client.isNewer ? client.release?.assetFor(_platform) : null;
    return installer != null &&
        asset != null &&
        !await installer.canDeliver(asset);
  }

  Future<ClientUpdateStatus> _clientHalf() async {
    if (!await _isClientCheckEnabled()) {
      return const ClientUpdateStatus.disabled();
    }
    final running = _runningBuild();
    if (running == null) {
      return const ClientUpdateStatus.unavailable();
    }
    try {
      final release = await _manifestSource.fetch();
      return ClientUpdateStatus.ok(
        release,
        isNewer: release.build.compareTo(running) > 0,
      );
    } on ClientManifestException catch (error) {
      return ClientUpdateStatus.unavailable(error.problem);
    }
  }

  /// A setting that cannot be read counts as off, so a request is never made
  /// against the user's choice.
  Future<bool> _isClientCheckEnabled() async {
    try {
      return await _preferences.load();
    } catch (_) {
      return false;
    }
  }

  ClientBuild? _runningBuild() {
    final version = _versionInfo.version;
    if (version == null) {
      return null;
    }
    final buildNumber = int.tryParse(_versionInfo.buildNumber ?? '');
    return ClientBuild.tryParse(
      buildNumber == null ? version : '$version+$buildNumber',
    );
  }

  Future<ServerUpdateStatus> _serverHalf() async {
    try {
      return await _server.check();
    } on ServerUpdateException catch (error) {
      return ServerUpdateStatus.unavailable(reason: error.message);
    } catch (_) {
      return const ServerUpdateStatus.unavailable();
    }
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _pollTimer?.cancel();
    super.dispose();
  }

  /// The platforms with an installer, by their name in the manifest.
  static String? _hostPlatform() {
    if (kIsWeb) {
      return 'web';
    }
    return switch (defaultTargetPlatform) {
      TargetPlatform.linux => 'linux',
      TargetPlatform.android => 'android',
      _ => null,
    };
  }
}
