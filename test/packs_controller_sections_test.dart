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
// REQ-UI-123: the controller partitions the server's listings into Installed
// and Available, filters and ranks both by the search query, and asks the
// project's pipeline list to refresh after an install or a removal.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../integration_test/helpers/fake_packs_api_service.dart';

const _registered = PackSummary(
  name: 'registered',
  pipelinesShipped: 1,
  pipelinesRegistered: 1,
);
const _unregistered = PackSummary(
  name: 'unregistered',
  pipelinesShipped: 1,
  state: PackRegistrationState.unregistered,
);
const _noPipelines = PackSummary(name: 'no-pipelines');

PacksController _controller(
  FakePacksApiService api, {
  Future<void> Function()? onPipelinesChanged,
}) => PacksController(
  api,
  projectId: 'p',
  workspacePath: '/w',
  onPipelinesChanged: onPipelinesChanged,
);

List<String> _names(List<PackSummary> packs) => [
  for (final pack in packs) pack.name,
];

void main() {
  test('installed-state packs are Installed, unregistered and unheld packs '
      'are Available, and no pack is in both', () async {
    final controller = _controller(
      FakePacksApiService(
        initialInstalled: const [_registered, _unregistered, _noPipelines],
        // The platform lists every bundled pack, held ones included.
        available: const [
          PackSummary(name: 'registered'),
          PackSummary(name: 'unregistered'),
          PackSummary(name: 'not-held'),
        ],
      ),
    );

    await controller.load();

    expect(_names(controller.installedPacks), ['registered', 'no-pipelines']);
    expect(_names(controller.availablePacks), ['not-held', 'unregistered']);
    expect(
      _names(
        controller.installedPacks,
      ).toSet().intersection(_names(controller.availablePacks).toSet()),
      isEmpty,
    );
  });

  test('the search matches name and description case-insensitively and '
      'the counts follow the matches', () async {
    final controller = _controller(
      FakePacksApiService(
        initialInstalled: const [
          PackSummary(name: 'Alpha', description: 'Builds the QUOKKA index'),
          PackSummary(name: 'beta'),
        ],
        available: const [PackSummary(name: 'gamma-alpha')],
      ),
    );
    await controller.load();

    controller.setQuery('ALPHA');
    expect(_names(controller.installedPacks), ['Alpha']);
    expect(_names(controller.availablePacks), ['gamma-alpha']);

    controller.setQuery('quokka');
    expect(_names(controller.installedPacks), ['Alpha']);
    expect(controller.availablePacks, isEmpty);

    controller.setQuery('  ');
    expect(controller.installedPacks, hasLength(2));
    expect(controller.totalAvailableCount, 1);
  });

  test(
    'a full-name match leads, then prefixes, substrings and descriptions',
    () async {
      final controller = _controller(
        FakePacksApiService(
          available: [
            for (final name in ['pack-100', 'my-pack-1', 'pack-10', 'pack-1'])
              PackSummary(name: name),
            const PackSummary(name: 'zzz', description: 'see pack-1 notes'),
          ],
        ),
      );
      await controller.load();

      controller.setQuery('pack-1');

      expect(_names(controller.availablePacks), [
        'pack-1',
        'pack-10',
        'pack-100',
        'my-pack-1',
        'zzz',
      ]);
    },
  );

  test(
    'installing and removing each ask the pipeline list to refresh',
    () async {
      var refreshes = 0;
      final controller = _controller(
        FakePacksApiService(
          initialInstalled: const [_registered, _unregistered],
        ),
        onPipelinesChanged: () async => refreshes++,
      );
      await controller.load();

      await controller.installBundled('unregistered');
      expect(refreshes, 1);
      await controller.removePack('registered');
      expect(refreshes, 2);
      await controller.installArtifact(
        name: 'widgets',
        origin: 'https://packs.example.com/w.tar.gz',
        sha256: 'a' * 64,
      );
      expect(refreshes, 3);
    },
  );

  test('a failed install leaves the lists alone, clears the busy mark and '
      'does not refresh the pipeline list', () async {
    var refreshes = 0;
    final controller = _controller(
      FakePacksApiService(
        initialInstalled: const [_unregistered],
        installFailureMessage: 'digest mismatch',
      ),
      onPipelinesChanged: () async => refreshes++,
    );
    await controller.load();

    await expectLater(
      controller.installBundled('unregistered'),
      throwsA(isA<PackApiException>()),
    );

    expect(controller.installingPacks, isEmpty);
    expect(_names(controller.availablePacks), ['unregistered']);
    expect(refreshes, 0);
  });

  test('a reload after the first load keeps hasLoaded set', () async {
    final controller = _controller(
      FakePacksApiService(initialInstalled: const [_registered]),
    );
    expect(controller.hasLoaded, isFalse);

    await controller.load();
    final reloading = controller.load();

    expect(controller.hasLoaded, isTrue);
    await reloading;
  });
}
