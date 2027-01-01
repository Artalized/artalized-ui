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

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';

import 'helpers/fake_packs_api_service.dart';

const _testProject = Project(
  id: 'proj-packs',
  name: 'Packs Project',
  workspacePath: '/tmp/packs-project',
  createdAt: '2026-04-27T00:00:00Z',
  updatedAt: '2026-04-27T00:00:00Z',
  status: 'idle',
);

Widget _harness({required FakePacksApiService api, Project project = _testProject}) {
  return Provider<PacksApiServiceFactory>.value(
    value: () => api,
    child: MaterialApp(
      home: PacksScreen(project: project),
    ),
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'TC-001: installed packs list shows name and version -- AC-001',
    (tester) async {
      final api = FakePacksApiService(
        initialInstalled: const [
          PackSummary(
            name: 'reference',
            version: '2.4.0',
            supportedArtalizedVersion: '>=0.1.0, <1.0.0',
          ),
          PackSummary(name: 'no-version-pack'),
        ],
      );
      await tester.pumpWidget(_harness(api: api));
      await tester.pumpAndSettle();

      expect(find.byKey(PacksScreen.packListKey), findsOneWidget);
      expect(find.byKey(PacksScreen.installedTileKey), findsNWidgets(2));
      expect(find.text('reference'), findsOneWidget);
      // The pack's own revision is what the tile leads with; the platform
      // range it runs on is reported alongside it, never in its place.
      expect(
        find.text('Version: 2.4.0  ·  Artalized >=0.1.0, <1.0.0'),
        findsOneWidget,
      );
      expect(find.text('no-version-pack'), findsOneWidget);
      // A pack whose manifest omits the version still renders a version row
      // (dash) rather than dropping the fact silently.
      expect(find.text('Version: —'), findsOneWidget);
    },
  );

  testWidgets(
    'TC-001c: a vendored pack shows a Modified badge -- REQ-PLATFORM-037 AC-004',
    (tester) async {
      final api = FakePacksApiService(
        initialInstalled: const [
          PackSummary(name: 'branch-ops', version: '1.0.0', vendored: true),
          PackSummary(name: 'reference', version: '2.4.0'),
        ],
      );
      await tester.pumpWidget(_harness(api: api));
      await tester.pumpAndSettle();

      // Exactly one of the two tiles is marked -- the vendored pack, never
      // the pristine one it stands beside.
      expect(find.byKey(PacksScreen.vendoredBadgeKey), findsOneWidget);
      expect(find.text('Modified'), findsOneWidget);
      expect(find.text('branch-ops'), findsOneWidget);
    },
  );

  testWidgets(
    'TC-001b: a project with no packs shows both empty sections, not an error',
    (tester) async {
      final api = FakePacksApiService();
      await tester.pumpWidget(_harness(api: api));
      await tester.pumpAndSettle();

      expect(find.byKey(PacksScreen.installedEmptyKey), findsOneWidget);
      expect(find.byKey(PacksScreen.availableEmptyKey), findsOneWidget);
      expect(find.text('Installed (0)'), findsOneWidget);
      expect(find.text('Available (0)'), findsOneWidget);
      expect(find.byKey(PacksScreen.errorKey), findsNothing);
    },
  );

  testWidgets(
    'TC-002: an Available pack installs from its own row and moves to Installed -- AC-002',
    (tester) async {
      final api = FakePacksApiService(
        initialInstalled: const [
          PackSummary(name: 'reference', pipelinesShipped: 1, pipelinesRegistered: 1),
        ],
        available: const [
          PackSummary(name: 'reference'),
          PackSummary(name: 'git-ops', version: '0.3.0', pipelinesShipped: 1),
        ],
      );
      await tester.pumpWidget(_harness(api: api));
      await tester.pumpAndSettle();

      // The fully registered `reference` is Installed only; `git-ops` is
      // Available only, with an Install action on its own row.
      expect(find.text('Installed (1)'), findsOneWidget);
      expect(find.text('Available (1)'), findsOneWidget);
      final gitOpsRow = find.widgetWithText(ListTile, 'git-ops');
      expect(
        find.descendant(
          of: gitOpsRow,
          matching: find.byKey(PacksScreen.installPackButtonKey),
        ),
        findsOneWidget,
      );
      expect(find.byType(DropdownButton<String>), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);

      await tester.tap(find.byKey(PacksScreen.installPackButtonKey));
      await tester.pumpAndSettle();

      expect(api.installBundledCalls, ['git-ops']);
      expect(find.text('Installed (2)'), findsOneWidget);
      expect(find.text('Available (0)'), findsOneWidget);
      expect(find.byKey(PacksScreen.installedTileKey), findsNWidgets(2));
      expect(find.byKey(PacksScreen.availableTileKey), findsNothing);
    },
  );

  testWidgets(
    'TC-003a: installing a third-party artifact pack persists name/origin/sha256 -- AC-003',
    (tester) async {
      final api = FakePacksApiService();
      await tester.pumpWidget(_harness(api: api));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(PacksScreen.installThirdPartyButtonKey));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(PacksScreen.thirdPartyNameFieldKey),
        'widgets',
      );
      // Artifact is the default-selected kind; fill origin + sha256.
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

      expect(api.installArtifactCalls, [
        {
          'name': 'widgets',
          'origin': 'https://packs.example.com/widgets-1.0.0.tar.gz',
          'sha256': 'a' * 64,
          'publisher': null,
          'signature': null,
        },
      ]);
      expect(find.text('widgets'), findsOneWidget);
    },
  );

  testWidgets(
    'TC-003b: installing a third-party git pack persists name/git/ref -- AC-003',
    (tester) async {
      final api = FakePacksApiService();
      await tester.pumpWidget(_harness(api: api));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(PacksScreen.installThirdPartyButtonKey));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(PacksScreen.thirdPartyNameFieldKey),
        'gitwidgets',
      );
      await tester.tap(find.byKey(PacksScreen.thirdPartyKindGitKey));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(PacksScreen.thirdPartyGitFieldKey),
        'https://git.example.com/widgets.git',
      );
      await tester.enterText(
        find.byKey(PacksScreen.thirdPartyRefFieldKey),
        'a' * 40,
      );
      await tester.tap(find.byKey(PacksScreen.thirdPartyInstallConfirmKey));
      await tester.pumpAndSettle();

      expect(api.installGitCalls, [
        {
          'name': 'gitwidgets',
          'git': 'https://git.example.com/widgets.git',
          'ref': 'a' * 40,
          'publisher': null,
          'signature': null,
        },
      ]);
      expect(find.text('gitwidgets'), findsOneWidget);
    },
  );

  testWidgets(
    'TC-004: a failed install surfaces the servers specific reason, not a generic message -- AC-004',
    (tester) async {
      final api = FakePacksApiService(
        installFailureMessage:
            "Pack 'widgets' from https://packs.example.com/w.tar.gz failed "
            'digest verification: declared sha256 aaaa..., fetched sha256 '
            'bbbb....',
        installFailureField: 'sha256',
      );
      await tester.pumpWidget(_harness(api: api));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(PacksScreen.installThirdPartyButtonKey));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(PacksScreen.thirdPartyNameFieldKey),
        'widgets',
      );
      await tester.enterText(
        find.byKey(PacksScreen.thirdPartyOriginFieldKey),
        'https://packs.example.com/w.tar.gz',
      );
      await tester.enterText(
        find.byKey(PacksScreen.thirdPartySha256FieldKey),
        'a' * 64,
      );
      await tester.tap(find.byKey(PacksScreen.thirdPartyInstallConfirmKey));
      await tester.pumpAndSettle();

      // The dialog stays open and shows the exact server-reported reason --
      // not a generic "install failed" fallback.
      expect(find.byKey(PacksScreen.thirdPartyErrorKey), findsOneWidget);
      expect(
        find.textContaining('failed digest verification'),
        findsOneWidget,
      );
      expect(find.textContaining('declared sha256 aaaa'), findsOneWidget);
      // Nothing was added to the list on failure.
      expect(find.byKey(PacksScreen.installedTileKey), findsNothing);
    },
  );

  testWidgets(
    'TC-005a: removing a third-party pack deletes it from both sections -- AC-005',
    (tester) async {
      final api = FakePacksApiService(
        initialInstalled: const [PackSummary(name: 'widgets')],
      );
      await tester.pumpWidget(_harness(api: api));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(PacksScreen.removePackButtonKey));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('it is deleted from it'),
        findsOneWidget,
        reason: 'a third-party pack leaves the project',
      );
      await tester.tap(find.byKey(PacksScreen.removeConfirmKey));
      await tester.pumpAndSettle();

      expect(api.removeCalls, ['widgets']);
      expect(find.byKey(PacksScreen.installedEmptyKey), findsOneWidget);
      expect(find.byKey(PacksScreen.availableEmptyKey), findsOneWidget);
      expect(find.text('widgets'), findsNothing);
    },
  );

  testWidgets(
    'TC-005b: removing a first-party pack names the pipelines it unregisters and moves it to Available -- AC-005',
    (tester) async {
      final api = FakePacksApiService(
        initialInstalled: const [
          PackSummary(
            name: 'reference',
            pipelinesShipped: 2,
            pipelinesRegistered: 2,
            signature: PackSignature(status: PackSignatureStatus.firstParty),
          ),
        ],
        readiness: const [
          PipelineReadiness(pack: 'reference', pipeline: 'alpha', ready: true),
          PipelineReadiness(pack: 'reference', pipeline: 'beta', ready: true),
        ],
      );
      await tester.pumpWidget(_harness(api: api));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(PacksScreen.removePackButtonKey));
      await tester.pumpAndSettle();

      // The confirmation names what removal unregisters, not "in use".
      final pipelines = tester.widget<Text>(
        find.byKey(PacksScreen.removeConfirmPipelinesKey),
      );
      expect(pipelines.data, contains('unregisters 2 pipelines: alpha, beta'));
      expect(find.textContaining('moves back to Available'), findsOneWidget);

      await tester.tap(find.byKey(PacksScreen.removeConfirmKey));
      await tester.pumpAndSettle();

      expect(api.removeCalls, ['reference']);
      expect(find.text('Installed (0)'), findsOneWidget);
      expect(find.text('Available (1)'), findsOneWidget);
      expect(find.byKey(PacksScreen.installedTileKey), findsNothing);
      expect(find.byKey(PacksScreen.availableTileKey), findsOneWidget);
      // Only Installed rows carry a remove action.
      expect(find.byKey(PacksScreen.removePackButtonKey), findsNothing);
    },
  );

  testWidgets(
    'TC-006: an unregistered pack is under Available, never Installed, and '
    'carries no Unregistered badge -- AC-001',
    (tester) async {
      final api = FakePacksApiService(
        initialInstalled: const [
          PackSummary(
            name: 'noop',
            version: '0.1.0',
            pipelinesShipped: 1,
            pipelinesRegistered: 0,
            state: PackRegistrationState.unregistered,
          ),
          PackSummary(
            name: 'reference',
            version: '2.4.0',
            pipelinesShipped: 2,
            pipelinesRegistered: 2,
          ),
        ],
        // The platform lists both bundled packs; the registered one must not
        // reappear under Available.
        available: const [
          PackSummary(name: 'noop', version: '0.1.0', pipelinesShipped: 1),
          PackSummary(name: 'reference', version: '2.4.0', pipelinesShipped: 2),
        ],
      );
      await tester.pumpWidget(_harness(api: api));
      await tester.pumpAndSettle();

      expect(find.text('Installed (1)'), findsOneWidget);
      expect(find.text('Available (1)'), findsOneWidget);
      expect(find.text('Unregistered'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(PacksScreen.installedTileKey),
          matching: find.text('noop'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(PacksScreen.availableTileKey),
          matching: find.text('noop'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(PacksScreen.installedTileKey),
          matching: find.text('reference'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('2 of 2 pipelines registered'), findsOneWidget);
    },
  );

  testWidgets(
    'TC-007: installing a present-but-unregistered pack from its Available '
    'row registers it in place -- REQ-BUG-008 AC-002',
    (tester) async {
      final api = FakePacksApiService(
        initialInstalled: const [
          PackSummary(
            name: 'noop',
            version: '0.1.0',
            pipelinesShipped: 1,
            pipelinesRegistered: 0,
            state: PackRegistrationState.unregistered,
          ),
          PackSummary(
            name: 'reference',
            version: '2.4.0',
            pipelinesShipped: 2,
            pipelinesRegistered: 2,
          ),
        ],
        available: const [
          PackSummary(name: 'noop', version: '0.1.0', pipelinesShipped: 1),
          PackSummary(name: 'reference', version: '2.4.0', pipelinesShipped: 2),
        ],
      );
      await tester.pumpWidget(_harness(api: api));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(PacksScreen.installPackButtonKey));
      await tester.pumpAndSettle();

      expect(api.installBundledCalls, ['noop']);
      // Registering flips the existing entry in place -- one tile each, not
      // a duplicate.
      expect(find.byKey(PacksScreen.installedTileKey), findsNWidgets(2));
      expect(find.byKey(PacksScreen.availableTileKey), findsNothing);
      expect(find.textContaining('1 of 1 pipelines registered'), findsOneWidget);
    },
  );

  testWidgets(
    'TC-008a: a verified pack shows the publisher-verified badge and no '
    'other publisher badge -- REQ-SECURITY-005 AC-004',
    (tester) async {
      final api = FakePacksApiService(
        initialInstalled: const [
          PackSummary(
            name: 'acme-tools',
            version: '1.0.0',
            signature: PackSignature(
              status: PackSignatureStatus.verified,
              publisherId: 'acme-labs',
              publisherName: 'Acme Labs',
            ),
          ),
        ],
      );
      await tester.pumpWidget(_harness(api: api));
      await tester.pumpAndSettle();

      expect(find.byKey(PacksScreen.publisherVerifiedBadgeKey), findsOneWidget);
      expect(find.byKey(PacksScreen.publisherUnsignedBadgeKey), findsNothing);
      expect(
        find.byKey(PacksScreen.publisherFirstPartyBadgeKey),
        findsNothing,
      );
      expect(find.text('Verified: Acme Labs'), findsOneWidget);
    },
  );

  testWidgets(
    'TC-008b: a pack with no recorded signature shows the unsigned badge, '
    'never the verified one -- REQ-SECURITY-005 AC-004',
    (tester) async {
      final api = FakePacksApiService(
        initialInstalled: const [
          PackSummary(name: 'widgets', version: '1.0.0'),
        ],
      );
      await tester.pumpWidget(_harness(api: api));
      await tester.pumpAndSettle();

      expect(find.byKey(PacksScreen.publisherUnsignedBadgeKey), findsOneWidget);
      expect(find.byKey(PacksScreen.publisherVerifiedBadgeKey), findsNothing);
      expect(find.text('Unsigned'), findsOneWidget);
    },
  );

  testWidgets(
    'TC-008c: a first-party pack shows the first-party badge, not unsigned '
    'or verified -- REQ-SECURITY-005 AC-004',
    (tester) async {
      final api = FakePacksApiService(
        initialInstalled: const [
          PackSummary(
            name: 'reference',
            version: '1.0.0',
            signature: PackSignature(status: PackSignatureStatus.firstParty),
          ),
        ],
      );
      await tester.pumpWidget(_harness(api: api));
      await tester.pumpAndSettle();

      expect(
        find.byKey(PacksScreen.publisherFirstPartyBadgeKey),
        findsOneWidget,
      );
      expect(find.byKey(PacksScreen.publisherUnsignedBadgeKey), findsNothing);
      expect(find.byKey(PacksScreen.publisherVerifiedBadgeKey), findsNothing);
      expect(find.text('First-party'), findsOneWidget);
    },
  );

  testWidgets(
    'TC-008d: exactly one publisher badge per tile -- an unsigned pack next '
    'to a verified one never shows the others verified key '
    '-- REQ-SECURITY-005 AC-004',
    (tester) async {
      final api = FakePacksApiService(
        initialInstalled: const [
          PackSummary(name: 'widgets', version: '1.0.0'),
          PackSummary(
            name: 'acme-tools',
            version: '1.0.0',
            signature: PackSignature(
              status: PackSignatureStatus.verified,
              publisherId: 'acme-labs',
              publisherName: 'Acme Labs',
            ),
          ),
        ],
      );
      await tester.pumpWidget(_harness(api: api));
      await tester.pumpAndSettle();

      expect(find.byKey(PacksScreen.publisherVerifiedBadgeKey), findsOneWidget);
      expect(find.byKey(PacksScreen.publisherUnsignedBadgeKey), findsOneWidget);

      final widgetsTile = find.ancestor(
        of: find.text('widgets'),
        matching: find.byKey(PacksScreen.installedTileKey),
      );
      expect(
        find.descendant(
          of: widgetsTile,
          matching: find.byKey(PacksScreen.publisherVerifiedBadgeKey),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: widgetsTile,
          matching: find.byKey(PacksScreen.publisherUnsignedBadgeKey),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'TC-009a: installing a third-party pack with publisher + signature '
    'sends both -- REQ-SECURITY-005 AC-004',
    (tester) async {
      final api = FakePacksApiService();
      await tester.pumpWidget(_harness(api: api));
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
      await tester.enterText(
        find.byKey(PacksScreen.thirdPartyPublisherFieldKey),
        'acme-labs',
      );
      await tester.enterText(
        find.byKey(PacksScreen.thirdPartySignatureFieldKey),
        'b' * 88,
      );
      await tester.tap(find.byKey(PacksScreen.thirdPartyInstallConfirmKey));
      await tester.pumpAndSettle();

      expect(api.installArtifactCalls, [
        {
          'name': 'widgets',
          'origin': 'https://packs.example.com/widgets-1.0.0.tar.gz',
          'sha256': 'a' * 64,
          'publisher': 'acme-labs',
          'signature': 'b' * 88,
        },
      ]);
    },
  );

  testWidgets(
    'TC-009b: leaving both publisher + signature empty installs unsigned '
    '-- REQ-SECURITY-005 AC-004',
    (tester) async {
      final api = FakePacksApiService();
      await tester.pumpWidget(_harness(api: api));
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

      expect(api.installArtifactCalls, [
        {
          'name': 'widgets',
          'origin': 'https://packs.example.com/widgets-1.0.0.tar.gz',
          'sha256': 'a' * 64,
          'publisher': null,
          'signature': null,
        },
      ]);
    },
  );

  testWidgets(
    'TC-009c: filling only publisher id (or only signature) is refused with '
    'a validation error -- REQ-SECURITY-005 AC-004',
    (tester) async {
      final api = FakePacksApiService();
      await tester.pumpWidget(_harness(api: api));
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
      await tester.enterText(
        find.byKey(PacksScreen.thirdPartyPublisherFieldKey),
        'acme-labs',
      );
      await tester.tap(find.byKey(PacksScreen.thirdPartyInstallConfirmKey));
      await tester.pumpAndSettle();

      // Refused client-side: the form's own validator, not a round trip.
      // Both fields render the same message -- the publisher field is
      // empty-valid-on-its-own but fails because the signature field
      // isn't, and vice versa.
      expect(api.installArtifactCalls, isEmpty);
      expect(
        find.textContaining('must both be filled, or both left empty'),
        findsWidgets,
      );
    },
  );
}
