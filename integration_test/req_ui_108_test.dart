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

// REQ-UI-108: saved server endpoints and one-tap switching, driven through
// the rendered affordances against real HTTP/WebSocket MockServers. Each
// server answers `/health`, the public discovery document at `/api` (the
// captured wire shape in fixtures/discovery_document_wire.json) and the
// project list over the WebSocket, with names distinct per server.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_packs_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_monitor_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/fake_secure_session_store.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

const _pipeline = Pipeline(
  id: 'pipe-108',
  pipelineConfig: '.artalized/pipelines/one.yaml',
  status: 'registered',
);

const _sampleYaml = '''
pipeline:
  id: one

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
''';

const _bannerNameKey = ValueKey('active-endpoint-banner-name');

class _FakeEditorApiService implements PipelineEditorApiService {
  @override
  Future<List<BindingCopyTarget>> bindingCopyTargets(
    String workspace,
    String sourcePipelineConfig,
  ) async => const [];
  @override
  Future<List<String>> copyBindings(
    String workspace,
    String sourcePipelineConfig,
  ) async => const [];
  @override
  Future<PipelineValidationResult> validatePipeline(
    String workspace,
    String pipelineConfig,
    String yaml,
  ) async => const PipelineValidationResult(valid: true);
  @override
  Future<PipelineReadResult> readPipeline(
    String workspace,
    String config,
  ) async => const PipelineReadResult(yaml: _sampleYaml);
  @override
  Future<String?> writePipeline(
    String workspace,
    String config,
    String yaml,
  ) async => null;
  @override
  Future<StubRunReport?> stubRunPipeline(
    String workspace,
    String config,
  ) async => null;
  @override
  Future<ReviewReport?> reviewPipeline(String workspace, String config) async =>
      null;
  @override
  Future<WorkspaceBrowseResult> browseWorkspace(
    String projectId,
    String path,
  ) async => const WorkspaceBrowseResult(path: '', entries: []);
  @override
  Future<Map<String, String>> readArtializedModels(String workspace) async =>
      const {};
  @override
  Future<Map<String, String>> readArtializedConfigKeys(
    String workspace,
  ) async => const {};
  @override
  Future<List<ContractInfo>> readWorkspaceContracts(String workspace) async =>
      const [];
}

class _FakeScanner implements QrScanner {
  _FakeScanner(this.payload);
  final String payload;
  @override
  bool get isSupported => true;
  @override
  Future<String?> scan(BuildContext context) async => payload;
}

/// A server answering the three surfaces the client touches before sign-in
/// and for the project list.
Future<MockServer> _startServer({
  required List<String> projectNames,
  int apiMajor = 1,
}) async {
  final server = await MockServer.start();
  final discovery =
      jsonDecode(
            File(
              'integration_test/fixtures/discovery_document_wire.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  discovery['public_api_major'] = apiMajor;
  server.respondTo(
    '/health',
    (_) => const MockResponse(body: '{"status":"ok"}'),
  );
  server.respondTo('/api', (_) => MockResponse(body: jsonEncode(discovery)));
  server.respondToWebSocket('/', (session) async {
    await session.receiveJson();
    session.sendJson({'type': 'auth_ok'});
    unawaited(() async {
      while (true) {
        final Map<String, dynamic> message;
        try {
          message = await session.receiveJson();
        } catch (_) {
          return;
        }
        if (message['type'] == 'list_projects') {
          session.sendJson({
            'type': 'projects_list',
            'projects': [
              for (final name in projectNames)
                {
                  'id': 'proj-$name',
                  'name': name,
                  'workspace_path': '/tmp/$name',
                  'created_at': '2026-01-01T00:00:00Z',
                  'updated_at': '2026-01-01T00:00:00Z',
                  'status': 'idle',
                },
            ],
          });
        }
      }
    }());
  });
  addTearDown(server.stop);
  return server;
}

ServerEndpoint _endpoint(String id, String name, String url, int palette) =>
    ServerEndpoint(
      id: id,
      url: url,
      name: name,
      colorValue: kEndpointPalette[palette],
    );

const _session = PersistedSession(sessionToken: 'tok-a', userId: 'user-a');

void _setView(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<void> _pump(
  WidgetTester tester, {
  required InMemoryEndpointListStore store,
  required FakeEndpointSessionStores sessions,
  List<ServerEndpoint>? endpoints,
  String initialServerUrl = 'http://127.0.0.1:1',
  QrScanner? scanner,
  Stream<Uri>? links,
  SecureSessionStoreFactory? sessionStoreFactory,
  Future<void> Function(ServerEndpoint)? onSeeded,
  ResolvedServerEndpoint? initialDiscovery,
  Future<ResolvedServerEndpoint?> Function()? discoverServer,
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(),
      endpointListStore: store,
      initialEndpoints: endpoints,
      initialServerUrl: initialServerUrl,
      sessionStoreFactory: sessionStoreFactory ?? sessions.factory,
      onEndpointsSeeded: onSeeded,
      initialDiscovery: initialDiscovery,
      discoverServer: discoverServer,
      qrScanner: scanner,
      endpointLinkStream: links,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      pipelineApiService: FakePipelineApiService(initialPipelines: [_pipeline]),
      pipelineOverviewApiServiceFactory: () =>
          FakePipelineOverviewApiService(initialPipelines: [_pipeline]),
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      packsApiServiceFactory: () => FakePacksApiService(),
      monitorServiceFactory: (_, _) => FakePipelineMonitorApiService(),
      editorApiService: _FakeEditorApiService(),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _signedIn(
  WidgetTester tester,
  FakeEndpointSessionStores sessions,
  List<ServerEndpoint> endpoints,
) async {
  for (final endpoint in endpoints) {
    await sessions.storeFor(endpoint.sessionKey).write(_session);
  }
}

Future<void> _openSwitcher(WidgetTester tester) async {
  if (find.byKey(endpointSwitcherKey).evaluate().isNotEmpty) {
    return;
  }
  if (find.byKey(EndpointChip.chipKey).evaluate().isEmpty) {
    // The chip lives in the shell rail, the compact app bar and the login
    // screen; from the projects screen, enter the first project's shell.
    await openProjectInShell(tester);
  }
  await tester.tap(find.byKey(EndpointChip.chipKey).first);
  await tester.pumpAndSettle();
}

Future<void> _selectEndpoint(WidgetTester tester, String id) async {
  await _openSwitcher(tester);
  await tester.tap(find.byKey(endpointRowKey(id)));
  await tester.pumpAndSettle();
}

Future<void> _waitForProject(WidgetTester tester, String name) => pumpUntil(
  tester,
  () => find.text(name).evaluate().isNotEmpty,
  description: 'project "$name"',
);

String _bannerName(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(_bannerNameKey)).data!;

Future<List<ServerEndpoint>> _saved(InMemoryEndpointListStore store) async =>
    (await store.load())!.endpoints;

Color _rowColour(WidgetTester tester, String id) => tester
    .widgetList<CircleAvatar>(
      find.descendant(
        of: find.byKey(endpointRowKey(id)),
        matching: find.byType(CircleAvatar),
      ),
    )
    .first
    .backgroundColor!;

Future<void> _enter(WidgetTester tester, String key, String text) async {
  await tester.enterText(find.byKey(ValueKey(key)), text);
  await tester.pumpAndSettle();
}

bool _saveEnabled(WidgetTester tester) =>
    tester
        .widget<ButtonStyleButton>(
          find.byKey(const ValueKey('add-endpoint-save')),
        )
        .onPressed !=
    null;

Future<void> _openAddDialog(WidgetTester tester) async {
  await _openSwitcher(tester);
  await tester.tap(find.byKey(endpointAddKey));
  await tester.pumpAndSettle();
}

Future<void> _tapSave(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('add-endpoint-save')));
  await tester.pumpAndSettle();
}

/// The saved list's entry with [id], once it satisfies [matches]; fails the
/// test after about ten seconds.
Future<ServerEndpoint> _waitForSaved(
  WidgetTester tester,
  InMemoryEndpointListStore store,
  String id,
  bool Function(ServerEndpoint) matches,
) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.pump(const Duration(milliseconds: 100));
    final saved = await store.load();
    final entry = saved?.endpoints.where((e) => e.id == id);
    if (entry != null && entry.isNotEmpty && matches(entry.first)) {
      return entry.first;
    }
  }
  fail('saved endpoint "$id" never reached the expected state');
}

String _sourceLine(WidgetTester tester, String id) =>
    tester.widget<Text>(find.byKey(endpointRowSourceKey(id))).data!;

/// The `buildServerApp` wiring over mutable candidates: the real chain with a
/// real reachability probe, so a closed port refuses like a stale dev.json.
class _Discovery {
  _Discovery({this.devJson, this.registered, this.pinned});

  ResolvedServerEndpoint? devJson;
  ResolvedServerEndpoint? registered;
  ResolvedServerEndpoint? pinned;
  final _isReachable = probeReachability(EndpointProbe());

  Future<ResolvedServerEndpoint> resolve({String? override}) =>
      resolveServerEndpointChain(
        override: override,
        devJson: devJson,
        registered: [?registered],
        pinned: pinned,
        isReachable: _isReachable,
      );
}

Future<void> _pumpDiscovered(
  WidgetTester tester, {
  required InMemoryEndpointListStore store,
  required FakeEndpointSessionStores sessions,
  required _Discovery discovery,
}) async {
  final first = await discovery.resolve();
  await sessions.storeFor(kManagedEndpointId).write(_session);
  await _pump(
    tester,
    store: store,
    sessions: sessions,
    initialServerUrl: first.url,
    initialDiscovery: first,
    discoverServer: () => discovery.resolve(),
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
  });

  testWidgets(
    'TC-001 add, rename, recolour and remove survive a restart -- AC-001',
    (tester) async {
      _setView(tester, const Size(1440, 900));
      final a = await _startServer(projectNames: ['Alpha One']);
      final b = await _startServer(projectNames: ['Beta One']);
      final c = await _startServer(projectNames: ['Gamma One']);
      final store = InMemoryEndpointListStore();
      final sessions = FakeEndpointSessionStores();
      final seed = [_endpoint('ep-a', 'Alpha', a.url, 0)];
      await _signedIn(tester, sessions, seed);
      await _pump(tester, store: store, sessions: sessions, endpoints: seed);

      await _openAddDialog(tester);
      await _enter(tester, 'add-endpoint-url', b.url);
      await _enter(tester, 'add-endpoint-name', 'Beta');
      await tester.tap(find.byKey(const ValueKey('add-endpoint-colour-3')));
      await tester.pumpAndSettle();
      await _tapSave(tester);

      final betaId = (await _saved(store)).last.id;
      expect(_bannerName(tester), 'Beta');
      await _openSwitcher(tester);
      await tester.tap(find.byKey(endpointRowMenuKey(betaId)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Beta 2');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      await _openSwitcher(tester);
      await tester.tap(find.byKey(endpointRowMenuKey(betaId)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Recolour'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(Key('endpoint-colour-${kEndpointPalette[5]}')),
      );
      await tester.pumpAndSettle();

      await _openAddDialog(tester);
      await _enter(tester, 'add-endpoint-url', c.url);
      await _tapSave(tester);
      final gammaId = (await _saved(store)).last.id;
      await _openSwitcher(tester);
      await tester.tap(find.byKey(endpointRowMenuKey(gammaId)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();

      List<String> rowNames() => [
        for (final endpoint in <String>['Alpha', 'Beta 2'])
          if (find.text(endpoint).evaluate().isNotEmpty) endpoint,
      ];
      expect(find.byKey(endpointRowKey(gammaId)), findsNothing);
      expect(rowNames(), ['Alpha', 'Beta 2']);
      expect(_rowColour(tester, betaId), Color(kEndpointPalette[5]));
      final before = [for (final e in await _saved(store)) e.toJson()];
      expect(before, hasLength(2));

      // Restart on the same persisted list.
      await _pump(tester, store: store, sessions: sessions);
      await _openSwitcher(tester);
      expect([for (final e in await _saved(store)) e.toJson()], before);
      expect(find.byKey(endpointRowKey('ep-a')), findsOneWidget);
      expect(find.byKey(endpointRowKey(betaId)), findsOneWidget);
      expect(find.text('Beta 2'), findsWidgets);
      expect(_rowColour(tester, betaId), Color(kEndpointPalette[5]));
      expect(_bannerName(tester), 'Alpha');
    },
  );

  testWidgets(
    'TC-002 and TC-010 two taps swap every project; chip placement -- '
    'AC-002/AC-010',
    (tester) async {
      _setView(tester, const Size(1440, 900));
      final a = await _startServer(projectNames: ['Alpha One', 'Alpha Two']);
      final b = await _startServer(projectNames: ['Beta One', 'Beta Two']);
      final store = InMemoryEndpointListStore();
      final sessions = FakeEndpointSessionStores();
      final seed = [
        _endpoint('ep-a', 'Alpha', a.url, 0),
        _endpoint('ep-b', 'Beta', b.url, 3),
      ];
      await _signedIn(tester, sessions, seed);
      await _pump(tester, store: store, sessions: sessions, endpoints: seed);
      await _waitForProject(tester, 'Alpha One');
      await openProjectInShell(tester, projectName: 'Alpha One');

      final rail = find.byKey(WorkbenchShell.railSlotKey);
      final chip = find.byKey(EndpointChip.chipKey);
      expect(find.descendant(of: rail, matching: chip), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(WorkbenchSidebar.switcherKey),
          matching: chip,
        ),
        findsNothing,
      );
      expect(
        tester.getTopLeft(chip).dy,
        lessThan(tester.getTopLeft(find.byKey(WorkbenchRail.projectsKey)).dy),
      );

      await tester.tap(chip.first); // tap 1
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(endpointRowKey('ep-b'))); // tap 2
      await tester.pumpAndSettle();
      await _waitForProject(tester, 'Beta One');
      expect(find.text('Alpha One'), findsNothing);
      expect(find.text('Alpha Two'), findsNothing);

      await openProjectInShell(tester, projectName: 'Beta One');
      await tester.tap(find.byKey(WorkbenchSidebar.switcherKey));
      await tester.pumpAndSettle();
      expect(find.text('Beta Two'), findsWidgets);
      expect(find.text('Alpha One'), findsNothing);
      expect(find.text('Alpha Two'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await openRailDestination(tester, WorkbenchRail.settingsKey);
      expect(
        tester
            .widget<TextField>(find.byKey(SettingsScreen.serverUrlFieldKey))
            .controller!
            .text,
        b.url,
      );

      // Compact width: the chip lives in the app bar.
      _setView(tester, const Size(360, 800));
      await _pump(tester, store: store, sessions: sessions);
      await pumpUntil(
        tester,
        () => find.byKey(CompactShell.scaffoldKey).evaluate().isNotEmpty,
        description: 'compact shell',
      );
      expect(find.byKey(CompactShell.scaffoldKey), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byKey(EndpointChip.chipKey),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'TC-003 the active endpoint banner is on every screen -- AC-003',
    (tester) async {
      _setView(tester, const Size(1440, 900));
      final a = await _startServer(projectNames: ['Alpha One']);
      final store = InMemoryEndpointListStore();
      final sessions = FakeEndpointSessionStores();
      final seed = [_endpoint('ep-a', 'Alpha', a.url, 0)];
      await _pump(tester, store: store, sessions: sessions, endpoints: seed);

      // Login screen (signed out).
      expect(find.byKey(LoginScreen.loginButtonKey), findsOneWidget);
      expect(_bannerName(tester), 'Alpha');

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pumpAndSettle();
      await _waitForProject(tester, 'Alpha One');
      expect(_bannerName(tester), 'Alpha');
      final banner = tester.widget<Container>(
        find
            .ancestor(
              of: find.byKey(_bannerNameKey),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(banner, isNotNull);

      await openProjectInShell(tester, projectName: 'Alpha One');
      expect(_bannerName(tester), 'Alpha');

      // A pushed route outside the shell.
      final navigator = Navigator.of(
        tester.element(find.byType(WorkbenchShell)),
        rootNavigator: true,
      );
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('pushed-route')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('pushed-route'), findsOneWidget);
      expect(_bannerName(tester), 'Alpha');
      navigator.pop();
      await tester.pumpAndSettle();

      _setView(tester, const Size(360, 800));
      await tester.pumpAndSettle();
      expect(_bannerName(tester), 'Alpha');
    },
  );

  testWidgets(
    'TC-004 sessions are per endpoint and never in the list -- AC-004',
    (tester) async {
      _setView(tester, const Size(1440, 900));
      final a = await _startServer(projectNames: ['Alpha One']);
      final b = await _startServer(projectNames: ['Beta One']);
      final store = InMemoryEndpointListStore();
      final sessions = FakeEndpointSessionStores();
      final seed = [
        _endpoint('ep-a', 'Alpha', a.url, 0),
        _endpoint('ep-b', 'Beta', b.url, 3),
      ];
      await _pump(tester, store: store, sessions: sessions, endpoints: seed);

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pumpAndSettle();
      await _waitForProject(tester, 'Alpha One');
      expect(sessions.storeFor(seed.first.sessionKey).current?.sessionToken, 'fake-token-abc');

      await _selectEndpoint(tester, 'ep-b');
      expect(find.byKey(LoginScreen.loginButtonKey), findsOneWidget);
      expect(sessions.storeFor(seed.first.sessionKey).current?.sessionToken, 'fake-token-abc');
      expect(sessions.storeFor(seed.first.sessionKey).clearCount, 0);

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await tester.pumpAndSettle();
      await _waitForProject(tester, 'Beta One');
      expect(sessions.storeFor(seed.last.sessionKey).current?.sessionToken, 'fake-token-abc');

      await _selectEndpoint(tester, 'ep-a');
      await _waitForProject(tester, 'Alpha One');
      expect(find.byKey(LoginScreen.loginButtonKey), findsNothing);
      expect(sessions.storeFor(seed.last.sessionKey).current, isNotNull);

      final persisted = jsonEncode((await store.load())!.toJson());
      expect(persisted, isNot(contains('fake-token-abc')));
    },
  );

  testWidgets('TC-005 rows show reachability and API version; run actions are '
      'gated -- AC-005', (tester) async {
    _setView(tester, const Size(1440, 900));
    final a = await _startServer(projectNames: ['Alpha One']);
    final b = await _startServer(projectNames: ['Beta One'], apiMajor: 99);
    final dead = await _startServer(projectNames: ['Gone']);
    final deadUrl = dead.url;
    await dead.stop();
    final store = InMemoryEndpointListStore();
    final sessions = FakeEndpointSessionStores();
    final seed = [
      _endpoint('ep-a', 'Alpha', a.url, 0),
      _endpoint('ep-b', 'Beta', b.url, 3),
      _endpoint('ep-c', 'Gamma', deadUrl, 4),
    ];
    await _signedIn(tester, sessions, seed);
    await _pump(tester, store: store, sessions: sessions, endpoints: seed);

    await _openSwitcher(tester);
    await pumpUntil(
      tester,
      () =>
          find
              .byKey(endpointRowIncompatibleKey('ep-b'))
              .evaluate()
              .isNotEmpty &&
          find
              .descendant(
                of: find.byKey(endpointRowKey('ep-c')),
                matching: find.textContaining('Unreachable'),
              )
              .evaluate()
              .isNotEmpty,
      description: 'probe results',
    );
    final rowA = find.byKey(endpointRowKey('ep-a'));
    expect(
      find.descendant(of: rowA, matching: find.textContaining('Reachable')),
      findsWidgets,
    );
    expect(
      find.descendant(
        of: rowA,
        matching: find.textContaining('API 1.2.0-alpha'),
      ),
      findsWidgets,
    );
    expect(
      find.descendant(
        of: rowA,
        matching: find.textContaining('server version not reported'),
      ),
      findsWidgets,
    );

    await tester.tap(find.byKey(endpointRowKey('ep-b')));
    await tester.pumpAndSettle();
    await _waitForProject(tester, 'Beta One');
    await openProjectInShell(tester, projectName: 'Beta One');
    await pumpUntil(
      tester,
      () =>
          find.byKey(ProjectOverviewTab.availableTileKey).evaluate().isNotEmpty,
      description: 'pipeline tile',
    );
    await tester.tap(find.byKey(ProjectOverviewTab.availableTileKey));
    await pumpUntil(
      tester,
      () => find.byKey(PipelineEditorScreen.runButtonKey).evaluate().isNotEmpty,
      description: 'editor Run button',
      timeout: const Duration(seconds: 10),
    );
    expect(
      tester
          .widget<ButtonStyleButton>(
            find.byKey(PipelineEditorScreen.runButtonKey),
          )
          .onPressed,
      isNull,
    );

    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Tooltip &&
            (w.message ?? '').contains('unsupported API version'),
      ),
      findsWidgets,
    );

    // An unreachable server stays selectable. Its project load fails, so
    // settle by pumping frames rather than waiting for idle.
    await _openSwitcher(tester);
    await tester.tap(find.byKey(endpointRowKey('ep-c')));
    await pumpUntil(
      tester,
      () =>
          find.byKey(_bannerNameKey).evaluate().isNotEmpty &&
          _bannerName(tester) == 'Gamma',
      description: 'banner naming the unreachable endpoint',
    );
    expect((await store.load())!.activeId, 'ep-c');
  });

  testWidgets(
    'TC-006 add by URL, QR payload and link; malformed input is rejected -- '
    'AC-006',
    (tester) async {
      _setView(tester, const Size(1440, 900));
      final a = await _startServer(projectNames: ['Alpha One']);
      final urlServer = await _startServer(projectNames: ['U']);
      final qrServer = await _startServer(projectNames: ['Q']);
      final store = InMemoryEndpointListStore();
      final sessions = FakeEndpointSessionStores();
      final seed = [_endpoint('ep-a', 'Alpha', a.url, 0)];
      await _signedIn(tester, sessions, seed);
      final links = StreamController<Uri>.broadcast();
      addTearDown(links.close);
      final qrPayload =
          'artalized://connect?url=${Uri.encodeComponent(qrServer.url)}&name=Lab';
      await _pump(
        tester,
        store: store,
        sessions: sessions,
        endpoints: seed,
        scanner: _FakeScanner(qrPayload),
        links: links.stream,
      );

      // 1. By URL.
      await _openAddDialog(tester);
      await _enter(tester, 'add-endpoint-url', urlServer.url);
      await _tapSave(tester);
      final afterUrl = await _saved(store);
      expect(afterUrl, hasLength(2));
      expect(_bannerName(tester), afterUrl.last.name);

      // 2. By QR scan (the scan button is offered on Android and iOS).
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await _openAddDialog(tester);
        await tester.tap(find.byKey(const ValueKey('add-endpoint-scan')));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextField>(find.byKey(const ValueKey('add-endpoint-url')))
              .controller!
              .text,
          qrServer.url,
        );
        await _tapSave(tester);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
      final afterQr = await _saved(store);
      expect(afterQr, hasLength(3));
      expect(afterQr.last.name, 'Lab');
      expect(_bannerName(tester), 'Lab');

      // 3. By link: opens the dialog prefilled; saving adds it without a
      // switch.
      links.add(
        Uri.parse('artalized://connect?url=https%3A%2F%2Fteam.example'),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('add-endpoint-url')))
            .controller!
            .text,
        'https://team.example',
      );
      await _tapSave(tester);
      expect(await _saved(store), hasLength(4));
      expect(_bannerName(tester), 'Lab');

      // 4. Rejections leave the list unchanged.
      await _openAddDialog(tester);
      await _enter(tester, 'add-endpoint-url', 'ftp://x');
      expect(_saveEnabled(tester), isFalse);
      await _enter(tester, 'add-endpoint-url', 'not a url');
      expect(_saveEnabled(tester), isFalse);
      for (final bad in ['artalized://evil?url=http://x', 'hello world']) {
        await _enter(tester, 'add-endpoint-payload', bad);
        expect(
          find.byKey(const ValueKey('add-endpoint-error')),
          findsOneWidget,
        );
      }
      expect(await _saved(store), hasLength(4));
    },
  );

  testWidgets(
    'TC-007 insecure HTTP needs acknowledgement; no implied identity -- '
    'AC-007',
    (tester) async {
      _setView(tester, const Size(1440, 900));
      final a = await _startServer(projectNames: ['Alpha One']);
      final store = InMemoryEndpointListStore();
      final sessions = FakeEndpointSessionStores();
      final seed = [_endpoint('ep-a', 'Alpha', a.url, 0)];
      await _signedIn(tester, sessions, seed);
      await _pump(tester, store: store, sessions: sessions, endpoints: seed);

      await _openAddDialog(tester);
      await _enter(tester, 'add-endpoint-url', 'http://192.168.1.20:8765');
      expect(_saveEnabled(tester), isFalse);
      expect(find.textContaining('not encrypted'), findsWidgets);
      expect(find.textContaining('grants no access'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('add-endpoint-insecure-ack')));
      await tester.pumpAndSettle();
      expect(_saveEnabled(tester), isTrue);
      await _tapSave(tester);
      final insecureId = (await _saved(store)).last.id;
      await _openSwitcher(tester);
      expect(find.byKey(endpointRowInsecureKey(insecureId)), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await _openAddDialog(tester);
      await _enter(tester, 'add-endpoint-url', a.url);
      expect(
        find.byKey(const ValueKey('add-endpoint-insecure-ack')),
        findsNothing,
      );
      expect(_saveEnabled(tester), isTrue);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // A saved entry with no session lands on login: no implied identity.
      await _selectEndpoint(tester, insecureId);
      expect(find.byKey(LoginScreen.loginButtonKey), findsOneWidget);
      expect(_bannerName(tester).isNotEmpty, isTrue);
      expect(
        find.byKey(const ValueKey('active-endpoint-banner')),
        findsOneWidget,
      );
      expect(find.textContaining('Insecure'), findsWidgets);
    },
  );

  testWidgets(
    'TC-007 settings URL needs the acknowledgement for an insecure remote '
    'URL -- AC-007',
    (tester) async {
      _setView(tester, const Size(1440, 900));
      final a = await _startServer(projectNames: ['Alpha One']);
      final store = InMemoryEndpointListStore();
      final sessions = FakeEndpointSessionStores();
      final seed = [_endpoint('ep-a', 'Alpha', a.url, 0)];
      await _signedIn(tester, sessions, seed);
      await _pump(tester, store: store, sessions: sessions, endpoints: seed);
      await _waitForProject(tester, 'Alpha One');
      await openProjectInShell(tester, projectName: 'Alpha One');
      await openRailDestination(tester, WorkbenchRail.settingsKey);
      await tester.enterText(
        find.byKey(SettingsScreen.serverUrlFieldKey),
        'http://192.168.1.20:8765',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SettingsScreen.saveButtonKey));
      await tester.pumpAndSettle();
      expect(find.byKey(SettingsScreen.insecureAckKey), findsOneWidget);
    },
  );

  testWidgets(
    'TC-008 the previous single URL becomes the active saved endpoint -- '
    'AC-008',
    (tester) async {
      _setView(tester, const Size(1440, 900));
      final a = await _startServer(projectNames: ['Alpha One']);
      final b = await _startServer(projectNames: ['Beta One']);
      FlutterSecureStorage.setMockInitialValues(<String, String>{
        'artalized.session_token': 'legacy-token',
        'artalized.user_id': 'legacy-user',
      });
      final store = InMemoryEndpointListStore();
      await _pump(
        tester,
        store: store,
        sessions: FakeEndpointSessionStores(),
        initialServerUrl: a.url,
        sessionStoreFactory: (id) => EndpointSecureSessionStore(sessionKey: id),
        onSeeded: (seeded) async {
          await migrateLegacySession(const FlutterSecureStorage(), seeded.sessionKey);
        },
      );

      // No user action: signed in on the single migrated endpoint.
      await _waitForProject(tester, 'Alpha One');
      expect(find.byKey(LoginScreen.loginButtonKey), findsNothing);
      final migrated = await _saved(store);
      expect(migrated, hasLength(1));
      expect(migrated.single.url, a.url);
      expect((await store.load())!.activeId, migrated.single.id);
      const storage = FlutterSecureStorage();
      expect(await storage.read(key: 'artalized.session_token'), isNull);

      await openProjectInShell(tester, projectName: 'Alpha One');
      await openRailDestination(tester, WorkbenchRail.settingsKey);
      await tester.enterText(
        find.byKey(SettingsScreen.serverUrlFieldKey),
        b.url,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SettingsScreen.saveButtonKey));
      await tester.pumpAndSettle();

      final edited = await _saved(store);
      expect(edited, hasLength(1));
      expect(edited.single.url, b.url);
      expect(edited.single.id, migrated.single.id);
    },
  );

  testWidgets(
    'TC-012 the managed local entry follows discovery on reconnect -- AC-011',
    (tester) async {
      _setView(tester, const Size(1440, 900));
      final a = await _startServer(projectNames: ['Alpha One']);
      final b = await _startServer(projectNames: ['Beta One']);
      final store = InMemoryEndpointListStore();
      final sessions = FakeEndpointSessionStores();
      final discovery = _Discovery(
        devJson: ResolvedServerEndpoint(url: a.url, source: 'dev.json fixture'),
      );
      await _pumpDiscovered(
        tester,
        store: store,
        sessions: sessions,
        discovery: discovery,
      );

      await _waitForProject(tester, 'Alpha One');
      final managed = (await _saved(store)).single;
      expect(managed.id, kManagedEndpointId);
      expect(managed.url, a.url);
      expect(managed.isManaged, isTrue);
      final name = _bannerName(tester);

      // The server comes back on another port: no user action follows.
      discovery.devJson = ResolvedServerEndpoint(
        url: b.url,
        source: 'dev.json fixture',
      );
      await a.stop();
      final followed = await _waitForSaved(
        tester,
        store,
        kManagedEndpointId,
        (e) => e.url == b.url,
      );
      expect(followed.name, managed.name);
      expect(followed.id, managed.id);
      await tester.pumpAndSettle();
      expect(_bannerName(tester), name);
      expect(find.byKey(LoginScreen.loginButtonKey), findsNothing);
      expect(
        find.byKey(const ValueKey('active-endpoint-banner')),
        findsOneWidget,
      );
      expect((await _saved(store)), hasLength(1));
    },
  );

  testWidgets(
    'TC-012 a first-launch discovery seed is managed, an override seed is not '
    '-- AC-011',
    (tester) async {
      _setView(tester, const Size(1440, 900));
      final a = await _startServer(projectNames: ['Alpha One']);
      final store = InMemoryEndpointListStore();
      final sessions = FakeEndpointSessionStores();
      await _pump(
        tester,
        store: store,
        sessions: sessions,
        initialServerUrl: a.url,
        initialDiscovery: ResolvedServerEndpoint(
          url: a.url,
          source: kExplicitOverrideSource,
        ),
      );
      final ordinary = (await _saved(store)).single;
      expect(ordinary.isManaged, isFalse);
      expect(ordinary.discoverySource, isNull);
    },
  );

  testWidgets(
    'TC-013 a refusing dev.json falls through and the row names its source '
    '-- AC-012',
    (tester) async {
      _setView(tester, const Size(1440, 900));
      final a = await _startServer(projectNames: ['Alpha One']);
      final b = await _startServer(projectNames: ['Beta One']);
      final store = InMemoryEndpointListStore();
      final sessions = FakeEndpointSessionStores();
      final discovery = _Discovery(
        devJson: const ResolvedServerEndpoint(
          url: 'http://127.0.0.1:1',
          source: 'leftover ~/.artalized/dev.json',
        ),
        registered: ResolvedServerEndpoint(
          url: a.url,
          source: 'registered service fixture',
        ),
      );
      await _pumpDiscovered(
        tester,
        store: store,
        sessions: sessions,
        discovery: discovery,
      );
      await _waitForProject(tester, 'Alpha One');
      expect((await _saved(store)).single.url, a.url);
      await _openSwitcher(tester);
      expect(
        _sourceLine(tester, kManagedEndpointId),
        contains('registered service fixture'),
      );

      // Swap which source answers: the address and the label follow.
      discovery.devJson = ResolvedServerEndpoint(
        url: b.url,
        source: 'workspace dev.json fixture',
      );
      await a.stop();
      await _waitForSaved(
        tester,
        store,
        kManagedEndpointId,
        (e) =>
            e.url == b.url && e.discoverySource == 'workspace dev.json fixture',
      );
      await tester.pumpAndSettle();
      expect(
        _sourceLine(tester, kManagedEndpointId),
        contains('workspace dev.json fixture'),
      );
    },
  );

  testWidgets(
    'TC-014 the pinned address is chosen last and labelled -- AC-013',
    (tester) async {
      _setView(tester, const Size(1440, 900));
      final a = await _startServer(projectNames: ['Alpha One']);
      final store = InMemoryEndpointListStore();
      final sessions = FakeEndpointSessionStores();
      final pinned = parsePinnedServerRecord(
        jsonEncode({'port': 1, 'configured_server_url': a.url}),
      );
      final discovery = _Discovery(
        devJson: const ResolvedServerEndpoint(
          url: 'http://127.0.0.1:1',
          source: 'leftover dev.json',
        ),
        registered: const ResolvedServerEndpoint(
          url: 'http://127.0.0.1:2',
          source: 'stale registered service',
        ),
        pinned: pinned,
      );
      await _pumpDiscovered(
        tester,
        store: store,
        sessions: sessions,
        discovery: discovery,
      );
      await _waitForProject(tester, 'Alpha One');
      expect((await _saved(store)).single.url, a.url);
      await _openSwitcher(tester);
      expect(
        _sourceLine(tester, kManagedEndpointId),
        contains('config.toml [server] url'),
      );
    },
  );
}
