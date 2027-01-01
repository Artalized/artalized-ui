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

// REQ-PLATFORM-081 AC-004: the web client reloads past the browser cache, and a
// host that still serves the old build does not hold back the server upgrade.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/updates/web_reloader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _oldVersion = '{"version":"0.1.0","build_number":"3"}';
const _newVersion = '{"version":"0.2.0","build_number":"7"}';

ClientReleaseAsset _asset(String build) => ClientReleaseAsset(
  platform: 'web',
  name: 'artalized_ui-$build-web.tar.gz',
  url: Uri.parse('https://artalized.com/artalized_ui-$build-web.tar.gz'),
  sha256: 'a' * 64,
  size: 1,
);

/// The static host and the browser around the client.
class _Host {
  String version = _oldVersion;
  bool isDown = false;

  /// What the client asked for, in order.
  final List<String> calls = [];

  /// The reloader of a freshly loaded page.
  WebReloader page() => WebReloader(
    refetch: (path) async {
      calls.add(path);
      if (isDown) {
        throw StateError('no answer');
      }
      return path == 'version.json' ? version : '';
    },
    reload: () => calls.add('reload'),
  );
}

class _ManifestSource extends ClientManifestSource {
  String newest = '0.2.0+7';

  @override
  Future<ClientRelease> fetch() async => ClientRelease(
    version: newest.split('+').first,
    build: ClientBuild.tryParse(newest)!,
    publicApiMajor: kClientPublicApiMajor,
    assets: [_asset(newest)],
  );
}

class _Server implements ServerUpdateApiService {
  @override
  Future<ServerUpdateStatus> check() async => const ServerUpdateStatus(
    state: ServerCheckState.ok,
    runningPublicApiMajor: kClientPublicApiMajor,
    newestVersion: '0.3.0',
    newestPublicApiMajor: kClientPublicApiMajor,
    canUpgrade: true,
  );

  @override
  Future<ServerUpgradeReply> upgrade({
    required String targetVersion,
    required int clientPublicApiMajor,
    required bool confirm,
  }) => throw UnimplementedError();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Host host;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    host = _Host();
  });

  test('refetches the entry files before it reloads', () async {
    await host.page().install(_asset('0.2.0+7'));

    expect(host.calls.last, 'reload');
    expect(
      host.calls,
      containsAll(['', 'flutter_bootstrap.js', 'main.dart.js', 'version.json']),
    );
    expect(host.calls.where((call) => call == 'reload'), hasLength(1));
  });

  test('a host that does not answer, or a cancel, reloads nothing', () async {
    host.isDown = true;
    await expectLater(
      host.page().install(_asset('0.2.0+7')),
      throwsA(isA<ClientInstallException>()),
    );
    host.isDown = false;
    await expectLater(
      host.page().install(_asset('0.2.0+7'), isCancelled: () => true),
      throwsA(isA<ClientInstallException>()),
    );

    expect(host.calls, isNot(contains('reload')));
    expect(await host.page().canDeliver(_asset('0.2.0+7')), isTrue);
  });

  test('a host that still serves the old build gives way to the server '
      'upgrade until it changes', () async {
    final manifest = _ManifestSource();
    Future<UpdateController> check() async {
      final controller = UpdateController(
        versionInfo: AppVersionInfo(
          packageInfo: PackageInfo(
            appName: 'Artalized',
            packageName: 'artalized_ui',
            version: '0.1.0',
            buildNumber: '3',
          ),
        ),
        server: _Server(),
        manifestSource: manifest,
        clientInstaller: host.page(),
        platform: 'web',
      );
      await controller.check();
      return controller;
    }

    final before = await check();
    expect(before.plan!.offer, UpdateOffer.client);
    await before.installClient();
    expect(host.calls, contains('reload'));

    final after = await check();
    expect(after.plan!.clientHoldReason, ClientHoldReason.outdatedHost);
    expect(after.canInstallClient, isFalse);
    expect(after.plan!.offer, UpdateOffer.server);

    // Another release, or an updated host, can be tried again.
    manifest.newest = '0.2.1+8';
    expect((await check()).plan!.offer, UpdateOffer.client);
    manifest.newest = '0.2.0+7';
    host.version = _newVersion;
    expect((await check()).plan!.offer, UpdateOffer.client);
  });
}
