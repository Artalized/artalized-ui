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

// The platform pipeline corpus the client's parser and editor tests read.
//
// The client lives in its own repository, so the pipelines and demo scenarios
// the platform ships are not next to it. Tests read them from a corpus
// directory laid out like the platform tree (`packs/`, `packs-dist/`,
// `demo/pipelines/`): `ARTALIZED_PLATFORM_CORPUS` when set, otherwise
// `.platform-corpus/` at the client root. CI checks the platform repository
// out there at the release tag that `platform-pin.json` names; locally, point
// the variable (or a `.platform-corpus` symlink) at a platform checkout. See
// doc/test.md, "Platform corpus".
//
// A test that reads the corpus passes `skip: platformCorpusSkip`: it is
// skipped where no corpus exists (the plain `flutter test` of the shared
// Flutter workflow), and runs wherever one does. The integration job sets
// `ARTALIZED_REQUIRE_PLATFORM_CORPUS=1`, which never skips, so a corpus that
// failed to check out fails those tests instead of hiding them.

import 'dart:io';

/// Environment variable naming the platform corpus directory.
const String platformCorpusVariable = 'ARTALIZED_PLATFORM_CORPUS';

/// Root of the platform corpus, relative to the client root unless absolute.
String get platformCorpusRoot {
  final fromEnvironment = Platform.environment[platformCorpusVariable];
  if (fromEnvironment != null && fromEnvironment.isNotEmpty) {
    return fromEnvironment;
  }
  return '.platform-corpus';
}

/// [relative] (for example `demo/pipelines/agent-dialogue.yaml`) inside the
/// platform corpus.
String platformCorpusPath(String relative) => '$platformCorpusRoot/$relative';

/// Environment variable that forbids skipping corpus tests (`1`).
const String requirePlatformCorpusVariable =
    'ARTALIZED_REQUIRE_PLATFORM_CORPUS';

/// The `skip:` value for a test that reads the platform corpus: `null` (run)
/// when the corpus directory exists or when [requirePlatformCorpusVariable] is
/// `1`, otherwise a reason naming how to provide the corpus.
String? get platformCorpusSkip {
  if (Platform.environment[requirePlatformCorpusVariable] == '1') return null;
  if (Directory(platformCorpusRoot).existsSync()) return null;
  return 'no platform corpus at $platformCorpusRoot: set '
      '$platformCorpusVariable to a platform checkout (doc/test.md, '
      '"Platform corpus")';
}
