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

// REQ-PLATFORM-077 AC 8: PackSummary reads the generated-pack provenance
// fields the server reports and stays unchanged for every other pack.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('fromJson reads the generated provenance fields', () {
    final pack = PackSummary.fromJson({
      'name': 'reference-generated',
      'provenance': 'generated',
      'generated_by': 'reference',
      'generation_key': 'abc123',
      'generation_error': null,
    });

    expect(pack.isGenerated, isTrue);
    expect(pack.generatedBy, 'reference');
    expect(pack.generationKey, 'abc123');
    expect(pack.generationError, isNull);
  });

  test('fromJson keeps a failing generator error verbatim', () {
    final pack = PackSummary.fromJson({
      'name': 'reference-generated',
      'provenance': 'generated',
      'generated_by': 'reference',
      'generation_key': null,
      'generation_error': 'the generator said no',
    });

    expect(pack.isGenerated, isTrue);
    expect(pack.generationKey, isNull);
    expect(pack.generationError, 'the generator said no');
  });

  test('a pack of any other provenance is not generated', () {
    final pack = PackSummary.fromJson({
      'name': 'reference',
      'provenance': 'first_party',
    });

    expect(pack.isGenerated, isFalse);
    expect(pack.generatedBy, isNull);
    expect(pack.generationError, isNull);
  });
}
