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

// REQ-PLATFORM-081 AC-005, AC-007: an upgrade is started only when offered,
// asks before it interrupts runs, and is followed across the restart.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _attempt = 'attempt-1';
const _progress = ServerUpgradeProgress(
  attemptId: _attempt,
  targetVersion: '0.3.0',
  phase: 'install',
);
const _started = ServerUpgradeStarted(
  attemptId: _attempt,
  targetVersion: '0.3.0',
);

ServerUpdateStatus _status({
  bool canUpgrade = false,
  ServerUpgradeProgress? inProgress,
  ServerUpgradeResult? last,
  int newestMajor = kClientPublicApiMajor,
}) => ServerUpdateStatus(
  state: ServerCheckState.ok,
  runningVersion: '0.2.0',
  runningPublicApiMajor: kClientPublicApiMajor,
  newestVersion: '0.3.0',
  newestPublicApiMajor: newestMajor,
  canUpgrade: canUpgrade,
  upgradeInProgress: inProgress,
  lastUpgrade: last,
);

ServerUpgradeResult _result(String attemptId) => ServerUpgradeResult(
  attemptId: attemptId,
  targetVersion: '0.3.0',
  outcome: ServerUpgradeOutcome.succeeded,
);

/// Plays back scripted answers; the last check answer repeats. An exception
/// in a script is thrown.
class _ScriptedServer implements ServerUpdateApiService {
  _ScriptedServer({required this.checks, this.upgrades = const []});

  final List<Object> checks;
  final List<Object> upgrades;
  int checkCount = 0;
  final List<bool> confirmations = [];

  @override
  Future<ServerUpdateStatus> check() async {
    final index = checkCount < checks.length ? checkCount : checks.length - 1;
    checkCount++;
    return _play<ServerUpdateStatus>(checks[index]);
  }

  @override
  Future<ServerUpgradeReply> upgrade({
    required String targetVersion,
    required int clientPublicApiMajor,
    required bool confirm,
  }) async {
    expect(targetVersion, '0.3.0');
    expect(clientPublicApiMajor, kClientPublicApiMajor);
    confirmations.add(confirm);
    return _play<ServerUpgradeReply>(upgrades[confirmations.length - 1]);
  }

  T _play<T>(Object answer) => answer is Exception ? throw answer : answer as T;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(
    () => SharedPreferences.setMockInitialValues({
      'updates/client_check_enabled': false,
    }),
  );

  var ended = 0;
  Future<UpdateController> checked(
    _ScriptedServer server, {
    Duration timeLimit = const Duration(seconds: 20),
  }) async {
    ended = 0;
    final controller = UpdateController(
      versionInfo: AppVersionInfo(
        packageInfo: PackageInfo(
          appName: 'Artalized',
          packageName: 'com.artalized.artalizedUi',
          version: '0.1.0',
          buildNumber: '3',
        ),
      ),
      server: server,
      platform: 'linux',
      upgradePollInterval: const Duration(milliseconds: 1),
      upgradeTimeLimit: timeLimit,
      onServerUpgradeEnded: () => ended++,
    );
    addTearDown(controller.dispose);
    await controller.check();
    return controller;
  }

  Future<void> untilEnded(UpdateController controller) async {
    for (var i = 0; i < 1000 && controller.isUpgrading; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(controller.isUpgrading, isFalse);
  }

  const lost = ServerUpdateException('connection closed');

  test('follows the attempt across the restart to its result', () async {
    final server = _ScriptedServer(
      checks: [
        _status(canUpgrade: true, last: _result('an-older-attempt')),
        _status(inProgress: _progress, last: _result('an-older-attempt')),
        lost,
        lost,
        _status(last: _result(_attempt)),
      ],
      upgrades: [_started],
    );
    final controller = await checked(server);

    expect(await controller.upgradeServer(), isEmpty);
    expect(controller.isUpgrading, isTrue);
    expect(controller.upgrade?.attemptId, _attempt);
    await untilEnded(controller);

    expect(server.checkCount, 5);
    expect(controller.plan!.server.lastUpgrade!.attemptId, _attempt);
    expect(controller.upgradeError, isNull);
    expect(ended, 1);
  });

  test('active runs are returned and nothing is followed until confirmed',
      () async {
    const run = ActiveRun(name: 'nightly', workspacePath: '/work/a');
    final server = _ScriptedServer(
      checks: [_status(canUpgrade: true), _status(last: _result(_attempt))],
      upgrades: [
        const ServerUpgradeWarning([run]),
        _started,
      ],
    );
    final controller = await checked(server);

    expect(await controller.upgradeServer(), [run]);
    expect(controller.isUpgrading, isFalse);
    expect(server.checkCount, 1);

    expect(await controller.upgradeServer(confirm: true), isEmpty);
    await untilEnded(controller);
    expect(server.confirmations, [false, true]);
  });

  test('sends nothing when the upgrade is not offered', () async {
    for (final status in [
      _status(),
      _status(canUpgrade: true, newestMajor: kClientPublicApiMajor + 1),
    ]) {
      final server = _ScriptedServer(checks: [status]);
      final controller = await checked(server);
      await controller.upgradeServer();
      expect(server.confirmations, isEmpty);
    }
  });

  test('a refusal is reported and can be retried', () async {
    final server = _ScriptedServer(
      checks: [_status(canUpgrade: true)],
      upgrades: [
        const ServerUpdateException('Not started.', code: 'upgrade_not_started'),
      ],
    );
    final controller = await checked(server);
    await controller.upgradeServer();

    expect(controller.upgradeError, 'Not started.');
    expect(controller.isUpgrading, isFalse);
  });

  test('a lost acknowledgement still finds the running upgrade', () async {
    final server = _ScriptedServer(
      checks: [
        _status(canUpgrade: true),
        _status(inProgress: _progress),
        _status(last: _result(_attempt)),
      ],
      upgrades: [lost],
    );
    final controller = await checked(server);
    await controller.upgradeServer();
    await untilEnded(controller);

    expect(controller.plan!.server.lastUpgrade!.attemptId, _attempt);
    expect(controller.upgradeError, isNull);
  });

  test('a check follows an upgrade that is already running', () async {
    final server = _ScriptedServer(
      checks: [
        _status(inProgress: _progress),
        _status(last: _result(_attempt)),
      ],
    );
    final controller = await checked(server);
    expect(controller.isUpgrading, isTrue);
    await untilEnded(controller);
    expect(ended, 1);
  });

  test('stops when the server forgot the attempt or stays away', () async {
    for (final (answer, limit) in [
      (_status(), const Duration(seconds: 20)),
      (lost, const Duration(milliseconds: 20)),
    ]) {
      final server = _ScriptedServer(
        checks: [_status(canUpgrade: true), answer],
        upgrades: [_started],
      );
      final controller = await checked(server, timeLimit: limit);
      await controller.upgradeServer();
      await untilEnded(controller);

      expect(controller.upgradeError, contains('artalized server status'));
    }
  });
}
