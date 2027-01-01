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
import 'package:artalized_ui/src/config/server_config.dart';
import 'package:artalized_ui/src/models/project.dart';
import 'package:artalized_ui/src/running/running_pipelines_api_service.dart';
import 'package:artalized_ui/src/running/running_pipelines_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_web_socket_channel.dart';

const _project = Project(
  id: 'proj',
  name: 'Project',
  workspacePath: '/tmp/proj',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'active',
);

void main() {
  test('after a drop the running service reconnects, so a run that ends '
      'afterwards gets its ended-run entry', () async {
    final server = FakeRunServer()
      ..runs.add(FakeRunServer.run('run-1', 1, 'running'))
      ..runs.add(FakeRunServer.run('run-2', 2, 'running'));
    final controller = RunningPipelinesController(
      api: WebSocketRunningPipelinesApiService(
        serverConfig: ServerConfig(initialUrl: 'http://server'),
        authController: signedInAuth(),
        connector: server.connector,
        reconnectDelay: server.delay,
      ),
    );
    addTearDown(controller.dispose);
    await controller.setProjects([_project]);
    await pumpEventQueue();
    expect(controller.runningRuns, hasLength(2));

    server.channels.single.drop();
    await pumpEventQueue();
    expect(controller.isConnected, isFalse);

    // run-2 ended while the client was away.
    server.runs[1] = FakeRunServer.run('run-2', 2, 'completed');
    await server.elapse();

    expect(server.channels, hasLength(2));
    final channel = server.channels.last;
    expect(channel.sentOfType('runs.subscribe').first['scope'], 'project');
    expect(
      channel.sentOfType('runs.subscribe').map((f) => f['scope_id']),
      contains('run-1'),
    );
    expect(controller.isConnected, isTrue);
    expect(controller.runningRuns.map((r) => r.runId), ['run-1']);

    channel.push({
      'type': 'run_state_changed',
      'run_id': 'run-1',
      'pipeline_id': 'p1',
      'project_id': 'proj',
      'status': 'completed',
      'run_number': 1,
    });
    await pumpEventQueue();

    expect(controller.endedRuns.map((r) => r.runId), ['run-1']);
    expect(controller.endedRuns.single.run.status, 'completed');
  });

  test('a sign-in that the server ended is ended here too', () async {
    final server = FakeRunServer();
    final auth = AuthController(_AcceptingAuthClient());
    await auth.login();
    final controller = RunningPipelinesController(
      api: WebSocketRunningPipelinesApiService(
        serverConfig: ServerConfig(initialUrl: 'http://server'),
        authController: auth,
        connector: server.connector,
        reconnectDelay: server.delay,
      ),
    );
    addTearDown(controller.dispose);
    await controller.setProjects([_project]);
    await pumpEventQueue();

    // A dropped connection alone is no reason to sign out.
    server.channels.single.drop();
    await pumpEventQueue();
    expect(auth.isAuthenticated, isTrue);

    server.refusesSession = true;
    await server.elapse();
    expect(auth.isAuthenticated, isFalse);
    expect(auth.signInEnd, SignInEnd.unknown);
  });

  for (final (code, end) in [
    (4001, SignInEnd.removed),
    (4002, SignInEnd.signedOut),
  ]) {
    test('close code $code ends the sign-in with its reason', () async {
      final server = FakeRunServer();
      final auth = AuthController(_AcceptingAuthClient());
      await auth.login();
      final controller = RunningPipelinesController(
        api: WebSocketRunningPipelinesApiService(
          serverConfig: ServerConfig(initialUrl: 'http://server'),
          authController: auth,
          connector: server.connector,
          reconnectDelay: server.delay,
        ),
      );
      addTearDown(controller.dispose);
      await controller.setProjects([_project]);
      await pumpEventQueue();

      server.channels.single.drop(code);
      await pumpEventQueue();
      expect(auth.isAuthenticated, isFalse);
      expect(auth.signInEnd, end);

      // Another service that learns it later knows less.
      await auth.logout(because: SignInEnd.unknown);
      expect(auth.signInEnd, end);
      await auth.login();
      expect(auth.signInEnd, isNull);
      await auth.logout();
      expect(auth.signInEnd, isNull);
    });
  }
}

class _AcceptingAuthClient implements AuthClient {
  @override
  Future<AuthResult> login() async => const AuthResult(token: 't', userId: 'u');

  @override
  Future<void> logout() async {}
}
