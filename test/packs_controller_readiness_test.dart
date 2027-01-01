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

// REQ-PLATFORM-075 AC 3: the controller holds per-pack readiness, a failed
// readiness fetch never breaks the pack list, and an install reply is the
// newest word on the packs it covers.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../integration_test/helpers/fake_packs_api_service.dart';

const _refused = PipelineReadiness(
  pack: 'reference',
  pipeline: 'refused-one',
  ready: false,
  issues: [ReadinessIssue(reason: 'bad model', remedy: 'use haiku')],
);
const _ready = PipelineReadiness(
  pack: 'reference',
  pipeline: 'ready-one',
  ready: true,
);

PacksController _controller(FakePacksApiService api) =>
    PacksController(api, projectId: 'p', workspacePath: '/w');

void main() {
  test('load fills readiness grouped by pack', () async {
    final controller = _controller(
      FakePacksApiService(
        initialInstalled: const [PackSummary(name: 'reference')],
        readiness: const [_ready, _refused],
      ),
    );

    await controller.load();

    expect(controller.readinessByPack.keys, ['reference']);
    expect(controller.readinessByPack['reference'], hasLength(2));
  });

  test(
    'a failed readiness fetch keeps the pack list and shows no marks',
    () async {
      final controller = _controller(
        FakePacksApiService(
          initialInstalled: const [PackSummary(name: 'reference')],
          readinessFetchFails: true,
        ),
      );

      await controller.load();

      expect(controller.error, isNull);
      expect(controller.installedPacks, hasLength(1));
      expect(controller.readinessByPack, isEmpty);
    },
  );

  test('an install reply supplies marks the readiness fetch did not', () async {
    final controller = _controller(
      FakePacksApiService(
        available: const [PackSummary(name: 'reference')],
        readinessFetchFails: true,
        readinessOnInstall: const [_ready, _refused],
      ),
    );
    await controller.load();

    await controller.installBundled('reference');

    expect(controller.readinessByPack['reference'], hasLength(2));
    expect(
      controller.readinessByPack['reference']!.where((entry) => !entry.ready),
      hasLength(1),
    );
  });
}
