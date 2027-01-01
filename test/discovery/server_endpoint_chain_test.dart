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
import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const devJson = ResolvedServerEndpoint(
    url: 'http://127.0.0.1:7001',
    source: '/home/u/.artalized/dev.json',
    workspacePath: '/home/u',
  );
  const registered = ResolvedServerEndpoint(
    url: 'http://127.0.0.1:7002',
    source: 'registered service',
  );
  const pinned = ResolvedServerEndpoint(
    url: 'https://pinned.example',
    source: 'config.toml [server] url',
  );
  const override = 'http://override:1';

  ServerReachabilityCheck answering(Set<String> urls) =>
      (url) async => urls.contains(url);

  Future<ResolvedServerEndpoint> resolve(
    Set<String> answers, {
    bool withOverride = true,
    bool withDevJson = true,
    bool withRegistered = true,
    bool withPinned = true,
  }) => resolveServerEndpointChain(
    override: withOverride ? override : null,
    devJson: withDevJson ? devJson : null,
    registered: withRegistered ? [registered] : const [],
    pinned: withPinned ? pinned : null,
    isReachable: answering(answers),
  );

  test(
    'a refusing dev.json is skipped for an answering registered service',
    () async {
      final resolved = await resolve({registered.url}, withOverride: false);
      expect(resolved.url, registered.url);
      expect(resolved.source, registered.source);
      expect(resolved.skipped.map((s) => s.source), [devJson.source]);
    },
  );

  test(
    'the first answering candidate in chain order wins for every subset',
    () async {
      final all = <String>[override, devJson.url, registered.url, pinned.url];
      for (var mask = 1; mask < 16; mask++) {
        final answers = <String>{
          for (var i = 0; i < 4; i++)
            if (mask & (1 << i) != 0) all[i],
        };
        final resolved = await resolve(answers);
        final expected = all.firstWhere(answers.contains);
        expect(resolved.url, expected, reason: 'mask $mask');
        expect(resolved.skipped, hasLength(all.indexOf(expected)));
      }
    },
  );

  test('the override wins when it answers', () async {
    final resolved = await resolve({override, devJson.url});
    expect(resolved.url, override);
    expect(resolved.source, 'explicit override');
    expect(resolved.skipped, isEmpty);
  });

  test('pinned is used only when the others refuse or are absent', () async {
    expect((await resolve({pinned.url, registered.url})).url, registered.url);
    final last = await resolve({pinned.url});
    expect(last.url, pinned.url);
    expect(last.skipped, hasLength(4 - 1));
    final alone = await resolve(
      {pinned.url},
      withOverride: false,
      withDevJson: false,
      withRegistered: false,
    );
    expect(alone.url, pinned.url);
    expect(alone.skipped, isEmpty);
  });

  test('nothing answering returns the first non-null candidate', () async {
    final resolved = await resolve(<String>{}, withOverride: false);
    expect(resolved.url, devJson.url);
    expect(resolved.source, devJson.source);
    expect(resolved.skipped, isEmpty);
  });

  test('no candidate at all returns the built-in default', () async {
    final resolved = await resolve(
      <String>{},
      withOverride: false,
      withDevJson: false,
      withRegistered: false,
      withPinned: false,
    );
    expect(resolved.url, defaultServerUrl);
    expect(resolved.source, 'built-in default');
    expect(resolved.isDiscovered, isFalse);
  });

  test('describe names the winning source and each skipped one', () async {
    final line = (await resolve({
      registered.url,
    }, withOverride: false)).describe();
    expect(line, contains('(source: registered service)'));
    expect(line, contains('skipped ${devJson.source} (did not answer)'));
  });
}
