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

// REQ-PLATFORM-081: Check for updates in the demo walks through every outcome
// without a request and without replacing the installed client.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/demo/demo_updates.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the demo installs the client, then fails and repeats the server '
      'upgrade, and has a server that is too old', () async {
    SharedPreferences.setMockInitialValues({});
    final endpoint = DemoActiveEndpoint();
    final versionInfo = AppVersionInfo(
      packageInfo: PackageInfo(
        appName: 'Artalized',
        packageName: 'artalized_ui',
        version: '0.1.0',
        buildNumber: '1',
      ),
    );
    final manifest = DemoClientManifestSource(versionInfo);
    final controller = UpdateController(
      versionInfo: versionInfo,
      server: DemoServerUpdateApiService(endpoint),
      manifestSource: manifest,
      clientInstaller: DemoClientInstaller(manifest, stepDelay: Duration.zero),
      platform: 'linux',
      upgradePollInterval: Duration.zero,
    );
    addTearDown(controller.dispose);

    Future<ServerUpgradeResult> upgrade() async {
      expect(controller.plan!.offer, UpdateOffer.server);
      expect(await controller.upgradeServer(), isNotEmpty);
      expect(await controller.upgradeServer(confirm: true), isEmpty);
      while (controller.isUpgrading) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(controller.upgradeError, isNull);
      return controller.plan!.server.lastUpgrade!;
    }

    await controller.check();
    expect(controller.plan!.offer, UpdateOffer.client);
    await controller.installClient();
    await controller.check();
    expect(controller.plan!.client.isNewer, isFalse);

    expect((await upgrade()).outcome, ServerUpgradeOutcome.rolledBack);
    expect((await upgrade()).outcome, ServerUpgradeOutcome.succeeded);
    expect(controller.plan!.server.runningVersion, '0.5.0');
    expect(controller.plan!.offer, UpdateOffer.none);

    endpoint.id = DemoActiveEndpoint.teamId;
    await controller.check();
    expect(controller.plan!.server.isTooOld, isTrue);
  });
}
