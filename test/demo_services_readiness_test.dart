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

// REQ-PLATFORM-075 AC 3: the offline demo's Packs screen shows a pipeline
// that would be refused, with its reason and fix action, so the demo exercises
// what the real server reports.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'the demo reports one refused pipeline with a reason and a remedy',
    () async {
      final readiness = await DemoPacksApiService().getReadiness(
        'demo-project',
      );

      final refused = readiness.where((entry) => !entry.ready).toList();
      expect(refused, hasLength(1));
      expect(refused.single.issues.single.reason, isNotEmpty);
      expect(refused.single.issues.single.remedy, isNotEmpty);
      expect(readiness.where((entry) => entry.ready), isNotEmpty);
    },
  );

  test(
    'registering noop adds its ready pipeline to the install reply',
    () async {
      final service = DemoPacksApiService();

      final result = await service.installBundledPack('demo-project', 'noop');

      expect(result.pipelineReadiness.single.ready, isTrue);
      expect(
        (await service.getReadiness(
          'demo-project',
        )).where((entry) => entry.pack == 'noop'),
        hasLength(1),
      );
    },
  );
}
