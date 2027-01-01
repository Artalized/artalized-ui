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

// Guards the offline demo's removal behaviour against the live server's
// `remove_pack` (REQ-UI-123): removing a first-party pack retires its
// pipelines and never refuses, the pack going back to Available because it
// still resolves from the platform; removing a third-party pack deletes it.
// The demo fake has to behave the same way, or the offline build lets a user
// do something the real one rejects, or the reverse -- which is exactly what
// the demo exists to prevent.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('removing a first-party pack returns it to Available, unregistered',
      () async {
    final service = DemoPacksApiService();

    await service.removePack('demo-project', 'reference');

    final installed = await service.listInstalledPacks('/demo');
    final reference = installed.singleWhere((pack) => pack.name == 'reference');
    expect(reference.state, PackRegistrationState.unregistered);
    expect(reference.pipelinesRegistered, 0);
    expect(reference.signature.status, PackSignatureStatus.firstParty);
  });

  test('removing a pack that ships no pipelines never refuses', () async {
    final service = DemoPacksApiService();

    await service.removePack('demo-project', 'noop');
    await service.removePack('demo-project', 'noop');

    final installed = await service.listInstalledPacks('/demo');
    expect(
      installed.singleWhere((pack) => pack.name == 'noop').state,
      PackRegistrationState.unregistered,
    );
  });

  test('the third-party pack leaves the project entirely', () async {
    final service = DemoPacksApiService();

    await service.removePack('demo-project', 'branch-ops');

    final installed = await service.listInstalledPacks('/demo');
    final available = await service.listAvailablePacks();
    expect(installed.map((pack) => pack.name), isNot(contains('branch-ops')));
    expect(available.map((pack) => pack.name), isNot(contains('branch-ops')));
  });

  test('removing a pack the project does not hold is refused with the reason',
      () async {
    final service = DemoPacksApiService();

    await expectLater(
      service.removePack('demo-project', 'never-installed'),
      throwsA(
        isA<PackApiException>().having(
          (e) => e.message,
          'message',
          contains("Pack 'never-installed' is not installed"),
        ),
      ),
    );
  });

  test('removing then re-installing a first-party pack restores its pipelines',
      () async {
    final service = DemoPacksApiService();
    final overview = DemoPipelineOverviewApiService();
    await overview.initialize('demo-project');
    final before = (await overview.listPipelines()).map((p) => p.id).toSet();

    await service.removePack('demo-project', 'reference');
    final during = (await overview.listPipelines()).map((p) => p.id).toSet();
    await service.installBundledPack('demo-project', 'reference');
    final after = (await overview.listPipelines()).map((p) => p.id).toSet();

    expect(during.length, lessThan(before.length),
        reason: 'the pack ships pipelines in the demo project');
    expect(after, before);
  });

  test('the seeded available list carries every extra pack', () async {
    final extras = [
      for (var i = 0; i < 25; i++) PackSummary(name: 'extra-$i'),
    ];
    final service = DemoPacksApiService(additionalAvailablePacks: extras);

    final available = await service.listAvailablePacks();

    expect(available.map((pack) => pack.name),
        containsAll(extras.map((pack) => pack.name)));
  });
}
