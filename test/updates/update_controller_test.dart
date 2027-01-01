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

// REQ-PLATFORM-081 AC-003, AC-004: one check covers both halves, each half
// fails alone, and the install order never strands the client.

import 'dart:async';

import 'package:artalized_ui/src/config/app_version_info.dart';
import 'package:artalized_ui/src/config/public_api_version.dart';
import 'package:artalized_ui/src/updates/client_build.dart';
import 'package:artalized_ui/src/updates/client_installer.dart';
import 'package:artalized_ui/src/updates/client_manifest_source.dart';
import 'package:artalized_ui/src/updates/client_release.dart';
import 'package:artalized_ui/src/updates/client_update_status.dart';
import 'package:artalized_ui/src/updates/server_update_api_service.dart';
import 'package:artalized_ui/src/updates/server_update_status.dart';
import 'package:artalized_ui/src/updates/update_check_preferences.dart';
import 'package:artalized_ui/src/updates/update_controller.dart';
import 'package:artalized_ui/src/updates/update_plan.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _major = kClientPublicApiMajor;

class _FakeManifestSource extends ClientManifestSource {
  _FakeManifestSource(this._result);

  final Object _result;

  @override
  Future<ClientRelease> fetch() async => switch (_result) {
    final ClientRelease release => release,
    final problem => throw problem,
  };
}

ClientRelease _release(String build, {int major = _major}) => ClientRelease(
  version: build.split('+').first,
  build: ClientBuild.tryParse(build)!,
  publicApiMajor: major,
  assets: [
    for (final platform in ['linux', 'web'])
      ClientReleaseAsset(
        platform: platform,
        name: '$platform-package',
        url: Uri.parse('https://artalized.com/$platform-package'),
        sha256: 'a' * 64,
        size: 1,
      ),
  ],
);

ServerUpdateStatus _server({
  int? running = _major,
  int? newest = _major,
  bool canUpgrade = true,
}) => ServerUpdateStatus(
  state: ServerCheckState.ok,
  runningPublicApiMajor: running,
  newestVersion: '0.3.0',
  newestPublicApiMajor: newest,
  canUpgrade: canUpgrade,
);

AppVersionInfo _running(String version, String buildNumber) => AppVersionInfo(
  packageInfo: PackageInfo(
    appName: 'Artalized',
    packageName: 'com.artalized.artalizedUi',
    version: version,
    buildNumber: buildNumber,
  ),
);

class _CheckOnlyServer implements ServerUpdateApiService {
  _CheckOnlyServer(this._check);

  final Future<ServerUpdateStatus> Function() _check;

  @override
  Future<ServerUpdateStatus> check() => _check();

  @override
  Future<ServerUpgradeReply> upgrade({
    required String targetVersion,
    required int clientPublicApiMajor,
    required bool confirm,
  }) => throw UnimplementedError();
}

class _FakeInstaller implements ClientInstaller {
  final List<String> installed = [];
  ClientInstallException? failure;
  Completer<void>? gate;
  late bool Function() isCancelled;

  @override
  String? failedVersion;

  @override
  Future<bool> canDeliver(ClientReleaseAsset asset) async => true;

  @override
  Future<void> install(
    ClientReleaseAsset asset, {
    void Function(double share)? onProgress,
    bool Function()? isCancelled,
  }) async {
    this.isCancelled = isCancelled!;
    installed.add(asset.name);
    onProgress!(0.5);
    await gate?.future;
    if (failure case final failure?) {
      throw failure;
    }
  }
}

UpdateController _controller({
  ClientInstaller? installer,
  Object? manifest,
  ClientManifestSource? source,
  Future<ServerUpdateStatus> Function()? checkServer,
  String version = '0.1.0',
  String buildNumber = '3',
  String platform = 'linux',
}) => UpdateController(
  versionInfo: _running(version, buildNumber),
  server: _CheckOnlyServer(checkServer ?? () async => _server()),
  manifestSource: source ?? _FakeManifestSource(manifest!),
  clientInstaller: installer,
  platform: platform,
);

Future<UpdatePlan> _plan(UpdateController controller) async {
  await controller.check();
  return controller.plan!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the client setting', () {
    test('is on until it is switched off', () async {
      expect(await UpdateCheckPreferences().load(), isTrue);
      await UpdateCheckPreferences().save(false);
      expect(await UpdateCheckPreferences().load(), isFalse);
    });

    test('off makes no request, and still asks the server', () async {
      await UpdateCheckPreferences().save(false);
      var requests = 0;
      var serverChecks = 0;
      final plan = await _plan(
        _controller(
          source: ClientManifestSource(
            client: MockClient((_) async {
              requests++;
              throw StateError('no request is allowed');
            }),
          ),
          checkServer: () async {
            serverChecks++;
            return _server();
          },
        ),
      );

      expect(requests, 0);
      expect(serverChecks, 1);
      expect(plan.client.state, ClientCheckState.disabled);
      expect(plan.newestPair, PairCompatibility.unknown);
      expect(plan.offer, UpdateOffer.server);
    });

    test('that cannot be read counts as off', () async {
      SharedPreferences.setMockInitialValues({
        'updates/client_check_enabled': 'broken',
      });
      final plan = await _plan(_controller(manifest: _release('0.2.0+7')));

      expect(plan.client.state, ClientCheckState.disabled);
    });
  });

  test('a release is newer by version, then by build number', () async {
    Future<bool> isNewer(String release, String version, String build) async =>
        (await _plan(
          _controller(
            manifest: _release(release),
            version: version,
            buildNumber: build,
          ),
        )).client.isNewer;

    expect(await isNewer('0.10.0+1', '0.9.0', '9'), isTrue);
    expect(await isNewer('0.2.0+7', '0.2.0', '6'), isTrue);
    expect(await isNewer('0.2.0+7', '0.2.0', '7'), isFalse);
    expect(await isNewer('0.2.0+7', '0.2.0', ''), isFalse);
    expect(await isNewer('0.2.0+7', '0.3.0', '1'), isFalse);
  });

  test('a bad manifest fails the client half alone', () async {
    final plan = await _plan(
      _controller(
        manifest: const ClientManifestException(
          ClientManifestProblem.wrongSignature,
        ),
      ),
    );

    expect(plan.client.state, ClientCheckState.unavailable);
    expect(plan.client.problem, ClientManifestProblem.wrongSignature);
    expect(plan.clientAsset, isNull);
    expect(plan.newestPair, PairCompatibility.unknown);
    expect(plan.offer, UpdateOffer.server);
  });

  test('a failed server check fails the server half alone', () async {
    final plan = await _plan(
      _controller(
        manifest: _release('0.2.0+7'),
        checkServer: () async => throw StateError('closed'),
      ),
    );

    expect(plan.server.state, ServerCheckState.unavailable);
    expect(plan.newestPair, PairCompatibility.unknown);
    expect(plan.offer, UpdateOffer.client);
  });

  test('a second check during one joins it', () async {
    var serverChecks = 0;
    final answer = Completer<ServerUpdateStatus>();
    final controller = _controller(
      manifest: _release('0.1.0+3'),
      checkServer: () {
        serverChecks++;
        return answer.future;
      },
    );
    final first = controller.check();
    final second = controller.check();
    expect(controller.isChecking, isTrue);
    answer.complete(_server());
    await Future.wait([first, second]);

    expect(serverChecks, 1);
    expect(controller.isChecking, isFalse);
    await controller.check();
    expect(serverChecks, 2);
  });

  group('the install order', () {
    Future<UpdatePlan> planFor(
      ClientRelease release,
      ServerUpdateStatus server, {
      String platform = 'linux',
    }) => _plan(
      _controller(
        manifest: release,
        checkServer: () async => server,
        platform: platform,
      ),
    );

    test('offers only the client while a newer one can be installed', () async {
      final plan = await planFor(_release('0.2.0+7'), _server());

      expect(plan.offer, UpdateOffer.client);
      expect(plan.clientAsset!.name, 'linux-package');
      expect(plan.newestPair, PairCompatibility.compatible);
    });

    test('offers the server once the client is current', () async {
      final plan = await planFor(_release('0.1.0+3'), _server());

      expect(plan.offer, UpdateOffer.server);
      expect(plan.clientAsset, isNull);
      expect(plan.clientHoldReason, isNull);
    });

    test('offers no server version of another or an unknown major', () async {
      for (final newest in [_major + 1, null]) {
        final plan = await planFor(
          _release('0.1.0+3'),
          _server(newest: newest),
        );
        expect(plan.offer, UpdateOffer.none, reason: '$newest');
      }
    });

    test('offers nothing when the server cannot be upgraded', () async {
      final plan = await planFor(
        _release('0.1.0+3'),
        _server(canUpgrade: false),
      );
      expect(plan.offer, UpdateOffer.none);
    });

    test('holds back a client that would lose the server', () async {
      final newMajor = _release('0.2.0+7', major: _major + 1);
      for (final server in [
        _server(),
        _server(newest: _major + 1, canUpgrade: false),
        _server(running: null, canUpgrade: false),
        const ServerUpdateStatus.unavailable(),
      ]) {
        final plan = await planFor(newMajor, server);
        expect(plan.clientHoldReason, ClientHoldReason.serverApiMajor);
        expect(plan.offer, isNot(UpdateOffer.client));
      }
    });

    test('a held client does not hold back the server upgrade', () async {
      final plan = await planFor(
        _release('0.2.0+7', major: _major + 1),
        _server(),
      );
      expect(plan.offer, UpdateOffer.server);
      expect(plan.newestPair, PairCompatibility.incompatible);
    });

    test('offers a new major when the server can follow from here', () async {
      final plan = await planFor(
        _release('0.2.0+7', major: _major + 1),
        _server(newest: _major + 1),
      );
      expect(plan.offer, UpdateOffer.client);
      expect(plan.clientHoldReason, isNull);
      expect(plan.newestPair, PairCompatibility.compatible);
    });

    test('a release without a package here holds nothing back', () async {
      final plan = await planFor(
        _release('0.2.0+7'),
        _server(),
        platform: 'android',
      );
      expect(plan.clientHoldReason, ClientHoldReason.noPackage);
      expect(plan.offer, UpdateOffer.server);
    });
  });

  test('an offered client is installed for this platform, once', () async {
    final installer = _FakeInstaller()..gate = Completer<void>();
    final controller = _controller(
      manifest: _release('0.2.0+7'),
      installer: installer,
    );
    await controller.check();
    expect(controller.canInstallClient, isTrue);

    final install = controller.installClient();
    await controller.installClient();

    expect(installer.installed, ['linux-package']);
    expect(controller.isInstallingClient, isTrue);
    expect(controller.clientDownload, 0.5);
    expect(installer.isCancelled(), isFalse);
    controller.dispose();
    expect(installer.isCancelled(), isTrue);
    installer.gate!.complete();
    await install;
  });

  test('a failed install says why and can be tried again', () async {
    final installer = _FakeInstaller()
      ..failure = const ClientInstallException('wrong checksum');
    final controller = _controller(
      manifest: _release('0.2.0+7'),
      installer: installer,
    );
    await controller.check();

    await controller.installClient();

    expect(controller.clientInstallError, 'wrong checksum');
    expect(controller.isInstallingClient, isFalse);
    expect(controller.canInstallClient, isTrue);

    await controller.check();
    expect(controller.clientInstallError, isNull);
  });

  test('an install that the user declined later can be started again', () async {
    // Android's own installer asks the user while this client keeps running.
    final installer = _FakeInstaller();
    final controller = _controller(
      manifest: _release('0.2.0+7'),
      installer: installer,
    );
    await controller.check();

    await controller.installClient();
    expect(controller.isInstallingClient, isFalse);
    expect(controller.clientInstallError, isNull);
    await controller.installClient();

    expect(installer.installed, hasLength(2));
  });

  test('a client that is held back or not newer is not installed', () async {
    for (final manifest in [
      _release('0.1.0+3'),
      _release('1.0.0+9', major: _major + 1),
    ]) {
      final installer = _FakeInstaller();
      final controller = _controller(manifest: manifest, installer: installer);
      await controller.check();

      expect(controller.canInstallClient, isFalse);
      await controller.installClient();
      expect(installer.installed, isEmpty);
    }
  });
}
