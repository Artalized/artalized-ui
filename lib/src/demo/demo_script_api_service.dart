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

import '../scripts/script_api_service.dart';

/// In-memory [ScriptApiService] for the offline demo and widget tests.
///
/// Any well-formed reference serves a sample script chosen by its extension
/// (shell, Python, or prompt text for any other file). A reference qualified
/// with a pack reports that pack, and a reference listed in [missingScripts]
/// reports the server's not-found wording naming it. A reference with a
/// `..` segment or a backslash is refused as the server refuses it.
class DemoScriptApiService implements ScriptApiService {
  DemoScriptApiService({
    this.firstPartyPacks = const {'reference', 'artalized', 'acme'},
    this.missingScripts = const {},
  });

  final Set<String> firstPartyPacks;

  /// References that resolve to no file.
  final Set<String> missingScripts;

  static const sampleShell = '''
#!/usr/bin/env bash
# Deploys the build to the target host.
set -euo pipefail

target="\${1:-staging}"
echo "deploying to \$target"

if [ -z "\${RELEASE_TAG:-}" ]; then
  echo "RELEASE_TAG is not set" >&2
  exit 1
fi

for step in build upload verify; do
  echo "step: \$step"
done
''';

  static const samplePython = '''
#!/usr/bin/env python3
"""Validates the upstream output and prints a verdict."""

import json
import sys

REQUIRED_KEYS = ("summary", "count")


def main() -> int:
    payload = json.load(sys.stdin)
    missing = [key for key in REQUIRED_KEYS if key not in payload]
    if missing:
        print(f"missing keys: {missing}", file=sys.stderr)
        return 1
    print(json.dumps({"verdict": "ok", "count": payload["count"]}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
''';

  static const samplePrompt = '''
Summarise the upstream output in two sentences.

Keep the tone neutral and cite the node that produced each claim.
''';

  static bool _isMalformed(String scriptRef) {
    if (scriptRef.trim().isEmpty || scriptRef.contains('\\')) return true;
    final colon = scriptRef.indexOf(':');
    final path = colon < 0 ? scriptRef : scriptRef.substring(colon + 1);
    return path.split('/').any((segment) => segment == '..');
  }

  static String _contentFor(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.sh') || lower.endsWith('.bash')) return sampleShell;
    if (lower.endsWith('.py')) return samplePython;
    return samplePrompt;
  }

  @override
  Future<ScriptDocument> readScript(String workspace, String scriptRef) async {
    if (_isMalformed(scriptRef)) {
      throw ScriptReadException(
        'invalid_reference',
        "Script reference '$scriptRef' is malformed",
      );
    }
    if (missingScripts.contains(scriptRef)) {
      throw ScriptReadException('not_found', 'Script not found: $scriptRef');
    }
    final colon = scriptRef.indexOf(':');
    final pack = colon < 0 ? null : scriptRef.substring(0, colon);
    final relative = colon < 0 ? scriptRef : scriptRef.substring(colon + 1);
    final String path;
    if (pack == null) {
      path = relative;
    } else if (firstPartyPacks.contains(pack)) {
      path = '$pack:$relative';
    } else {
      path = '.artalized/packs/$pack/$relative';
    }
    return ScriptDocument(
      scriptRef: scriptRef,
      content: _contentFor(relative),
      path: path,
      pack: pack,
    );
  }
}
