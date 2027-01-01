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

// REQ-UI-068: contract selection dropdown with clarified instruction-source
// labels, exercised against a REAL running artalized-server rather than an
// in-process fake or mock -- the whole point of this evidence is proving the
// dropdown is populated by the actual `list_contracts` server API (AC-001),
// not a hardcoded or mocked list. Mirrors the live bootstrap established by
// scenario_editor_live_test.dart: helpers/live_server.dart resolves the
// running server and its registered development workspace, and
// WebSocketPipelineEditorApiService drives the real `list_contracts`
// WebSocket verb, authenticated via the shared anonymous no-auth session.
//
// Covers all six acceptance criteria of REQ-UI-068:
//   AC-001: the Contract field's dropdown is populated from the live
//           server's real contract list, not a hardcoded list.
//   AC-002: each entry shows its name and one-line description.
//   AC-003: typing filters entries; selecting one writes `contract:`.
//   AC-004: an unrecognised loaded contract value is preserved verbatim with
//           a visible warning; a recognised one shows no warning.
//   AC-005: the instruction-source mode reads "Workflow" (not "Workflow
//           pack") and the Contract field's caption names the single-
//           workflow/installed-pack relationship.
//   AC-006: the server-side contract-listing response is covered by the
//           server's own pytest suite for `_handle_list_contracts` -- this
//           UI test consumes that same live response rather than restating
//           server-side coverage.
//
// Skips gracefully when no server is reachable, per the established
// integration-test convention (helpers/server_check.dart).

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/live_server.dart';
import 'helpers/server_check.dart';

Widget _panel({
  required EditorNode node,
  required NodePropertyUpdate onUpdate,
  required Future<List<ContractInfo>> Function() onLoadContracts,
}) {
  return MaterialApp(
    home: Scaffold(
      body: NodePropertyPanel(
        node: node,
        onUpdate: onUpdate,
        onLoadContracts: onLoadContracts,
      ),
    ),
  );
}

/// Number of options the dropdown's [ListView.builder] currently carries.
/// Reading `childCount` off the builder delegate avoids relying on how many
/// entries happen to be laid out within the visible/cached scroll extent, so
/// this counts the real population regardless of list length.
int _renderedOptionCount(WidgetTester tester) {
  final listView = tester.widget<ListView>(
    find.byKey(NodePropertyPanel.contractOptionsKey),
  );
  final delegate = listView.childrenDelegate as SliverChildBuilderDelegate;
  return delegate.childCount ?? 0;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'TC-068 AC-001..AC-005: contract dropdown against the live development '
    "workspace's real contract list",
    (tester) async {
      final serverUrl = resolveServerHttpUrl();
      if (!await isServerReachable(url: serverUrl)) {
        markTestSkipped('No Artalized server reachable — skipping REQ-UI-068.');
        return;
      }
      final live = await resolveDevelopmentPipeline(serverHttpUrl: serverUrl);
      if (live == null) {
        markTestSkipped(
          'Development pipeline not registered — skipping REQ-UI-068.',
        );
        return;
      }

      // Real editor service over WebSocket, authenticated against the
      // no-auth server via the shared anonymous session -- same bootstrap as
      // AC-009's scenario_editor_live_test.dart.
      final serverConfig = ServerConfig(initialUrl: serverUrl);
      final authController = AuthController(
        _NoAuthClient(),
        sessionStore: _NoAuthSessionStore(),
      );
      await authController.bootstrap();
      final service = WebSocketPipelineEditorApiService(
        serverConfig: serverConfig,
        authController: authController,
      );

      // Fetch the real list once up front so every assertion below is driven
      // by whatever the live server actually returns (AC-001: "no hardcoded
      // list"), never by contract names this test assumes exist.
      final contracts = await service.readWorkspaceContracts(
        live.workspacePath,
      );
      expect(
        contracts,
        isNotEmpty,
        reason:
            'the live demo workspace must have deployed contracts '
            '(.artalized/contracts/*.json) for this test to exercise a '
            'real dropdown',
      );
      final known = contracts.first;

      Future<List<ContractInfo>> load() =>
          service.readWorkspaceContracts(live.workspacePath);

      // --- AC-001/AC-002: focusing the empty field lists every contract the
      // real server returned, each with name + description. ---
      EditorNode? updated;
      await tester.pumpWidget(
        _panel(
          node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
          onUpdate: (node, {coalesceKey}) => updated = node,
          onLoadContracts: load,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(TextField, 'Contract'));
      await tester.pumpAndSettle();

      expect(
        _renderedOptionCount(tester),
        contracts.length,
        reason:
            'the dropdown must list exactly what the live '
            'list_contracts response returned -- AC-001, no hardcoded '
            'list',
      );
      expect(find.text(known.name), findsOneWidget);
      if (known.description.isNotEmpty) {
        expect(find.text(known.description), findsOneWidget);
      }

      // --- AC-005: reworded instruction-source labels. REQ-UI-139
      // AC-002 names the contract-bound mode "Contract"; the misleading
      // "Workflow pack" label stays gone. ---
      expect(
        find.descendant(
          of: find.byKey(NodePropertyPanel.agentModeSwitchKey),
          matching: find.text('Contract'),
        ),
        findsOneWidget,
        reason: 'the mode switch must read "Contract", not "Workflow pack"',
      );
      expect(find.text('Workflow pack'), findsNothing);

      // --- AC-003: typing filters the options; selecting one writes
      // contract:. ---
      final query = known.name.length >= 3
          ? known.name.substring(0, 3)
          : known.name;
      final expectedMatches = contracts
          .where((c) => c.name.toLowerCase().contains(query.toLowerCase()))
          .toList();

      final fieldFinder = find.widgetWithText(TextField, 'Contract');
      await tester.enterText(fieldFinder, query);
      await tester.pumpAndSettle();

      expect(
        _renderedOptionCount(tester),
        expectedMatches.length,
        reason:
            'typing "$query" must filter to only the '
            'substring-matching contracts',
      );

      await tester.tap(find.text(known.name).first);
      await tester.pumpAndSettle();

      expect(updated, isNotNull);
      expect(updated!.contract, known.name);
      expect(
        tester.widget<TextField>(fieldFinder).controller!.text,
        known.name,
      );

      // --- AC-005 (caption): checked here, once the field holds a value --
      // the caption and the required-field error share the TextField's
      // helper/error slot (Flutter's InputDecorator shows only one at a
      // time), and the field was empty -- and thus in its required-error
      // state -- everywhere earlier in this test. ---
      expect(
        find.textContaining('one workflow'),
        findsWidgets,
        reason:
            'the Contract field caption must name the single-workflow '
            '/ installed-pack relationship',
      );

      // --- AC-004: an unrecognised loaded contract value is preserved
      // verbatim and flagged; a recognised one is not. ---
      final unknownValue =
          'req-ui-068-unknown-${DateTime.now().microsecondsSinceEpoch}';
      expect(contracts.any((c) => c.name == unknownValue), isFalse);

      // A blank interstitial pump forces a full unmount/remount of the panel
      // below rather than a same-Element prop update -- didUpdateWidget only
      // reseeds the field controllers when the node id changes (see
      // node_property_panel.dart), so an in-place pump with the same node id
      // ('wf') would retain the previous pump's typed-in contract text. The
      // real app remounts the panel this way when switching from the YAML
      // view back to canvas and reselecting the node, per demo step 5.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        _panel(
          node: EditorNode(
            id: 'wf',
            type: DagNodeKind.agent,
            contract: unknownValue,
          ),
          onUpdate: (_, {coalesceKey}) {},
          onLoadContracts: load,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<TextField>(find.widgetWithText(TextField, 'Contract'))
            .controller!
            .text,
        unknownValue,
        reason: 'AC-004: the raw value must never be cleared or rejected',
      );
      expect(
        find.byKey(NodePropertyPanel.contractUnknownWarningKey),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        _panel(
          node: EditorNode(
            id: 'wf',
            type: DagNodeKind.agent,
            contract: known.name,
          ),
          onUpdate: (_, {coalesceKey}) {},
          onLoadContracts: load,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(NodePropertyPanel.contractUnknownWarningKey),
        findsNothing,
        reason:
            'a contract present in the live workspace list must show '
            'no warning',
      );
    },
  );
}

/// Minimal no-op auth client; the no-auth server binds the anonymous session
/// on resume, so no real login is performed. Mirrors
/// scenario_editor_live_test.dart's bootstrap.
class _NoAuthClient implements AuthClient {
  @override
  Future<AuthResult> login() async =>
      const AuthResult(token: '', userId: 'anonymous');

  @override
  Future<void> logout() async {}
}

class _NoAuthSessionStore implements SecureSessionStore {
  PersistedSession? _session = const PersistedSession(
    sessionToken: '',
    userId: 'anonymous',
  );

  @override
  Future<PersistedSession?> read() async => _session;

  @override
  Future<void> write(PersistedSession session) async => _session = session;

  @override
  Future<void> clear() async => _session = null;
}
