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

// AC-008: connection loss and recovery against the running server. Boots the app
// against the live mock-profile server (real WebSocket services), triggers an
// in-flight run, forces a disconnect by repointing the client at a dead port,
// asserts the connection-status banner surfaces, then repoints back at the live
// server and asserts the banner clears and the in-flight run is still reflected.
//
// Skips gracefully when no server is reachable.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';

import 'helpers/live_server.dart';
import 'helpers/scenario_driver.dart';
import 'helpers/scenario_loader.dart';
import 'helpers/server_check.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

/// The workbench status bar's connection label (REQ-UI-120: launch opens the
/// workbench, whose status bar carries the connection state).
String _connectionLabel(WidgetTester tester) {
  final label = find.byKey(WorkbenchStatusBar.connectionKey);
  return label.evaluate().isEmpty ? '' : tester.widget<Text>(label).data ?? '';
}

bool _isConnected(WidgetTester tester) => _connectionLabel(tester) == 'Connected';

/// Opens the rail's Settings tab, sets the server URL and saves.
Future<void> _setServerUrl(WidgetTester tester, String url) async {
  await tester.tap(find.byKey(WorkbenchRail.settingsKey));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(SettingsScreen.serverUrlFieldKey), url);
  await tester.tap(find.byKey(SettingsScreen.saveButtonKey));
  await tester.pumpAndSettle();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'TC-008 AC-008: connection banner surfaces on disconnect and clears on '
    'reconnect; in-flight run reflected after reconnect',
    (tester) async {
      final serverUrl = resolveServerHttpUrl();
      if (!await isServerReachable(url: serverUrl)) {
        markTestSkipped('No Artalized server reachable — skipping AC-008.');
        return;
      }
      final live = await resolveDevelopmentPipeline(serverHttpUrl: serverUrl);
      if (live == null) {
        markTestSkipped('Development pipeline not registered — skipping AC-008.');
        return;
      }

      // Trigger an in-flight run and drive it to its first HITL pause so it
      // stays active (paused) for the duration of the disconnect/reconnect.
      final driver = ScenarioDriver(
        serverUrl: serverUrl,
        token: '',
        pipelineId: live.pipelineId,
        projectId: live.projectId,
      );
      final scenario = loadScenario(developmentScenarioPath('happy_path'));
      final triggered = await driver.run(
        scenario.testCase,
        stopAfterLabel: 'wait_state: describe → hitl_needed',
      );
      expect(triggered.passed, isTrue,
          reason: 'triggering the in-flight run failed: ${triggered.failure}');

      // The seeded anonymous session authenticates on bootstrap, so the app
      // lands in the workbench directly (no login tap needed).
      await tester.pumpWidget(
        ArtalizedApp(
          initialServerUrl: serverUrl,
          sessionStore: _NoAuthSessionStore(),
          connectionPollInterval: const Duration(milliseconds: 200),
          connectionRequestTimeout: const Duration(seconds: 1),
        ),
      );
      await tester.pumpAndSettle();

      await waitForWorkbench(tester);
      // The in-flight run belongs to the development pipeline's project, which
      // launch may not have opened (recorded, else home): switch to it.
      final currentProject = tester
          .element(find.byType(WorkbenchPageHost))
          .read<Project>();
      if (currentProject.id != live.projectId) {
        await switchProjectFromSidebar(tester, live.projectId);
      }

      // Connected: the status bar reports the live server.
      await pumpUntil(
        tester,
        () => _isConnected(tester),
        description: 'initial connected state against the live server',
        timeout: const Duration(seconds: 10),
      );

      // Force a disconnect: repoint the client at a dead loopback port; the
      // status bar leaves the connected state ("Disconnected" mid-session or
      // "Unreachable" when the drop lands at poll start).
      await _setServerUrl(tester, 'http://127.0.0.1:59999');
      await pumpUntil(
        tester,
        () => !_isConnected(tester) && _connectionLabel(tester).isNotEmpty,
        description: 'status bar leaves connected after repointing at a dead port',
        timeout: const Duration(seconds: 15),
      );

      // Reconnect: repoint back at the live server.
      await _setServerUrl(tester, serverUrl);
      await pumpUntil(
        tester,
        () => _isConnected(tester),
        description: 'status bar reports connected after reconnecting',
        timeout: const Duration(seconds: 15),
      );

      // The in-flight run must still be reflected after reconnect: the
      // sidebar's runs section lists it.
      final runRow = find.byKey(WorkbenchSidebar.runRowKey(driver.runId!));
      await pumpUntil(
        tester,
        () => runRow.evaluate().isNotEmpty,
        description: 'in-flight run reflected in the sidebar after reconnect',
        timeout: const Duration(seconds: 15),
      );
      expect(runRow, findsOneWidget);
    },
  );
}

/// Session store seeded with the shared anonymous token a `--no-auth` server
/// accepts, so the live-server widget tree authenticates without a real login.
class _NoAuthSessionStore implements SecureSessionStore {
  PersistedSession? _session =
      const PersistedSession(sessionToken: '', userId: 'anonymous');

  @override
  Future<PersistedSession?> read() async => _session;

  @override
  Future<void> write(PersistedSession session) async => _session = session;

  @override
  Future<void> clear() async => _session = null;
}
