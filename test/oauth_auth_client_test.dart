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

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('OAuthAuthClient — missing client secret guard (REQ-UI-065)', () {
    test(
      'AC-001: throws AuthConfigurationException before opening a loopback '
      'server, launching the browser, or making any HTTP call',
      () async {
        var httpServerFactoryCalled = false;
        var browserLauncherCalled = false;
        var httpClientCalled = false;

        final client = OAuthAuthClient(
          clientId: 'test-client-id',
          clientSecret: '',
          serverUrlResolver: () => 'http://localhost:8765',
          httpServerFactory: () async {
            httpServerFactoryCalled = true;
            return HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          },
          browserLauncher: (url) async {
            browserLauncherCalled = true;
            return true;
          },
          httpClient: MockClient((request) async {
            httpClientCalled = true;
            return http.Response('{}', 200);
          }),
        );

        await expectLater(
          client.login(),
          throwsA(isA<AuthConfigurationException>()),
        );

        expect(httpServerFactoryCalled, isFalse,
            reason: 'no loopback server should be opened');
        expect(browserLauncherCalled, isFalse,
            reason: 'no browser launch should be attempted');
        expect(httpClientCalled, isFalse,
            reason: 'no token-exchange request should be attempted');
      },
    );

    test(
      'AC-002: the error names GOOGLE_CLIENT_SECRET and the corrective '
      'action, and omits any Google token-exchange status or body',
      () async {
        final client = OAuthAuthClient(
          clientId: 'test-client-id',
          clientSecret: '',
          serverUrlResolver: () => 'http://localhost:8765',
        );

        try {
          await client.login();
          fail('expected AuthConfigurationException');
        } on AuthConfigurationException catch (error) {
          expect(error.message, contains('GOOGLE_CLIENT_SECRET'));
          expect(
            error.message.toLowerCase(),
            contains('launch'),
            reason: 'message must state the corrective action',
          );
          expect(
            error.message,
            isNot(contains('client_secret is missing')),
            reason: "must not leak Google's raw error_description",
          );
          expect(
            error.message,
            isNot(contains('400')),
            reason: 'must not leak a token-exchange HTTP status code',
          );
        }
      },
    );
  });

  group(
    'OAuthAuthClient — guard is a no-op with a real secret (REQ-UI-065 AC-004)',
    () {
      test(
        'a non-empty secret proceeds past the guard to the browser launch',
        () async {
          var browserLauncherCalled = false;
          Uri? launchedUrl;

          final client = OAuthAuthClient(
            clientId: 'test-client-id',
            clientSecret: 'real-secret',
            serverUrlResolver: () => 'http://localhost:8765',
            browserLauncher: (url) async {
              browserLauncherCalled = true;
              launchedUrl = url;
              // Simulate a launch failure to short-circuit the flow right
              // after the guard, without needing a full round trip.
              return false;
            },
          );

          try {
            await client.login();
            fail('expected an AuthException from the failed browser launch');
          } on AuthConfigurationException {
            fail('a non-empty secret must not trigger the configuration guard');
          } on AuthException catch (error) {
            expect(error.message, contains('Failed to launch'));
          }

          expect(browserLauncherCalled, isTrue);
          expect(launchedUrl?.queryParameters['client_id'], 'test-client-id');
        },
      );

      test(
        'a genuine Google-side 400 during token exchange surfaces as an '
        'ordinary sign-in failure, not the misconfiguration message',
        () async {
          final loopback =
              await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(() => loopback.close(force: true));

          final client = OAuthAuthClient(
            clientId: 'test-client-id',
            clientSecret: 'real-secret',
            serverUrlResolver: () => 'http://localhost:8765',
            httpServerFactory: () async => loopback,
            browserLauncher: (url) async {
              final params = url.queryParameters;
              final callbackUri =
                  Uri.parse(params['redirect_uri']!).replace(
                queryParameters: {
                  'code': 'fake-code',
                  'state': params['state']!,
                },
              );
              // Fire the simulated consent redirect without awaiting it: the
              // loopback server only starts listening once login() reaches
              // _awaitCallback, which happens after this launcher returns.
              unawaited(http.get(callbackUri));
              return true;
            },
            httpClient: MockClient(
              (request) async => http.Response(
                jsonEncode({
                  'error': 'invalid_request',
                  'error_description': 'client_secret is missing.',
                }),
                400,
              ),
            ),
          );

          try {
            await client.login();
            fail('expected an AuthException from the failed token exchange');
          } on AuthConfigurationException {
            fail(
              'a genuine Google-side rejection must not surface as the '
              'missing-secret configuration message',
            );
          } on AuthException catch (error) {
            expect(error.message, contains('400'));
          }
        },
      );
    },
  );

  test(
    'the sign-in goes to the server it was started for, also when another '
    'server became active meanwhile',
    () async {
      final receivedBy = <String>[];
      Future<HttpServer> startServer(String name) async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server.listen((request) async {
          receivedBy.add(name);
          final socket = await WebSocketTransformer.upgrade(request);
          await socket.first;
          socket.add('{"type":"auth_ok","session_token":"t","user_id":"u"}');
        });
        addTearDown(() => server.close(force: true));
        return server;
      }

      final first = await startServer('first');
      final second = await startServer('second');
      var active = first;
      final client = OAuthAuthClient(
        clientId: 'test-client-id',
        clientSecret: 'test-secret',
        serverUrlResolver: () => 'http://127.0.0.1:${active.port}',
        browserLauncher: (url) async {
          active = second;
          final callback = Uri.parse(url.queryParameters['redirect_uri']!)
              .replace(queryParameters: {
            'code': 'c',
            'state': url.queryParameters['state']!,
          });
          unawaited(http.get(callback));
          return true;
        },
        httpClient: MockClient(
          (request) async => http.Response('{"id_token":"i"}', 200),
        ),
      );

      final result = await client.login();

      expect(result.token, 't');
      expect(receivedBy, ['first']);
    },
  );

  group('an account that the server does not allow', () {
    Future<Object?> refusalFor(String reply) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        await socket.first;
        socket.add(reply);
      });
      final client = OAuthAuthClient(
        clientId: 'test-client-id',
        clientSecret: 'test-secret',
        serverUrlResolver: () => 'http://127.0.0.1:${server.port}',
        browserLauncher: (url) async {
          final callback = Uri.parse(url.queryParameters['redirect_uri']!)
              .replace(
                queryParameters: {
                  'code': 'c',
                  'state': url.queryParameters['state']!,
                },
              );
          unawaited(http.get(callback));
          return true;
        },
        httpClient: MockClient(
          (request) async => http.Response('{"id_token":"i"}', 200),
        ),
      );
      return client.login().then<Object?>((_) => null, onError: (e) => e);
    }

    test('is told its address and what to do', () async {
      final error = await refusalFor(
        '{"type":"auth_error","code":"account_not_authorised",'
        '"error":"account not authorised","email":"robin@example.com"}',
      );

      expect(
        error,
        isA<AccountNotAuthorisedException>().having(
          (e) => e.message,
          'message',
          'robin@example.com may not sign in to this server. Ask its owner '
              'to add this address under Settings, People.',
        ),
      );
    });

    test('is told that the owner sees the request', () async {
      final error = await refusalFor(
        '{"type":"auth_error","code":"account_not_authorised",'
        '"email":"robin@example.com","is_requested":true}',
      );

      expect(
        (error! as AccountNotAuthorisedException).message,
        allOf(
          startsWith('robin@example.com has no access to this server yet.'),
          contains('Its owner can see that you want to sign in.'),
        ),
      );
    });

    test('gets the same advice when the server names no address', () async {
      final error = await refusalFor(
        '{"type":"auth_error","code":"account_not_authorised"}',
      );

      expect(
        (error! as AccountNotAuthorisedException).message,
        startsWith('This account may not sign in to this server.'),
      );
    });

    test('is not confused with another refusal', () async {
      final error = await refusalFor('{"type":"auth_error","error":"expired"}');

      expect(error, isNot(isA<AccountNotAuthorisedException>()));
      expect((error! as AuthException).message, contains('expired'));
    });
  });
}
