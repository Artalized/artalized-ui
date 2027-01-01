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

// REQ-BUG-015: a pinned server that stopped without withdrawing its endpoint
// leaves a dead `endpoint_port` in the registered-service record. The client
// resolves the record exactly as `buildServerApp` does (a real record file, a
// real reachability probe against real HTTP servers) and the rendered login
// screen must name the live address, not the dead pin.

import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_secure_session_store.dart';
import 'helpers/mock_server.dart';

/// A server answering the unauthenticated discovery document and `/health`.
Future<MockServer> _startServer() async {
  final server = await MockServer.start();
  final discovery = File(
    'integration_test/fixtures/discovery_document_wire.json',
  ).readAsStringSync();
  server.respondTo(
    '/health',
    (_) => const MockResponse(body: '{"status":"ok"}'),
  );
  server.respondTo('/api', (_) => MockResponse(body: discovery));
  addTearDown(server.stop);
  return server;
}

int _port(MockServer server) => Uri.parse(server.url).port;

/// The record file a pinned server left behind, naming [pinnedPort] as its
/// endpoint and [registeredPort] as the registered service.
Future<String> _writeRecord({
  required int registeredPort,
  required int pinnedPort,
}) async {
  final directory = await Directory.systemTemp.createTemp('req-bug-015-');
  addTearDown(() => directory.delete(recursive: true));
  final record = File('${directory.path}/registered-service.json');
  await record.writeAsString(
    jsonEncode({
      'port': registeredPort,
      'endpoint_port': pinnedPort,
      'endpoint_pid': 999999,
      'pinned_workspace': '/work/space',
    }),
  );
  return record.path;
}

Future<ResolvedServerEndpoint> _resolveLikeBuildServerApp(
  String recordPath,
) async => resolveServerEndpointChain(
  registered: await discoverRegisteredServiceEndpoints(recordPath: recordPath),
  isReachable: probeReachability(EndpointProbe()),
);

Future<void> _pumpSignedOut(
  WidgetTester tester,
  ResolvedServerEndpoint resolution,
) async {
  final sessions = FakeEndpointSessionStores();
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(),
      endpointListStore: InMemoryEndpointListStore(),
      initialServerUrl: resolution.url,
      initialDiscovery: resolution,
      sessionStoreFactory: sessions.factory,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
    ),
  );
  await tester.pumpAndSettle();
}

String _serverLabel(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(LoginScreen.serverUrlLabelKey)).data!;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
  });

  testWidgets(
    'TC-004 a dead pinned endpoint_port falls back to the live port on the '
    'login screen -- AC-004',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final live = await _startServer();
      final killedPinned = await _startServer();
      final deadPort = _port(killedPinned);
      await killedPinned.stop();
      final recordPath = await _writeRecord(
        registeredPort: _port(live),
        pinnedPort: deadPort,
      );

      final resolution = await _resolveLikeBuildServerApp(recordPath);

      expect(resolution.url, live.url);
      expect(resolution.workspacePath, isNull);
      expect(resolution.skipped.map((skipped) => skipped.source), [
        contains('endpoint_port'),
      ]);

      await _pumpSignedOut(tester, resolution);

      expect(find.byKey(LoginScreen.loginButtonKey), findsOneWidget);
      expect(_serverLabel(tester), 'Server: ${live.url}');
      expect(find.textContaining('127.0.0.1:$deadPort'), findsNothing);
    },
  );

  testWidgets(
    'TC-005 an answering pinned endpoint_port still wins on the login '
    'screen -- AC-004',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final registered = await _startServer();
      final pinned = await _startServer();
      final recordPath = await _writeRecord(
        registeredPort: _port(registered),
        pinnedPort: _port(pinned),
      );

      final resolution = await _resolveLikeBuildServerApp(recordPath);

      expect(resolution.url, pinned.url);
      expect(resolution.workspacePath, '/work/space');
      expect(resolution.skipped, isEmpty);

      await _pumpSignedOut(tester, resolution);

      expect(_serverLabel(tester), 'Server: ${pinned.url}');
    },
  );
}
