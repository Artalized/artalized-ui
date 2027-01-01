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
import 'package:integration_test/integration_test.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';

Future<void> _writeDevJson(Directory parent, int port) async {
  final dir = Directory('${parent.path}${Platform.pathSeparator}.artalized');
  await dir.create(recursive: true);
  await File('${dir.path}${Platform.pathSeparator}dev.json')
      .writeAsString(jsonEncode({'port': port}));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('dev.json discovery', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('artalized_test_');
    });

    tearDown(() async {
      await tempDir.delete(recursive: true);
    });

    // TC-001: .artalized/dev.json present — discovered port used, app connects
    testWidgets(
      'discovers port from .artalized/dev.json and connects to mock server',
      (tester) async {
        final mock = await MockServer.start();
        mock.respondTo(
          '/health',
          (_) => const MockResponse(body: '{"status":"ok"}'),
        );
        addTearDown(mock.stop);

        final discoveredPort = Uri.parse(mock.url).port;
        await _writeDevJson(tempDir, discoveredPort);

        final discovered = await discoverServerUrl(
          startingDirectoryPath: tempDir.path,
        );
        expect(
          discovered,
          equals('http://127.0.0.1:$discoveredPort'),
          reason: 'discovery must return http://127.0.0.1:<port> from dev.json',
        );
        expect(
          discovered,
          isNot(equals('http://localhost:8765')),
          reason: 'default URL must not be used when dev.json is present',
        );

        await tester.pumpWidget(
          ArtalizedApp(
            authClient: FakeAuthClient(),
            initialServerUrl: discovered!,
            connectionPollInterval: const Duration(milliseconds: 200),
            connectionRequestTimeout: const Duration(seconds: 1),
            projectApiService: FakeProjectApiService(),
            runningPipelinesApiServiceFactory: () =>
                FakeRunningPipelinesApiService(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(LoginScreen.loginButtonKey));
        await tester.pumpAndSettle();

        await pumpUntil(
          tester,
          () => mock.requestsFor('/health').isNotEmpty,
          description: 'health check on discovered port',
        );

        expect(
          mock.requestsFor('/health'),
          isNotEmpty,
          reason: 'app must send health checks to the discovered port',
        );
      },
    );

    // TC-002: .artalized/dev.json absent — discovery returns null (default used)
    testWidgets(
      'returns null when no .artalized/dev.json found',
      (tester) async {
        final result = await discoverServerUrl(
          startingDirectoryPath: tempDir.path,
        );
        expect(
          result,
          isNull,
          reason: 'discovery must return null when no dev.json found',
        );
      },
    );

    // TC-003: resolved URL unreachable — actionable error shown, no indefinite reconnect
    testWidgets(
      'shows actionable error message when resolved server URL is unreachable',
      (tester) async {
        // Bind then immediately close a socket to obtain a port guaranteed to
        // be unused for the duration of the test.
        final socket = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        final unusedPort = socket.port;
        await socket.close();
        final unreachableUrl = 'http://127.0.0.1:$unusedPort';

        await tester.pumpWidget(
          ArtalizedApp(
            authClient: FakeAuthClient(),
            initialServerUrl: unreachableUrl,
            connectionPollInterval: const Duration(milliseconds: 200),
            // Short timeout so the test completes quickly.
            connectionRequestTimeout: const Duration(milliseconds: 300),
            projectApiService: FakeProjectApiService(),
            runningPipelinesApiServiceFactory: () =>
                FakeRunningPipelinesApiService(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(LoginScreen.loginButtonKey));
        await tester.pumpAndSettle();

        await pumpUntil(
          tester,
          () => find
              .textContaining('No Artalized server reachable at')
              .evaluate()
              .isNotEmpty,
          description: 'actionable unreachable message',
          timeout: const Duration(seconds: 5),
        );

        expect(
          find.textContaining('No Artalized server reachable at'),
          findsOneWidget,
          reason: 'actionable error message must be visible',
        );
        expect(
          find.textContaining(unreachableUrl),
          findsOneWidget,
          reason: 'error message must name the unreachable URL',
        );
        expect(
          find.textContaining('Connecting to server'),
          findsNothing,
          reason: 'indefinite connecting state must not be shown',
        );
      },
    );
  });
}
