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

import 'package:artalized_ui/src/endpoints/endpoint_address_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String? urlOf(EndpointAddressResult r) =>
      r is ParsedEndpointAddress ? r.url : null;

  group('parseUrl', () {
    test('accepts and normalises', () {
      expect(urlOf(EndpointAddressParser.parseUrl(' http://a.b:8080/ ')),
          'http://a.b:8080');
      expect(urlOf(EndpointAddressParser.parseUrl('https://a.b')),
          'https://a.b');
    });
    for (final bad in [
      '',
      'ftp://a.b',
      'a.b',
      'http://',
      'http://u:p@a.b',
      'http://a.b?x=1',
      'http://a.b#f',
    ]) {
      test('rejects "$bad"', () {
        expect(EndpointAddressParser.parseUrl(bad),
            isA<RejectedEndpointAddress>());
      });
    }
  });

  group('parsePayload', () {
    test('bare url', () {
      expect(urlOf(EndpointAddressParser.parsePayload('http://h:1')),
          'http://h:1');
    });
    test('link with percent-decoding and name', () {
      final r = EndpointAddressParser.parsePayload(
          'artalized://connect?url=https%3A%2F%2Fh.example%3A9%2F&name=Work%20box');
      expect(r, isA<ParsedEndpointAddress>());
      final parsed = r as ParsedEndpointAddress;
      expect(parsed.url, 'https://h.example:9');
      expect(parsed.suggestedName, 'Work box');
    });
    for (final bad in [
      'artalized://other?url=http%3A%2F%2Fh',
      'artalized://connect',
      'artalized://connect?url=ftp%3A%2F%2Fh',
      'mailto:x@y.z',
      'hello',
    ]) {
      test('rejects "$bad"', () {
        expect(EndpointAddressParser.parsePayload(bad),
            isA<RejectedEndpointAddress>());
      });
    }
    test('rejection names the problem', () {
      final r = EndpointAddressParser.parsePayload('hello')
          as RejectedEndpointAddress;
      expect(r.message, contains('Artalized server address'));
    });
  });

  group('isInsecureRemote', () {
    final cases = <String, bool>{
      'http://localhost:1': false,
      'http://127.0.0.1': false,
      'http://127.9.9.9': false,
      'http://[::1]:2': false,
      'http://192.168.1.5': true,
      'http://example.com': true,
      'https://example.com': false,
    };
    cases.forEach((url, expected) {
      test(url, () {
        expect(EndpointAddressParser.isInsecureRemote(Uri.parse(url)),
            expected);
      });
    });
  });

  test('defaultNameFor', () {
    expect(EndpointAddressParser.defaultNameFor(Uri.parse('https://a.b')),
        'a.b');
    expect(EndpointAddressParser.defaultNameFor(Uri.parse('https://a.b:443')),
        'a.b');
    expect(EndpointAddressParser.defaultNameFor(Uri.parse('http://a.b:8080')),
        'a.b:8080');
  });
}
