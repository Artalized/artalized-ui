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
  group('pairingPayloadFor', () {
    test('strips trailing slash', () {
      expect(
        pairingPayloadFor('https://host:8443/base/'),
        'https://host:8443/base',
      );
    });

    test('drops userinfo, query and fragment', () {
      final payload = pairingPayloadFor(
        'https://user:pass@host/?token=abc#frag',
      );
      expect(payload, 'https://host');
      for (final secret in ['user', 'pass', 'token', 'abc', '@', '?', '#']) {
        expect(payload.contains(secret), isFalse, reason: secret);
      }
    });

    test('leaves a clean address unchanged', () {
      expect(
        pairingPayloadFor('http://192.168.1.10:8765'),
        'http://192.168.1.10:8765',
      );
    });

    for (final invalid in ['ftp://x', 'http://', 'garbage']) {
      test('rejects "$invalid"', () {
        expect(() => pairingPayloadFor(invalid), throwsArgumentError);
      });
    }
  });

  group('UnsupportedQrScanner', () {
    test('is unsupported', () {
      expect(const UnsupportedQrScanner().isSupported, isFalse);
    });
  });
}
