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

// Android cuts the network of an app behind the browser, so a sign-in there is
// finished only once the app is in front again.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/auth/app_foreground.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('sign-in behind the browser', () {
    late int exchanges;
    late Completer<void> inFront;
    late Future<String> callbackPage;

    OAuthAuthClient client() => OAuthAuthClient(
      clientId: 'test-client-id',
      clientSecret: 'test-secret',
      serverUrlResolver: () => 'http://localhost:8765',
      foregroundWaiter: (cancelled) => Future.any([inFront.future, cancelled]),
      browserLauncher: (url) async {
        final redirect = Uri.parse(url.queryParameters['redirect_uri']!);
        callbackPage = _open(
          redirect.replace(
            queryParameters: {
              'code': 'the-code',
              'state': url.queryParameters['state']!,
            },
          ),
        );
        return true;
      },
      httpClient: MockClient((request) async {
        exchanges++;
        return http.Response('refused by the test', 400);
      }),
    );

    setUp(() {
      exchanges = 0;
      inFront = Completer<void>();
    });

    test('exchanges the code only when the app is in front again', () async {
      final outcome = expectLater(
        client().login(),
        throwsA(
          isA<AuthException>().having(
            (error) => error.message,
            'message',
            startsWith('Google token exchange failed'),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(await callbackPage, contains('Return to Artalized'));
      expect(exchanges, 0);

      inFront.complete();
      await outcome;
      expect(exchanges, 1);
    });

    test('a cancel while waiting never sends the code', () async {
      final signIn = client();
      final outcome = expectLater(
        signIn.login(),
        throwsA(isA<AuthCancelledException>()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await callbackPage;
      await signIn.cancelLogin();
      await outcome;
      expect(exchanges, 0);
    });
  });

  test('waitForForeground returns when the app resumes', () async {
    final binding = TestWidgetsFlutterBinding.instance;
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      binding.handleAppLifecycleStateChanged(state);
    }
    var returned = false;
    final waiting = waitForForeground(
      Completer<void>().future,
    ).then((_) => returned = true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(returned, isFalse);

    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      binding.handleAppLifecycleStateChanged(state);
    }
    await waiting;
    expect(returned, isTrue);
  });
}

/// Opens [url] with a real connection, which the test binding otherwise blocks.
Future<String> _open(Uri url) => HttpOverrides.runWithHttpOverrides(() async {
  final browser = HttpClient();
  try {
    final response = await (await browser.getUrl(url)).close();
    return await response.transform(utf8.decoder).join();
  } finally {
    browser.close();
  }
}, _RealHttp());

class _RealHttp extends HttpOverrides {}
