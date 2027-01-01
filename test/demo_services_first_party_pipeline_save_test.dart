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

// Guards the offline demo's REQ-PLATFORM-031 editor surface: a first-party
// pack's pipeline opens in the editor (it resolves from the platform) but the
// live server refuses to save it back, because a first-party pack is never
// installed or authored into the workspace, so there is no workspace-owned
// copy for the write to land in. The demo fake has to refuse it the same way,
// or the offline build lets a user save an edit the real one rejects — on the
// exact two reference-pack pipelines the demo ships for editing.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const firstPartyPipelines = [
    'reference:pipelines/example-fan-out-static.yaml',
    'reference:pipelines/example-fan-out-dynamic.yaml',
  ];

  test('saving a first-party pack pipeline is refused with the server\'s reason',
      () async {
    final service = DemoPipelineEditorApiService();

    for (final config in firstPartyPipelines) {
      final original = (await service.readPipeline('/demo', config)).yaml;

      await expectLater(
        service.writePipeline('/demo', config, 'pipeline:\n  id: edited\n'),
        throwsA(
          isA<PipelineEditorApiException>()
              .having(
                (e) => e.message,
                'message',
                allOf(
                  contains("Pipeline '$config' belongs to pack 'reference'"),
                  contains('ships with the platform'),
                  contains('.artalized/pipelines/'),
                ),
              )
              // REQ-UI-079: the offline demo must carry the same `code` the
              // live server's `pack_is_first_party` refusal does — a demo
              // fake that refuses with the right words but no code would
              // leave the offline build showing the plain save-error banner
              // while the live build shows the actionable copy-into-workspace
              // one.
              .having(
                (e) => e.code,
                'code',
                packIsFirstPartyWriteErrorCode,
              ),
        ),
      );

      expect(
        (await service.readPipeline('/demo', config)).yaml,
        original,
        reason: 'a refused save leaves the pipeline untouched',
      );
    }
  });

  test('a workspace-owned pipeline stays saveable', () async {
    final service = DemoPipelineEditorApiService();
    const config = '.artalized/pipelines/development.yaml';
    const body = 'pipeline:\n  id: development\n  nodes: {}\n';

    await service.writePipeline('/demo', config, body);

    expect((await service.readPipeline('/demo', config)).yaml, body);
  });

  test('a third-party pack pipeline stays saveable', () async {
    // The refusal is scoped to the packs the platform ships, not to every
    // pack address — a third-party pack really was installed into the
    // project (authored or fetched), so its pipeline is the project's own
    // file.
    final service = DemoPipelineEditorApiService();
    const config = 'branch-ops:pipelines/theirs.yaml';
    const body = 'pipeline:\n  id: theirs\n  nodes: {}\n';

    await service.writePipeline('/demo', config, body);

    expect((await service.readPipeline('/demo', config)).yaml, body);
  });
}
