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
import 'package:artalized_ui/src/models/pipeline.dart';
import 'package:artalized_ui/src/pipelines/pipeline_api_service.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_api_service.dart';
import 'package:artalized_ui/src/running/running_pipelines_api_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_web_socket_channel.dart';

Pipeline _pipeline(String id) =>
    Pipeline(id: id, pipelineConfig: '$id.yaml', status: 'registered');

/// Answers the two pending `runs.list` requests, the later one first.
void _answerInReverse(FakeWebSocketChannel channel) {
  for (final request in channel.sentOfType('runs.list').reversed) {
    final pipelineId = request['pipeline_id'] as String;
    channel.push({
      'type': 'runs_list',
      'request_id': request['request_id'],
      'runs': [
        FakeRunServer.run(
          'run-of-$pipelineId',
          1,
          'completed',
          pipelineId: pipelineId,
        ),
      ],
      'has_more': false,
    });
  }
}

void _expectDistinctIds(FakeWebSocketChannel channel) {
  final ids = [
    for (final request in channel.sentOfType('runs.list'))
      request['request_id'],
  ];
  expect(ids, everyElement(isA<String>()));
  expect(ids.toSet(), hasLength(ids.length));
}

void main() {
  late FakeRunServer server;

  setUp(() => server = FakeRunServer()..answerRunsList = false);

  Future<WebSocketPipelineOverviewApiService> overview() async {
    final service = WebSocketPipelineOverviewApiService(
      serverConfig: ServerConfig(initialUrl: 'http://server'),
      authController: signedInAuth(),
      connector: server.connector,
    );
    addTearDown(service.dispose);
    await service.initialize('proj');
    return service;
  }

  Future<WebSocketRunningPipelinesApiService> running() async {
    final service = WebSocketRunningPipelinesApiService(
      serverConfig: ServerConfig(initialUrl: 'http://server'),
      authController: signedInAuth(),
      connector: server.connector,
    );
    addTearDown(service.dispose);
    await service.initialize();
    return service;
  }

  test('overview: out-of-order replies reach their own pipeline', () async {
    final service = await overview();
    final a = service.listTerminalRuns(_pipeline('a'));
    final b = service.listTerminalRuns(_pipeline('b'));
    _expectDistinctIds(server.channels.single);
    _answerInReverse(server.channels.single);

    expect((await a).runs.single.run.id, 'run-of-a');
    expect((await b).runs.single.run.id, 'run-of-b');
  });

  test('running: out-of-order replies reach their own pipeline', () async {
    final service = await running();
    final a = service.listRunsForPipeline('proj', 'a');
    final b = service.listRunsForPipeline('proj', 'b');
    _expectDistinctIds(server.channels.single);
    _answerInReverse(server.channels.single);

    expect((await a).single.id, 'run-of-a');
    expect((await b).single.id, 'run-of-b');
  });

  test('an error naming one request fails only that request', () async {
    final service = await running();
    final a = service.listRunsForPipeline('proj', 'a');
    final b = service.listRunsForPipeline('proj', 'b');
    final failed = expectLater(b, throwsA(isA<PipelineApiException>()));
    final channel = server.channels.single;
    final requests = channel.sentOfType('runs.list');
    channel.push({
      'type': 'error',
      'message': 'no such pipeline',
      'request_id': requests[1]['request_id'],
    });
    channel.push({
      'type': 'runs_list',
      'request_id': requests[0]['request_id'],
      'runs': [FakeRunServer.run('run-of-a', 1, 'completed')],
      'has_more': false,
    });

    await failed;
    expect((await a).single.id, 'run-of-a');
  });

  test('a reply without an id, with two requests pending, is not guessed '
      'at', () async {
    final service = await running();
    final a = service.listRunsForPipeline('proj', 'a');
    final b = service.listRunsForPipeline('proj', 'b');
    final failed = Future.wait([
      expectLater(a, throwsA(isA<PipelineApiException>())),
      expectLater(b, throwsA(isA<PipelineApiException>())),
    ]);
    server.channels.single.push({'type': 'runs_list', 'runs': <dynamic>[]});

    await failed;
  });
}
