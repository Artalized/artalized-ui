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
  group('resolveInitialServerUrl', () {
    test('a non-empty override wins over a discovered URL', () {
      final resolved = resolveInitialServerUrl(
        override: 'http://override:1',
        discovered: 'http://discovered:2',
      );

      expect(resolved, 'http://override:1');
    });

    test('an empty override falls through to the discovered URL', () {
      final resolved = resolveInitialServerUrl(
        override: '',
        discovered: 'http://discovered:2',
      );

      expect(resolved, 'http://discovered:2');
    });

    test(
      'no override and no discovered URL falls back to defaultServerUrl',
      () {
        final resolved = resolveInitialServerUrl(
          override: null,
          discovered: null,
        );

        expect(resolved, defaultServerUrl);
      },
    );
  });

  group('resolveServerEndpoint', () {
    const devJson = ResolvedServerEndpoint(
      url: 'http://127.0.0.1:7001',
      source: '/ws/.artalized/dev.json',
      workspacePath: '/ws',
    );
    const registered = ResolvedServerEndpoint(
      url: 'http://127.0.0.1:7002',
      source: 'registered service',
      workspacePath: '/pinned',
    );

    test('an explicit override beats every discovered source', () {
      final resolved = resolveServerEndpoint(
        override: 'http://override:1',
        devJson: devJson,
        registered: registered,
      );

      expect(resolved.url, 'http://override:1');
      expect(resolved.source, 'explicit override');
    });

    test('dev.json beats the registered service and names its workspace', () {
      final resolved = resolveServerEndpoint(
        devJson: devJson,
        registered: registered,
      );

      expect(resolved.workspacePath, '/ws');
      expect(resolved.describe(), contains('/ws/.artalized/dev.json'));
    });

    test('the registered service is used from outside any workspace', () {
      final resolved = resolveServerEndpoint(registered: registered);

      expect(resolved.url, 'http://127.0.0.1:7002');
      expect(resolved.describe(), contains('/pinned'));
    });

    test('the pinned address is the last source before the default', () {
      const pinned = ResolvedServerEndpoint(
        url: 'https://pinned.example',
        source: 'config.toml [server] url',
      );

      expect(
        resolveServerEndpoint(registered: registered, pinned: pinned).url,
        registered.url,
      );
      expect(resolveServerEndpoint(pinned: pinned).url, pinned.url);
    });

    test('nothing discovered falls back to the stated default', () {
      final resolved = resolveServerEndpoint();

      expect(resolved.url, defaultServerUrl);
      expect(resolved.describe(), contains('built-in default'));
    });
  });

  group('parseRegisteredServiceRecord', () {
    test('a pinned endpoint_port wins over port and carries the workspace', () {
      final parsed = parseRegisteredServiceRecord(
        '{"port": 8765, "endpoint_port": 7002, "pinned_workspace": "/ws"}',
      );

      expect(parsed?.url, 'http://127.0.0.1:7002');
      expect(parsed?.workspacePath, '/ws');
    });

    test('an unpinned record resolves its port with no workspace', () {
      final parsed = parseRegisteredServiceRecord('{"port": 8765}');

      expect(parsed?.url, 'http://127.0.0.1:8765');
      expect(parsed?.workspacePath, isNull);
    });

    test('unusable content resolves to null', () {
      expect(parseRegisteredServiceRecord('not json'), isNull);
      expect(parseRegisteredServiceRecord('{"port": 0}'), isNull);
      expect(parseRegisteredServiceRecord('[1]'), isNull);
    });
  });
}
