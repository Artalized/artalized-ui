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

import 'package:artalized_ui/src/config/server_config.dart';
import 'package:artalized_ui/src/connection/live_connection.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_api_service.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_web_socket_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('after a drop the overview reconnects with backoff, subscribes and '
      'fetches again, so a run created meanwhile appears', () async {
    final server = FakeRunServer()
      ..runs.add(FakeRunServer.run('run-1', 1, 'completed'));
    final controller = PipelineOverviewController(
      projectId: 'proj',
      api: WebSocketPipelineOverviewApiService(
        serverConfig: ServerConfig(initialUrl: 'http://server'),
        authController: signedInAuth(),
        connector: server.connector,
        reconnectDelay: server.delay,
      ),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    expect(controller.recentTerminalRuns.map((r) => r.run.id), ['run-1']);

    server.down = true;
    server.channels.single.drop();
    await pumpEventQueue();
    expect(controller.isConnected, isFalse);
    expect(server.channels, hasLength(1), reason: 'the backoff comes first');

    // Six failed attempts: the wait doubles and is capped.
    for (var i = 0; i < 6; i++) {
      await server.elapse();
    }
    expect(server.delays.map((d) => d.inSeconds), [1, 2, 4, 8, 16, 30, 30]);
    expect(controller.isConnected, isFalse);

    server.runs.add(FakeRunServer.run('run-2', 2, 'completed'));
    server.down = false;
    await server.elapse();

    final channel = server.channels.last;
    expect(channel.sent.first['type'], 'resume');
    expect(channel.sentOfType('runs.subscribe').first['scope'], 'project');
    expect(channel.sentOfType('runs.list'), isNotEmpty);
    expect(controller.recentTerminalRuns.map((r) => r.run.id), [
      'run-2',
      'run-1',
    ]);
    expect(controller.connectionState, LiveConnectionState.connected);
    expect(controller.error, isNull);
  });
}
