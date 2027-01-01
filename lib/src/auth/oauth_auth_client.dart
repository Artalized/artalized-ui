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
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'app_foreground.dart';
import 'auth_client.dart';

typedef ServerUrlResolver = String Function();
typedef BrowserLauncher = Future<bool> Function(Uri url);
typedef HttpServerFactory = Future<HttpServer> Function();

/// Completes when the app is in front, or when `cancelled` completes.
typedef ForegroundWaiter = Future<void> Function(Future<void> cancelled);

/// Real Google OAuth client using the system-browser + loopback PKCE flow.
///
/// Exercised end-to-end by the manual test TC-007. Automated integration tests
/// substitute this client with `FakeAuthClient` to avoid launching a real
/// browser or hitting Google's OAuth servers.
class OAuthAuthClient
    implements CancellableAuthClient, SessionEndingAuthClient {
  OAuthAuthClient({
    required this.clientId,
    required this.clientSecret,
    required this.serverUrlResolver,
    this.scopes = const ['openid', 'email', 'profile'],
    this.googleAuthEndpoint = _defaultGoogleAuthEndpoint,
    this.googleTokenEndpoint = _defaultGoogleTokenEndpoint,
    HttpServerFactory? httpServerFactory,
    BrowserLauncher? browserLauncher,
    WebSocketConnector? webSocketConnector,
    http.Client? httpClient,
    ForegroundWaiter? foregroundWaiter,
    Duration callbackTimeout = const Duration(minutes: 5),
    Duration wsHandshakeTimeout = const Duration(seconds: 10),
    Duration endSessionTimeout = const Duration(seconds: 3),
  })  : _httpServerFactory = httpServerFactory ?? _defaultHttpServerFactory,
        _browserLauncher = browserLauncher ?? _defaultBrowserLauncher,
        _webSocketConnector = webSocketConnector ?? defaultWebSocketConnector,
        _httpClient = httpClient ?? http.Client(),
        _foregroundWaiter = foregroundWaiter ??
            (losesNetworkInBackground ? waitForForeground : null),
        _callbackTimeout = callbackTimeout,
        _wsHandshakeTimeout = wsHandshakeTimeout,
        _endSessionTimeout = endSessionTimeout;

  static const _defaultGoogleAuthEndpoint =
      'https://accounts.google.com/o/oauth2/v2/auth';
  static const _defaultGoogleTokenEndpoint =
      'https://oauth2.googleapis.com/token';

  final String clientId;
  final String clientSecret;
  final ServerUrlResolver serverUrlResolver;
  final List<String> scopes;
  final String googleAuthEndpoint;
  final String googleTokenEndpoint;

  final HttpServerFactory _httpServerFactory;
  final BrowserLauncher _browserLauncher;
  final WebSocketConnector _webSocketConnector;
  final http.Client _httpClient;

  // Null where an app keeps its network while the browser is in front.
  final ForegroundWaiter? _foregroundWaiter;
  final Duration _callbackTimeout;
  final Duration _wsHandshakeTimeout;
  final Duration _endSessionTimeout;

  // Completed by cancelLogin() to abandon the sign-in currently in flight.
  // One per login() call, so a cancel can never leak into a later attempt.
  Completer<void>? _activeCancellation;

  @override
  Future<void> cancelLogin() async {
    final cancellation = _activeCancellation;
    if (cancellation != null && !cancellation.isCompleted) {
      cancellation.complete();
    }
  }

  @override
  Future<AuthResult> login() async {
    if (clientSecret.isEmpty) {
      // Fail before anything observable happens: no loopback server, no
      // browser launch, no network call. An empty secret means this build was
      // launched without injecting GOOGLE_CLIENT_SECRET, so the token exchange
      // is guaranteed to fail later with Google's raw "client_secret is
      // missing" 400 — that failure mode is what this guard replaces with an
      // actionable, configuration-oriented error (REQ-UI-065).
      throw AuthConfigurationException(
        'Google sign-in is unavailable: this build is missing the '
        'GOOGLE_CLIENT_SECRET build-time value. Launch it with '
        '--dart-define-from-file=dev.env.json (README, "Running locally").',
      );
    }
    // The server the user signs in to now: the active one can change while the
    // browser is open.
    final serverUrl = serverUrlResolver();
    final pkce = _generatePkce();
    final state = _generateState();
    final cancellation = Completer<void>();
    _activeCancellation = cancellation;
    final loopback = await _httpServerFactory();
    try {
      _throwIfCancelled(cancellation);
      final redirectUri =
          'http://127.0.0.1:${loopback.port}/oauth2/callback';
      final authUrl = _buildAuthUrl(
        redirectUri: redirectUri,
        codeChallenge: pkce.challenge,
        state: state,
      );
      final launched = await _browserLauncher(Uri.parse(authUrl));
      _throwIfCancelled(cancellation);
      if (!launched) {
        throw AuthException('Failed to launch system browser for OAuth flow');
      }
      final code = await _awaitCallback(
        loopback,
        expectedState: state,
        cancellation: cancellation,
      );
      // Google accepts the code once, so it must not be sent while the system
      // can still cut the connection.
      await _foregroundWaiter?.call(cancellation.future);
      _throwIfCancelled(cancellation);
      final idToken = await _exchangeCodeForIdToken(
        code: code,
        codeVerifier: pkce.verifier,
        redirectUri: redirectUri,
      );
      _throwIfCancelled(cancellation);
      return await _completeServerAuth(idToken, serverUrl);
    } finally {
      if (identical(_activeCancellation, cancellation)) {
        _activeCancellation = null;
      }
      await loopback.close(force: true);
    }
  }

  static void _throwIfCancelled(Completer<void> cancellation) {
    if (cancellation.isCompleted) {
      throw AuthCancelledException();
    }
  }

  @override
  Future<void> logout() async {
    // There is no Google sign-out endpoint to call because we never asked
    // Google for an offline session. The AuthController ends the server session
    // through [endSession] and clears the persisted one.
  }

  @override
  Future<void> endSession(String sessionToken) =>
      _sendLogout(toWebSocketUrl(serverUrlResolver()), sessionToken)
          .timeout(_endSessionTimeout);

  /// Any answer will do: a server from before the token-carrying `logout`
  /// refuses it here, and the session then ends by its lifetime.
  Future<void> _sendLogout(Uri wsUrl, String sessionToken) async {
    final channel = _webSocketConnector(wsUrl);
    try {
      await channel.ready;
      channel.sink.add(
        jsonEncode({'type': 'logout', 'session_token': sessionToken}),
      );
      await channel.stream.first;
    } finally {
      // Not awaited: closing a connection that never completed its handshake
      // can stay pending until the OS connect timeout.
      unawaited(channel.sink.close().catchError((_) {}));
    }
  }

  String _buildAuthUrl({
    required String redirectUri,
    required String codeChallenge,
    required String state,
  }) {
    final params = {
      'response_type': 'code',
      'client_id': clientId,
      'redirect_uri': redirectUri,
      'scope': scopes.join(' '),
      'code_challenge': codeChallenge,
      'code_challenge_method': 'S256',
      'state': state,
      'access_type': 'offline',
      // Someone whose account was refused has to be able to take another one.
      'prompt': 'select_account consent',
    };
    final query = params.entries
        .map((e) => '${Uri.encodeQueryComponent(e.key)}='
            '${Uri.encodeQueryComponent(e.value)}')
        .join('&');
    return '$googleAuthEndpoint?$query';
  }

  Future<String> _awaitCallback(
    HttpServer server, {
    required String expectedState,
    required Completer<void> cancellation,
  }) async {
    final completer = Completer<String>();
    unawaited(cancellation.future.then((_) {
      if (!completer.isCompleted) {
        completer.completeError(AuthCancelledException());
      }
    }));
    final sub = server.listen((HttpRequest request) async {
      try {
        final params = request.uri.queryParameters;
        final error = params['error'];
        if (error != null) {
          request.response
            ..statusCode = HttpStatus.badRequest
            ..headers.contentType = ContentType.html
            ..write('<html><body><h1>Sign-in failed</h1><p>${const HtmlEscape().convert(error)}</p></body></html>');
          await request.response.close();
          if (!completer.isCompleted) {
            completer.completeError(AuthException('OAuth callback error: $error'));
          }
          return;
        }
        final code = params['code'];
        final state = params['state'];
        if (code == null || state == null || state != expectedState) {
          request.response
            ..statusCode = HttpStatus.badRequest
            ..headers.contentType = ContentType.html
            ..write('<html><body><h1>Invalid OAuth callback</h1></body></html>');
          await request.response.close();
          if (!completer.isCompleted) {
            completer.completeError(
              AuthException('Invalid OAuth callback (state or code missing)'),
            );
          }
          return;
        }
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.html
          ..write(
            _foregroundWaiter == null
                ? '<html><body><h1>Sign-in complete</h1>'
                      '<p>You can close this tab and return to Artalized.</p>'
                      '</body></html>'
                : '<html><body><h1>Almost done</h1>'
                      '<p>Return to Artalized to finish signing in.</p>'
                      '</body></html>',
          );
        await request.response.close();
        if (!completer.isCompleted) {
          completer.complete(code);
        }
      } catch (e) {
        if (!completer.isCompleted) {
          completer.completeError(AuthException('OAuth callback failed: $e'));
        }
      }
    });
    try {
      return await completer.future.timeout(_callbackTimeout);
    } on TimeoutException {
      throw AuthException(
        'Timed out waiting for OAuth callback after ${_callbackTimeout.inSeconds}s',
      );
    } finally {
      await sub.cancel();
    }
  }

  Future<String> _exchangeCodeForIdToken({
    required String code,
    required String codeVerifier,
    required String redirectUri,
  }) async {
    final response = await _httpClient.post(
      Uri.parse(googleTokenEndpoint),
      headers: {'Content-Type': 'application/x-www-form-urlencoded'},
      body: {
        'grant_type': 'authorization_code',
        'code': code,
        'client_id': clientId,
        'client_secret': clientSecret,
        'redirect_uri': redirectUri,
        'code_verifier': codeVerifier,
      },
    );
    if (response.statusCode != 200) {
      throw AuthException(
        'Google token exchange failed (${response.statusCode}): ${response.body}',
      );
    }
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final idToken = body['id_token'];
    if (idToken is! String || idToken.isEmpty) {
      throw AuthException('Google token response missing id_token');
    }
    return idToken;
  }

  Future<AuthResult> _completeServerAuth(
    String idToken,
    String serverUrl,
  ) async {
    final wsUrl = toWebSocketUrl(serverUrl);
    final channel = _webSocketConnector(wsUrl);
    try {
      channel.sink.add(jsonEncode({'type': 'auth', 'id_token': idToken}));
      final raw = await channel.stream.first.timeout(_wsHandshakeTimeout);
      final msg = jsonDecode(raw as String) as Map<String, dynamic>;
      if (msg['type'] == 'auth_ok') {
        final sessionToken = msg['session_token'];
        final userId = msg['user_id'];
        if (sessionToken is! String || userId is! String) {
          throw AuthException('Malformed auth_ok payload from server: $msg');
        }
        return AuthResult(token: sessionToken, userId: userId);
      }
      if (msg['type'] == 'auth_error') {
        if (msg['code'] == 'account_not_authorised') {
          final email = msg['email'];
          throw AccountNotAuthorisedException(
            email: email is String ? email : null,
            isRequested: msg['is_requested'] == true,
          );
        }
        throw AuthException('Server rejected auth: ${msg['error']}');
      }
      throw AuthException('Unexpected server response: $msg');
    } on TimeoutException {
      throw AuthException(
        'Timed out waiting for server auth handshake response',
      );
    } finally {
      await channel.sink.close();
    }
  }

  static _PkcePair _generatePkce() {
    final rng = Random.secure();
    final bytes = List<int>.generate(64, (_) => rng.nextInt(256));
    final verifier = _base64UrlNoPad(bytes);
    final challenge = _base64UrlNoPad(sha256.convert(utf8.encode(verifier)).bytes);
    return _PkcePair(verifier: verifier, challenge: challenge);
  }

  static String _generateState() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return _base64UrlNoPad(bytes);
  }

  static String _base64UrlNoPad(List<int> bytes) =>
      base64UrlEncode(bytes).replaceAll('=', '');
}

class _PkcePair {
  const _PkcePair({required this.verifier, required this.challenge});
  final String verifier;
  final String challenge;
}

Future<HttpServer> _defaultHttpServerFactory() =>
    HttpServer.bind(InternetAddress.loopbackIPv4, 0);

Future<bool> _defaultBrowserLauncher(Uri url) =>
    launchUrl(url, mode: LaunchMode.externalApplication);
