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

// REQ-PLATFORM-075 AC 5 (TC-005): a run refused by startup validation stays
// listed in the Runs document with failed status after it ends, like any
// other finished run. The refused run is the shape the server puts on the
// wire for it: a `run_state_changed` for a run that goes `queued` (or is
// first seen) and then `failed` with no node runs at all, and a `runs.list`
// row that carries `failure_kind: configuration_error`. The tests drive the
// real `ArtalizedApp` shell and read the rendered Runs tab.

import 'dart:async';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_packs_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_launcher_api_service.dart';
import 'helpers/fake_pipeline_monitor_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/fake_secure_session_store.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

const _userId = 'test-user';

const _project = Project(
  id: 'project-a',
  name: 'Project A',
  workspacePath: '/tmp/project-a',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'pipe-breakdown',
  pipelineConfig: '.artalized/pipelines/breakdown.yaml',
  status: 'registered',
  userInvocable: true,
  pack: 'artalized/acme',
);

const _refusedRunId = 'run-refused';
const _refusedRunNumber = 1;

/// The `runs.list` row the server returns for the refused run: `failed`,
/// classified `configuration_error`, ended, and with no node runs.
const _refusedRunRow = PipelineRun(
  id: _refusedRunId,
  runNumber: _refusedRunNumber,
  branch: 'main',
  status: 'failed',
  startedAt: '2026-01-01T00:01:00Z',
  endedAt: '2026-01-01T00:01:01Z',
  failureReason: "node 'classify_intent': model 'haiku' is not among defaults",
  failureKind: 'configuration_error',
);

RunStateChange _refusedRunState(String status) => RunStateChange(
  runId: _refusedRunId,
  pipelineId: _pipeline.id,
  status: status,
  projectId: _project.id,
  runNumber: _refusedRunNumber,
);

/// A running-pipelines feed whose first `runs.list` answer is held back, so a
/// test can let the run end while the seed read is still in flight.
class _GatedRunningService extends FakeRunningPipelinesApiService {
  _GatedRunningService({required super.pipelinesByProject});

  final seedGate = Completer<List<PipelineRun>>();

  @override
  Future<List<PipelineRun>> listRunsForPipeline(
    String projectId,
    String pipelineId,
  ) => seedGate.future;
}

/// An overview feed whose run reads are held back and then answered with the
/// state the run had before it was refused.
class _GatedOverviewService extends FakePipelineOverviewApiService {
  _GatedOverviewService({required super.initialPipelines});

  final seedGate = Completer<void>();

  @override
  Future<List<RunningRunSummary>> listRunningRuns(List<Pipeline> _) async {
    await seedGate.future;
    return [
      RunningRunSummary(
        pipelineId: _pipeline.id,
        run: const PipelineRun(
          id: _refusedRunId,
          runNumber: _refusedRunNumber,
          branch: 'main',
          status: 'queued',
          startedAt: '2026-01-01T00:01:00Z',
        ),
      ),
    ];
  }
}

Future<void> _pumpWorkbench(
  WidgetTester tester, {
  required FakeRunningPipelinesApiService runningApi,
  required FakePipelineOverviewApiService overviewApi,
  bool settle = true,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1280, 800);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  SharedPreferences.setMockInitialValues({
    'last-active-project/$_userId': _project.id,
  });
  final server = await MockServer.start();
  server.respondTo(
    '/health',
    (_) => const MockResponse(body: '{"status":"ok"}'),
  );
  addTearDown(server.stop);
  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(userId: _userId),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      sessionStore: FakeSecureSessionStore(
        initial: const PersistedSession(sessionToken: 'tok', userId: _userId),
      ),
      projectApiService: FakeProjectApiService(
        initialProjects: const [_project],
      ),
      pipelineApiService: FakePipelineApiService(
        initialPipelines: const [_pipeline],
      ),
      pipelineLauncherApiService: FakePipelineLauncherApiService(),
      monitorServiceFactory: (_, _) =>
          FakePipelineMonitorApiService(runs: const []),
      pipelineOverviewApiServiceFactory: () => overviewApi,
      runningPipelinesApiServiceFactory: () => runningApi,
      packsApiServiceFactory: () => FakePacksApiService(),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
    ),
  );
  await pumpUntil(
    tester,
    () => find.byType(WorkbenchShell).evaluate().isNotEmpty,
    description: 'workbench shell mounted',
  );
  if (settle) await tester.pumpAndSettle();
}

void _expectListedAsFailed(WidgetTester tester) {
  final row = find.byKey(WorkbenchRunsDocument.rowKey(_refusedRunId));
  expect(row, findsOneWidget, reason: 'the refused run stays listed');
  expect(
    tester
        .widget<Text>(
          find.descendant(
            of: row,
            matching: find.byKey(WorkbenchRunRow.statusKey(_refusedRunId)),
          ),
        )
        .data,
    'Failed',
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'AC 5: a run refused at startup (queued then failed, no node runs) stays '
    'listed as failed in the Runs tab',
    (tester) async {
      final runningApi = FakeRunningPipelinesApiService(
        pipelinesByProject: {
          _project.id: const [_pipeline],
        },
      );
      final overviewApi = FakePipelineOverviewApiService(
        initialPipelines: const [_pipeline],
      );
      await _pumpWorkbench(
        tester,
        runningApi: runningApi,
        overviewApi: overviewApi,
      );

      // One broadcast burst: the engine refuses the run before any node
      // runs, so the server reports `queued` and `failed` back to back.
      for (final status in ['queued', 'failed']) {
        runningApi.emitRunState(_refusedRunState(status));
        overviewApi.emitRunState(_refusedRunState(status));
      }
      await tester.pumpAndSettle();
      await openRailDestination(tester, WorkbenchRail.runsKey);

      _expectListedAsFailed(tester);
    },
  );

  testWidgets(
    'AC 5: a refused run first seen already failed stays listed as failed',
    (tester) async {
      final runningApi = FakeRunningPipelinesApiService(
        pipelinesByProject: {
          _project.id: const [_pipeline],
        },
      );
      final overviewApi = FakePipelineOverviewApiService(
        initialPipelines: const [_pipeline],
      );
      await _pumpWorkbench(
        tester,
        runningApi: runningApi,
        overviewApi: overviewApi,
      );

      runningApi.emitRunState(_refusedRunState('failed'));
      overviewApi.emitRunState(_refusedRunState('failed'));
      await tester.pumpAndSettle();
      await openRailDestination(tester, WorkbenchRail.runsKey);

      _expectListedAsFailed(tester);
    },
  );

  testWidgets(
    'AC 5: a seed read that predates the refusal does not bring the refused '
    'run back as queued',
    (tester) async {
      final runningApi = _GatedRunningService(
        pipelinesByProject: {
          _project.id: const [_pipeline],
        },
      );
      final overviewApi = FakePipelineOverviewApiService(
        initialPipelines: const [_pipeline],
      );
      await _pumpWorkbench(
        tester,
        runningApi: runningApi,
        overviewApi: overviewApi,
      );

      // The run is refused while the controller's `runs.list` seed read is
      // still in flight; that read was answered before the refusal, so it
      // still reports the run as queued. Only the live feed carries the
      // transition (the overview's own subscription lags it).
      for (final status in ['queued', 'failed']) {
        runningApi.emitRunState(_refusedRunState(status));
      }
      await tester.pumpAndSettle();
      runningApi.seedGate.complete([
        const PipelineRun(
          id: _refusedRunId,
          runNumber: _refusedRunNumber,
          branch: 'main',
          status: 'queued',
          startedAt: '2026-01-01T00:01:00Z',
        ),
      ]);
      await tester.pumpAndSettle();
      await openRailDestination(tester, WorkbenchRail.runsKey);

      _expectListedAsFailed(tester);
    },
  );

  testWidgets(
    'AC 5: a refused run the server lists after a reload is shown as failed',
    (tester) async {
      final runningApi = FakeRunningPipelinesApiService(
        pipelinesByProject: {
          _project.id: const [_pipeline],
        },
        runsByPipeline: {
          _pipeline.id: const [_refusedRunRow],
        },
      );
      final overviewApi = FakePipelineOverviewApiService(
        initialPipelines: const [_pipeline],
        initialTerminal: [
          RunningRunSummary(pipelineId: _pipeline.id, run: _refusedRunRow),
        ],
      );
      await _pumpWorkbench(
        tester,
        runningApi: runningApi,
        overviewApi: overviewApi,
      );
      await openRailDestination(tester, WorkbenchRail.runsKey);

      _expectListedAsFailed(tester);
    },
  );

  testWidgets(
    'AC 5: an overview read that predates the refusal does not show the '
    'refused run as live',
    (tester) async {
      final runningApi = FakeRunningPipelinesApiService(
        pipelinesByProject: {
          _project.id: const [_pipeline],
        },
      );
      final overviewApi = _GatedOverviewService(
        initialPipelines: const [_pipeline],
      );
      await _pumpWorkbench(
        tester,
        runningApi: runningApi,
        overviewApi: overviewApi,
        settle: false,
      );

      overviewApi.emitRunState(_refusedRunState('failed'));
      runningApi.emitRunState(_refusedRunState('failed'));
      await tester.pump();
      overviewApi.seedGate.complete();
      await tester.pumpAndSettle();
      await openRailDestination(tester, WorkbenchRail.overviewKey);

      final lastRun = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byKey(ProjectOverviewTab.lastRunCellKey(_pipeline.id)),
              matching: find.byType(Text),
            ),
          )
          .map((text) => text.data ?? '')
          .join();
      expect(lastRun, contains('Failed'));
    },
  );
}
