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
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parsePinnedServerRecord (TC-014 step 1)', () {
    test('a string configured_server_url yields the pinned endpoint', () {
      final pinned = parsePinnedServerRecord(
        '{"port": 8765, "configured_server_url": "https://pinned.example"}',
      );
      expect(pinned?.url, 'https://pinned.example');
      expect(pinned?.source, 'config.toml [server] url');
    });

    test('missing, non-string, malformed and non-http values yield none', () {
      const records = <String>[
        '{"port": 8765}',
        '{"port": 8765, "configured_server_url": 7}',
        '{"port": 8765, "configured_server_url": "not a url"}',
        '{"port": 8765, "configured_server_url": "ftp://pinned.example"}',
        '{"port": 8765, "configured_server_url": "ws://pinned.example"}',
        '{"port": 8765, "configured_server_url": ""}',
        'not json',
        '[1]',
      ];
      for (final record in records) {
        expect(parsePinnedServerRecord(record), isNull, reason: record);
      }
    });

    test('the registered-port result is unchanged in every case', () {
      const records = <String>[
        '{"port": 8765}',
        '{"port": 8765, "configured_server_url": "https://pinned.example"}',
        '{"port": 8765, "configured_server_url": 7}',
        '{"port": 8765, "configured_server_url": "ftp://x"}',
      ];
      for (final record in records) {
        final registered = parseRegisteredServiceRecord(record);
        expect(registered?.url, 'http://127.0.0.1:8765', reason: record);
        expect(registered?.source, contains('registered service'));
      }
    });
  });

  group('precedence parity with the CLI chain (TC-014 steps 2-3)', () {
    // doc/configuration.md "CLI server URL": explicit override, then dev.json
    // (the registered record outside a workspace), then config.toml.
    const override = 'http://override:1';
    const devJson = ResolvedServerEndpoint(
      url: 'http://127.0.0.1:7001',
      source: 'dev.json',
    );
    const registered = ResolvedServerEndpoint(
      url: 'http://127.0.0.1:7002',
      source: 'registered service',
    );
    const pinned = ResolvedServerEndpoint(
      url: 'https://pinned.example',
      source: kPinnedServerSource,
    );

    Future<String> sourceChosen(Set<String> answering) async =>
        (await resolveServerEndpointChain(
          override: override,
          devJson: devJson,
          registered: [registered],
          pinned: pinned,
          isReachable: (url) async => answering.contains(url),
        )).source;

    test('each source wins only when every higher one refuses', () async {
      expect(
        await sourceChosen({override, devJson.url, registered.url, pinned.url}),
        'explicit override',
      );
      expect(
        await sourceChosen({devJson.url, registered.url, pinned.url}),
        'dev.json',
      );
      expect(
        await sourceChosen({registered.url, pinned.url}),
        'registered service',
      );
      expect(await sourceChosen({pinned.url}), kPinnedServerSource);
    });
  });

  group('client-only contract (TC-014 step 5)', () {
    test('no TOML dependency in pubspec.yaml', () {
      expect(
        File('pubspec.yaml').readAsStringSync().toLowerCase(),
        isNot(contains('toml')),
      );
    });

    test('nothing under lib/ imports a TOML package or writes config.toml', () {
      final offenders = <String>[];
      for (final entity in Directory('lib').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) {
          continue;
        }
        final text = entity.readAsStringSync();
        final importsToml = RegExp(
          r"import\s+'package:[^']*toml",
        ).hasMatch(text);
        final writesConfig =
            text.contains('config.toml') &&
            RegExp(r'writeAs(String|Bytes)|openWrite').hasMatch(text);
        if (importsToml || writesConfig) {
          offenders.add(entity.path);
        }
      }
      expect(offenders, isEmpty);
    });
  });
}
