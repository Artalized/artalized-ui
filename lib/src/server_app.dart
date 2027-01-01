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

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'app.dart';
import 'auth/secure_session_store.dart';
import 'auth/local_session_client.dart';
import 'auth/web_socket_anonymous_session_client.dart';
import 'discovery/dev_json_discovery.dart';
import 'discovery/server_endpoint_chain.dart';
import 'endpoints/endpoint_list_store.dart';
import 'endpoints/endpoint_probe.dart';
import 'updates/platform_client_installer.dart';

/// Fallback server URL used when no `.artalized/dev.json` is discovered.
const String defaultServerUrl = 'http://localhost:8765';

/// Resolves the server URL an app instance should start with, given an
/// optional explicit [override] and an optional [discovered] URL.
///
/// Precedence: [override] wins when it is non-null and non-empty; otherwise
/// [discovered] wins when non-null; otherwise [defaultServerUrl]. Extracted
/// as a pure function so the precedence itself is unit-testable without the
/// platform channels `buildServerApp()` otherwise requires.
String resolveInitialServerUrl({String? override, String? discovered}) {
  if (override != null && override.isNotEmpty) {
    return override;
  }
  return discovered ?? defaultServerUrl;
}

/// The workspace an explicit override names, from `--dart-define=ARTALIZED_WORKSPACE`.
const String _workspaceOverride = String.fromEnvironment('ARTALIZED_WORKSPACE');

/// Resolves the server endpoint with the full precedence chain and states where
/// it came from (REQ-PLATFORM-072): an explicit [override] URL, then the
/// `dev.json` found from [workspacePath] (or the current directory), then the
/// registered service's published record, then the [pinned] configured
/// address, then [defaultServerUrl].
///
/// Pure ordering: it never checks that an address answers. Use
/// [resolveServerEndpointChain] for the reachability-aware resolution.
ResolvedServerEndpoint resolveServerEndpoint({
  String? override,
  ResolvedServerEndpoint? devJson,
  ResolvedServerEndpoint? registered,
  ResolvedServerEndpoint? pinned,
}) {
  if (override != null && override.isNotEmpty) {
    return ResolvedServerEndpoint(url: override, source: kExplicitOverrideSource);
  }
  return devJson ??
      registered ??
      pinned ??
      const ResolvedServerEndpoint(
        url: defaultServerUrl,
        source: kBuiltInDefaultSource,
      );
}

/// Builds the server-backed variant of [ArtalizedApp]: real secure storage,
/// real WebSocket session client, and the server URL resolved via
/// [resolveInitialServerUrl] — an explicit [serverUrl] override when given,
/// else the URL discovered from the workspace, else [defaultServerUrl].
///
/// This is the counterpart of `buildDemoApp()` in `src/demo/demo_app.dart`,
/// which wires the same app to in-memory fakes. Both exist as functions rather
/// than inline entrypoint bodies so that every entrypoint targeting a variant —
/// `lib/main.dart` and the driver-enabled `test_driver/mcp_app.dart` — builds
/// it the same way instead of drifting copies.
Future<ArtalizedApp> buildServerApp({
  String? serverUrl,
  String? workspacePath,
}) async {
  final explicitWorkspace =
      workspacePath ?? (_workspaceOverride.isEmpty ? null : _workspaceOverride);
  final probe = EndpointProbe();
  final isReachable = probeReachability(probe);
  Future<ResolvedServerEndpoint> resolve({String? override}) async =>
      resolveServerEndpointChain(
        override: override,
        devJson: await discoverDevJsonEndpoint(
          startingDirectoryPath: explicitWorkspace,
        ),
        registered: await discoverRegisteredServiceEndpoints(),
        pinned: await discoverPinnedServerEndpoint(),
        isReachable: isReachable,
      );
  final resolution = await resolve(override: serverUrl);
  // ignore: avoid_print
  print(resolution.describe());
  return ArtalizedApp(
    // REQ-UI-108: sessions are keyed per saved endpoint; the pre-endpoints
    // session moves onto the endpoint seeded from the resolved URL once.
    endpointListStore: SharedPreferencesEndpointListStore(),
    sessionStoreFactory: (sessionKey) =>
        EndpointSecureSessionStore(sessionKey: sessionKey),
    onEndpointsSeeded: (seeded) async {
      await migrateLegacySession(const FlutterSecureStorage(), seeded.sessionKey);
    },
    initialServerUrl: resolution.url,
    initialDiscovery: resolution,
    // REQ-UI-108 AC-011: rediscovered on launch and on every failed
    // connection check; the override is not discovery, so it is left out.
    discoverServer: () => resolve(),
    endpointProbe: probe,
    clientInstaller: createPlatformClientInstaller(),
    anonymousSessionClientFactory: (serverUrlResolver) =>
        WebSocketAnonymousSessionClient(serverUrlResolver: serverUrlResolver),
    localSessionClientFactory: (serverUrlResolver) =>
        WebSocketLocalSessionClient(serverUrlResolver: serverUrlResolver),
  );
}
