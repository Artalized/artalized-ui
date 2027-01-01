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

// REQ-UI-085 AC-001: unit coverage for the palette's fuzzy subsequence
// matcher. Pure Dart, no widget harness needed.

import 'package:artalized_ui/src/shortcuts/fuzzy_match.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('fuzzyMatch', () {
    test('exact prefix beats a mid-string match', () {
      final prefix = fuzzyMatch('pipe', 'pipeline-alpha');
      final midString = fuzzyMatch('pipe', 'demo-pipeline');

      expect(prefix, isNotNull);
      expect(midString, isNotNull);
      expect(prefix!.score, greaterThan(midString!.score));
    });

    test('non-adjacent query characters match as a subsequence', () {
      final match = fuzzyMatch('ppl', 'pipeline-alpha');

      expect(match, isNotNull);
      expect(match!.matchedIndexes, hasLength(3));
    });

    test('out-of-order query characters do not match', () {
      expect(fuzzyMatch('lpi', 'pipeline'), isNull);
    });

    test('matching is case-insensitive', () {
      expect(fuzzyMatch('PIPE', 'Pipeline-Alpha'), isNotNull);
      expect(fuzzyMatch('pipe', 'PIPELINE-ALPHA'), isNotNull);
    });

    test('an empty query matches every candidate with score 0', () {
      final match = fuzzyMatch('', 'anything-at-all');

      expect(match, isNotNull);
      expect(match!.score, 0);
      expect(match.matchedIndexes, isEmpty);
    });

    test('a non-empty query never matches an empty candidate', () {
      expect(fuzzyMatch('pipe', ''), isNull);
    });

    test('matched indexes name the exact candidate positions', () {
      final match = fuzzyMatch('ppl', 'pipeline');

      // p-i-p-e-l-i-n-e: 'p' at 0, 'p' at 2, 'l' at 4.
      expect(match, isNotNull);
      expect(match!.matchedIndexes, [0, 2, 4]);
    });
  });
}
