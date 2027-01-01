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

// REQ-BUG-022 criterion 1: the health probe is a plain GET with no
// `Authorization` header, so a browser sends no CORS preflight for it, and a
// 200 reply reads as connected.
import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _TokenAuthClient implements AuthClient {
  @override
  Future<AuthResult> login() async =>
      const AuthResult(token: 'fake-token', userId: 'test-user');

  @override
  Future<void> logout() async {}
}

void main() {
  test(
    'health probe carries no Authorization header and reads connected',
    () async {
      final authController = AuthController(_TokenAuthClient());
      await authController.login();
      expect(authController.token, 'fake-token');

      final probes = <http.Request>[];
      final controller = ConnectionController(
        serverConfig: ServerConfig(initialUrl: 'http://localhost:1'),
        authController: authController,
        httpClient: MockClient((request) async {
          probes.add(request);
          return http.Response('OK', 200);
        }),
        pollInterval: const Duration(hours: 1),
      );
      addTearDown(controller.dispose);

      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(probes, isNotEmpty);
      expect(probes.first.url.path, '/health');
      expect(probes.first.headers.containsKey('Authorization'), isFalse);
      expect(controller.status, ConnectionStatus.connected);
    },
  );
}
