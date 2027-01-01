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

// REQ-PACK-024: git-ops and github-ops left the platform. The live demo installs
// each from its signed GitHub Release, so the offline demo must show them the
// same way: installed packs carrying a verified Artalized publisher signature,
// absent from the bundled-pack picker, removable, and editable like any other
// installed pack -- never as first-party packs that ship with the platform.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const _releasedPacks = ['git-ops', 'github-ops'];

void main() {
  test('both packs are installed with a verified Artalized signature', () async {
    final installed = await DemoPacksApiService().listInstalledPacks('/demo');

    for (final name in _releasedPacks) {
      final pack = installed.singleWhere((pack) => pack.name == name);
      expect(pack.signature.status, PackSignatureStatus.verified,
          reason: '$name is installed from its signed release');
      expect(pack.signature.publisherId, 'artalized');
      expect(pack.signature.publisherName, 'Artalized');
      expect(pack.signature.status, isNot(PackSignatureStatus.firstParty));
    }
  });

  test('the bundled-pack picker does not offer them', () async {
    final available = await DemoPacksApiService().listAvailablePacks();

    expect(available.map((pack) => pack.name),
        isNot(anyOf(contains('git-ops'), contains('github-ops'))));
  });

  test('they are removable like any installed pack', () async {
    final service = DemoPacksApiService();

    for (final name in _releasedPacks) {
      await service.removePack('demo-project', name);
    }

    final installed = await service.listInstalledPacks('/demo');
    expect(installed.map((pack) => pack.name),
        isNot(anyOf(contains('git-ops'), contains('github-ops'))));
  });

  test('their pipelines open editable, not as platform-shipped', () async {
    final editor = DemoPipelineEditorApiService();

    final read = await editor.readPipeline(
        '/demo', 'git-ops:pipelines/commit.yaml');

    expect(read.readOnly, isFalse);
  });
}
