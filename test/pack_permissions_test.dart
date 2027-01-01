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

// What a pack needs from the owner of the server: asked right after an install
// and when a run is started, and shown on the Packs page.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../integration_test/helpers/fake_packs_api_service.dart';
import '../integration_test/helpers/fake_pipeline_launcher_api_service.dart';

const _project = Project(
  id: 'proj-1',
  name: 'Test Project',
  workspacePath: '/tmp/test-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'pipe-1',
  pipelineConfig: 'theirs:pipelines/review.yaml',
  status: 'idle',
);

const _needed = [
  PackPermission(capability: 'github_session', granted: false),
  PackPermission(capability: 'oauth_session', granted: false),
];

Widget _app(Widget home) => MaterialApp(
  theme: buildThemeFromTokens(AppTokens.dark, Brightness.dark),
  home: home,
);

bool _allGranted(FakePacksApiService api) =>
    api.permissions['theirs']!.every((permission) => permission.granted);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the wire', () {
    test('an install reply names only what is still missing', () {
      final result = PackInstallResult.fromJson({
        'packs_installed': ['theirs', 'fine'],
        'pack_permissions': [
          {
            'pack': 'theirs',
            'usable': false,
            'permissions': [
              {'capability': 'github_session', 'granted': true},
              {'capability': 'oauth_session', 'granted': false},
            ],
          },
          {'pack': 'fine', 'usable': true, 'permissions': <Object>[]},
        ],
      });

      expect(result.missingPermissions.single.pack, 'theirs');
      expect(result.missingPermissions.single.capabilities, ['oauth_session']);
    });

    test('a refused start is told apart from other errors', () {
      final missing = MissingPackPermissions.tryParse({
        'type': 'error',
        'code': 'pack_permissions_missing',
        'pack': 'theirs',
        'capabilities': ['oauth_session'],
        'may_allow': true,
      })!;

      expect(missing.pack, 'theirs');
      expect(missing.mayAllow, isTrue);
      expect(
        MissingPackPermissions.tryParse({'code': 'worktree_locked'}),
        isNull,
      );
    });

    test('an older server says nothing about permissions', () {
      final pack = PackSummary.fromJson({'name': 'any'});

      expect(pack.permissions, isNull);
      expect(pack.usable, isTrue);
    });
  });

  group('the Packs page', () {
    Future<void> pump(WidgetTester tester, FakePacksApiService api) async {
      final controller = PacksController(
        api,
        projectId: _project.id,
        workspacePath: _project.workspacePath,
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(PacksScreen(project: _project, controller: controller)),
      );
      await tester.pumpAndSettle();
    }

    FakePacksApiService available() => FakePacksApiService(
      available: const [PackSummary(name: 'theirs', pipelinesShipped: 1)],
    )..permissions['theirs'] = _needed;

    testWidgets('asks for everything right after the install', (tester) async {
      final api = available();
      await pump(tester, api);

      await tester.tap(find.byKey(PacksScreen.installPackButtonKey));
      await tester.pumpAndSettle();

      final dialog = find.byType(PackPermissionsDialog);
      for (final label in ['Use my Claude login', 'Use my GitHub login']) {
        expect(
          find.descendant(of: dialog, matching: find.text(label)),
          findsOneWidget,
        );
      }

      await tester.tap(find.byKey(PackPermissionsDialog.allowKey));
      await tester.pumpAndSettle();

      expect(_allGranted(api), isTrue);
      expect(find.byKey(PacksScreen.notUsableKey('theirs')), findsNothing);
    });

    testWidgets('keeps a pack unusable until it is allowed later', (
      tester,
    ) async {
      final api = available();
      await pump(tester, api);
      await tester.tap(find.byKey(PacksScreen.installPackButtonKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(PackPermissionsDialog.notNowKey));
      await tester.pumpAndSettle();

      expect(find.byKey(PacksScreen.notUsableKey('theirs')), findsOneWidget);

      await tester.tap(find.byKey(PacksScreen.reviewPermissionsKey('theirs')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(PackPermissionsDialog.allowKey));
      await tester.pumpAndSettle();

      expect(find.byKey(PacksScreen.notUsableKey('theirs')), findsNothing);
    });

    testWidgets('takes one permission back with its switch', (tester) async {
      final api =
          FakePacksApiService(
              initialInstalled: const [PackSummary(name: 'theirs')],
            )
            ..permissions['theirs'] = const [
              PackPermission(capability: 'oauth_session', granted: true),
            ];
      await pump(tester, api);

      await tester.tap(
        find.byKey(PacksScreen.permissionSwitchKey('theirs', 'oauth_session')),
      );
      await tester.pumpAndSettle();

      expect(_allGranted(api), isFalse);
      expect(find.byKey(PacksScreen.notUsableKey('theirs')), findsOneWidget);
    });

    testWidgets('offers another user nothing to change', (tester) async {
      final api = FakePacksApiService(
        initialInstalled: const [PackSummary(name: 'theirs')],
        claudeLoginFetchFails: true,
      )..permissions['theirs'] = _needed;
      await pump(tester, api);

      expect(find.textContaining('the owner of this server'), findsOneWidget);
      expect(
        find.byKey(PacksScreen.reviewPermissionsKey('theirs')),
        findsNothing,
      );
      expect(find.byType(Switch), findsNothing);
    });

    testWidgets('keeps the dialog open with the reason of a refusal', (
      tester,
    ) async {
      final api = FakePacksApiService(
        initialInstalled: const [PackSummary(name: 'theirs')],
        claudeLoginFailure: 'Only the owner may do this',
      )..permissions['theirs'] = _needed;
      await pump(tester, api);

      await tester.tap(find.byKey(PacksScreen.reviewPermissionsKey('theirs')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(PackPermissionsDialog.allowKey));
      await tester.pumpAndSettle();

      expect(find.byKey(PackPermissionsDialog.errorKey), findsOneWidget);
      expect(find.text('Only the owner may do this'), findsOneWidget);
    });
  });

  group('starting a run', () {
    // The submit button spins behind the dialog, so nothing ever settles.
    Future<void> settle(WidgetTester tester) async {
      for (var frame = 0; frame < 5; frame++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<FakePipelineLauncherApiService> launch(
      WidgetTester tester,
      FakePacksApiService packs, {
      bool mayAllow = true,
    }) async {
      final launcher = FakePipelineLauncherApiService(
        scan: const [
          InputDescriptor(
            inputId: 'topic',
            label: 'Topic',
            type: InputType.text,
          ),
        ],
        // Without an id no monitor opens, which this test has none for.
        nextRunId: null,
        missingPermissions: () => _allGranted(packs)
            ? null
            : MissingPackPermissions(
                pack: 'theirs',
                capabilities: const ['github_session', 'oauth_session'],
                mayAllow: mayAllow,
              ),
      );
      await tester.pumpWidget(
        Provider<PacksApiServiceFactory>.value(
          value: () => packs,
          child: _app(
            Scaffold(
              body: PipelineLauncherScreen(
                project: _project,
                pipeline: _pipeline,
                launcherService: launcher,
                embedded: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(PipelineLauncherScreen.submitButtonKey));
      await settle(tester);
      return launcher;
    }

    FakePacksApiService packs() =>
        FakePacksApiService()..permissions['theirs'] = _needed;

    testWidgets('asks first and starts after a yes', (tester) async {
      final api = packs();
      final launcher = await launch(tester, api);
      expect(find.text('Allow all and run'), findsOneWidget);
      expect(launcher.triggerCalls, hasLength(1));

      await tester.tap(find.byKey(PackPermissionsDialog.allowKey));
      await settle(tester);

      expect(_allGranted(api), isTrue);
      expect(launcher.triggerCalls, hasLength(2));
    });

    testWidgets('starts nothing after "Not now"', (tester) async {
      final api = packs();
      final launcher = await launch(tester, api);

      await tester.tap(find.byKey(PackPermissionsDialog.notNowKey));
      await settle(tester);

      expect(_allGranted(api), isFalse);
      expect(launcher.triggerCalls, hasLength(1));
      expect(find.textContaining('cannot be used yet'), findsOneWidget);
    });

    testWidgets('tells another user that the owner has to allow it', (
      tester,
    ) async {
      await launch(tester, packs(), mayAllow: false);

      expect(find.textContaining('the owner of this server'), findsOneWidget);
      expect(find.byKey(PackPermissionsDialog.allowKey), findsNothing);
    });
  });
}
