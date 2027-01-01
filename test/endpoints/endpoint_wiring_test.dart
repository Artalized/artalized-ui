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

import 'package:artalized_ui/src/auth/auth_client.dart';
import 'package:artalized_ui/src/auth/auth_controller.dart';
import 'package:artalized_ui/src/auth/secure_session_store.dart';
import 'package:artalized_ui/src/config/server_config.dart';
import 'package:artalized_ui/src/endpoints/endpoint_list_controller.dart';
import 'package:artalized_ui/src/endpoints/endpoint_list_store.dart';
import 'package:artalized_ui/src/endpoints/endpoint_probe.dart';
import 'package:flutter_test/flutter_test.dart';

class _Store implements SecureSessionStore {
  _Store(this.session);
  PersistedSession? session;
  int clears = 0;
  @override
  Future<PersistedSession?> read() async => session;
  @override
  Future<void> write(PersistedSession value) async => session = value;
  @override
  Future<void> clear() async {
    clears++;
    session = null;
  }
}

class _Client implements AuthClient {
  @override
  Future<AuthResult> login() => throw UnimplementedError();
  @override
  Future<void> logout() async {}
}

void main() {
  test('ServerConfig follows the active endpoint and setUrl edits it', () async {
    final controller = EndpointListController(
      store: InMemoryEndpointListStore(),
      probe: EndpointProbe(),
    );
    final config = ServerConfig(initialUrl: 'http://localhost:1')
      ..follow(controller);
    await controller.bootstrap(migrationSeedUrl: 'http://localhost:8765');
    expect(config.url, 'http://localhost:8765');
    final added = await controller.add(url: 'http://localhost:9000');
    await controller.select(added.endpoint!.id);
    expect(config.url, 'http://localhost:9000');
    config.setUrl('http://localhost:9100');
    await Future<void>.delayed(Duration.zero);
    expect(config.url, 'http://localhost:9100');
    expect(controller.active!.url, 'http://localhost:9100');
  });

  test('a changed address does not take the stored login along', () async {
    final controller = EndpointListController(
      store: InMemoryEndpointListStore(),
      probe: EndpointProbe(),
    );
    await controller.bootstrap(migrationSeedUrl: 'http://localhost:8765');
    final before = controller.active!;
    await controller.rename(before.id, 'Renamed');
    expect(controller.active!.sessionKey, before.sessionKey);
    await controller.updateUrl(before.id, 'http://localhost:9100');
    expect(controller.active!.id, before.id);
    expect(controller.active!.sessionKey, isNot(before.sessionKey));
  });

  test('rebind swaps sessions without clearing the previous store', () async {
    final first = _Store(
      const PersistedSession(sessionToken: 'a', userId: 'ua'),
    );
    final second = _Store(
      const PersistedSession(sessionToken: 'b', userId: 'ub'),
    );
    final auth = AuthController(_Client(), sessionStore: first);
    await auth.bootstrap();
    expect(auth.token, 'a');
    await auth.rebind(sessionStore: second);
    expect(auth.token, 'b');
    expect(first.clears, 0);
    expect(first.session, isNotNull);
    await auth.rebind(sessionStore: _Store(null));
    expect(auth.isAuthenticated, isFalse);
    expect(auth.bootstrapped, isTrue);
  });
}
