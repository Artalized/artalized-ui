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

// REQ-PLATFORM-075 AC 3 (TC-003), UI half: the Packs screen marks each
// pipeline that would be refused at startup, with its reasons and the action
// that fixes it. The tests drive the real `ArtalizedApp` shell and the real
// `WebSocketPacksApiService` against a MockServer whose `packs_installed`
// and `pack_readiness` frames are the server's own captured payloads
// (fixtures/pack_readiness_wire.json, drift-checked by the server tests), so a
// key the server renames fails here instead of reading as "no marks".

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
  id: 'project-readiness-1',
  name: 'Readiness Project',
  workspacePath: '/tmp/readiness-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

final _wire =
    jsonDecode(
          File(
            'integration_test/fixtures/pack_readiness_wire.json',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;

/// What the screen reads back for the `reference` pack: [registered] is the
/// state the server reports, which decides whether the pack is Installed or
/// Available.
Map<String, dynamic> _referencePack({required bool registered}) => {
  'name': 'reference',
  'version': '0.1.0',
  'pipelines_shipped': 2,
  'pipelines_registered': registered ? 2 : 0,
  'state': registered ? 'installed' : 'unregistered',
};

/// Serves the pack verbs over the real wire shape. [readinessFrame] is what
/// `packs.readiness` answers with; null makes it answer an `error` frame.
/// [initiallyRegistered] is whether the `reference` pack starts registered;
/// an `install_packs` registers it for every listing after.
void _servePacks(
  MockServer server, {
  Map<String, dynamic>? readinessFrame,
  bool initiallyRegistered = true,
}) {
  var registered = initiallyRegistered;
  server.respondToWebSocket('/', (session) async {
    try {
      await session.receiveJson(); // resume
      session.sendJson({'type': 'auth_ok'});
      while (true) {
        final message = await session.receiveJson();
        switch (message['type']) {
          case 'list_installed_packs':
            session.sendJson({
              'type': 'installed_packs_list',
              'packs': [_referencePack(registered: registered)],
            });
          case 'list_available_packs':
            session.sendJson({
              'type': 'available_packs_list',
              'packs': [_referencePack(registered: false)],
            });
          case 'install_packs':
            registered = true;
            session.sendJson(_wire['packs_installed'] as Map<String, dynamic>);
          case 'packs.readiness':
            session.sendJson(
              readinessFrame ??
                  {'type': 'error', 'message': 'readiness unavailable'},
            );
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

const _refusedRowKeyArgs = ('reference', 'refused-one');
const _readyRowKeyArgs = ('reference', 'ready-one');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'AC 3: the Packs tab marks a pack with a refused pipeline and, expanded, '
    'shows the reason and fix action while the ready pipeline stays unmarked',
    (tester) async {
      final server = await MockServer.start();
      addTearDown(server.stop);
      _servePacks(
        server,
        readinessFrame: _wire['pack_readiness'] as Map<String, dynamic>,
      );
      await _pumpShellOnPacks(tester, server);

      expect(find.byKey(PacksScreen.installedTileKey), findsOneWidget);
      expect(find.byKey(PacksScreen.refusedBadgeKey), findsOneWidget);
      expect(find.text('1 pipeline would be refused'), findsOneWidget);
      expect(
        find.byKey(
          PacksScreen.pipelineReadinessRowKey(
            _refusedRowKeyArgs.$1,
            _refusedRowKeyArgs.$2,
          ),
        ),
        findsNothing,
        reason: 'the pipelines are listed only once the tile is expanded',
      );

      await tester.tap(find.byKey(PacksScreen.installedTileKey));
      await tester.pumpAndSettle();

      final refusedRow = find.byKey(
        PacksScreen.pipelineReadinessRowKey(
          _refusedRowKeyArgs.$1,
          _refusedRowKeyArgs.$2,
        ),
      );
      final readyRow = find.byKey(
        PacksScreen.pipelineReadinessRowKey(
          _readyRowKeyArgs.$1,
          _readyRowKeyArgs.$2,
        ),
      );
      expect(refusedRow, findsOneWidget);
      expect(readyRow, findsOneWidget);
      expect(
        find.descendant(
          of: refusedRow,
          matching: find.byKey(PacksScreen.refusalReasonKey),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: refusedRow,
          matching: find.textContaining("model 'no-such-tier'"),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: refusedRow,
          matching: find.textContaining(
            'Fix: use one of haiku, sonnet, opus or add the alias',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: readyRow,
          matching: find.byKey(PacksScreen.refusalReasonKey),
        ),
        findsNothing,
        reason: 'a ready pipeline carries no refusal',
      );
      expect(find.byKey(PacksScreen.refusalReasonKey), findsOneWidget);

      await tester.tap(find.byKey(PacksScreen.installedTileKey));
      await tester.pumpAndSettle();
      expect(refusedRow, findsNothing, reason: 'tapping again collapses it');
    },
  );

  testWidgets(
    'AC 3: installing a bundled pack shows the marks from the packs_installed '
    'reply without a manual reload, and a failed readiness fetch leaves the '
    'pack list intact',
    (tester) async {
      final server = await MockServer.start();
      addTearDown(server.stop);
      _servePacks(server, initiallyRegistered: false);
      await _pumpShellOnPacks(tester, server);

      // Not registered yet, so the pack is Available, not Installed.
      expect(find.byKey(PacksScreen.installedTileKey), findsNothing);
      expect(find.byKey(PacksScreen.availableTileKey), findsOneWidget);
      expect(find.byKey(PacksScreen.errorKey), findsNothing);
      expect(find.byKey(PacksScreen.refusedBadgeKey), findsNothing);

      await tester.tap(find.byKey(PacksScreen.installPackButtonKey));
      await tester.pumpAndSettle();

      expect(find.byKey(PacksScreen.installedTileKey), findsOneWidget);

      expect(find.byKey(PacksScreen.refusedBadgeKey), findsOneWidget);
      expect(find.text('1 pipeline would be refused'), findsOneWidget);
    },
  );
}
