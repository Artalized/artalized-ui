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

import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../integration_test/helpers/fake_auth_client.dart';

// REQ-BUG-016 AC-4: which run the monitor opens when the requested one is not
// on the first page of the pipeline's runs, over the wire: `runs.get` is scoped
// to the project and answers `not_found` for a run of another one.

const _listedRun = 'run-newest';
const _olderRun = 'run-older';

Map<String, dynamic> _run(String id) => {
  'id': id,
  'pipeline_id': 'reg-1',
  'run_number': id == _olderRun ? 1 : 30,
  'status': 'failed',
  'start_timestamp': '2026-01-01T00:00:00Z',
  'node_runs': const <Object>[],
};

Map<String, dynamic>? _answer(Map<String, dynamic> request) {
  final runId = request['run_id'];
  return switch (request['type']) {
    'resume' => {'type': 'auth_ok'},
    'runs.subscribe' => {
      'type': 'runs_subscribed',
      'scope': request['scope'],
      'scope_id': request['scope_id'],
    },
    'runs.list' => {
      'type': 'runs_list',
      'runs': [_run(_listedRun)],
      'has_more': true,
    },
    'runs.get' when runId == _listedRun || runId == _olderRun => {
      'type': 'run',
      'run': _run(runId as String),
    },
    'runs.get' => {
      'type': 'error',
      'code': 'not_found',
      'message': "Run not found: '$runId'",
    },
    'runs.dag' => {
      'type': 'run_dag',
      'dag': {'run_id': runId, 'nodes': <Object>[], 'edges': <Object>[]},
    },
    _ => null,
  };
}

Future<PipelineMonitorController> _open(String runId) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((upgrade) async {
    final socket = await WebSocketTransformer.upgrade(upgrade);
    socket.listen((raw) {
      final request = jsonDecode(raw as String) as Map<String, dynamic>;
      final reply = _answer(request);
      if (reply == null) return;
      socket.add(jsonEncode({...reply, 'request_id': ?request['request_id']}));
    });
  });
  final auth = AuthController(FakeAuthClient());
  await auth.login();
  final controller = PipelineMonitorController(
    service: WebSocketPipelineMonitorApiService(
      serverConfig: ServerConfig(initialUrl: 'http://127.0.0.1:${server.port}'),
      authController: auth,
    ),
    projectId: 'alpha',
    projectName: 'Alpha Project',
    pipelineId: 'reg-1',
    initialRunId: runId,
  );
  addTearDown(controller.dispose);
  await controller.initialize();
  return controller;
}

void main() {
  test('an older run of the project opens and joins the run list', () async {
    final controller = await _open(_olderRun);

    expect(controller.error, isNull);
    expect(controller.selectedRun?.id, _olderRun);
    expect(controller.runs.map((run) => run.id), [_listedRun, _olderRun]);
  });

  test('a run the project does not have opens no other run and names the '
      'project', () async {
    final controller = await _open('run-of-another-project');

    expect(controller.loadState, MonitorLoadState.error);
    expect(controller.selectedRun, isNull);
    expect(controller.runNotInProjectMessage, contains('"Alpha Project"'));
  });
}
