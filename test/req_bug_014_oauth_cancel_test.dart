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

/// REQ-BUG-014: the real OAuth client's cancel, launch-failure and timeout
/// behaviour, driven through its injectable launcher and server factory (no
/// real browser, no Google round-trip).
void main() {
  late List<HttpServer> openedServers;
  late List<int> openedPorts;
  late int launchCount;

  OAuthAuthClient buildClient({
    bool launchSucceeds = true,
    Duration callbackTimeout = const Duration(minutes: 5),
  }) {
    return OAuthAuthClient(
      clientId: 'test-client-id',
      clientSecret: 'test-secret',
      serverUrlResolver: () => 'http://localhost:8765',
      callbackTimeout: callbackTimeout,
      httpServerFactory: () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        openedServers.add(server);
        openedPorts.add(server.port);
        return server;
      },
      browserLauncher: (url) async {
        launchCount++;
        return launchSucceeds;
      },
    );
  }

  setUp(() {
    openedServers = [];
    openedPorts = [];
    launchCount = 0;
  });

  tearDown(() async {
    for (final server in openedServers) {
      await server.close(force: true);
    }
  });

  Future<bool> isListening(int port) async {
    try {
      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(seconds: 1),
      );
      socket.destroy();
      return true;
    } on SocketException {
      return false;
    }
  }

  test('AC-002: cancelLogin stops the wait and closes the callback listener',
      () async {
    final client = buildClient();
    final pending = client.login();
    final outcome = expectLater(pending, throwsA(isA<AuthCancelledException>()));
    // Let login() open the listener and launch the browser.
    while (launchCount == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final port = openedPorts.single;
    expect(await isListening(port), isTrue);

    await client.cancelLogin();
    await outcome;

    expect(await isListening(port), isFalse,
        reason: 'a late browser callback must find no listener');
  });

  test('AC-002: cancelLogin with no sign-in in progress is a no-op', () async {
    final client = buildClient();
    await client.cancelLogin();
    expect(launchCount, 0);
    expect(openedServers, isEmpty);
  });

  test('AC-002: a cancel does not leak into the next sign-in', () async {
    final client = buildClient(callbackTimeout: const Duration(milliseconds: 200));
    final first = client.login();
    final firstOutcome = expectLater(first, throwsA(isA<AuthCancelledException>()));
    while (launchCount == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await client.cancelLogin();
    await firstOutcome;

    await expectLater(
      client.login(),
      throwsA(
        isA<AuthException>().having(
          (e) => e.message,
          'message',
          startsWith('Timed out waiting for OAuth callback'),
        ),
      ),
    );
  });

  test('AC-004: a browser that cannot be opened is reported and the listener '
      'is closed', () async {
    final client = buildClient(launchSucceeds: false);

    await expectLater(
      client.login(),
      throwsA(
        isA<AuthException>().having(
          (e) => e.message,
          'message',
          'Failed to launch system browser for OAuth flow',
        ),
      ),
    );
    expect(await isListening(openedPorts.single), isFalse);
  });

  test('AC-004: a callback timeout is reported and the listener is closed',
      () async {
    final client = buildClient(callbackTimeout: const Duration(milliseconds: 100));

    await expectLater(
      client.login(),
      throwsA(
        isA<AuthException>().having(
          (e) => e.message,
          'message',
          startsWith('Timed out waiting for OAuth callback'),
        ),
      ),
    );
    expect(await isListening(openedPorts.single), isFalse);
  });
}
