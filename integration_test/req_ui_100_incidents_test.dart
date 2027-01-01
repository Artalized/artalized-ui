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

// REQ-UI-100 task-05: phone incident cards with relative timestamps and one
// labelled Resolve action, relative time in the medium/expanded list row, and
// labelled run-card actions (TC-006, TC-010 incidents coverage).

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_monitor_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

const _project = Project(
  id: 'proj-100-incidents',
  name: 'Incidents Project',
  workspacePath: '/tmp/incidents-100',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'pipe-100-incidents',
  pipelineConfig: '.artalized/pipelines/incidents.yaml',
  status: 'registered',
);

const _runningRun = PipelineRun(
  id: 'run-100-incidents',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

Incident _incident(int id, String nodeId, String lastOccurredAt) => Incident(
  id: id,
  runId: _runningRun.id,
  pipelineId: _pipeline.id,
  nodeId: nodeId,
  nodeType: 'script',
  failureReason: 'Deploy failed: exited non-zero',
  severity: 'error',
  resolved: false,
  occurrenceCount: 2,
  createdAt: '2026-01-01T00:00:00Z',
  lastOccurredAt: lastOccurredAt,
);

Future<FakeIncidentsApiService> _pumpAt(
  WidgetTester tester,
  Size size,
) async {
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  addTearDown(server.stop);
  final fiveMinutesAgo = DateTime.now()
      .toUtc()
      .subtract(const Duration(minutes: 5))
      .toIso8601String();
  final incidents = FakeIncidentsApiService(
    initialIncidents: [
      _incident(1, 'deploy', fiveMinutesAgo),
      _incident(2, 'build', fiveMinutesAgo),
    ],
  );
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: const [_project]),
      pipelineApiService: FakePipelineApiService(
        initialPipelines: const [_pipeline],
      ),
      pipelineOverviewApiServiceFactory: () =>
          FakePipelineOverviewApiService(initialPipelines: const [_pipeline]),
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(
        pipelinesByProject: {
          _project.id: [_pipeline],
        },
        runsByPipeline: {
          _pipeline.id: [_runningRun],
        },
      ),
      incidentsApiServiceFactory: () => incidents,
      monitorServiceFactory: (_, _) => FakePipelineMonitorApiService(),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await waitForWorkbench(tester);
  // REQ-UI-111: the phone shell lands on Overview; open Runs there.
  if (find.byKey(CompactShell.navBarKey).evaluate().isNotEmpty) {
    await openCompactDestination(tester, 'runs');
  }
  return incidents;
}

String _timestampText(WidgetTester tester, int id) {
  final text = find.descendant(
    of: find.byKey(IncidentsScreen.timestampKey(id)),
    matching: find.byType(Text),
  );
  return tester.widget<Text>(text.first).data ?? '';
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-UI-100 AC-006: incidents', () {
    testWidgets('at 360 px each incident is a card and Clear all closes them', (
      tester,
    ) async {
      final incidents = await _pumpAt(tester, const Size(360, 800));
      await openCompactDestination(tester, 'incidents');

      for (final id in [1, 2]) {
        expect(
          find.descendant(
            of: find.byKey(IncidentsScreen.rowKey(id)),
            matching: find.byType(Card),
          ),
          findsNothing,
          reason: 'the row key sits on the Card itself',
        );
        expect(
          tester.widget(find.byKey(IncidentsScreen.rowKey(id))),
          isA<Card>(),
        );
        expect(_timestampText(tester, id), '5m ago');
        expect(_timestampText(tester, id), isNot(contains('T')));
      }
      expect(find.text('Resolve'), findsNothing);

      await tester.tap(find.byKey(IncidentsScreen.clearAllKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(IncidentsScreen.confirmClearAllKey));
      await tester.pumpAndSettle();
      expect(incidents.resolveRequests.single, unorderedEquals([1, 2]));
      expect(find.byKey(IncidentsScreen.emptyKey), findsOneWidget);
    });

    for (final width in [800.0, 1440.0]) {
      testWidgets('at ${width.toInt()} px the list row shows relative time', (
        tester,
      ) async {
        await _pumpAt(tester, Size(width, 900));
        await openRailDestination(tester, WorkbenchRail.incidentsKey);
        expect(
          tester.widget(find.byKey(IncidentsScreen.rowKey(1))),
          isA<ListTile>(),
        );
        expect(_timestampText(tester, 1), '5m ago');
      });
    }

    testWidgets('at 360 px the run card shows labelled Open, Pause and Stop', (
      tester,
    ) async {
      await _pumpAt(tester, const Size(360, 800));
      await pumpUntil(
        tester,
        () => find
            .byKey(CompactRunsView.activeRowKey(_runningRun.id))
            .evaluate()
            .isNotEmpty,
        description: 'active run card',
      );
      for (final entry in {
        CompactRunsView.openKey(_runningRun.id): 'Open',
        CompactRunsView.pauseKey(_runningRun.id): 'Pause',
        CompactRunsView.stopKey(_runningRun.id): 'Stop',
      }.entries) {
        expect(
          find.descendant(
            of: find.byKey(entry.key),
            matching: find.text(entry.value),
          ),
          findsOneWidget,
        );
        expect(find.byKey(entry.key).hitTestable(), findsOneWidget);
      }
    });
  });
}
