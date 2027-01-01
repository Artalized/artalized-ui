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

// Allowing a pack to use the Claude login: the grants the server lists, the
// failure a run without a login leaves, the Packs page switch and the dialog a
// failed run offers.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../integration_test/helpers/fake_packs_api_service.dart';

// Captured from a server whose pack `artalized` had no grant.
const _refusedAtStart =
    'artalized-engine run: pipeline failed: Pipeline cannot start — validation '
    "errors:\n  - assistant login missing: AI step 'review' has no Claude login "
    'to use, so no step was started; remedy: Let the pack use the host login '
    'with `artalized pack grant --capability oauth_session --pack artalized`, '
    'with `claude` signed in on the host; or provide one of ANTHROPIC_API_KEY '
    'to the engine instead.';

const _project = Project(
  id: 'proj-1',
  name: 'Test Project',
  workspacePath: '/tmp/test-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

void main() {
  group('ClaudeLoginGrants', () {
    test('a grant without a pack covers every pack and no-pack pipelines', () {
      final grants = ClaudeLoginGrants.fromJson([
        {'pack': null, 'capability': 'oauth_session'},
      ]);

      expect(grants.allows('any'), isTrue);
      expect(grants.allows(null), isTrue);
    });

    test('a named grant covers that pack only, other capabilities none', () {
      final grants = ClaudeLoginGrants.fromJson([
        {'pack': 'mine', 'capability': 'oauth_session'},
        {'pack': 'other', 'capability': 'git_signing'},
      ]);

      expect(grants.allows('mine'), isTrue);
      expect(grants.allows('other'), isFalse);
      expect(grants.allows(null), isFalse);
    });
  });

  group('MissingClaudeLogin', () {
    test('names the pack the server checked', () {
      final missing = MissingClaudeLogin.tryParse(_refusedAtStart)!;

      expect(missing.pack, 'artalized');
      expect(missing.switchedOff, isFalse);
    });

    test('reads the wording of an older server, its setting included', () {
      final missing = MissingClaudeLogin.tryParse(
        'clarify: assistant login missing: Grant the host login by enabling '
        'the engine setting sandbox.grant_oauth_session and granting the pack '
        'the capability with `artalized pack grant --capability oauth_session '
        '--pack acme-ops`, with `claude` signed in on the host',
      )!;

      expect(missing.pack, 'acme-ops');
      expect(missing.switchedOff, isTrue);
    });

    test('has no pack for a pipeline of the project itself', () {
      for (final command in [
        '`artalized pack grant --capability oauth_session`',
        '`artalized pack grant --capability oauth_session --pack <pack>`',
      ]) {
        final missing = MissingClaudeLogin.tryParse(
          'assistant login missing: use $command',
        );
        expect(missing, isNotNull);
        expect(missing!.pack, isNull);
      }
    });

    test('leaves alone a failure no grant can end', () {
      expect(MissingClaudeLogin.tryParse(null), isNull);
      expect(MissingClaudeLogin.tryParse('deploy: exit 1'), isNull);
      expect(
        MissingClaudeLogin.tryParse(
          'assistant login missing: the host Claude login itself is invalid',
        ),
        isNull,
      );
    });
  });

  group('the Packs page switch', () {
    Future<void> pumpPacks(WidgetTester tester, FakePacksApiService api) async {
      final controller = PacksController(
        api,
        projectId: _project.id,
        workspacePath: _project.workspacePath,
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildThemeFromTokens(AppTokens.dark, Brightness.dark),
          home: PacksScreen(project: _project, controller: controller),
        ),
      );
      await tester.pumpAndSettle();
    }

    FakePacksApiService api({
      ClaudeLoginGrants grants = const ClaudeLoginGrants(),
      bool fetchFails = false,
      String? failure,
    }) => FakePacksApiService(
      initialInstalled: const [PackSummary(name: 'mine')],
      claudeLogin: grants,
      claudeLoginFetchFails: fetchFails,
      claudeLoginFailure: failure,
    );

    final switchFinder = find.byKey(PacksScreen.claudeLoginSwitchKey('mine'));
    bool isOn(WidgetTester tester) => tester.widget<Switch>(switchFinder).value;

    testWidgets('allows the pack and takes it back', (tester) async {
      final service = api();
      await pumpPacks(tester, service);
      expect(isOn(tester), isFalse);

      await tester.tap(switchFinder);
      await tester.pumpAndSettle();
      expect(isOn(tester), isTrue);
      expect(service.claudeLogin.packs, {'mine'});

      await tester.tap(switchFinder);
      await tester.pumpAndSettle();
      expect(isOn(tester), isFalse);
      expect(service.claudeLogin.packs, isEmpty);
    });

    testWidgets('shows the reason and stays off when refused', (tester) async {
      await pumpPacks(tester, api(failure: 'Only the owner may do this'));

      await tester.tap(switchFinder);
      await tester.pumpAndSettle();

      expect(isOn(tester), isFalse);
      expect(find.text('Only the owner may do this'), findsOneWidget);
    });

    testWidgets('is fixed on while every pack is allowed', (tester) async {
      await pumpPacks(
        tester,
        api(grants: const ClaudeLoginGrants(everyPack: true)),
      );

      expect(isOn(tester), isTrue);
      expect(tester.widget<Switch>(switchFinder).onChanged, isNull);
    });

    testWidgets('is absent when the server lists no grants', (tester) async {
      await pumpPacks(tester, api(fetchFails: true));

      expect(switchFinder, findsNothing);
      expect(find.text('mine'), findsOneWidget);
    });
  });

  group('the dialog of a failed run', () {
    Future<Future<String?> Function()> pumpDialog(
      WidgetTester tester,
      FakePacksApiService service, {
      String? pack = 'mine',
      required Future<String> Function() continueRun,
    }) async {
      Future<String?>? closed;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildThemeFromTokens(AppTokens.dark, Brightness.dark),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => closed = showDialog<String>(
                context: context,
                builder: (_) => ClaudeLoginDialog(
                  missing: MissingClaudeLogin(pack: pack, switchedOff: false),
                  service: service,
                  continueRun: continueRun,
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return () => closed!;
    }

    testWidgets('allows the pack, then continues the run', (tester) async {
      final service = FakePacksApiService();
      final closed = await pumpDialog(
        tester,
        service,
        continueRun: () async {
          expect(service.claudeLogin.packs, {'mine'});
          return 'run-2';
        },
      );

      await tester.tap(find.byKey(ClaudeLoginDialog.allowAndContinueKey));
      await tester.pumpAndSettle();

      expect(await closed(), 'run-2');
    });

    testWidgets('can allow the pack without continuing', (tester) async {
      final service = FakePacksApiService();
      final closed = await pumpDialog(
        tester,
        service,
        continueRun: () => fail('the run was continued'),
      );

      await tester.tap(find.byKey(ClaudeLoginDialog.allowKey));
      await tester.pumpAndSettle();

      expect(await closed(), isNull);
      expect(service.claudeLogin.packs, {'mine'});
    });

    testWidgets('does not continue when the server refuses', (tester) async {
      await pumpDialog(
        tester,
        FakePacksApiService(claudeLoginFailure: 'Only the owner may do this'),
        continueRun: () => fail('the run was continued'),
      );

      await tester.tap(find.byKey(ClaudeLoginDialog.allowAndContinueKey));
      await tester.pumpAndSettle();

      expect(find.text('Only the owner may do this'), findsOneWidget);
    });

    testWidgets('says that no pack means every pack', (tester) async {
      final service = FakePacksApiService();
      await pumpDialog(
        tester,
        service,
        pack: null,
        continueRun: () async => 'run-2',
      );
      expect(find.textContaining('covers every pack'), findsOneWidget);

      await tester.tap(find.byKey(ClaudeLoginDialog.allowKey));
      await tester.pumpAndSettle();

      expect(service.claudeLogin.everyPack, isTrue);
    });
  });
}
