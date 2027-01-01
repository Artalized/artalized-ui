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
// REQ-UI-123: the Packs screen separates what the project has installed from
// what it can install, installs from a row of the Available section, filters
// both sections with one search field, and removes only from Installed rows.
//
// The first group drives the real `PacksScreen` against the offline demo
// services (`DemoPacksApiService` seeded with 1,000 available packs, and the
// demo pipeline list the screen refreshes). The second group drives the real
// shell and the real `WebSocketPacksApiService` against a MockServer that
// answers with the server's own captured payloads
// (fixtures/packs_sections_wire.json, drift-checked by the server tests), so a
// key the server renames fails here instead of reading as a plain pack.

import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_launcher_api_service.dart';
import 'helpers/fake_pipeline_monitor_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/fake_secure_session_store.dart';
import 'helpers/mock_server.dart';
import 'helpers/shell_navigation.dart';

const _demoProject = Project(
  id: 'demo-project',
  name: 'Demo Project',
  workspacePath: '/tmp/demo-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _availableCount = 1000;

// The demo seeds six packs the project holds registered (`reference`,
// `git-ops`, `github-ops`, `acme-tools`, `branch-ops`, `reference-generated`)
// and `noop`, held but unregistered.
const _seededInstalledCount = 6;

List<PackSummary> _seededAvailablePacks() => [
  for (var number = 1; number <= _availableCount; number++)
    PackSummary(
      name: 'pack-$number',
      version: '1.0.0',
      pipelinesShipped: 1,
      signature: const PackSignature(status: PackSignatureStatus.firstParty),
      description: number == 500
          ? 'Handles the quokka workload.'
          : 'Synthetic pack number $number.',
    ),
];

/// What the screen runs against: the demo packs service seeded with
/// [_availableCount] extra packs, and the pipeline list it must refresh.
class _DemoWorld {
  _DemoWorld(this.packs, this.overview);

  final DemoPacksApiService packs;
  final PipelineOverviewController overview;

  Iterable<Pipeline> pipelinesOf(String pack) => overview.allPipelines.where(
    (pipeline) => pipeline.pack == 'artalized/$pack',
  );
}

Future<_DemoWorld> _pumpDemoScreen(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1280, 900);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final packs = DemoPacksApiService(
    additionalAvailablePacks: _seededAvailablePacks(),
  );
  final overview = PipelineOverviewController(
    projectId: _demoProject.id,
    api: DemoPipelineOverviewApiService(),
  );
  await overview.initialize();
  addTearDown(overview.dispose);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<PacksApiServiceFactory>.value(value: () => packs),
        ChangeNotifierProvider<PipelineOverviewController>.value(
          value: overview,
        ),
      ],
      child: const MaterialApp(home: PacksScreen(project: _demoProject)),
    ),
  );
  await tester.pumpAndSettle();
  return _DemoWorld(packs, overview);
}

Future<void> _search(WidgetTester tester, String query) async {
  // Tapping first re-attaches the text input after a dialog returned focus.
  await tester.tap(find.byKey(PacksScreen.searchFieldKey));
  await tester.pump();
  await tester.enterText(find.byKey(PacksScreen.searchFieldKey), query);
  await tester.pumpAndSettle();
}

Finder _rowOf(String pack, {required Key section}) =>
    find.descendant(of: find.byKey(section), matching: find.text(pack));

Finder _actionOnRow(String pack, Key action) => find.descendant(
  of: find.widgetWithText(ListTile, pack),
  matching: find.byKey(action),
);

void _expectCounts(int installed, int available) {
  expect(find.text('Installed ($installed)'), findsOneWidget);
  expect(find.text('Available ($available)'), findsOneWidget);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'AC-001: Installed and Available are separate sections with their counts, '
    'no pack is in both, and the Unregistered badge is gone',
    (tester) async {
      await _pumpDemoScreen(tester);

      _expectCounts(_seededInstalledCount, _availableCount + 1);
      expect(find.text('Unregistered'), findsNothing);
      // `noop` is held but has no pipeline registered, so it is Available.
      await _search(tester, 'noop');
      _expectCounts(0, 1);
      expect(find.byKey(PacksScreen.availableTileKey), findsOneWidget);
      expect(find.byKey(PacksScreen.installedTileKey), findsNothing);
      // `reference` is registered, and the platform also lists it as a
      // bundled pack: it still appears once, under Installed only.
      await _search(tester, 'reference');
      _expectCounts(2, 0);
      expect(find.byKey(PacksScreen.installedTileKey), findsNWidgets(2));
    },
  );

  testWidgets(
    'AC-002: an Available row installs the pack and its pipelines appear in '
    'the pipeline list without a reload; no dropdown, dialog or sheet exists',
    (tester) async {
      final world = await _pumpDemoScreen(tester);
      await _search(tester, 'reference');
      // Take `reference` out first so there is an Available row to install.
      await tester.tap(
        _actionOnRow('reference', PacksScreen.removePackButtonKey),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(PacksScreen.removeConfirmKey));
      await tester.pumpAndSettle();
      expect(world.pipelinesOf('reference'), isEmpty);
      _expectCounts(1, 1);

      await tester.tap(
        _actionOnRow('reference', PacksScreen.installPackButtonKey),
      );
      await tester.pumpAndSettle();

      _expectCounts(2, 0);
      expect(world.pipelinesOf('reference'), isNotEmpty);
      expect(find.byType(DropdownButton<String>), findsNothing);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  testWidgets(
    'AC-003: a third-party pack installs from a labelled action in Available '
    'and there is no floating add button',
    (tester) async {
      await _pumpDemoScreen(tester);

      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byKey(const Key('packs-add-button')), findsNothing);
      expect(find.text('Install third-party pack'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(PacksScreen.installThirdPartyButtonKey),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(PacksScreen.installThirdPartyButtonKey));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(PacksScreen.thirdPartyNameFieldKey),
        'widgets',
      );
      await tester.enterText(
        find.byKey(PacksScreen.thirdPartyOriginFieldKey),
        'https://packs.example.com/widgets-1.0.0.tar.gz',
      );
      await tester.enterText(
        find.byKey(PacksScreen.thirdPartySha256FieldKey),
        'a' * 64,
      );
      await tester.tap(find.byKey(PacksScreen.thirdPartyInstallConfirmKey));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 2000));
      await tester.pumpAndSettle();

      expect(
        find.text('Installed (${_seededInstalledCount + 1})'),
        findsOneWidget,
      );
      await _search(tester, 'widgets');
      expect(
        _rowOf('widgets', section: PacksScreen.installedTileKey),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'AC-004: search filters both sections by name and description, ranks a '
    'full-name match first among 1,000 packs, and builds only visible rows',
    (tester) async {
      await _pumpDemoScreen(tester);

      // 1,000 available packs, yet only the rows near the viewport exist.
      final builtRows =
          find.byKey(PacksScreen.availableTileKey).evaluate().length +
          find.byKey(PacksScreen.installedTileKey).evaluate().length;
      expect(builtRows, lessThan(60));

      // `pack-1` is a substring of 111 more names (`pack-10`, `pack-100`,
      // `pack-1000`, ...); the exact match leads regardless.
      await _search(tester, 'pack-1');
      final matching = _seededAvailablePacks()
          .where((pack) => pack.name.contains('pack-1'))
          .length;
      _expectCounts(0, matching);
      expect(
        find.descendant(
          of: find.byKey(PacksScreen.availableTileKey).first,
          matching: find.text('pack-1'),
        ),
        findsOneWidget,
      );

      // Case does not matter, and the full name still leads.
      await _search(tester, 'PACK-1000');
      _expectCounts(0, 1);
      expect(
        find.descendant(
          of: find.byKey(PacksScreen.availableTileKey).first,
          matching: find.text('pack-1000'),
        ),
        findsOneWidget,
      );

      // A term only a description carries.
      await _search(tester, 'quokka');
      _expectCounts(0, 1);
      expect(
        _rowOf('pack-500', section: PacksScreen.availableTileKey),
        findsOneWidget,
      );
      await _search(tester, 'hygiene');
      _expectCounts(1, 0);
      expect(
        _rowOf('branch-ops', section: PacksScreen.installedTileKey),
        findsOneWidget,
      );

      await _search(tester, 'no-such-pack-anywhere');
      _expectCounts(0, 0);
      expect(find.byKey(PacksScreen.installedEmptyKey), findsOneWidget);
      expect(find.byKey(PacksScreen.availableEmptyKey), findsOneWidget);

      await _search(tester, '');
      _expectCounts(_seededInstalledCount, _availableCount + 1);
    },
  );

  testWidgets(
    'AC-005: only Installed rows can be removed; a bundled pack goes back to '
    'Available and a third-party pack leaves both sections, pipelines with it',
    (tester) async {
      final world = await _pumpDemoScreen(tester);
      expect(world.pipelinesOf('reference'), isNotEmpty);

      // Every Installed row has the action, no Available row does.
      final installedRows = find
          .byKey(PacksScreen.installedTileKey)
          .evaluate()
          .length;
      expect(
        find.byKey(PacksScreen.removePackButtonKey),
        findsNWidgets(installedRows),
      );
      await _search(tester, 'noop');
      expect(find.byKey(PacksScreen.availableTileKey), findsOneWidget);
      expect(find.byKey(PacksScreen.removePackButtonKey), findsNothing);

      // A bundled pack: the confirmation names what it unregisters.
      await _search(tester, 'reference');
      await tester.tap(
        _actionOnRow('reference', PacksScreen.removePackButtonKey),
      );
      await tester.pumpAndSettle();
      final confirmation = tester
          .widget<Text>(find.byKey(PacksScreen.removeConfirmPipelinesKey))
          .data!;
      expect(confirmation, contains('example-conditional-watchdog'));
      expect(confirmation, contains('example-context'));
      await tester.tap(find.byKey(PacksScreen.removeConfirmKey));
      await tester.pumpAndSettle();
      _expectCounts(1, 1);
      expect(
        _rowOf('reference', section: PacksScreen.availableTileKey),
        findsOneWidget,
      );
      expect(world.pipelinesOf('reference'), isEmpty);

      // A third-party pack: deleted, so it is in neither section.
      await _search(tester, 'branch-ops');
      await tester.tap(
        _actionOnRow('branch-ops', PacksScreen.removePackButtonKey),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('it is deleted from it'), findsOneWidget);
      await tester.tap(find.byKey(PacksScreen.removeConfirmKey));
      await tester.pumpAndSettle();
      _expectCounts(0, 0);
    },
  );

  group('against the server wire shape', () {
    final wire =
        jsonDecode(
              File(
                'integration_test/fixtures/packs_sections_wire.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    Map<String, dynamic> frame(String name) =>
        wire[name] as Map<String, dynamic>;

    const project = Project(
      id: 'project-sections-1',
      name: 'Sections Project',
      workspacePath: '/tmp/sections-project',
      createdAt: '2026-01-01T00:00:00Z',
      updatedAt: '2026-01-01T00:00:00Z',
      status: 'idle',
    );

    // Answers the pack verbs with the server's own captured frames: the
    // listing before any removal, after the platform pack's, and after both.
    void servePacks(MockServer server, List<String> removed) {
      server.respondToWebSocket('/', (session) async {
        try {
          await session.receiveJson(); // resume
          session.sendJson({'type': 'auth_ok'});
          while (true) {
            final message = await session.receiveJson();
            switch (message['type']) {
              case 'list_installed_packs':
                session.sendJson(
                  frame(switch (removed.length) {
                    0 => 'installed_packs_list',
                    1 => 'installed_packs_list_after_platform_removal',
                    _ => 'installed_packs_list_after_removal',
                  }),
                );
              case 'list_available_packs':
                session.sendJson(frame('available_packs_list'));
              case 'packs.readiness':
                session.sendJson({
                  'type': 'pack_readiness',
                  'project_id': project.id,
                  'pipeline_readiness': [],
                });
              case 'remove_pack':
                removed.add(message['pack'] as String);
                session.sendJson({
                  ...frame(
                    message['pack'] == 'alpha-pack'
                        ? 'pack_removed_platform'
                        : 'pack_removed_third_party',
                  ),
                  'project_id': project.id,
                });
            }
          }
        } on StateError {
          // The client closed the short-lived connection.
        }
      });
    }

    testWidgets(
      'the sections, descriptions and removal outcomes read the real frames',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1280, 900);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final server = await MockServer.start();
        addTearDown(server.stop);
        final removed = <String>[];
        servePacks(server, removed);
        server.respondTo(
          '/health',
          (_) => const MockResponse(body: '{"status":"ok"}'),
        );
        SharedPreferences.setMockInitialValues({
          'last-active-project/test-user': project.id,
        });
        await tester.pumpWidget(
          ArtalizedApp(
            authClient: FakeAuthClient(userId: 'test-user'),
            initialServerUrl: server.url,
            connectionPollInterval: const Duration(milliseconds: 200),
            connectionRequestTimeout: const Duration(seconds: 1),
            sessionStore: FakeSecureSessionStore(
              initial: const PersistedSession(
                sessionToken: 'tok',
                userId: 'test-user',
              ),
            ),
            projectApiService: FakeProjectApiService(
              initialProjects: const [project],
            ),
            pipelineApiService: FakePipelineApiService(
              initialPipelines: const [],
            ),
            pipelineLauncherApiService: FakePipelineLauncherApiService(),
            monitorServiceFactory: (_, _) =>
                FakePipelineMonitorApiService(runs: const []),
            pipelineOverviewApiServiceFactory: () =>
                FakePipelineOverviewApiService(initialPipelines: const []),
            runningPipelinesApiServiceFactory: () =>
                FakeRunningPipelinesApiService(pipelinesByProject: const {}),
            incidentsApiServiceFactory: () => FakeIncidentsApiService(),
          ),
        );
        await waitForWorkbench(tester);
        await openRailDestination(tester, WorkbenchRail.packsKey);
        await tester.pumpAndSettle();

        // alpha-pack and gamma-pack are installed, beta-pack is held but
        // unregistered; descriptions come off the wire.
        _expectCounts(2, 1);
        expect(
          _rowOf('alpha-pack', section: PacksScreen.installedTileKey),
          findsOneWidget,
        );
        expect(
          _rowOf('gamma-pack', section: PacksScreen.installedTileKey),
          findsOneWidget,
        );
        expect(
          _rowOf('beta-pack', section: PacksScreen.availableTileKey),
          findsOneWidget,
        );
        expect(find.text('First platform pack.'), findsOneWidget);
        await _search(tester, 'third-party origin');
        _expectCounts(1, 0);
        await _search(tester, '');

        // Removing the platform pack sends it back to Available...
        await tester.tap(
          _actionOnRow('alpha-pack', PacksScreen.removePackButtonKey),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(PacksScreen.removeConfirmKey));
        await tester.pumpAndSettle();
        // ...and removing the third-party pack drops it from both.
        await tester.tap(
          _actionOnRow('gamma-pack', PacksScreen.removePackButtonKey),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(PacksScreen.removeConfirmKey));
        await tester.pumpAndSettle();

        expect(removed, ['alpha-pack', 'gamma-pack']);
        _expectCounts(0, 2);
        expect(
          _rowOf('alpha-pack', section: PacksScreen.availableTileKey),
          findsOneWidget,
        );
        expect(find.text('gamma-pack'), findsNothing);
      },
    );
  });
}
