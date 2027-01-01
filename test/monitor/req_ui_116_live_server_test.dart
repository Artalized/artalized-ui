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

import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

// REQ-UI-116 AC-006: against a REAL server, the run monitor's own client (the
// WebSocket service and controller the screen is built on) reaches the repair
// run of the failed `deploy` node of a finished `example-watchdog-repair` run
// and shows the repair pipeline's nodes.
//
// Skipped unless the four REQ_UI_116_* variables name a live server that ran
// the reference pipeline, so the ordinary suite stays green without one.
// `server/tests/test_repair_run_real_server_e2e.py::live_server_for_the_ui`
// starts that server and prints the values, see doc/test.md.

class _NoopAuthClient implements AuthClient {
  @override
  Future<AuthResult> login() async =>
      const AuthResult(token: '', userId: 'anonymous');

  @override
  Future<void> logout() async {}
}

class _NoAuthController extends AuthController {
  _NoAuthController() : super(_NoopAuthClient());

  @override
  String? get token => '';
}

String? _env(String name) => Platform.environment[name];

void main() {
  final serverUrl = _env('REQ_UI_116_SERVER_URL');
  final projectId = _env('REQ_UI_116_PROJECT_ID');
  final pipelineId = _env('REQ_UI_116_PIPELINE_ID');
  final runId = _env('REQ_UI_116_RUN_ID');
  final configured =
      serverUrl != null &&
      projectId != null &&
      pipelineId != null &&
      runId != null;

  test(
    'the failed deploy node of a real example-watchdog-repair run opens its '
    'repair run and shows its nodes',
    () async {
      final service = WebSocketPipelineMonitorApiService(
        serverConfig: ServerConfig(initialUrl: serverUrl!),
        authController: _NoAuthController(),
      );
      addTearDown(service.dispose);
      final controller = PipelineMonitorController(
        service: service,
        projectId: projectId!,
        pipelineId: pipelineId!,
        initialRunId: runId,
      );
      addTearDown(controller.dispose);
      await controller.initialize();

      expect(controller.selectedRun?.id, runId);
      final repairs = controller.repairRunsOf('deploy');
      expect(repairs, hasLength(1));
      expect(repairs.single.attempt, 1);
      expect(controller.subRunScopesOf('deploy'), isEmpty);

      await controller.openRepairRun('deploy');

      expect(controller.scopeError, isNull);
      expect(controller.dag!.nodes.map((node) => node.id), ['begin', 'patch']);
      expect(
        controller.breadcrumbLabels.last,
        'Agent Watchdog repair, attempt 1',
      );
      expect(controller.dag!.nodes.map((node) => node.state).toSet(), {
        DagNodeState.completed,
      });
    },
    skip: configured
        ? false
        : 'set REQ_UI_116_SERVER_URL, REQ_UI_116_PROJECT_ID, '
              'REQ_UI_116_PIPELINE_ID and REQ_UI_116_RUN_ID to run against a '
              'real server',
  );
}
