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

import 'package:artalized_ui/src/endpoints/server_endpoint.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('JSON round trip carries no token-like key', () {
    final endpoint = ServerEndpoint.create(
      url: 'http://h',
      name: 'H',
      insecureAcknowledged: true,
    );
    final json = endpoint.toJson();
    expect(ServerEndpoint.fromJson(json), endpoint);
    for (final key in json.keys) {
      expect(key.toLowerCase(), isNot(contains('token')));
      expect(key.toLowerCase(), isNot(contains('session')));
    }
  });

  test('ids are unique and survive copyWith', () {
    final a = ServerEndpoint.create(url: 'http://a', name: 'A');
    final b = ServerEndpoint.create(url: 'http://b', name: 'B');
    expect(a.id, isNot(b.id));
    expect(a.copyWith(name: 'Z').id, a.id);
  });

  test('palette has 8 colours', () {
    expect(kEndpointPalette, hasLength(8));
  });

  test('discovery source round-trips and old stored lists load unchanged', () {
    const managed = ServerEndpoint(
      id: kManagedEndpointId,
      url: 'http://127.0.0.1:1',
      name: 'L',
      colorValue: 1,
      discoverySource: 'registered service',
    );
    expect(ServerEndpoint.fromJson(managed.toJson()), managed);
    expect(managed.isManaged, isTrue);
    final legacy = ServerEndpoint.fromJson(<String, dynamic>{
      'id': 'x',
      'url': 'http://h',
      'name': 'H',
      'color': 1,
    });
    expect(legacy.discoverySource, isNull);
    expect(legacy.isManaged, isFalse);
    expect(legacy.toJson().containsKey('discovery_source'), isFalse);
  });
}
