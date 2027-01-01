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
import 'package:artalized_ui/src/pipelines/pipeline_overview_api_service.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_web_socket_channel.dart';
import 'support/paged_overview_api.dart';
import 'support/workbench_run_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('further pages load while the server reports has_more', () async {
    final api = PagedOverviewApi();
    final controller = PipelineOverviewController(projectId: 'proj', api: api);
    addTearDown(controller.dispose);
    await controller.initialize();
    expect(controller.recentTerminalRuns, hasLength(20));
    expect(controller.hasMoreTerminalRuns(), isTrue);
    expect(controller.hasMoreTerminalRuns('alpha'), isTrue);
    expect(controller.hasMoreTerminalRuns('other'), isFalse);

    await controller.loadMoreTerminalRuns();

    expect(api.requestedPages, [0, 1]);
    expect(controller.recentTerminalRuns, hasLength(22));
    expect(controller.hasMoreTerminalRuns(), isFalse);

    // A run ending live no longer trims the loaded pages away.
    api.emitRunState(
      const RunStateChange(
        runId: 'run-live',
        pipelineId: 'alpha',
        status: 'completed',
        runNumber: 23,
      ),
    );
    await pumpEventQueue();
    expect(controller.recentTerminalRuns, hasLength(23));
  });

  test('a page is asked for with its number and the terminal statuses, and '
      'reports has_more', () async {
    final server = FakeRunServer()..answerRunsList = false;
    final service = WebSocketPipelineOverviewApiService(
      serverConfig: ServerConfig(initialUrl: 'http://server'),
      authController: signedInAuth(),
      connector: server.connector,
    );
    addTearDown(service.dispose);
    await service.initialize('proj');

    final page = service.listTerminalRuns(fixturePipeline('alpha'), page: 2);
    final request = server.channels.single.sentOfType('runs.list').single;
    expect(request['page'], 2);
    expect(request['statuses'], [
      'completed',
      'failed',
      'cancelled',
      'incomplete',
    ]);
    server.channels.single.push({
      'type': 'runs_list',
      'request_id': request['request_id'],
      'runs': <dynamic>[],
      'has_more': true,
    });

    expect((await page).hasMore, isTrue);
  });
}
