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

// REQ-PLATFORM-077 AC 8: the Packs screen marks a generated pack with the
// extension that generates it, shows a failing generator's error verbatim, and
// offers no vendor or edit action for it. The tests drive the real
// `ArtalizedApp` shell and the real `WebSocketPacksApiService` against a
// MockServer whose `installed_packs_list` frames are the server's own captured
// payloads (fixtures/packs_generated_wire.json, drift-checked by the server
// tests), so a key the server renames fails here instead of reading as a
// plain pack.

import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_launcher_api_service.dart';
import 'helpers/fake_pipeline_monitor_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/fake_secure_session_store.dart';
import 'helpers/mock_server.dart';
import 'helpers/shell_navigation.dart';

const _userId = 'test-user';

const _project = Project(
  id: 'project-generated-1',
  name: 'Generated Project',
  workspacePath: '/tmp/generated-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

final _wire =
    jsonDecode(
          File(
            'integration_test/fixtures/packs_generated_wire.json',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;

/// Serves `list_installed_packs` with [listFrame], the server's own captured
/// reply, so the screen parses the real wire shape.
void _servePacks(MockServer server, Map<String, dynamic> listFrame) {
  server.respondToWebSocket('/', (session) async {
    try {
      await session.receiveJson(); // resume
      session.sendJson({'type': 'auth_ok'});
      while (true) {
        final message = await session.receiveJson();
        switch (message['type']) {
          case 'list_installed_packs':
            session.sendJson(listFrame);
          case 'list_available_packs':
            session.sendJson({'type': 'available_packs_list', 'packs': []});
          case 'packs.readiness':
            session.sendJson({
              'type': 'pack_readiness',
              'project_id': _project.id,
              'pipelines': [],
            });
        }
      }
    } on StateError {
      // The client closed the short-lived connection.
    }
  });
}

Future<void> _pumpShellOnPacks(WidgetTester tester, MockServer server) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1280, 800);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  SharedPreferences.setMockInitialValues({
    'last-active-project/$_userId': _project.id,
  });
  server.respondTo(
    '/health',
    (_) => const MockResponse(body: '{"status":"ok"}'),
  );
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
      pipelineApiService: FakePipelineApiService(initialPipelines: const []),
      pipelineLauncherApiService: FakePipelineLauncherApiService(),
      monitorServiceFactory: (_, _) =>
          FakePipelineMonitorApiService(runs: const []),
      pipelineOverviewApiServiceFactory: () =>
          FakePipelineOverviewApiService(initialPipelines: const []),
      runningPipelinesApiServiceFactory: () =>
          FakeRunningPipelinesApiService(pipelinesByProject: const {}),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
    ),
  );
  await waitForWorkbench(tester);
  await openRailDestination(tester, WorkbenchRail.packsKey);
  await tester.pumpAndSettle();
}

Map<String, dynamic> _frame(String name) => _wire[name] as Map<String, dynamic>;

String _generationError() =>
    ((_frame('packs_failing')['packs'] as List).first
            as Map<String, dynamic>)['generation_error']
        as String;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'AC 8: a healthy generated pack shows the badge naming its extension and '
    'no error or vendor/edit action',
    (tester) async {
      final server = await MockServer.start();
      addTearDown(server.stop);
      _servePacks(server, _frame('packs_healthy'));
      await _pumpShellOnPacks(tester, server);

      expect(find.byKey(PacksScreen.installedTileKey), findsOneWidget);
      expect(find.byKey(PacksScreen.generatedBadgeKey), findsOneWidget);
      expect(find.text('Generated by reference'), findsOneWidget);
      expect(find.byKey(PacksScreen.generationErrorKey), findsNothing);
      expect(find.byKey(PacksScreen.vendoredBadgeKey), findsNothing);
      expect(find.byTooltip('Vendor pack'), findsNothing);
      expect(find.byTooltip('Edit pack'), findsNothing);
    },
  );

  testWidgets(
    'AC 8: a generated pack whose generator failed shows the generation '
    'error verbatim',
    (tester) async {
      final server = await MockServer.start();
      addTearDown(server.stop);
      _servePacks(server, _frame('packs_failing'));
      await _pumpShellOnPacks(tester, server);

      expect(find.byKey(PacksScreen.generatedBadgeKey), findsOneWidget);
      expect(find.byKey(PacksScreen.generationErrorKey), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(PacksScreen.generationErrorKey),
          matching: find.text(_generationError()),
        ),
        findsOneWidget,
      );
      expect(find.byTooltip('Vendor pack'), findsNothing);
      expect(find.byTooltip('Edit pack'), findsNothing);
    },
  );
}
