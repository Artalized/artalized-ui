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

// The desktop app against a real server on this computer: it opens without a
// Google account, and owns the projects that the command line registered.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/server_check.dart';

const _serverUrl = String.fromEnvironment(
  'ARTALIZED_TEST_SERVER_URL',
  defaultValue: 'http://127.0.0.1:8765',
);

/// Set for a server that runs with `--remote-access`.
const _expectsRefusal = bool.fromEnvironment('ARTALIZED_TEST_REMOTE_ACCESS');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('opens a server on this computer without Google', (tester) async {
    if (!await isServerReachable(url: _serverUrl)) {
      markTestSkipped('No server at $_serverUrl.');
      return;
    }
    await tester.pumpWidget(
      ArtalizedApp(
        initialServerUrl: _serverUrl,
        anonymousSessionClientFactory: (resolver) =>
            WebSocketAnonymousSessionClient(serverUrlResolver: resolver),
        localSessionClientFactory: (resolver) =>
            WebSocketLocalSessionClient(serverUrlResolver: resolver),
      ),
    );
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    final outcome = find.byWidgetPredicate(
      (widget) =>
          widget is LoginScreen ||
          widget is WorkbenchShell ||
          widget is WorkbenchNoProjectShell,
    );
    while (outcome.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    if (_expectsRefusal) {
      expect(find.byType(LoginScreen), findsOneWidget);
      await tester.tap(find.byKey(LoginScreen.continueLocallyKey));
      final message = find.textContaining('asks for a Google sign-in');
      while (message.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(message, findsOneWidget);
    } else {
      expect(find.byType(LoginScreen), findsNothing);
      expect(find.byType(WorkbenchShell), findsOneWidget);
      expect(find.byKey(SessionStatusBanner.noAuthBadgeKey), findsNothing);
    }
  });
}
