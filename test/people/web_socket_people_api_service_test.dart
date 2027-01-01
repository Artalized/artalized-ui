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

// REQ-SERVER-044: the People page over a real loopback connection.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../integration_test/helpers/fake_auth_client.dart';

typedef _Reply = Map<String, dynamic>? Function(Map<String, dynamic> request);

void main() {
  late List<Map<String, dynamic>> requests;

  setUp(() => requests = []);

  Future<WebSocketPeopleApiService> connect(
    _Reply reply, {
    bool closes = false,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((raw) {
        final message = jsonDecode(raw as String) as Map<String, dynamic>;
        if (message['type'] == 'resume') {
          socket.add(jsonEncode({'type': 'auth_ok'}));
          return;
        }
        requests.add(message);
        final answer = reply(message);
        if (answer != null) socket.add(jsonEncode(answer));
        if (closes) unawaited(socket.close());
      });
    });
    return _service('http://127.0.0.1:${server.port}');
  }

  test('reads the accounts', () async {
    final service = await connect(
      (_) => {
        'type': 'accounts',
        'remote_access': true,
        'accounts': [
          {
            'email': 'owner@example.com',
            'subject': 's',
            'access': 'owner',
            'in_server_config': false,
            'sign_ins': 2,
            'last_signed_in_at': '2026-12-30T10:00:00+00:00',
            'connections': 1,
            'remote_connections': 1,
            'connected_since': '2026-12-30T10:00:00+00:00',
          },
          {
            'email': null,
            'subject': null,
            'access': 'this computer',
            'in_server_config': false,
            'sign_ins': 0,
            'last_signed_in_at': null,
            'connections': 1,
            'remote_connections': 0,
            'connected_since': null,
          },
        ],
      },
    );

    final people = await service.list();

    expect(people.remoteAccess, isTrue);
    expect(people.accounts.first.access, AccountAccess.owner);
    expect(people.accounts.first.signIns, 2);
    expect(people.accounts.last.access, AccountAccess.local);
    expect(people.accounts.last.email, isNull);
  });

  test('sends each change', () async {
    const replies = {
      'account_add': 'account_added',
      'account_remove': 'account_removed',
      'account_sign_out': 'account_signed_out',
    };
    final service = await connect(
      (request) => {'type': replies[request['type']], 'email': 'a@b.c'},
    );

    await service.add('a@b.c');
    await service.remove('a@b.c');
    await service.signOut('a@b.c');

    expect(requests.map((request) => request['type']), replies.keys);
    expect(requests.map((request) => request['email']).toSet(), {'a@b.c'});
  });

  test('passes on why the server refuses', () async {
    final service = await connect(
      (_) => {'type': 'error', 'code': 'not_authorized', 'message': 'No.'},
    );

    await expectLater(
      service.list(),
      throwsA(
        isA<PeopleApiException>()
            .having((e) => e.message, 'message', 'No.')
            .having((e) => e.code, 'code', 'not_authorized'),
      ),
    );
  });

  test('an older server that does not know the request is refused', () async {
    final service = await connect(
      (_) => {'type': 'error', 'message': "Unknown message type: 'x'"},
    );

    await expectLater(service.list(), throwsA(isA<PeopleApiException>()));
  });

  test('a server that is silent, closes or is gone is an error', () async {
    final silent = await connect((_) => null);
    final closing = await connect((_) => null, closes: true);
    final gone = await _service('http://127.0.0.1:1');

    for (final service in [silent, closing, gone]) {
      await expectLater(service.list(), throwsA(isA<PeopleApiException>()));
    }
  });
}

Future<WebSocketPeopleApiService> _service(String url) async {
  final authController = AuthController(FakeAuthClient());
  await authController.login();
  return WebSocketPeopleApiService(
    serverConfig: ServerConfig(initialUrl: url),
    authController: authController,
    timeout: const Duration(milliseconds: 500),
  );
}
