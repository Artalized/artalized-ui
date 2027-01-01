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

// REQ-UI-118 AC-006: the demo's fake script service mirrors the server's
// script.read replies and refusals, so the offline demo walks the same flow.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final service = DemoScriptApiService();

  test('a workspace script reads back at its own path with no pack', () async {
    final document = await service.readScript('/ws', 'demo/scripts/run.sh');

    expect(document.path, 'demo/scripts/run.sh');
    expect(document.pack, isNull);
    expect(document.content, DemoScriptApiService.sampleShell);
  });

  test('a first-party pack script shows the pack-relative path', () async {
    final document = await service.readScript(
      '/ws',
      'reference:scripts/flaky-deploy.sh',
    );

    expect(document.pack, 'reference');
    expect(document.path, 'reference:scripts/flaky-deploy.sh');
  });

  test('an authored pack script lives under .artalized/packs', () async {
    final document = await service.readScript('/ws', 'mypack:scripts/x.py');

    expect(document.pack, 'mypack');
    expect(document.path, '.artalized/packs/mypack/scripts/x.py');
    expect(document.content, DemoScriptApiService.samplePython);
  });

  test('any other extension serves prompt text', () async {
    final document = await service.readScript('/ws', 'a/prompt.txt');

    expect(document.content, DemoScriptApiService.samplePrompt);
  });

  test('traversal and backslash references are refused', () async {
    for (final ref in ['../x.sh', 'p:a/../b.sh', r'a\b.sh', '  ']) {
      await expectLater(
        service.readScript('/ws', ref),
        throwsA(
          isA<ScriptReadException>().having(
            (e) => e.code,
            'code',
            'invalid_reference',
          ),
        ),
        reason: ref,
      );
    }
  });

  test('a missing script reports not found naming the reference', () async {
    final missing = DemoScriptApiService(missingScripts: {'a/ghost.sh'});

    await expectLater(
      missing.readScript('/ws', 'a/ghost.sh'),
      throwsA(
        isA<ScriptReadException>()
            .having((e) => e.code, 'code', 'not_found')
            .having((e) => e.message, 'message', contains('a/ghost.sh')),
      ),
    );
  });
}
