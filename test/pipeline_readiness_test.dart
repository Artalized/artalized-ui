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

// REQ-PLATFORM-075 AC 3: the readiness models parse the server's captured
// wire payload (integration_test/fixtures/pack_readiness_wire.json), and a
// missing `pipeline_readiness` key reads as no data rather than an error.

import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final wire =
      jsonDecode(
            File(
              'integration_test/fixtures/pack_readiness_wire.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;

  test('PipelineReadiness parses a ready and a refused pipeline', () {
    final readiness = PipelineReadiness.listFromJson(
      (wire['pack_readiness'] as Map<String, dynamic>)['pipeline_readiness'],
    );

    expect(readiness.map((entry) => entry.pipeline), [
      'ready-one',
      'refused-one',
    ]);
    expect(readiness[0].ready, isTrue);
    expect(readiness[0].issues, isEmpty);
    expect(readiness[1].ready, isFalse);
    expect(readiness[1].pack, 'reference');
    expect(readiness[1].issues, hasLength(1));
    expect(readiness[1].issues.single.reason, contains("'no-such-tier'"));
    expect(
      readiness[1].issues.single.remedy,
      contains('llm_model_mapping.json'),
    );
  });

  test(
    'PackInstallResult carries pipeline_readiness from the install reply',
    () {
      final result = PackInstallResult.fromJson(
        wire['packs_installed'] as Map<String, dynamic>,
      );

      expect(result.pipelineReadiness, hasLength(2));
      expect(
        result.pipelineReadiness.where((entry) => !entry.ready),
        hasLength(1),
      );
    },
  );

  test('an older server without pipeline_readiness yields no readiness', () {
    final result = PackInstallResult.fromJson({
      'type': 'packs_installed',
      'packs_installed': ['reference'],
    });

    expect(result.pipelineReadiness, isEmpty);
    expect(PipelineReadiness.listFromJson(null), isEmpty);
  });
}
