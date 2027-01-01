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

// REQ-UI-085 AC-001 (recorded refinement default): a small local subsequence
// scorer rather than adding a fuzzy-match package -- no such dependency was
// present in `ui/pubspec.yaml`. Kept a pure Dart file (no Flutter import) so
// it is unit-testable under `ui/test/` without a widget harness.

/// The result of a successful [fuzzyMatch]: [score] ranks the match (higher
/// is better, comparable only between matches of the same query) and
/// [matchedIndexes] names which [String] positions of the candidate matched
/// the query, in order, so a palette row can bold them without re-running
/// the match.
class FuzzyMatch {
  const FuzzyMatch({required this.score, required this.matchedIndexes});

  final int score;
  final List<int> matchedIndexes;
}

/// Returns `null` when [query] is not a subsequence of [candidate]
/// (case-insensitively) -- every character of the query must appear in
/// [candidate], in order, though not necessarily adjacent to each other,
/// which is what "tolerates non-adjacent characters" means for AC-001. An
/// empty [query] matches every [candidate] with score 0 and no matched
/// indexes, so an unfiltered palette still lists everything.
///
/// When it matches, higher scores mean a better match: an exact prefix
/// match is worth the most, followed by a match starting right at the
/// candidate's start or immediately after a word boundary (space, `-`, `_`,
/// `.`, `/`, or a lower-to-upper case transition), and consecutive runs of
/// matched characters score higher than scattered single-character hits.
/// Each skipped candidate character costs a small penalty.
FuzzyMatch? fuzzyMatch(String query, String candidate) {
  if (query.isEmpty) {
    return const FuzzyMatch(score: 0, matchedIndexes: <int>[]);
  }

  final lowerQuery = query.toLowerCase();
  final lowerCandidate = candidate.toLowerCase();

  var queryIndex = 0;
  var score = 0;
  var consecutiveRun = 0;
  var skippedCount = 0;
  final matchedIndexes = <int>[];

  for (
    var i = 0;
    i < candidate.length && queryIndex < lowerQuery.length;
    i++
  ) {
    if (lowerCandidate[i] != lowerQuery[queryIndex]) {
      consecutiveRun = 0;
      skippedCount++;
      continue;
    }
    matchedIndexes.add(i);
    score += 10;
    if (i == 0 || _isWordBoundary(candidate, i)) score += 15;
    if (consecutiveRun > 0) score += consecutiveRun * 5;
    consecutiveRun++;
    queryIndex++;
  }

  if (queryIndex < lowerQuery.length) return null; // not every char matched

  score -= skippedCount;
  if (lowerCandidate.startsWith(lowerQuery)) score += 50;

  return FuzzyMatch(
    score: score,
    matchedIndexes: List.unmodifiable(matchedIndexes),
  );
}

/// Whether [candidate]'s character at [index] starts right after a word
/// boundary: a separator character, or a lowercase-to-uppercase transition
/// (e.g. the `A` in `pipelineAlpha`).
bool _isWordBoundary(String candidate, int index) {
  final previous = candidate[index - 1];
  if (previous == ' ' ||
      previous == '-' ||
      previous == '_' ||
      previous == '.' ||
      previous == '/') {
    return true;
  }
  final current = candidate[index];
  return _isLowerCaseLetter(previous) && _isUpperCaseLetter(current);
}

bool _isLowerCaseLetter(String char) =>
    char != char.toUpperCase() && char == char.toLowerCase();

bool _isUpperCaseLetter(String char) =>
    char != char.toLowerCase() && char == char.toUpperCase();
