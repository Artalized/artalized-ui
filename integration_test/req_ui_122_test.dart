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

// REQ-UI-122: the workbench project switchers show which other projects need
// attention. Drives the real `ArtalizedApp` with Project A active and Project
// B carrying a running run: the sidebar switcher shows B's counts, the
// attention indicator appears while B has a waiting run or an unseen failure,
// and switching to B resets its failed count and clears the indicator.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_packs_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_monitor_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/fake_secure_session_store.dart';
import 'helpers/mock_server.dart';
import 'helpers/shell_navigation.dart';

const _userId = 'test-user'; // FakeAuthClient's default userId.

Project _project(String id, String name) => Project(
  id: id,
  name: name,
  workspacePath: '/tmp/$id',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
  ownerId: _userId,
);

final _projectA = _project('project-a', 'Project A');
final _projectB = _project('project-b', 'Project B');

const _pipelineB = Pipeline(
  id: 'pipe-b',
  pipelineConfig: 'b.yaml',
  status: 'registered',
);

const _runningRunB = PipelineRun(
  id: 'run-b1',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

late MockServer _healthServer;

/// Every running-pipelines fake the app mints: the attention controller's
/// and the active project's. A broadcast is sent to all of them, which is also
/// what proves the active-project controller ignores another project's runs.
final List<FakeRunningPipelinesApiService> _minted = [];

FakeRunningPipelinesApiService _mintRunningFake() {
  final fake = FakeRunningPipelinesApiService(
    pipelinesByProject: {
      _projectB.id: [_pipelineB],
    },
    runsByPipeline: {
      _pipelineB.id: [_runningRunB],
    },
  );
  _minted.add(fake);
  return fake;
}

void _emitRunState(String runId, String status, int runNumber) {
  for (final fake in _minted) {
    fake.emitRunState(
      RunStateChange(
        runId: runId,
        pipelineId: _pipelineB.id,
        status: status,
        projectId: _projectB.id,
        runNumber: runNumber,
      ),
    );
  }
}

void _emitWaiting(String runId) {
  for (final fake in _minted) {
    fake.emitNodeRunState(
      NodeRunStateChange(
        runId: runId,
        nodeRunId: 'nr-$runId',
        nodeId: 'gate',
        nodeName: 'Gate',
        status: 'hitl_needed',
      ),
    );
  }
}

Widget _buildApp() {
  return ArtalizedApp(
    initialServerUrl: _healthServer.url,
    connectionPollInterval: const Duration(milliseconds: 200),
    connectionRequestTimeout: const Duration(seconds: 1),
    authClient: FakeAuthClient(userId: _userId),
    sessionStore: FakeSecureSessionStore(
      initial: const PersistedSession(sessionToken: 'tok', userId: _userId),
    ),
    projectApiService: FakeProjectApiService(
      initialProjects: [_projectA, _projectB],
    ),
    pipelineApiService: FakePipelineApiService(),
    monitorServiceFactory: (_, _) => FakePipelineMonitorApiService(),
    pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(),
    runningPipelinesApiServiceFactory: _mintRunningFake,
    packsApiServiceFactory: () => FakePacksApiService(),
    incidentsApiServiceFactory: () => FakeIncidentsApiService(),
  );
}

Future<void> _openSwitcher(WidgetTester tester) async {
  await tester.tap(find.byKey(WorkbenchSidebar.switcherKey));
  await tester.pumpAndSettle();
}

Future<void> _dismissMenu(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
}

Finder _railAttentionDot() => find.byKey(WorkbenchRail.projectsAttentionKey);

/// The Projects icon is wrapped in the attention badge only while a dot shows.
bool _dotVisible(WidgetTester tester) =>
    _railAttentionDot().evaluate().isNotEmpty;

String _activeProjectId(WidgetTester tester) =>
    tester.element(find.byType(WorkbenchPageHost)).read<Project>().id;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    _minted.clear();
    SharedPreferences.setMockInitialValues({
      'last-active-project/$_userId': _projectA.id,
    });
    _healthServer = await MockServer.start();
    _healthServer.respondTo(
      '/health',
      (_) => const MockResponse(body: '{"status":"ok"}'),
    );
  });

  tearDown(() async {
    await _healthServer.stop();
  });

  testWidgets('switcher counts, attention indicator and failed reset', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(_buildApp());
    await waitForWorkbench(tester);
    await tester.pumpAndSettle();
    expect(_activeProjectId(tester), _projectA.id);

    // AC-1: Project B, not active, shows its running run; nothing waits or failed.
    await _openSwitcher(tester);
    expect(
      find.byKey(ProjectMenu.runningCountKey(_projectB.id)),
      findsOneWidget,
    );
    expect(find.byKey(ProjectMenu.waitingCountKey(_projectB.id)), findsNothing);
    expect(find.byKey(ProjectMenu.failedCountKey(_projectB.id)), findsNothing);
    expect(find.byKey(ProjectMenu.runningCountKey(_projectA.id)), findsNothing);
    await _dismissMenu(tester);
    expect(_dotVisible(tester), isFalse, reason: 'a running run needs no dot');

    // AC-2 / AC-3: a waiting run and a failed run in B, without switching.
    _emitWaiting('run-b1');
    _emitRunState('run-b2', 'failed', 2);
    await tester.pumpAndSettle();
    expect(_dotVisible(tester), isTrue);
    await _openSwitcher(tester);
    expect(
      find.byKey(ProjectMenu.waitingCountKey(_projectB.id)),
      findsOneWidget,
    );
    expect(
      find.byKey(ProjectMenu.failedCountKey(_projectB.id)),
      findsOneWidget,
    );
    expect(find.byKey(ProjectMenu.runningCountKey(_projectB.id)), findsNothing);

    // AC-4: the active project's controller never saw B's runs.
    final running = tester
        .element(find.byType(WorkbenchPageHost))
        .read<RunningPipelinesController>();
    expect(running.runningRuns, isEmpty);

    // AC-3: switching to B resets its failed count and clears the dot.
    await tester.tap(
      find.byKey(WorkbenchSidebar.switcherItemKey(_projectB.id)),
    );
    await tester.pumpAndSettle();
    expect(_activeProjectId(tester), _projectB.id);
    expect(_dotVisible(tester), isFalse);
    await _openSwitcher(tester);
    expect(find.byKey(ProjectMenu.failedCountKey(_projectB.id)), findsNothing);
    await _dismissMenu(tester);
  });
}
