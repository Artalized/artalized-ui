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

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/src/endpoints/endpoint_probe.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final fixture = File('integration_test/fixtures/discovery_document_wire.json')
      .readAsStringSync();
  Map<String, dynamic> doc() => jsonDecode(fixture) as Map<String, dynamic>;

  EndpointProbe probeWith(Future<http.Response> Function(http.Request) h) =>
      EndpointProbe(
          client: MockClient(h), timeout: const Duration(milliseconds: 100));

  test('compatible', () async {
    final r = await probeWith((req) async {
      expect(req.url.path, '/api');
      expect(req.headers.containsKey('authorization'), isFalse);
      return http.Response(fixture, 200);
    }).probe('http://h');
    expect(r.reachable, isTrue);
    expect(r.compatible, isTrue);
    expect(r.serverVersion, isNull);
    expect(r.publicApiVersion, isNotNull);
  });

  test('major mismatch is reachable but incompatible', () async {
    final d = doc()..['public_api_major'] = 99;
    final r = await probeWith((_) async => http.Response(jsonEncode(d), 200))
        .probe('http://h');
    expect(r.reachable, isTrue);
    expect(r.compatible, isFalse);
  });

  test('server_version is read when present', () async {
    final d = doc()..['server_version'] = '2.3.4';
    final r = await probeWith((_) async => http.Response(jsonEncode(d), 200))
        .probe('http://h');
    expect(r.serverVersion, '2.3.4');
  });

  test('500, garbage, wrong service, timeout are unreachable', () async {
    final wrong = doc()..['service'] = 'other';
    final handlers = <Future<http.Response> Function(http.Request)>[
      (_) async => http.Response('', 500),
      (_) async => http.Response('not json', 200),
      (_) async => http.Response(jsonEncode(wrong), 200),
      (_) => Completer<http.Response>().future,
    ];
    for (final h in handlers) {
      final r = await probeWith(h).probe('http://h');
      expect(r.reachable, isFalse);
      expect(r.compatible, isFalse);
    }
  });
}
