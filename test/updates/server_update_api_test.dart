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

// REQ-PLATFORM-081 AC-002, AC-005, AC-008: the two update calls on the wire,
// against a real WebSocket.

import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../integration_test/helpers/fake_auth_client.dart';
import '../../integration_test/helpers/mock_server.dart';

typedef _Json = Map<String, dynamic>;

/// Every `update.check_ok` reply in the fixture, whatever it is filed under.
Iterable<_Json> _checkReplies(Object? node) sync* {
  if (node is _Json && node['type'] == 'update.check_ok') {
    yield node;
  } else if (node is Map) {
    yield* node.values.expand(_checkReplies);
  } else if (node is List) {
    yield* node.expand(_checkReplies);
  }
}

void main() {
  late MockServer server;
  late AuthController auth;
  late WebSocketServerUpdateApiService service;
  late List<_Json> received;
  late _Json reply;

  setUp(() async {
    received = [];
    server = await MockServer.start();
    addTearDown(server.stop);
    server.respondToWebSocket('/', (session) async {
      received.add(await session.receiveJson());
      session.sendJson({'type': 'auth_ok', 'user_id': 'owner'});
      received.add(await session.receiveJson());
      session.sendJson(reply);
      await session.done;
    });
    auth = AuthController(FakeAuthClient());
    await auth.login();
    service = WebSocketServerUpdateApiService(
      serverConfig: ServerConfig(initialUrl: server.url),
      authController: auth,
    );
  });

  test('reads every reply of the server fixture', () async {
    final fixture = jsonDecode(
      File('test/updates/fixtures/update_check_wire.json').readAsStringSync(),
    );
    final replies = _checkReplies(fixture).toList();
    expect(replies, isNotEmpty);

    for (final wire in replies) {
      reply = {...wire, 'a_later_field': 1};
      final status = await service.check();

      expect(received.last, {'type': 'update.check'});
      expect(status.state.name, wire['check']);
      expect(status.isTooOld, isFalse);
      expect(status.unavailableReason, wire['unavailable_reason']);
      expect(status.runningVersion, wire['running_version']);
      expect(status.runningPublicApiMajor, wire['running_public_api_major']);
      expect(status.newestVersion, wire['newest_version']);
      expect(status.newestPublicApiMajor, wire['newest_public_api_major']);
      expect(
        status.newestPublicApiMajorReason,
        wire['newest_public_api_major_reason'],
      );
      expect(status.canUpgrade, wire['can_upgrade']);
      expect(status.cannotUpgradeReason, wire['cannot_upgrade_reason']);
      expect(status.cannotUpgradeMessage, wire['cannot_upgrade_message']);
      expect(status.manualSteps, wire['manual_steps']);
      final progress = wire['upgrade_in_progress'];
      expect(status.upgradeInProgress?.attemptId, progress?['attempt_id']);
      expect(status.upgradeInProgress?.phase, progress?['phase']);
      final last = wire['last_upgrade'];
      expect(status.lastUpgrade?.attemptId, last?['attempt_id']);
      expect(status.lastUpgrade?.previousVersion, last?['previous_version']);
      expect(status.lastUpgrade?.targetVersion, last?['target_version']);
      expect(status.lastUpgrade?.outcome.wireName, last?['outcome']);
      expect(status.lastUpgrade?.error, last?['error']);
      expect(status.lastUpgrade?.rollbackError, last?['rollback_error']);
    }
  });

  test('a released server without the call is too old, not broken', () async {
    server.respondTo(
      '/api',
      (_) => const MockResponse(
        body:
            '{"service":"artalized","public_api_major":0,'
            '"public_api_version":"0.9","server_version":"0.1.0"}',
      ),
    );
    reply = {
      'type': 'error',
      'message': "Unknown message type: 'update.check'",
    };
    final status = await service.check();

    expect(status.state, ServerCheckState.unavailable);
    expect(status.isTooOld, isTrue);
    expect(status.runningVersion, '0.1.0');
    expect(status.runningPublicApiMajor, 0);
  });

  test('another refusal is reported with its code', () async {
    reply = {'type': 'error', 'code': 'not_authorized', 'message': 'No.'};

    await expectLater(
      service.check(),
      throwsA(
        isA<ServerUpdateException>()
            .having((e) => e.code, 'code', 'not_authorized')
            .having((e) => e.message, 'message', 'No.'),
      ),
    );
  });

  test('a server that cannot be reached gives a ServerUpdateException',
      () async {
    await server.stop();
    await expectLater(service.check(), throwsA(isA<ServerUpdateException>()));
  });

  Future<ServerUpgradeReply> upgrade({bool confirm = false}) => service.upgrade(
    targetVersion: '0.3.0',
    clientPublicApiMajor: 1,
    confirm: confirm,
  );

  test('an upgrade names its target, the pinned major and the confirmation',
      () async {
    reply = {
      'type': 'server.upgrade_started',
      'attempt_id': 'a-1',
      'target_version': '0.3.0',
    };
    final started = await upgrade(confirm: true);

    expect(received.last, {
      'type': 'server.upgrade',
      'target_version': '0.3.0',
      'client_public_api_major': 1,
      'confirm': true,
    });
    expect(started, isA<ServerUpgradeStarted>());
    expect((started as ServerUpgradeStarted).attemptId, 'a-1');
  });

  test('a warning carries the active runs', () async {
    reply = {
      'type': 'server.upgrade_warning',
      'running_pipelines': [
        {'pipeline_id': 'p', 'name': 'nightly', 'workspace_path': '/work/a'},
      ],
    };
    final warning = await upgrade();

    expect(warning, isA<ServerUpgradeWarning>());
    final run = (warning as ServerUpgradeWarning).activeRuns.single;
    expect((run.name, run.workspacePath), ('nightly', '/work/a'));
  });

  test('a refused upgrade gives the code and message', () async {
    reply = {
      'type': 'error',
      'code': 'target_not_newest',
      'message': 'A newer version was published.',
    };
    await expectLater(
      upgrade(),
      throwsA(
        isA<ServerUpdateException>().having(
          (e) => e.code,
          'code',
          'target_not_newest',
        ),
      ),
    );
  });
}
