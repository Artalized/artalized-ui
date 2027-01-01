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

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import 'api/web_socket_packs_api_service.dart';
import 'api/web_socket_project_api_service.dart';
import 'auth/anonymous_session_client.dart';
import 'auth/local_session_client.dart';
import 'auth/auth_client.dart';
import 'auth/auth_controller.dart';
import 'auth/oauth_auth_client.dart';
import 'auth/secure_session_store.dart';
import 'config/app_version_info.dart';
import 'config/client_license.dart';
import 'config/feature_flags.dart';
import 'config/server_config.dart';
import 'connection/connection_controller.dart';
import 'connection/connection_failure_simulator.dart';
import 'editor/fix_helper_api_service.dart';
import 'editor/pipeline_editor_api_service.dart';
import 'editor/web_socket_fix_helper_api_service.dart';
import 'discovery/dev_json_discovery.dart';
import 'endpoints/active_endpoint_banner.dart';
import 'endpoints/endpoint_link_intake.dart';
import 'endpoints/endpoint_list_controller.dart';
import 'endpoints/endpoint_list_store.dart';
import 'endpoints/endpoint_probe.dart';
import 'endpoints/server_endpoint.dart';
import 'incidents/incidents_api_service.dart';
import 'editor/web_socket_pipeline_editor_api_service.dart';
import 'people/account_request_feed.dart';
import 'people/account_requests_controller.dart';
import 'scripts/script_api_service.dart';
import 'scripts/web_socket_script_api_service.dart';
import 'skills/skill_api_service.dart';
import 'skills/web_socket_skill_api_service.dart';
import 'monitor/pipeline_monitor_api_service.dart';
import 'pairing/camera_qr_scanner.dart';
import 'pairing/qr_scanner.dart';
import 'monitor/web_socket_pipeline_monitor_api_service.dart';
import 'pipelines/pipeline_api_service.dart';
import 'pipelines/pipeline_launcher_api_service.dart';
import 'packs/packs_api_service.dart';
import 'people/people_api_service.dart';
import 'people/web_socket_people_api_service.dart';
import 'pipelines/pipeline_overview_api_service.dart';
import 'pipelines/web_socket_pipeline_api_service.dart';
import 'pipelines/web_socket_pipeline_launcher_api_service.dart';
import 'projects/project_api_service.dart';
import 'projects/project_list_controller.dart';
import 'run_fix/run_fix_api_service.dart';
import 'run_fix/run_fix_sessions.dart';
import 'run_fix/web_socket_run_fix_api_service.dart';
import 'running/launched_runs_registry.dart';
import 'running/running_pipelines_api_service.dart';
import 'screens/auth_gate.dart';
import 'shell/last_active_project_preferences.dart';
import 'test_runner/test_runner_api_service.dart';
import 'test_runner/web_socket_test_runner_api_service.dart';
import 'tooltips/app_key_hints.dart';
import 'updates/client_installer.dart';
import 'updates/client_manifest_source.dart';
import 'updates/server_update_api_service.dart';
import 'updates/web_socket_server_update_api_service.dart';
import 'theme/app_theme.dart';
import 'theme/theme_mode_controller.dart';
import 'widgets/account_request_notices.dart';
import 'widgets/app_chrome_frame.dart';
import 'widgets/keyboard_focus_ring_overlay.dart';
import 'widgets/session_status_banner.dart';
import 'window/window_title.dart';
import 'window/window_title_channel.dart';
import 'worktrees/editor_launch_service.dart';
import 'worktrees/editor_launch_service_platform.dart';

/// Google OAuth client ID for the Artalized project. Client IDs are public by
/// design — security comes from PKCE + the loopback redirect URI, not secrecy —
/// so hardcoding is intentional for v1. If per-target client IDs are ever
/// needed, switch back to `String.fromEnvironment('GOOGLE_CLIENT_ID')` and pass
/// via `--dart-define` at build time.
const String _googleClientId =
    '864021353459-psq42uqr6k3at8odjin1qke1fenacv28.apps.googleusercontent.com';

/// Google OAuth client secret for the Artalized Desktop client. Google
/// requires `client_secret` on the token-exchange request for the "Desktop
/// app" OAuth client type even when PKCE is in use; per Google's own
/// documentation this value is not actually secret for installed/desktop
/// apps (the real authentication factors are PKCE + the loopback redirect
/// URI), so hardcoding is intentional for v1 alongside the client ID.
const String _googleClientSecret = String.fromEnvironment(
  'GOOGLE_CLIENT_SECRET',
);

/// Builds the anonymous-session client against the app's live server URL.
///
/// The factory shape keeps [ServerConfig] the single source of the server URL:
/// the composition root decides *whether* the app probes for a no-auth session,
/// while the URL it probes still comes from the one config the rest of the app
/// reads.
typedef AnonymousSessionClientFactory =
    AnonymousSessionClient Function(String Function() serverUrlResolver);

/// Builds the client that signs in without an account on a server on this
/// computer, against the app's live server URL like
/// [AnonymousSessionClientFactory].
typedef LocalSessionClientFactory =
    LocalSessionClient Function(String Function() serverUrlResolver);

class ArtalizedApp extends StatefulWidget {
  const ArtalizedApp({
    super.key,
    this.authClient,
    this.sessionStore,
    this.anonymousSessionClientFactory,
    this.localSessionClientFactory,
    this.initialServerUrl = 'http://localhost:8765',
    this.connectionPollInterval = const Duration(seconds: 5),
    this.connectionRequestTimeout = const Duration(seconds: 2),
    this.httpClient,
    this.projectApiService,
    this.pipelineApiService,
    this.pipelineLauncherApiService,
    this.launchedRunsRegistry,
    this.monitorServiceFactory,
    this.editorApiService,
    this.skillApiService,
    this.scriptApiService,
    this.fixHelperApiService,
    this.runFixApiService,
    this.featureFlags,
    this.pipelineOverviewApiServiceFactory,
    this.runningPipelinesApiServiceFactory,
    this.packsApiServiceFactory,
    this.peopleApiServiceFactory,
    this.accountRequestFeedFactory,
    this.incidentsApiServiceFactory,
    this.testRunnerApiService,
    this.editorLaunchServiceFactory,
    this.appVersionInfo,
    this.serverUpdateApiService,
    this.clientManifestSource,
    this.clientInstaller,
    this.lastActiveProjectPreferences,
    this.connectionFailureSimulator,
    this.endpointLinkStream,
    this.qrScanner,
    this.endpointListStore,
    this.sessionStoreFactory,
    this.endpointProbe,
    this.initialEndpoints,
    this.onEndpointsSeeded,
    this.initialDiscovery,
    this.discoverServer,
  });

  final AuthClient? authClient;
  final SecureSessionStore? sessionStore;
  final AnonymousSessionClientFactory? anonymousSessionClientFactory;
  final LocalSessionClientFactory? localSessionClientFactory;
  final String initialServerUrl;
  final Duration connectionPollInterval;
  final Duration connectionRequestTimeout;
  final http.Client? httpClient;
  final ProjectApiService? projectApiService;
  final PipelineApiService? pipelineApiService;
  final PipelineLauncherApiService? pipelineLauncherApiService;

  // REQ-BUG-013 AC-007: injectable like the other services above so tests
  // can pass their own instance and assert on it directly rather than
  // reaching into the app's provider tree.
  final LaunchedRunsRegistry? launchedRunsRegistry;
  final MonitorServiceFactory? monitorServiceFactory;
  final PipelineEditorApiService? editorApiService;
  final SkillApiService? skillApiService;
  final ScriptApiService? scriptApiService;

  // REQ-UI-104: injectable like [editorApiService]; defaults to the
  // WebSocket implementation.
  final FixHelperApiService? fixHelperApiService;

  // REQ-UI-134: the failed-run helper; defaults to the WebSocket
  // implementation.
  final RunFixApiService? runFixApiService;
  final FeatureFlags? featureFlags;
  final PipelineOverviewApiServiceFactory? pipelineOverviewApiServiceFactory;
  final RunningPipelinesApiServiceFactory? runningPipelinesApiServiceFactory;
  final PacksApiServiceFactory? packsApiServiceFactory;
  final PeopleApiServiceFactory? peopleApiServiceFactory;
  final AccountRequestFeedFactory? accountRequestFeedFactory;
  final IncidentsApiServiceFactory? incidentsApiServiceFactory;

  // REQ-UI-092: single shared instance -- unlike the connection-per-screen
  // factories above, [TestRunnerApiService] methods are stateless per call
  // (each opens and closes its own WebSocket), so one instance safely serves
  // every editor test-cases tab and count lookup.
  final TestRunnerApiService? testRunnerApiService;
  final EditorLaunchServiceFactory? editorLaunchServiceFactory;
  final AppVersionInfo? appVersionInfo;

  // REQ-PLATFORM-081: the two halves of Check for updates.
  final ServerUpdateApiService? serverUpdateApiService;
  final ClientManifestSource? clientManifestSource;

  // Null where the client cannot install a newer one of itself, and in the
  // demo and tests, which must never replace the installed client.
  final ClientInstaller? clientInstaller;
  final LastActiveProjectPreferences? lastActiveProjectPreferences;

  // Demo-only hook (REQ-UI-095 demo step 4): non-null only in the offline
  // demo build (`demo_app.dart`), where it lets the command palette drive
  // ConnectionController into unreachable/disconnected. Always null in the
  // real, server-backed app.
  final ConnectionFailureSimulator? connectionFailureSimulator;

  /// REQ-UI-108: camera QR seam; defaults to the camera scanner on mobile.

  /// REQ-UI-108: injectable incoming-link stream (tests); defaults to the OS.
  final Stream<Uri>? endpointLinkStream;

  /// Camera QR scanner behind the login screen's 'Scan to connect' action
  /// (REQ-UI-080); defaults to the real camera implementation.
  final QrScanner? qrScanner;
  // REQ-UI-108: saved server endpoints. All four are optional so harnesses
  // that pump ArtalizedApp directly keep working: a null store is in-memory
  // (seeded from [initialServerUrl]) and a null factory scopes
  // [sessionStore] to the seeded endpoint only.
  final EndpointListStore? endpointListStore;
  final SecureSessionStoreFactory? sessionStoreFactory;
  final EndpointProbe? endpointProbe;

  // Demo/tests: a ready-made list; the first entry is active. Takes
  // precedence over [initialServerUrl] seeding.
  final List<ServerEndpoint>? initialEndpoints;

  // Called once with the seeded endpoint when the list was created from
  // [initialServerUrl] (first launch), so the composition root can move a
  // pre-endpoints session onto it.
  final Future<void> Function(ServerEndpoint seeded)? onEndpointsSeeded;

  // REQ-UI-108 AC-011: the discovery behind [initialServerUrl], when the
  // address came from discovery; on first launch it seeds the managed
  // live-local entry instead of an ordinary one.
  final ResolvedServerEndpoint? initialDiscovery;

  // Re-runs discovery; null in tests and the demo. Called on launch and
  // whenever a connection check ends disconnected or unreachable, so the
  // managed entry follows a server that restarted on another port.
  final Future<ResolvedServerEndpoint?> Function()? discoverServer;

  @override
  State<ArtalizedApp> createState() => _ArtalizedAppState();
}

class _ArtalizedAppState extends State<ArtalizedApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  late final ServerConfig _serverConfig;
  late final QrScanner _qrScanner;
  SecureSessionStore? _sessionStore;
  late final AuthController _authController;
  late final ConnectionController _connectionController;
  late final ProjectListController _projectListController;
  late final PipelineApiService _pipelineApiService;
  late final PipelineLauncherApiService _pipelineLauncherApiService;
  late final LaunchedRunsRegistry _launchedRunsRegistry;
  late final MonitorServiceFactory _monitorServiceFactory;
  late final PipelineEditorApiService _editorApiService;
  late final SkillApiService _skillApiService;
  late final ScriptApiService _scriptApiService;
  late final FixHelperApiService _fixHelperApiService;
  late final RunFixSessions _runFixSessions;
  late final FeatureFlags _featureFlags;
  late final PipelineOverviewApiServiceFactory _pipelineOverviewFactory;
  late final RunningPipelinesApiServiceFactory _runningPipelinesFactory;
  late final PacksApiServiceFactory _packsApiServiceFactory;
  late final PeopleApiServiceFactory _peopleApiServiceFactory;
  late final AccountRequestsController _accountRequests;
  late final IncidentsApiServiceFactory _incidentsApiServiceFactory;
  late final TestRunnerApiService _testRunnerApiService;
  late final EditorLaunchServiceFactory _editorLaunchServiceFactory;
  late final AppVersionInfo _appVersionInfo;
  late final ServerUpdateApiService _serverUpdateApiService;
  late final ClientManifestSource _clientManifestSource;
  final WindowTitleController _windowTitleController = WindowTitleController();
  late final ThemeModeController _themeModeController;
  late final LastActiveProjectPreferences _lastActiveProjectPreferences;
  late final EndpointListController _endpointListController;
  late final SecureSessionStoreFactory _sessionStoreFactory;
  final Map<String, SecureSessionStore> _inMemoryStores = {};
  String? _seededSessionKey;
  String? _boundSessionKey;

  @override
  void initState() {
    super.initState();
    registerClientLicense();
    _serverConfig = ServerConfig(initialUrl: widget.initialServerUrl);
    _qrScanner = widget.qrScanner ?? CameraQrScanner();
    _endpointListController = EndpointListController(
      store: widget.endpointListStore ?? InMemoryEndpointListStore(),
      probe: widget.endpointProbe ?? EndpointProbe(),
    );
    _sessionStoreFactory = widget.sessionStoreFactory ?? _defaultSessionStore;
    // Registered before the listener below so the server URL is current by
    // the time the session is rebound.
    _serverConfig.follow(_endpointListController);
    _sessionStore = widget.sessionStore;
    final client =
        widget.authClient ??
        OAuthAuthClient(
          clientId: _googleClientId,
          clientSecret: _googleClientSecret,
          serverUrlResolver: () => _serverConfig.url,
        );
    final anonymousFactory = widget.anonymousSessionClientFactory;
    _authController = AuthController(
      client,
      sessionStore: _sessionStore,
      anonymousSessionClient: anonymousFactory?.call(() => _serverConfig.url),
      localSessionClient: widget.localSessionClientFactory?.call(
        () => _serverConfig.url,
      ),
    );
    _connectionController = ConnectionController(
      serverConfig: _serverConfig,
      authController: _authController,
      httpClient: widget.httpClient,
      pollInterval: widget.connectionPollInterval,
      requestTimeout: widget.connectionRequestTimeout,
      onCheckFailed: _onConnectionCheckFailed,
    )..addListener(_onConnectionChanged);
    final projectService =
        widget.projectApiService ??
        WebSocketProjectApiService(
          serverConfig: _serverConfig,
          authController: _authController,
        );
    _projectListController = ProjectListController(projectService);
    _pipelineApiService =
        widget.pipelineApiService ??
        WebSocketPipelineApiService(
          serverConfig: _serverConfig,
          authController: _authController,
        );
    _pipelineLauncherApiService =
        widget.pipelineLauncherApiService ??
        WebSocketPipelineLauncherApiService(
          serverConfig: _serverConfig,
          authController: _authController,
        );
    _launchedRunsRegistry =
        widget.launchedRunsRegistry ?? LaunchedRunsRegistry();
    _monitorServiceFactory =
        widget.monitorServiceFactory ??
        (projectId, pipelineId) => WebSocketPipelineMonitorApiService(
          serverConfig: _serverConfig,
          authController: _authController,
        );
    _editorApiService =
        widget.editorApiService ??
        WebSocketPipelineEditorApiService(
          serverConfig: _serverConfig,
          authController: _authController,
        );
    _skillApiService =
        widget.skillApiService ??
        WebSocketSkillApiService(
          serverConfig: _serverConfig,
          authController: _authController,
        );
    _scriptApiService =
        widget.scriptApiService ??
        WebSocketScriptApiService(
          serverConfig: _serverConfig,
          authController: _authController,
        );
    _fixHelperApiService =
        widget.fixHelperApiService ??
        WebSocketFixHelperApiService(
          serverConfig: _serverConfig,
          authController: _authController,
        );
    _runFixSessions = RunFixSessions(
      widget.runFixApiService ??
          WebSocketRunFixApiService(
            serverConfig: _serverConfig,
            authController: _authController,
          ),
    );
    _featureFlags = widget.featureFlags ?? FeatureFlags();
    _pipelineOverviewFactory =
        widget.pipelineOverviewApiServiceFactory ??
        () => WebSocketPipelineOverviewApiService(
          serverConfig: _serverConfig,
          authController: _authController,
        );
    _runningPipelinesFactory =
        widget.runningPipelinesApiServiceFactory ??
        () => WebSocketRunningPipelinesApiService(
          serverConfig: _serverConfig,
          authController: _authController,
        );
    _packsApiServiceFactory =
        widget.packsApiServiceFactory ??
        () => WebSocketPacksApiService(
          serverConfig: _serverConfig,
          authController: _authController,
        );
    _peopleApiServiceFactory =
        widget.peopleApiServiceFactory ??
        () => WebSocketPeopleApiService(
          serverConfig: _serverConfig,
          authController: _authController,
        );
    _accountRequests = AccountRequestsController(
      auth: _authController,
      feedFactory:
          widget.accountRequestFeedFactory ??
          () => WebSocketAccountRequestFeed(
            serverConfig: _serverConfig,
            authController: _authController,
          ),
    );
    _incidentsApiServiceFactory =
        widget.incidentsApiServiceFactory ??
        () => WebSocketIncidentsApiService(
          serverConfig: _serverConfig,
          authController: _authController,
        );
    _testRunnerApiService =
        widget.testRunnerApiService ??
        WebSocketTestRunnerApiService(
          serverConfig: _serverConfig,
          authController: _authController,
        );
    _editorLaunchServiceFactory =
        widget.editorLaunchServiceFactory ??
        () => createPlatformEditorLaunchService();
    _appVersionInfo = widget.appVersionInfo ?? AppVersionInfo();
    _serverUpdateApiService =
        widget.serverUpdateApiService ??
        WebSocketServerUpdateApiService(
          serverConfig: _serverConfig,
          authController: _authController,
          probe: widget.endpointProbe,
        );
    _clientManifestSource =
        widget.clientManifestSource ?? ClientManifestSource();
    _themeModeController = ThemeModeController();
    _lastActiveProjectPreferences =
        widget.lastActiveProjectPreferences ?? LastActiveProjectPreferences();
    // Restore the saved endpoint list, then any persisted session for the
    // active endpoint. If a session is found, AuthGate will open
    // the workbench on the first build after both resolve.
    _startUp();
    // Restore the persisted theme-mode setting (defaults to ThemeMode.dark
    // until this resolves); see ThemeModeController.bootstrap.
    _themeModeController.bootstrap();
  }

  /// Per-endpoint store used when no factory is injected: the injected
  /// [ArtalizedApp.sessionStore] serves the seeded endpoint (so existing
  /// single-server harnesses are unchanged); any other endpoint gets an
  /// in-memory store.
  SecureSessionStore _defaultSessionStore(String sessionKey) {
    final injected = widget.sessionStore;
    if (injected != null && sessionKey == _seededSessionKey) {
      return injected;
    }
    return _inMemoryStores.putIfAbsent(sessionKey, _InMemorySessionStore.new);
  }

  Future<void> _startUp() async {
    final initial = widget.initialEndpoints;
    if (initial != null && initial.isNotEmpty) {
      await _endpointListController.bootstrap(
        migrationSeedUrl: initial.first.url,
        seedEndpoints: initial,
      );
    } else {
      await _endpointListController.bootstrap(
        migrationSeedUrl: widget.initialServerUrl,
        discoveredSeed: widget.initialDiscovery,
      );
    }
    final seeded = _endpointListController.seededEndpoint;
    if (seeded != null) {
      _seededSessionKey = seeded.sessionKey;
      await widget.onEndpointsSeeded?.call(seeded);
    } else if (widget.sessionStore != null) {
      _seededSessionKey = _endpointListController.endpoints.first.sessionKey;
    }
    if (_disposed) {
      return;
    }
    // Attached only now so the first bind sees the seeded id and the
    // migrated legacy session.
    _endpointListController.addListener(_onEndpointsChanged);
    _onEndpointsChanged();
    _discoveryReady = true;
    await _reconcileDiscovery();
  }

  /// A failed health check is a reconnect attempt: rediscover so a server
  /// restarted on a new port is followed.
  void _onConnectionCheckFailed() {
    if (!_disposed && _discoveryReady) {
      unawaited(_reconcileDiscovery());
    }
  }

  void _onConnectionChanged() {
    if (!_disposed && _connectionController.isConnected) {
      unawaited(_endpointListController.reprobeUnreachableActive());
    }
  }

  bool _discoveryReady = false;

  Future<void> _reconcileDiscovery() async {
    final discover = widget.discoverServer;
    if (discover == null) {
      return;
    }
    ResolvedServerEndpoint? discovered;
    try {
      discovered = await discover();
    } catch (_) {
      return; // A failed discovery leaves the list as it is.
    }
    if (!_disposed) {
      await _endpointListController.reconcileDiscovered(discovered);
    }
  }

  bool _disposed = false;

  /// Rebinds the session to the active endpoint, also when its address changed, and drops everything that
  /// belonged to the previous server. Never signs out (AC-004).
  void _onEndpointsChanged() {
    final active = _endpointListController.active;
    if (active == null || active.sessionKey == _boundSessionKey) {
      return;
    }
    final isSwitch = _boundSessionKey != null;
    _boundSessionKey = active.sessionKey;
    if (isSwitch) {
      _projectListController.reset();
      _launchedRunsRegistry.clear();
      _runFixSessions.clear();
    }
    unawaited(_rebindSession(active.sessionKey));
  }

  Future<void> _rebindSession(String sessionKey) async {
    await _authController.rebind(
      sessionStore: _sessionStoreFactory(sessionKey),
    );
    if (_disposed || _boundSessionKey != sessionKey) {
      return;
    }
    if (_authController.isAuthenticated) {
      await _projectListController.loadProjects();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _endpointListController.removeListener(_onEndpointsChanged);
    _endpointListController.dispose();
    _windowTitleController.dispose();
    _runFixSessions.dispose();
    _projectListController.dispose();
    _connectionController.removeListener(_onConnectionChanged);
    _connectionController.dispose();
    _accountRequests.dispose();
    _authController.dispose();
    _serverConfig.dispose();
    _themeModeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<EndpointListController>.value(
          value: _endpointListController,
        ),
        ChangeNotifierProvider<ServerConfig>.value(value: _serverConfig),
        Provider<QrScanner>.value(value: _qrScanner),
        ChangeNotifierProvider<AuthController>.value(value: _authController),
        ChangeNotifierProvider<ConnectionController>.value(
          value: _connectionController,
        ),
        ChangeNotifierProvider<ProjectListController>.value(
          value: _projectListController,
        ),
        Provider<PipelineApiService>.value(value: _pipelineApiService),
        Provider<PipelineLauncherApiService>.value(
          value: _pipelineLauncherApiService,
        ),
        Provider<LaunchedRunsRegistry>.value(value: _launchedRunsRegistry),
        Provider<MonitorServiceFactory>.value(value: _monitorServiceFactory),
        Provider<PipelineEditorApiService>.value(value: _editorApiService),
        Provider<SkillApiService>.value(value: _skillApiService),
        Provider<ScriptApiService>.value(value: _scriptApiService),
        Provider<FixHelperApiService>.value(value: _fixHelperApiService),
        ChangeNotifierProvider<RunFixSessions>.value(value: _runFixSessions),
        ChangeNotifierProvider<FeatureFlags>.value(value: _featureFlags),
        Provider<PipelineOverviewApiServiceFactory>.value(
          value: _pipelineOverviewFactory,
        ),
        Provider<RunningPipelinesApiServiceFactory>.value(
          value: _runningPipelinesFactory,
        ),
        Provider<PacksApiServiceFactory>.value(value: _packsApiServiceFactory),
        Provider<PeopleApiServiceFactory>.value(
          value: _peopleApiServiceFactory,
        ),
        ChangeNotifierProvider<AccountRequestsController>.value(
          value: _accountRequests,
        ),
        Provider<IncidentsApiServiceFactory>.value(
          value: _incidentsApiServiceFactory,
        ),
        Provider<TestRunnerApiService>.value(value: _testRunnerApiService),
        Provider<EditorLaunchServiceFactory>.value(
          value: _editorLaunchServiceFactory,
        ),
        ChangeNotifierProvider<AppVersionInfo>.value(value: _appVersionInfo),
        Provider<ServerUpdateApiService>.value(value: _serverUpdateApiService),
        Provider<ClientManifestSource>.value(value: _clientManifestSource),
        Provider<ClientInstaller?>.value(value: widget.clientInstaller),
        ChangeNotifierProvider<WindowTitleController>.value(
          value: _windowTitleController,
        ),
        ChangeNotifierProvider<ThemeModeController>.value(
          value: _themeModeController,
        ),
        Provider<LastActiveProjectPreferences>.value(
          value: _lastActiveProjectPreferences,
        ),
        Provider<ConnectionFailureSimulator?>.value(
          value: widget.connectionFailureSimulator,
        ),
      ],
      // The provider above sits above MaterialApp, so `context.watch` here
      // reacts to ThemeModeController.setMode and re-themes every route in
      // the Navigator immediately -- no restart (AC-002).
      child: Builder(
        builder: (context) {
          final themeMode = context.watch<ThemeModeController>().mode;
          final activeEndpointId = context
              .watch<EndpointListController>()
              .active
              ?.id;
          return MaterialApp(
            navigatorKey: _navigatorKey,
            title: 'Artalized',
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(brightness: Brightness.light),
            darkTheme: buildAppTheme(brightness: Brightness.dark),
            themeMode: themeMode,
            // REQ-UI-108 AC-002: keyed by the active endpoint so every
            // screen, page controller and screen-scoped service remounts on a
            // switch; no state from the previous server survives.
            home: KeyedSubtree(
              key: ValueKey<String>(
                'endpoint-${activeEndpointId ?? 'pending'}',
              ),
              child: const AccountRequestNotices(child: AuthGate()),
            ),
            // Wraps every screen in the Navigator (not just AuthGate's own
            // build) with the no-auth/persistence-failure banner, so it stays
            // visible on screens pushed on top of the workbench too -- see
            // SessionStatusBanner's doc comment for why this lives here
            // rather than in each screen's own Scaffold.
            builder: (context, child) => AppKeyHints(
              child: KeyboardFocusRingOverlay(
                child: Material(
                  type: MaterialType.transparency,
                  child: AppChromeFrame(
                    banners: const [
                      SessionStatusBanner(),
                      ActiveEndpointBanner(),
                    ],
                    child: _WindowTitleSync(
                      child: EndpointLinkIntake(
                        navigatorKey: _navigatorKey,
                        linkStream: widget.endpointLinkStream,
                        child: child ?? const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Applies [WindowTitleController]'s current title to the host platform
/// whenever it changes.
///
/// This is the single place `setPlatformWindowTitle` is called from --
/// listening on the controller rather than reading it unguarded from
/// `build` keeps the native/platform call from firing on every rebuild,
/// only on an actual title change.
class _WindowTitleSync extends StatefulWidget {
  const _WindowTitleSync({required this.child});

  final Widget child;

  @override
  State<_WindowTitleSync> createState() => _WindowTitleSyncState();
}

class _WindowTitleSyncState extends State<_WindowTitleSync> {
  WindowTitleController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = context.read<WindowTitleController>();
    if (!identical(_controller, controller)) {
      _controller?.removeListener(_onTitleChanged);
      _controller = controller;
      controller.addListener(_onTitleChanged);
      _onTitleChanged();
    }
  }

  void _onTitleChanged() {
    setPlatformWindowTitle(_controller!.title);
  }

  @override
  void dispose() {
    _controller?.removeListener(_onTitleChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _InMemorySessionStore implements SecureSessionStore {
  PersistedSession? _session;

  @override
  Future<PersistedSession?> read() async => _session;

  @override
  Future<void> write(PersistedSession session) async => _session = session;

  @override
  Future<void> clear() async => _session = null;
}
