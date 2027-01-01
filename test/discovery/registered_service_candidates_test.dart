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

/// REQ-BUG-015: a pinned `endpoint_port` nothing answers on must not hide the
/// live registered service the record also names.
void main() {
  group('parseRegisteredServiceCandidates', () {
    test('a pinned record yields endpoint_port then port, in order', () {
      final candidates = parseRegisteredServiceCandidates(
        '{"port": 8765, "endpoint_port": 7002, "pinned_workspace": "/ws"}',
      );

      expect(candidates.map((c) => c.url), [
        'http://127.0.0.1:7002',
        'http://127.0.0.1:8765',
      ]);
      expect(candidates[0].workspacePath, '/ws');
      expect(candidates[1].workspacePath, isNull);
      expect(candidates[0].source, isNot(candidates[1].source));
      expect(candidates[0].source, contains('registered service'));
      expect(candidates[0].source, contains('endpoint_port'));
      expect(candidates[1].source, contains('port'));
    });

    test('an unpinned record yields its port only', () {
      final candidates = parseRegisteredServiceCandidates('{"port": 8765}');

      expect(candidates.map((c) => c.url), ['http://127.0.0.1:8765']);
      expect(candidates.single.source, contains('registered service'));
    });

    test('endpoint_port equal to port yields one candidate', () {
      final candidates = parseRegisteredServiceCandidates(
        '{"port": 7002, "endpoint_port": 7002}',
      );

      expect(candidates, hasLength(1));
    });

    test('a record with only endpoint_port yields it alone', () {
      final candidates = parseRegisteredServiceCandidates(
        '{"endpoint_port": 7002, "pinned_workspace": "/ws"}',
      );

      expect(candidates.map((c) => c.url), ['http://127.0.0.1:7002']);
    });

    test('malformed or unusable content yields no candidates', () {
      for (final text in <String>[
        'not json',
        '[1]',
        '{"port": 0}',
        '{"port": "8765"}',
        '{}',
      ]) {
        expect(parseRegisteredServiceCandidates(text), isEmpty, reason: text);
      }
    });
  });

  group('the chain over the record candidates', () {
    final candidates = parseRegisteredServiceCandidates(
      '{"port": 8765, "endpoint_port": 7002, "pinned_workspace": "/ws"}',
    );
    final endpoint = candidates[0];
    final recordPort = candidates[1];

    Future<ResolvedServerEndpoint> resolve(Set<String> answering) =>
        resolveServerEndpointChain(
          registered: candidates,
          isReachable: (url) async => answering.contains(url),
        );

    test(
      'a dead endpoint_port falls through to the live record port',
      () async {
        final resolved = await resolve({recordPort.url});

        expect(resolved.url, recordPort.url);
        expect(resolved.workspacePath, isNull);
        expect(resolved.skipped.map((s) => s.source), [endpoint.source]);
      },
    );

    test('an answering endpoint_port still wins', () async {
      final resolved = await resolve({endpoint.url, recordPort.url});

      expect(resolved.url, endpoint.url);
      expect(resolved.workspacePath, '/ws');
      expect(resolved.skipped, isEmpty);
    });

    test('nothing answering returns the endpoint_port candidate', () async {
      final resolved = await resolve(<String>{});

      expect(resolved.url, endpoint.url);
      expect(resolved.skipped, isEmpty);
    });
  });
}
