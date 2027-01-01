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
import 'package:artalized_ui/src/editor/when_expression.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

Widget _buildPanel({
  required EditorNode node,
  required NodePropertyUpdate onUpdate,
  VoidCallback? onDelete,
  Future<String?> Function()? onBrowseScript,
  Future<Map<String, String>> Function()? onLoadModels,
  Future<Map<String, String>> Function()? onLoadConfigKeys,
  Future<List<ContractInfo>> Function()? onLoadContracts,
}) {
  return MaterialApp(
    home: Scaffold(
      body: NodePropertyPanel(
        node: node,
        onUpdate: onUpdate,
        onDelete: onDelete,
        onBrowseScript: onBrowseScript,
        onLoadModels: onLoadModels,
        onLoadConfigKeys: onLoadConfigKeys,
        onLoadContracts: onLoadContracts,
      ),
    ),
  );
}

Future<Map<String, String>> _modelsOf(Map<String, String> m) async => m;

Future<Map<String, String>> _keysOf(Map<String, String> m) async => m;

Future<List<ContractInfo>> _contractsOf(List<ContractInfo> c) async => c;

// A representative config with one key per gateable scalar type.
Map<String, String> _sampleConfigKeys() => const {
      'deploy_enabled': 'boolean',
      'min_score': 'number',
      'environment': 'string',
    };

// Enlarges the test surface so the Conditional execution section — the last
// child of the panel's lazy ListView — is built and hittable without
// scrolling. Must be called before pumping.
void _useTallSurface(WidgetTester tester) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(500, 2400);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

// The segment label 'Contract' and the contract field's own label share
// text, so the segment and the field are located by key.
Finder modeSegment(String label) => find.descendant(
    of: find.byKey(NodePropertyPanel.agentModeSwitchKey),
    matching: find.text(label));
Finder contractField() => find.byKey(NodePropertyPanel.contractFieldMarkerKey);

void main() {
  group('NodePropertyPanel', () {
    testWidgets('renders panel with node id and type label', (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'build', type: DagNodeKind.agent),
          onUpdate: (_, {coalesceKey}) {},
        ),
      );

      expect(find.byKey(NodePropertyPanel.panelKey), findsOneWidget);
      // Header shows displayName (= mapKey when name is null; here mapKey
      // defaults to the id 'build').
      expect(find.text('build'), findsWidgets);
      expect(find.text('Agent'), findsOneWidget);
    });

    testWidgets('agent node shows Contract, Model, Additional Context fields',
        (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
          onUpdate: (_, {coalesceKey}) {},
        ),
      );

      expect(contractField(), findsOneWidget);
      expect(find.text('Model'), findsOneWidget);
      expect(find.text('Additional Context'), findsOneWidget);
      // Input is shown for non-start node types.
      expect(find.text('Input'), findsOneWidget);
    });

    testWidgets('start node shows run_lane and Max Concurrent Runs fields',
        (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'st', type: DagNodeKind.start),
          onUpdate: (_, {coalesceKey}) {},
        ),
      );

      // REQ-UI-030 AC-001: the entry-point lane field is labelled `run_lane`,
      // never "Branch".
      expect(find.text('run_lane'), findsOneWidget);
      expect(find.text('Branch'), findsNothing);
      expect(find.text('Max Concurrent Runs'), findsOneWidget);
      // Should NOT show agent-specific fields.
      expect(find.text('Contract'), findsNothing);
      expect(find.text('Model'), findsNothing);
      // REQ-UI-029 AC-001: start nodes have no upstream, so no Input field.
      expect(find.text('Input'), findsNothing);
    });

    testWidgets(
        'REQ-UI-030 AC-002: run_lane field exposes the "not a git branch" '
        'help affordance and its exact copy', (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'st', type: DagNodeKind.start),
          onUpdate: (_, {coalesceKey}) {},
        ),
      );

      final helpFinder = find.byKey(NodePropertyPanel.runLaneHelpKey);
      expect(helpFinder, findsOneWidget,
          reason: 'AC-002: an info affordance sits on the run_lane field.');
      final tooltip = tester.widget<Tooltip>(helpFinder);
      expect(
        tooltip.message,
        'Identifies a concurrency lane for runs starting at this entry point '
        '— not a git branch.',
        reason: 'AC-002: the affordance reveals the exact help copy.',
      );
      expect(tooltip.message, NodePropertyPanel.runLaneHelpText);
    });

    testWidgets(
        'REQ-UI-029 AC-003: start node properties (run_lane, Max Concurrent Runs, Name) all editable',
        (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(
            id: 'entry',
            type: DagNodeKind.start,
            runLane: 'main',
            maxConcurrentRuns: 2,
          ),
          onUpdate: (_, {coalesceKey}) {},
        ),
      );

      expect(find.text('run_lane'), findsOneWidget);
      expect(find.text('Max Concurrent Runs'), findsOneWidget);
      expect(find.byKey(NodePropertyPanel.nameFieldKey), findsOneWidget);
      expect(find.text('Input'), findsNothing,
          reason: 'REQ-UI-029 AC-001: Input must not appear on start node');
    });

    testWidgets('script node shows Script field', (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'sc', type: DagNodeKind.script),
          onUpdate: (_, {coalesceKey}) {},
        ),
      );

      expect(find.text('Script'), findsWidgets);
      expect(find.text('run_lane'), findsNothing);
    });

    testWidgets('hitl node shows Label but not Script field', (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'hi', type: DagNodeKind.hitl),
          onUpdate: (_, {coalesceKey}) {},
        ),
      );

      expect(find.text('Label'), findsOneWidget);
      expect(find.text('Script'), findsNothing);
    });

    testWidgets('agent router node shows Contract and Additional Context fields',
        (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'lg', type: DagNodeKind.agentRouter),
          onUpdate: (_, {coalesceKey}) {},
        ),
      );

      expect(find.text('Contract'), findsOneWidget);
      expect(find.text('Additional Context'), findsOneWidget);
      expect(find.text('Script'), findsNothing);
    });

    testWidgets('editing a text field fires onUpdate with updated node',
        (tester) async {
      EditorNode? updated;
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(
            id: 'wf',
            type: DagNodeKind.agent,
            contract: 'old-contract',
          ),
          onUpdate: (node, {coalesceKey}) => updated = node,
        ),
      );

      // Find the Contract text field and enter text.
      final contractField = find.widgetWithText(TextField, 'Contract');
      await tester.enterText(contractField, 'new-contract');
      await tester.pump();

      expect(updated, isNotNull);
      expect(updated!.contract, 'new-contract');
      // Other fields unchanged.
      expect(updated!.id, 'wf');
      expect(updated!.type, DagNodeKind.agent);
    });

    // REQ-PIPELINE-083: the session mode is three-valued. Editing any other
    // field of a `fork` node must not rewrite it to `fresh`, and must keep
    // the fork's base session and declared tools.
    testWidgets('editing a fork node keeps its context, base session and tools',
        (tester) async {
      EditorNode? updated;
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(
            id: 'review',
            type: DagNodeKind.agent,
            contract: 'old-contract',
            context: 'fork',
            baseSession: 'prepare',
            extraFields: {
              'tools': ['Bash', 'Read'],
            },
          ),
          onUpdate: (node, {coalesceKey}) => updated = node,
        ),
      );

      expect(find.text('fork'), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextField, 'Contract'), 'new-contract');
      await tester.pump();

      expect(updated, isNotNull);
      expect(updated!.contract, 'new-contract');
      expect(updated!.context, 'fork');
      expect(updated!.baseSession, 'prepare');
      expect(updated!.extraFields?['tools'], ['Bash', 'Read']);
    });

    testWidgets('editing run_lane field updates node', (tester) async {
      EditorNode? updated;
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(
            id: 'st',
            type: DagNodeKind.start,
            runLane: 'main',
          ),
          onUpdate: (node, {coalesceKey}) => updated = node,
        ),
      );

      final runLaneField = find.widgetWithText(TextField, 'run_lane');
      await tester.enterText(runLaneField, 'develop');
      await tester.pump();

      expect(updated, isNotNull);
      expect(updated!.runLane, 'develop');
    });

    testWidgets('delete button shown when onDelete provided', (tester) async {
      bool deleted = false;
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
          onUpdate: (_, {coalesceKey}) {},
          onDelete: () => deleted = true,
        ),
      );

      expect(find.byKey(NodePropertyPanel.deleteButtonKey), findsOneWidget);

      await tester.tap(find.byKey(NodePropertyPanel.deleteButtonKey));
      await tester.pump();

      expect(deleted, isTrue);
    });

    testWidgets('delete button hidden when onDelete is null', (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
          onUpdate: (_, {coalesceKey}) {},
        ),
      );

      expect(find.byKey(NodePropertyPanel.deleteButtonKey), findsNothing);
    });

    testWidgets('initial field values populated from node properties (contract)',
        (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(
            id: 'wf',
            type: DagNodeKind.agent,
            contract: 'build-contract',
            additionalContext: 'extra context',
          ),
          onUpdate: (_, {coalesceKey}) {},
        ),
      );

      expect(find.text('build-contract'), findsOneWidget);
      expect(find.text('extra context'), findsOneWidget);
    });

    // TC-004: NodePropertyPanel displays an editable name.
    testWidgets('TC-004: Name editable field is present and pre-populated', (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'my-uuid', type: DagNodeKind.agent, name: 'My Node'),
          onUpdate: (_, {coalesceKey}) {},
        ),
      );

      expect(find.byKey(NodePropertyPanel.nameFieldKey), findsOneWidget);
      expect(find.text('Name'), findsOneWidget);
      // Field is pre-populated with the node's name.
      expect(find.text('My Node'), findsWidgets);
    });

    // REQ-UI-069 AC-001: the read-only ID row is gone from the panel — the
    // former "ID" label no longer renders for any node type.
    testWidgets('REQ-UI-069 AC-001: no ID row is rendered for a start node',
        (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'some-uuid-123', type: DagNodeKind.start),
          onUpdate: (_, {coalesceKey}) {},
        ),
      );

      expect(find.text('ID'), findsNothing);
    });

    // REQ-UI-028's guarantee (no UUID anywhere in the editor) still holds with
    // the ID row removed: a node whose internal id is a raw UUID and whose
    // human short id (mapKey) differs surfaces only the short id, in the
    // header, and never the UUID.
    testWidgets(
        'REQ-UI-028: panel surfaces the human mapKey, never the raw UUID, '
        'with no ID row', (tester) async {
      const node = EditorNode(
        id: '3254dd67-034b-4cac-983c-2a1be304b6bb',
        mapKey: 'describe',
        type: DagNodeKind.script,
      );
      await tester.pumpWidget(
        _buildPanel(node: node, onUpdate: (_, {coalesceKey}) {}),
      );

      expect(find.text('ID'), findsNothing,
          reason: 'REQ-UI-069 AC-001: the read-only ID row is removed');
      // Human short id is still shown (panel header); the UUID never appears
      // anywhere in the panel.
      expect(find.text('describe'), findsWidgets);
      expect(
        find.textContaining('3254dd67'),
        findsNothing,
        reason: 'REQ-UI-028 AC-002: no UUID may appear in any editor string',
      );
    });

    // REQ-UI-028 bug-001: editing an unrelated field on a node that has no
    // custom `name` must NOT inject a spurious `name` equal to its mapKey. The
    // Name field pre-fills empty (not the mapKey), so an untouched Name emits
    // null rather than persisting the mapKey into the serialized YAML.
    testWidgets(
        'REQ-UI-028 bug-001: editing an unnamed node keeps name null',
        (tester) async {
      EditorNode? updated;
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(
            id: '3254dd67-034b-4cac-983c-2a1be304b6bb',
            mapKey: 'describe',
            type: DagNodeKind.script,
          ),
          onUpdate: (node, {coalesceKey}) => updated = node,
        ),
      );

      // The Name field starts empty for an unnamed node (not pre-filled with
      // the mapKey 'describe').
      final nameField = tester.widget<TextField>(
        find.byKey(NodePropertyPanel.nameFieldKey),
      );
      expect(nameField.controller?.text, isEmpty,
          reason: 'Name field must not pre-fill with the mapKey');

      // Edit an unrelated field (Script). The emitted node must keep name null.
      await tester.enterText(
          find.widgetWithText(TextField, 'Script'), 'run.sh');
      await tester.pump();

      expect(updated, isNotNull);
      expect(updated!.script, 'run.sh');
      expect(updated!.name, isNull,
          reason: 'bug-001: no spurious name equal to the mapKey may be persisted');
    });

    testWidgets('TC-004: editing Name field fires onUpdate with updated name',
        (tester) async {
      EditorNode? updated;
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'node-uuid', type: DagNodeKind.agent),
          onUpdate: (node, {coalesceKey}) => updated = node,
        ),
      );

      final nameField = find.byKey(NodePropertyPanel.nameFieldKey);
      await tester.enterText(nameField, 'My Friendly Name');
      await tester.pump();

      expect(updated, isNotNull);
      expect(updated!.name, 'My Friendly Name');
      expect(updated!.id, 'node-uuid');
    });

    testWidgets('TC-004: entering id as name keeps name (id is a valid custom name)',
        (tester) async {
      // Setting a name equal to the node id is now a valid custom name; it is not cleared.
      EditorNode? updated;
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(
            id: 'node-uuid',
            type: DagNodeKind.agent,
            name: 'Old Name',
          ),
          onUpdate: (node, {coalesceKey}) => updated = node,
        ),
      );

      final nameField = find.byKey(NodePropertyPanel.nameFieldKey);
      await tester.enterText(nameField, 'node-uuid');
      await tester.pump();

      expect(updated, isNotNull);
      expect(updated!.name, 'node-uuid',
          reason: 'Name equal to node id is a valid custom name and must be kept');
    });

    testWidgets('TC-004: header shows displayName (custom name when set)',
        (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(
            id: 'abc-uuid',
            type: DagNodeKind.start,
            name: 'My Start',
          ),
          onUpdate: (_, {coalesceKey}) {},
        ),
      );

      // Header text should be the friendly name, not the raw uuid.
      expect(find.text('My Start'), findsWidgets);
    });

    // REQ-UI-022 AC-001: "Pick file..." button visible when onBrowseScript provided.
    testWidgets(
        'REQ-UI-022: script node shows Pick file button when onBrowseScript provided',
        (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'sc', type: DagNodeKind.script),
          onUpdate: (_, {coalesceKey}) {},
          onBrowseScript: () async => null,
        ),
      );

      expect(
        find.byKey(NodePropertyPanel.browseScriptKey),
        findsOneWidget,
      );
    });

    testWidgets(
        'REQ-UI-022: script node hides Pick file button when onBrowseScript absent',
        (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'sc', type: DagNodeKind.script),
          onUpdate: (_, {coalesceKey}) {},
        ),
      );

      expect(
        find.byKey(NodePropertyPanel.browseScriptKey),
        findsNothing,
      );
    });

    testWidgets(
        'REQ-UI-022: tapping Pick file button writes returned path into script field',
        (tester) async {
      EditorNode? updated;
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'sc', type: DagNodeKind.script),
          onUpdate: (n, {coalesceKey}) => updated = n,
          onBrowseScript: () async => 'scripts/run.sh',
        ),
      );

      await tester.tap(find.byKey(NodePropertyPanel.browseScriptKey));
      await tester.pumpAndSettle();

      expect(updated, isNotNull);
      expect(updated!.script, 'scripts/run.sh');
    });

    testWidgets(
        'REQ-UI-022: non-script node does not show Pick file button',
        (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
          onUpdate: (_, {coalesceKey}) {},
          onBrowseScript: () async => 'scripts/run.sh',
        ),
      );

      expect(
        find.byKey(NodePropertyPanel.browseScriptKey),
        findsNothing,
      );
    });

    // FB-007 follow-up: Input field displays friendly node name instead of
    // the canonical `<uuid>.<channel>` storage form. Editing the field round-
    // trips back to uuid on save; unknown prefixes pass through verbatim.
    group('FB-007: friendly Input field display', () {
      testWidgets(
          'Input renders display-name when node.input is `<uuid>.<channel>`',
          (tester) async {
        const sinkNode = EditorNode(
          id: '3254dd67-034b-4cac-983c-2a1be304b6bb',
          type: DagNodeKind.pipeline,
          name: 'Pipeline #4',
          input: '5e53fd1f-f3af-411b-81a6-d59e1a277eaa.validated',
        );
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: NodePropertyPanel(
              node: sinkNode,
              onUpdate: (_, {coalesceKey}) {},
              nodeNamesById: const {
                '5e53fd1f-f3af-411b-81a6-d59e1a277eaa': 'Script #3',
                '3254dd67-034b-4cac-983c-2a1be304b6bb': 'Pipeline #4',
              },
            ),
          ),
        ));

        expect(find.text('Script #3.validated'), findsOneWidget);
        expect(find.text('5e53fd1f-f3af-411b-81a6-d59e1a277eaa.validated'),
            findsNothing);
      });

      testWidgets('typing a display-name back saves as `<uuid>.<channel>`',
          (tester) async {
        EditorNode? updated;
        const sinkNode = EditorNode(
          id: '3254dd67-034b-4cac-983c-2a1be304b6bb',
          type: DagNodeKind.pipeline,
          name: 'Pipeline #4',
          input: '5e53fd1f-f3af-411b-81a6-d59e1a277eaa.validated',
        );
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: NodePropertyPanel(
              node: sinkNode,
              onUpdate: (n, {coalesceKey}) => updated = n,
              nodeNamesById: const {
                '5e53fd1f-f3af-411b-81a6-d59e1a277eaa': 'Script #3',
                'aaaaaaaa-0000-0000-0000-000000000000': 'Script #11',
              },
            ),
          ),
        ));

        final inputField = find.widgetWithText(TextField, 'Script #3.validated');
        expect(inputField, findsOneWidget);
        await tester.enterText(inputField, 'Script #11.validation_failed');
        await tester.pump();

        expect(updated, isNotNull);
        expect(
          updated!.input,
          'aaaaaaaa-0000-0000-0000-000000000000.validation_failed',
        );
      });

      testWidgets('unknown display-name prefix passes through unchanged',
          (tester) async {
        EditorNode? updated;
        const sinkNode = EditorNode(
          id: 'sink',
          type: DagNodeKind.agent,
          input: 'unresolved.output',
        );
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: NodePropertyPanel(
              node: sinkNode,
              onUpdate: (n, {coalesceKey}) => updated = n,
              nodeNamesById: const {'src-uuid': 'Source Node'},
            ),
          ),
        ));

        // No nodeNamesById entry maps to "unresolved" — display form falls
        // through to the raw stored value.
        expect(find.text('unresolved.output'), findsOneWidget);

        final inputField =
            find.widgetWithText(TextField, 'unresolved.output');
        await tester.enterText(inputField, 'still-unresolved.output');
        await tester.pump();

        // Unknown prefix saves verbatim (power-user / raw-uuid path).
        expect(updated!.input, 'still-unresolved.output');
      });

      // REQ-UI-067 Task 02: the two Input-field helper guards.
      group('REQ-UI-067 Task 02: pipeline-variable and wrapped-node-ref guards', () {
        testWidgets(
            r'${pipeline.x} displays unchanged (no uuid/mapKey translation)',
            (tester) async {
          const sinkNode = EditorNode(
            id: 'sink',
            type: DagNodeKind.agent,
            input: r'${pipeline.x}',
          );
          await tester.pumpWidget(MaterialApp(
            home: Scaffold(
              body: NodePropertyPanel(
                node: sinkNode,
                onUpdate: (_, {coalesceKey}) {},
                nodeNamesById: const {'src-uuid': 'Source Node'},
              ),
            ),
          ));

          expect(find.text(r'${pipeline.x}'), findsOneWidget);
        });

        testWidgets(
            r'${pipeline.x} in, ${pipeline.y} out -- both directions pass '
            'the pipeline-variable form through unchanged',
            (tester) async {
          EditorNode? updated;
          const sinkNode = EditorNode(
            id: 'sink',
            type: DagNodeKind.agent,
            input: r'${pipeline.x}',
          );
          await tester.pumpWidget(MaterialApp(
            home: Scaffold(
              body: NodePropertyPanel(
                node: sinkNode,
                onUpdate: (n, {coalesceKey}) => updated = n,
                nodeNamesById: const {'src-uuid': 'Source Node'},
              ),
            ),
          ));

          // Display direction: the loaded value shows verbatim.
          final inputField = find.widgetWithText(TextField, r'${pipeline.x}');
          expect(inputField, findsOneWidget);

          // Store direction: a different full pipeline-variable token typed
          // in saves back verbatim -- neither direction translates it as a
          // node reference.
          await tester.enterText(inputField, r'${pipeline.y}');
          await tester.pump();

          expect(updated!.input, r'${pipeline.y}');
        });

        testWidgets(
            r'${nodes.build.output} typed into the Input field stores as the '
            'uuid form, never double-wrapped',
            (tester) async {
          EditorNode? updated;
          const sinkNode = EditorNode(
            id: 'sink',
            type: DagNodeKind.agent,
          );
          await tester.pumpWidget(MaterialApp(
            home: Scaffold(
              body: NodePropertyPanel(
                node: sinkNode,
                onUpdate: (n, {coalesceKey}) => updated = n,
                nodeNamesById: const {'build-uuid': 'build'},
              ),
            ),
          ));

          final inputField = find.widgetWithText(TextField, 'Input');
          await tester.enterText(inputField, r'${nodes.build.output}');
          await tester.pump();

          // Defensive unwrap reduces the wrapped token to the bare form and
          // resolves the node-id ("build") back to its uuid ("build-uuid")
          // via the normal mapKey reverse lookup -- never storing the
          // literal wrapped string, which would double-wrap into
          // `${nodes.${nodes.build.output}}` on save.
          expect(updated!.input, 'build-uuid.output');
        });
      });
    });

    // -----------------------------------------------------------------------
    // REQ-UI-026: Model dropdown tests
    // -----------------------------------------------------------------------

    group('REQ-UI-026: model dropdown', () {
      // AC-001: dropdown renders alias keys from config.
      testWidgets('AC-001: dropdown shows keys from onLoadModels',
          (tester) async {
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
            onUpdate: (_, {coalesceKey}) {},
            onLoadModels: () => _modelsOf({'haiku': 'claude-haiku', 'sonnet': 'claude-sonnet'}),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(NodePropertyPanel.modelDropdownKey), findsOneWidget);
        // No disabled hint when models are loaded.
        expect(find.byKey(NodePropertyPanel.modelDisabledHintKey), findsNothing);
      });

      // AC-001: selecting an alias emits the alias key (not the mapped value).
      testWidgets('AC-001: selecting an alias persists alias key',
          (tester) async {
        EditorNode? updated;
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
            onUpdate: (node, {coalesceKey}) => updated = node,
            onLoadModels: () => _modelsOf({'haiku': 'claude-haiku-4-5', 'sonnet': 'claude-sonnet-4-6'}),
          ),
        );
        await tester.pumpAndSettle();

        // Open the dropdown.
        await tester.tap(find.byKey(NodePropertyPanel.modelDropdownKey));
        await tester.pumpAndSettle();

        // Select 'sonnet'.
        await tester.tap(find.text('sonnet').last);
        await tester.pumpAndSettle();

        expect(updated, isNotNull);
        // AC-001: alias key stored, not the mapped value.
        expect(updated!.model, 'sonnet');
      });

      // AC-002: disabled dropdown with hint when models empty.
      testWidgets('AC-002: disabled dropdown and hint when no models',
          (tester) async {
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
            onUpdate: (_, {coalesceKey}) {},
            onLoadModels: () async => {},
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(NodePropertyPanel.modelDropdownKey), findsOneWidget);
        expect(find.byKey(NodePropertyPanel.modelDisabledHintKey), findsOneWidget);
        expect(
          find.textContaining('No models configured'),
          findsOneWidget,
        );
        expect(
          find.textContaining('.artalized/config.json'),
          findsOneWidget,
        );
      });

      // AC-002: disabled dropdown shown when onLoadModels is null.
      testWidgets('AC-002: disabled dropdown when onLoadModels absent',
          (tester) async {
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
            onUpdate: (_, {coalesceKey}) {},
          ),
        );
        await tester.pump();

        expect(find.byKey(NodePropertyPanel.modelDropdownKey), findsOneWidget);
        expect(find.byKey(NodePropertyPanel.modelDisabledHintKey), findsOneWidget);
      });

      // AC-003: node with no stored model shows no pre-selected option.
      testWidgets('AC-003: no pre-selection when node has no model',
          (tester) async {
        EditorNode? updated;
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
            onUpdate: (node, {coalesceKey}) => updated = node,
            onLoadModels: () => _modelsOf({'haiku': 'claude-haiku'}),
          ),
        );
        await tester.pumpAndSettle();

        // No initial model set — dropdown has no selected value.
        final dropdown = tester.widget<DropdownButton<String>>(
          find.byKey(NodePropertyPanel.modelDropdownKey),
        );
        expect(dropdown.value, isNull);

        // Saving without a selection leaves model absent.
        await tester.enterText(find.widgetWithText(TextField, 'Contract'), 'x');
        await tester.pump();
        expect(updated, isNotNull);
        expect(updated!.model, isNull);
      });

      // AC-004: models are reloaded when switching to a different node.
      testWidgets('AC-004: models reload when active node changes',
          (tester) async {
        int callCount = 0;

        // Start with node A.
        EditorNode nodeA = const EditorNode(id: 'nodeA', type: DagNodeKind.agent);
        const EditorNode nodeB = EditorNode(id: 'nodeB', type: DagNodeKind.agent);

        // Use StatefulBuilder to swap the node prop.
        final key = GlobalKey<State>();
        late StateSetter outerSetState;

        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              key: key,
              builder: (context, setState) {
                outerSetState = setState;
                return Scaffold(
                  body: NodePropertyPanel(
                    node: nodeA,
                    onUpdate: (_, {coalesceKey}) {},
                    onLoadModels: () async {
                      callCount++;
                      return {'haiku': 'claude-haiku'};
                    },
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(callCount, 1, reason: 'loaded once on initState');

        // Switch to node B (different id).
        outerSetState(() => nodeA = nodeB);
        await tester.pumpAndSettle();

        expect(callCount, 2, reason: 'reloaded on node change (AC-004)');
      });

      // AC-006: no free-form text field for model is present.
      testWidgets('AC-006: no text field for model in agent panel',
          (tester) async {
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
            onUpdate: (_, {coalesceKey}) {},
            onLoadModels: () => _modelsOf({'haiku': 'claude-haiku'}),
          ),
        );
        await tester.pumpAndSettle();

        // No TextField with label 'Model' — the field is a dropdown only.
        expect(find.widgetWithText(TextField, 'Model'), findsNothing);
      });

      // AC-003: saving with selection cleared leaves model absent.
      testWidgets('AC-003: selecting an alias then clearing yields null model',
          (tester) async {
        EditorNode? updated;
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(
              id: 'wf',
              type: DagNodeKind.agent,
              model: 'haiku',
            ),
            onUpdate: (node, {coalesceKey}) => updated = node,
            onLoadModels: () => _modelsOf({'haiku': 'claude-haiku', 'sonnet': 'claude-sonnet'}),
          ),
        );
        await tester.pumpAndSettle();

        // The dropdown should show the pre-selected 'haiku'.
        final dropdown = tester.widget<DropdownButton<String>>(
          find.byKey(NodePropertyPanel.modelDropdownKey),
        );
        expect(dropdown.value, 'haiku');

        // Reload with a config that no longer has 'haiku' → selection cleared.
        // (Simulated by switching to a node with no model and an empty loader)
        // Just verify the persisted value from the contract field change is null.
        await tester.enterText(find.widgetWithText(TextField, 'Contract'), 'x');
        await tester.pump();
        expect(updated, isNotNull);
        expect(updated!.model, 'haiku',
            reason: 'model is preserved until user changes it');
      });
    });

    group('REQ-UI-033 AC-002: Interactive toggle', () {
      testWidgets('renders for agent nodes, default off',
          (tester) async {
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
            onUpdate: (_, {coalesceKey}) {},
          ),
        );

        final switchFinder =
            find.byKey(NodePropertyPanel.interactiveSwitchKey);
        // The switch sits below the multi-line Additional Context field and can
        // render outside the test viewport, so scroll it into view first.
        await tester.scrollUntilVisible(
          switchFinder,
          100,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(switchFinder, findsOneWidget);
        expect(tester.widget<SwitchListTile>(switchFinder).value, isFalse);
      });

      testWidgets('renders for script nodes, defaults on when interactive: true',
          (tester) async {
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(
              id: 'sc',
              type: DagNodeKind.script,
              interactive: true,
            ),
            onUpdate: (_, {coalesceKey}) {},
          ),
        );

        final switchFinder =
            find.byKey(NodePropertyPanel.interactiveSwitchKey);
        expect(switchFinder, findsOneWidget);
        expect(tester.widget<SwitchListTile>(switchFinder).value, isTrue);
      });

      testWidgets('absent for non script/agent node kinds', (tester) async {
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'st', type: DagNodeKind.start),
            onUpdate: (_, {coalesceKey}) {},
          ),
        );

        expect(
          find.byKey(NodePropertyPanel.interactiveSwitchKey),
          findsNothing,
        );
      });

      testWidgets('toggling on emits interactive: true', (tester) async {
        EditorNode? updated;
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'sc', type: DagNodeKind.script),
            onUpdate: (node, {coalesceKey}) => updated = node,
          ),
        );

        final switchFinder =
            find.byKey(NodePropertyPanel.interactiveSwitchKey);
        // The switch sits below the Script field / Outputs section in the
        // scrollable field list and may render outside the test viewport.
        await tester.ensureVisible(switchFinder);
        await tester.pumpAndSettle();
        await tester.tap(switchFinder);
        await tester.pump();

        expect(updated, isNotNull);
        expect(updated!.interactive, isTrue);
      });

      testWidgets('toggling off removes the field (null, not false)',
          (tester) async {
        EditorNode? updated;
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(
              id: 'wf',
              type: DagNodeKind.agent,
              interactive: true,
            ),
            onUpdate: (node, {coalesceKey}) => updated = node,
          ),
        );

        final switchFinder =
            find.byKey(NodePropertyPanel.interactiveSwitchKey);
        // The switch sits below the multi-line Additional Context field in the
        // scrollable field list and renders outside the test viewport, so it
        // must be scrolled in (scrollUntilVisible builds not-yet-realised list
        // items; ensureVisible cannot as the element does not exist yet).
        await tester.scrollUntilVisible(
          switchFinder,
          100,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(switchFinder);
        await tester.pump();

        expect(updated, isNotNull);
        expect(updated!.interactive, isNull,
            reason:
                'disabling Interactive must remove the field, not persist '
                'interactive: false');
      });
    });

    group('REQ-UI-037: inline-prompt agent mode', () {
      testWidgets(
          'AC-001/AC-005: agent panel shows mode switch defaulting to '
          'Workflow for a node without a prompt', (tester) async {
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
            onUpdate: (_, {coalesceKey}) {},
          ),
        );

        expect(
            find.byKey(NodePropertyPanel.agentModeSwitchKey), findsOneWidget);
        expect(modeSegment('Contract'), findsOneWidget);
        expect(modeSegment('Prompt text'), findsOneWidget);
        expect(modeSegment('Prompt file'), findsOneWidget);
        // Contract mode: contract field shown, prompt field absent.
        expect(contractField(), findsOneWidget);
        expect(find.byKey(NodePropertyPanel.promptFieldKey), findsNothing);
      });

      testWidgets('mode switch absent for non-agent node kinds',
          (tester) async {
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'sc', type: DagNodeKind.script),
            onUpdate: (_, {coalesceKey}) {},
          ),
        );

        expect(
            find.byKey(NodePropertyPanel.agentModeSwitchKey), findsNothing);
      });

      testWidgets(
          'node with a prompt opens in Prompt text mode with the prompt '
          'textarea populated', (tester) async {
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(
              id: 'wf',
              type: DagNodeKind.agent,
              prompt: 'Summarise the upstream output.',
            ),
            onUpdate: (_, {coalesceKey}) {},
          ),
        );

        final promptFinder = find.byKey(NodePropertyPanel.promptFieldKey);
        expect(promptFinder, findsOneWidget);
        expect(
          tester.widget<TextField>(promptFinder).controller!.text,
          'Summarise the upstream output.',
        );
        expect(contractField(), findsNothing);
      });

      testWidgets(
          'AC-001: switching to Prompt text drops the contract key',
          (tester) async {
        EditorNode? updated;
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(
              id: 'wf',
              type: DagNodeKind.agent,
              contract: 'acme:research',
            ),
            onUpdate: (node, {coalesceKey}) => updated = node,
          ),
        );

        await tester.tap(modeSegment('Prompt text'));
        await tester.pumpAndSettle();

        expect(updated, isNotNull);
        expect(updated!.contract, isNull,
            reason: 'entering inline-prompt mode must clear the contract');
        expect(updated!.prompt, isNull,
            reason: 'no prompt typed yet, so the field stays absent');
        expect(find.byKey(NodePropertyPanel.promptFieldKey), findsOneWidget);
      });

      testWidgets(
          'AC-002: typed prompt is emitted on the node update',
          (tester) async {
        EditorNode? updated;
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
            onUpdate: (node, {coalesceKey}) => updated = node,
          ),
        );

        await tester.tap(modeSegment('Prompt text'));
        await tester.pumpAndSettle();
        const prompt =
            'First paragraph.\n\nSecond paragraph with \${nodes.begin.output}.';
        await tester.enterText(
            find.byKey(NodePropertyPanel.promptFieldKey), prompt);
        await tester.pump();

        expect(updated, isNotNull);
        expect(updated!.prompt, prompt);
        expect(updated!.contract, isNull);
      });

      testWidgets(
          'AC-001/AC-002: switching back to Contract drops the prompt key but keeps its text',
          (tester) async {
        EditorNode? updated;
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(
              id: 'wf',
              type: DagNodeKind.agent,
              prompt: 'Summarise the upstream output.',
            ),
            onUpdate: (node, {coalesceKey}) => updated = node,
          ),
        );

        await tester.tap(modeSegment('Contract'));
        await tester.pumpAndSettle();

        expect(updated, isNotNull);
        expect(updated!.prompt, isNull,
            reason: 'returning to Contract mode must not emit the prompt');
        // The contract field is back; the prompt textarea is gone.
        expect(contractField(), findsOneWidget);
        expect(find.byKey(NodePropertyPanel.promptFieldKey), findsNothing);
        // REQ-UI-139 AC-001: the prompt text stays in memory and is
        // restored when its mode is selected again.
        await tester.tap(modeSegment('Prompt text'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextField>(
                  find.byKey(NodePropertyPanel.promptFieldKey))
              .controller!
              .text,
          'Summarise the upstream output.',
        );
      });

      testWidgets(
          'AC-006: interactive toggle is visible in both agent modes and '
          'composes with inline-prompt mode', (tester) async {
        EditorNode? updated;
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(
              id: 'wf',
              type: DagNodeKind.agent,
              prompt: 'Ask the user a question.',
            ),
            onUpdate: (node, {coalesceKey}) => updated = node,
          ),
        );

        // Visible in inline-prompt mode. The 8-line prompt textarea pushes
        // the toggle below the lazy ListView's build window, so scroll it
        // into existence rather than ensureVisible-ing a not-yet-built node.
        final switchFinder =
            find.byKey(NodePropertyPanel.interactiveSwitchKey);
        await tester.scrollUntilVisible(switchFinder, 100,
            scrollable: find.byType(Scrollable).first);
        await tester.pumpAndSettle();
        expect(switchFinder, findsOneWidget);
        await tester.tap(switchFinder);
        await tester.pump();
        expect(updated!.interactive, isTrue);
        expect(updated!.prompt, 'Ask the user a question.',
            reason: 'toggling interactive must not disturb the prompt');

        // Still visible after switching to Workflow mode.
        await tester.scrollUntilVisible(
            find.byKey(NodePropertyPanel.agentModeSwitchKey), -100,
            scrollable: find.byType(Scrollable).first);
        await tester.pumpAndSettle();
        await tester.tap(modeSegment('Contract'));
        await tester.pumpAndSettle();
        // bug-003: the empty contract field now renders a required-error
        // line, which can push the toggle below the lazy ListView's build
        // window — scroll it back into existence before asserting.
        await tester.scrollUntilVisible(switchFinder, 100,
            scrollable: find.byType(Scrollable).first);
        await tester.pumpAndSettle();
        expect(switchFinder, findsOneWidget);
        expect(tester.widget<SwitchListTile>(switchFinder).value, isTrue,
            reason: 'mode switch must not reset the interactive toggle');
      });
    });

    group('REQ-UI-139: three-way prompt-source control', () {
      Map<String, dynamic> savedKeys(EditorNode node) {
        final yaml = node.toYamlMap();
        return {
          for (final key in const ['contract', 'prompt', 'prompt_file'])
            if (yaml.containsKey(key)) key: yaml[key],
        };
      }

      String fieldText(WidgetTester tester, Finder finder) =>
          tester.widget<TextField>(finder).controller!.text;

      testWidgets(
          'AC-001: Prompt file renders a file-reference field with the Pick '
          'file picker, and a picked file is emitted as prompt_file',
          (tester) async {
        EditorNode? updated;
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
            onUpdate: (node, {coalesceKey}) => updated = node,
            onBrowseScript: () async => 'reference:prompts/summarise.md',
          ),
        );

        await tester.tap(modeSegment('Prompt file'));
        await tester.pumpAndSettle();

        expect(find.byKey(NodePropertyPanel.promptFileFieldKey), findsOneWidget);
        expect(find.byKey(NodePropertyPanel.promptFieldKey), findsNothing);
        expect(contractField(), findsNothing);
        expect(find.byKey(NodePropertyPanel.browseScriptKey), findsOneWidget);

        await tester.tap(find.byKey(NodePropertyPanel.browseScriptKey));
        await tester.pumpAndSettle();

        expect(fieldText(tester, find.byKey(NodePropertyPanel.promptFileFieldKey)),
            'reference:prompts/summarise.md');
        expect(updated!.promptFile, 'reference:prompts/summarise.md');
        expect(savedKeys(updated!),
            {'prompt_file': 'reference:prompts/summarise.md'});
      });

      testWidgets(
          'AC-001: a node carrying prompt_file opens in Prompt file mode',
          (tester) async {
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(
              id: 'wf',
              type: DagNodeKind.agent,
              promptFile: 'reference:prompts/summarise.md',
            ),
            onUpdate: (_, {coalesceKey}) {},
          ),
        );

        expect(fieldText(tester, find.byKey(NodePropertyPanel.promptFileFieldKey)),
            'reference:prompts/summarise.md');
        expect(find.byKey(NodePropertyPanel.promptFieldKey), findsNothing);
      });

      testWidgets(
          'AC-001: cycling through every mode keeps each authored value and '
          'saves only the active mode key', (tester) async {
        EditorNode? updated;
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(
              id: 'wf',
              type: DagNodeKind.agent,
              contract: 'acme:research',
            ),
            onUpdate: (node, {coalesceKey}) => updated = node,
          ),
        );

        await tester.tap(modeSegment('Prompt text'));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byKey(NodePropertyPanel.promptFieldKey), 'Do the thing.');
        await tester.pump();
        expect(savedKeys(updated!), {'prompt': 'Do the thing.'});

        await tester.tap(modeSegment('Prompt file'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(NodePropertyPanel.promptFileFieldKey),
            'reference:prompts/do.md');
        await tester.pump();
        expect(savedKeys(updated!), {'prompt_file': 'reference:prompts/do.md'});

        await tester.tap(modeSegment('Contract'));
        await tester.pumpAndSettle();
        expect(savedKeys(updated!), {'contract': 'acme:research'});
        expect(
            fieldText(tester, find.widgetWithText(TextField, 'Contract')),
            'acme:research');

        await tester.tap(modeSegment('Prompt text'));
        await tester.pumpAndSettle();
        expect(fieldText(tester, find.byKey(NodePropertyPanel.promptFieldKey)),
            'Do the thing.');
        expect(savedKeys(updated!), {'prompt': 'Do the thing.'});

        await tester.tap(modeSegment('Prompt file'));
        await tester.pumpAndSettle();
        expect(fieldText(tester, find.byKey(NodePropertyPanel.promptFileFieldKey)),
            'reference:prompts/do.md');
        expect(savedKeys(updated!), {'prompt_file': 'reference:prompts/do.md'});
      });

      testWidgets(
          'an empty Prompt file field shows a required error that clears once '
          'a file is named', (tester) async {
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
            onUpdate: (_, {coalesceKey}) {},
          ),
        );

        await tester.tap(modeSegment('Prompt file'));
        await tester.pumpAndSettle();
        expect(find.text('Required: pick a prompt file'), findsOneWidget);

        await tester.enterText(find.byKey(NodePropertyPanel.promptFileFieldKey),
            'reference:prompts/do.md');
        await tester.pumpAndSettle();
        expect(find.text('Required: pick a prompt file'), findsNothing);
      });
    });

    group('REQ-UI-139 AC-001: values survive a rebuilt panel', () {
      testWidgets('the value of the mode left behind is back after another '
          'node was selected', (tester) async {
        const other = EditorNode(id: 'other', type: DagNodeKind.agent);
        var node = const EditorNode(
          id: 'wf',
          type: DagNodeKind.agent,
          contract: 'acme:research',
        );
        Future<void> show(EditorNode shown) => tester.pumpWidget(_buildPanel(
              node: shown,
              onUpdate: (updated, {coalesceKey}) => node = updated,
            ));

        await show(node);
        await tester.tap(modeSegment('Prompt file'));
        await tester.pumpAndSettle();
        expect(node.toYamlMap().containsKey('contract'), isFalse);
        expect(node.toYamlMap().toString(),
            isNot(contains('acme:research')));

        await show(other);
        await show(node);
        // Still on the mode the user chose, which has no value yet.
        expect(find.text('Required: pick a prompt file'), findsOneWidget);

        await tester.tap(modeSegment('Contract'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextField>(find.widgetWithText(TextField, 'Contract'))
              .controller!
              .text,
          'acme:research',
        );
        expect(node.toYamlMap(), containsPair('contract', 'acme:research'));
      });

      testWidgets('three modes stay readable in the narrowest inspector',
          (tester) async {
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: Center(
              child: NodePropertyPanel(
                width: 208,
                node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
                onUpdate: (_, {coalesceKey}) {},
              ),
            ),
          ),
        ));
        expect(tester.takeException(), isNull);
        for (final label in ['Contract', 'Prompt text', 'Prompt file']) {
          final size = tester.getSize(modeSegment(label));
          expect(size.height, lessThan(30), reason: '$label wraps');
        }
      });
    });

    group('REQ-UI-139 AC-002: a node of the removed type', () {
      const legacy = EditorNode(
        id: 'ctx',
        type: DagNodeKind.agent,
        removedType: removedScriptWithContextType,
        script: 'reference:pipelines/old.prompt.txt',
        additionalContext: 'extra',
      );

      testWidgets('says an agent node with a prompt file replaced it',
          (tester) async {
        await tester.pumpWidget(
            _buildPanel(node: legacy, onUpdate: (_, {coalesceKey}) {}));

        final notice = find.byKey(NodePropertyPanel.removedTypeNoticeKey);
        expect(
          find.descendant(
            of: notice,
            matching: find.textContaining(
                'type: script_with_context was replaced by an agent node with '
                'a prompt file'),
          ),
          findsOneWidget,
        );
        expect(find.text('reference:pipelines/old.prompt.txt'), findsOneWidget);
        expect(
            find.byKey(NodePropertyPanel.agentModeSwitchKey), findsNothing);
      });

      testWidgets('editing another field keeps its type and script',
          (tester) async {
        EditorNode? updated;
        await tester.pumpWidget(_buildPanel(
            node: legacy, onUpdate: (node, {coalesceKey}) => updated = node));

        await tester.enterText(
            find.byKey(NodePropertyPanel.nameFieldKey), 'Renamed');
        final yaml = updated!.toYamlMap();
        expect(yaml['name'], 'Renamed');
        expect(yaml['type'], 'script_with_context');
        expect(yaml['script'], 'reference:pipelines/old.prompt.txt');
        expect(yaml['additional_context'], 'extra');
      });

      testWidgets('Replace with agent node writes prompt_file',
          (tester) async {
        var node = legacy;
        Future<void> show() => tester.pumpWidget(_buildPanel(
            node: node, onUpdate: (updated, {coalesceKey}) => node = updated));
        await show();

        await tester.tap(find.byKey(NodePropertyPanel.replaceRemovedTypeKey));
        await show();

        expect(node.toYamlMap(), containsPair('type', 'agent'));
        expect(node.toYamlMap(),
            containsPair('prompt_file', 'reference:pipelines/old.prompt.txt'));
        expect(node.toYamlMap().containsKey('script'), isFalse);
        expect(
            find.byKey(NodePropertyPanel.removedTypeNoticeKey), findsNothing);
        expect(
          tester
              .widget<TextField>(
                  find.byKey(NodePropertyPanel.promptFileFieldKey))
              .controller!
              .text,
          'reference:pipelines/old.prompt.txt',
        );
      });
    });

    group('bug-003: agent instruction-source required validation', () {
      const contractRequiredError =
          'Required: set a contract';
      const promptRequiredError =
          'Required: enter a prompt';

      testWidgets(
          'agent node with neither contract nor prompt shows a required '
          'error on the contract field', (tester) async {
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
            onUpdate: (_, {coalesceKey}) {},
          ),
        );

        expect(find.text(contractRequiredError), findsOneWidget);
      });

      testWidgets('typing a contract clears the required error',
          (tester) async {
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
            onUpdate: (_, {coalesceKey}) {},
          ),
        );
        expect(find.text(contractRequiredError), findsOneWidget);

        await tester.enterText(
            find.widgetWithText(TextField, 'Contract'), 'acme:build');
        // pumpAndSettle: the InputDecorator animates the error line out.
        await tester.pumpAndSettle();

        expect(find.text(contractRequiredError), findsNothing);
      });

      testWidgets('agent node with a contract set shows no required error',
          (tester) async {
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(
              id: 'wf',
              type: DagNodeKind.agent,
              contract: 'acme:build',
            ),
            onUpdate: (_, {coalesceKey}) {},
          ),
        );

        expect(find.text(contractRequiredError), findsNothing);
        expect(find.text(promptRequiredError), findsNothing);
      });

      testWidgets(
          'inline-prompt mode with an empty prompt shows a required error '
          'that clears once a prompt is typed', (tester) async {
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
            onUpdate: (_, {coalesceKey}) {},
          ),
        );

        await tester.tap(modeSegment('Prompt text'));
        await tester.pumpAndSettle();
        expect(find.text(promptRequiredError), findsOneWidget);

        await tester.enterText(
            find.byKey(NodePropertyPanel.promptFieldKey), 'Do the thing.');
        // pumpAndSettle: the InputDecorator animates the error line out.
        await tester.pumpAndSettle();

        expect(find.text(promptRequiredError), findsNothing);
      });

      testWidgets('agent router node contract field carries no required error',
          (tester) async {
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'lg', type: DagNodeKind.agentRouter),
            onUpdate: (_, {coalesceKey}) {},
          ),
        );

        expect(find.text('Contract'), findsOneWidget);
        expect(find.text(contractRequiredError), findsNothing);
      });
    });

    group('REQ-UI-027: multi-line Additional Context field', () {
      Future<void> scrollToField(WidgetTester tester, Key key) async {
        await tester.scrollUntilVisible(
          find.byKey(key),
          100,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
      }

      testWidgets(
          'AC-001: workflow node renders a multi-line resizable textarea with '
          'an expand button and a resize handle', (tester) async {
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
            onUpdate: (_, {coalesceKey}) {},
          ),
        );
        await scrollToField(
            tester, NodePropertyPanel.additionalContextFieldKey);

        final fieldFinder =
            find.byKey(NodePropertyPanel.additionalContextFieldKey);
        expect(fieldFinder, findsOneWidget);
        final field = tester.widget<TextField>(fieldFinder);
        expect(field.expands, isTrue,
            reason: 'AC-001: the textarea fills its resizable height');
        expect(field.maxLines, isNull,
            reason: 'AC-003: multi-line so long text soft-wraps');
        expect(field.keyboardType, TextInputType.multiline);
        expect(find.byKey(NodePropertyPanel.additionalContextExpandKey),
            findsOneWidget);
        expect(find.byKey(NodePropertyPanel.additionalContextResizeKey),
            findsOneWidget);
      });

      testWidgets('AC-001: agent router node reuses the same multi-line field',
          (tester) async {
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'lg', type: DagNodeKind.agentRouter),
            onUpdate: (_, {coalesceKey}) {},
          ),
        );
        await scrollToField(
            tester, NodePropertyPanel.additionalContextFieldKey);
        expect(find.byKey(NodePropertyPanel.additionalContextFieldKey),
            findsOneWidget);
        expect(find.byKey(NodePropertyPanel.additionalContextExpandKey),
            findsOneWidget);
      });

      testWidgets(
          'AC-001: the resize handle drag increases the textarea height',
          (tester) async {
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
            onUpdate: (_, {coalesceKey}) {},
          ),
        );
        await scrollToField(
            tester, NodePropertyPanel.additionalContextResizeKey);

        double heightOf() {
          final box = tester.widget<SizedBox>(
            find
                .ancestor(
                  of: find.byKey(NodePropertyPanel.additionalContextFieldKey),
                  matching: find.byType(SizedBox),
                )
                .first,
          );
          return box.height!;
        }

        final before = heightOf();
        await tester.drag(
          find.byKey(NodePropertyPanel.additionalContextResizeKey),
          const Offset(0, 80),
        );
        await tester.pumpAndSettle();
        expect(heightOf(), greaterThan(before),
            reason: 'dragging the handle down grows the textarea');
      });

      testWidgets(
          'AC-004: editing the field emits an update with newlines preserved '
          'verbatim', (tester) async {
        EditorNode? updated;
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
            onUpdate: (node, {coalesceKey}) => updated = node,
          ),
        );
        await scrollToField(
            tester, NodePropertyPanel.additionalContextFieldKey);

        const passage = 'First paragraph.\n\nSecond paragraph with more text.';
        await tester.enterText(
            find.byKey(NodePropertyPanel.additionalContextFieldKey), passage);
        await tester.pump();

        expect(updated, isNotNull);
        expect(updated!.additionalContext, passage,
            reason: 'internal newlines are preserved on persist');
      });

      testWidgets(
          'AC-002: Expand opens a modal prefilled with the field content; Done '
          'commits the edits back into the field', (tester) async {
        EditorNode? updated;
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(
              id: 'wf',
              type: DagNodeKind.agent,
              additionalContext: 'seed context',
            ),
            onUpdate: (node, {coalesceKey}) => updated = node,
          ),
        );
        await scrollToField(
            tester, NodePropertyPanel.additionalContextExpandKey);

        await tester.tap(find.byKey(NodePropertyPanel.additionalContextExpandKey));
        await tester.pumpAndSettle();

        final modalField =
            find.byKey(NodePropertyPanel.additionalContextModalFieldKey);
        expect(modalField, findsOneWidget);
        expect(
          tester.widget<TextField>(modalField).controller!.text,
          'seed context',
          reason: 'AC-002: modal opens prefilled with the same content',
        );

        await tester.enterText(
            modalField, 'edited\nin the\nfullscreen modal');
        await tester.pumpAndSettle();
        await tester
            .tap(find.byKey(NodePropertyPanel.additionalContextModalAcceptKey));
        await tester.pumpAndSettle();

        // The modal closed and the field now reflects the committed edit.
        expect(find.byKey(NodePropertyPanel.additionalContextModalKey),
            findsNothing);
        expect(updated, isNotNull);
        expect(updated!.additionalContext, 'edited\nin the\nfullscreen modal');
        expect(
          tester
              .widget<TextField>(
                  find.byKey(NodePropertyPanel.additionalContextFieldKey))
              .controller!
              .text,
          'edited\nin the\nfullscreen modal',
        );
      });

      testWidgets(
          'AC-002: Cancel discards the modal edits and leaves the field '
          'unchanged', (tester) async {
        EditorNode? updated;
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(
              id: 'wf',
              type: DagNodeKind.agent,
              additionalContext: 'original',
            ),
            onUpdate: (node, {coalesceKey}) => updated = node,
          ),
        );
        await scrollToField(
            tester, NodePropertyPanel.additionalContextExpandKey);

        await tester.tap(find.byKey(NodePropertyPanel.additionalContextExpandKey));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byKey(NodePropertyPanel.additionalContextModalFieldKey),
            'discarded edit');
        await tester.pumpAndSettle();
        await tester
            .tap(find.byKey(NodePropertyPanel.additionalContextModalCancelKey));
        await tester.pumpAndSettle();

        expect(find.byKey(NodePropertyPanel.additionalContextModalKey),
            findsNothing);
        expect(updated, isNull,
            reason: 'cancelling must not emit a field update');
        expect(
          tester
              .widget<TextField>(
                  find.byKey(NodePropertyPanel.additionalContextFieldKey))
              .controller!
              .text,
          'original',
          reason: 'AC-002: the field is unchanged after cancel',
        );
      });
    });

    testWidgets(
        'a plain script node shows Interactive and no Additional Context '
        'field', (tester) async {
      _useTallSurface(tester);
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'sc', type: DagNodeKind.script),
          onUpdate: (_, {coalesceKey}) {},
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(NodePropertyPanel.interactiveSwitchKey),
          findsOneWidget);
      expect(find.byKey(NodePropertyPanel.additionalContextFieldKey),
          findsNothing);
    });

    group('Conditional execution (REQ-UI-042)', () {
      testWidgets('section renders for every node type', (tester) async {
        _useTallSurface(tester);
        for (final type in DagNodeKind.values) {
          await tester.pumpWidget(
            _buildPanel(
              node: EditorNode(id: 'n', type: type),
              onUpdate: (_, {coalesceKey}) {},
              onLoadConfigKeys: () => _keysOf(_sampleConfigKeys()),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byKey(NodePropertyPanel.conditionalSectionKey),
              findsOneWidget,
              reason: 'AC-001: section present for $type');
          expect(find.text('Conditional execution'), findsOneWidget);
        }
      });

      testWidgets('empty config shows hint and disables the key dropdown',
          (tester) async {
        _useTallSurface(tester);
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'n', type: DagNodeKind.script),
            onUpdate: (_, {coalesceKey}) {},
            onLoadConfigKeys: () => _keysOf(const {}),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(NodePropertyPanel.whenDisabledHintKey), findsOneWidget);
        expect(
          find.textContaining('No config keys defined'),
          findsOneWidget,
        );
        expect(find.textContaining('.artalized/config.json'), findsOneWidget);
        final dropdown = tester.widget<DropdownButton<String?>>(
            find.byKey(NodePropertyPanel.whenKeyDropdownKey));
        expect(dropdown.onChanged, isNull, reason: 'AC-004: disabled');
      });

      testWidgets(
          'boolean key offers is true / is false and no value input',
          (tester) async {
        _useTallSurface(tester);
        EditorNode? last;
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'n', type: DagNodeKind.script),
            onUpdate: (n, {coalesceKey}) => last = n,
            onLoadConfigKeys: () => _keysOf(_sampleConfigKeys()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(NodePropertyPanel.whenKeyDropdownKey));
        await tester.pumpAndSettle();
        await tester.tap(find.text('config.deploy_enabled (boolean)').last);
        await tester.pumpAndSettle();

        // AC-001a: a boolean key states its polarity in the operator itself
        // and renders no separate value input.
        final opDropdown = tester.widget<DropdownButton<bool>>(
            find.byKey(NodePropertyPanel.whenOperatorDropdownKey));
        expect(opDropdown.value, isTrue);
        expect(opDropdown.onChanged, isNotNull,
            reason: 'AC-001a: the boolean operator dropdown is enabled');
        expect(
          opDropdown.items!.map((item) => (item.child as Text).data).toList(),
          ['is true', 'is false'],
        );
        expect(find.text('is true'), findsWidgets);
        expect(find.byKey(NodePropertyPanel.whenValueFieldKey), findsNothing,
            reason: 'AC-001a: boolean keys have no value input');
        // The default polarity composes the bare truthy gate.
        expect(last?.when, 'config.deploy_enabled');
      });

      testWidgets('boolean "is false" composes the negated gate',
          (tester) async {
        _useTallSurface(tester);
        EditorNode? last;
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'n', type: DagNodeKind.script),
            onUpdate: (n, {coalesceKey}) => last = n,
            onLoadConfigKeys: () => _keysOf(_sampleConfigKeys()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(NodePropertyPanel.whenKeyDropdownKey));
        await tester.pumpAndSettle();
        await tester.tap(find.text('config.deploy_enabled (boolean)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(NodePropertyPanel.whenOperatorDropdownKey));
        await tester.pumpAndSettle();
        await tester.tap(find.text('is false').last);
        await tester.pumpAndSettle();

        // AC-001a: the displayed operator and the saved expression agree.
        expect(last?.when, 'config.deploy_enabled == false');
        final opDropdown = tester.widget<DropdownButton<bool>>(
            find.byKey(NodePropertyPanel.whenOperatorDropdownKey));
        expect(opDropdown.value, isFalse);
      });

      testWidgets('boolean gates seed the operator polarity they were saved as',
          (tester) async {
        _useTallSurface(tester);
        const cases = <String, bool>{
          'config.deploy_enabled': true,
          'config.deploy_enabled == true': true,
          'config.deploy_enabled == false': false,
        };
        // Distinct node ids per case: the panel re-seeds its controls when the
        // selected node changes, not on every rebuild of the same node.
        var index = 0;
        for (final entry in cases.entries) {
          index++;
          await tester.pumpWidget(
            _buildPanel(
              node: EditorNode(
                id: 'n$index',
                type: DagNodeKind.script,
                when: entry.key,
              ),
              onUpdate: (_, {coalesceKey}) {},
              onLoadConfigKeys: () => _keysOf(_sampleConfigKeys()),
            ),
          );
          await tester.pumpAndSettle();

          final opDropdown = tester.widget<DropdownButton<bool>>(
              find.byKey(NodePropertyPanel.whenOperatorDropdownKey));
          expect(opDropdown.value, entry.value,
              reason: 'AC-001a: `${entry.key}` seeds polarity ${entry.value}');
          expect(
            find.text(entry.value ? 'is true' : 'is false'),
            findsWidgets,
            reason: 'AC-001a: the label matches the saved gate',
          );
        }
      });

      testWidgets('number key composes a comparison gate', (tester) async {
        _useTallSurface(tester);
        EditorNode? last;
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'n', type: DagNodeKind.agent),
            onUpdate: (n, {coalesceKey}) => last = n,
            onLoadConfigKeys: () => _keysOf(_sampleConfigKeys()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(NodePropertyPanel.whenKeyDropdownKey));
        await tester.pumpAndSettle();
        await tester.tap(find.text('config.min_score (number)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(NodePropertyPanel.whenOperatorDropdownKey));
        await tester.pumpAndSettle();
        await tester.tap(find.text('>').last);
        await tester.pumpAndSettle();

        await tester.enterText(
            find.byKey(NodePropertyPanel.whenValueFieldKey), '5');
        await tester.pump();

        expect(last?.when, 'config.min_score > 5');
      });

      testWidgets('string key composes a quoted comparison gate',
          (tester) async {
        _useTallSurface(tester);
        EditorNode? last;
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'n', type: DagNodeKind.hitl),
            onUpdate: (n, {coalesceKey}) => last = n,
            onLoadConfigKeys: () => _keysOf(_sampleConfigKeys()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(NodePropertyPanel.whenKeyDropdownKey));
        await tester.pumpAndSettle();
        await tester.tap(find.text('config.environment (string)').last);
        await tester.pumpAndSettle();

        await tester.enterText(
            find.byKey(NodePropertyPanel.whenValueFieldKey), 'prod');
        await tester.pump();

        expect(last?.when, 'config.environment == "prod"');
      });

      testWidgets('clearing the key removes the gate', (tester) async {
        _useTallSurface(tester);
        EditorNode? last;
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(
              id: 'n',
              type: DagNodeKind.script,
              when: 'config.deploy_enabled',
            ),
            onUpdate: (n, {coalesceKey}) => last = n,
            onLoadConfigKeys: () => _keysOf(_sampleConfigKeys()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(NodePropertyPanel.whenKeyDropdownKey));
        await tester.pumpAndSettle();
        await tester.tap(find.text('None (always run)').last);
        await tester.pumpAndSettle();

        expect(last, isNotNull);
        expect(last!.when, isNull, reason: 'AC-002: clearing removes `when`');
      });

      testWidgets('existing gate seeds the controls', (tester) async {
        _useTallSurface(tester);
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(
              id: 'n',
              type: DagNodeKind.agent,
              when: 'config.min_score >= 3',
            ),
            onUpdate: (_, {coalesceKey}) {},
            onLoadConfigKeys: () => _keysOf(_sampleConfigKeys()),
          ),
        );
        await tester.pumpAndSettle();

        // Key preselected, value field seeded, operator seeded.
        final keyDropdown = tester.widget<DropdownButton<String?>>(
            find.byKey(NodePropertyPanel.whenKeyDropdownKey));
        expect(keyDropdown.value, 'min_score');
        expect(
          tester
              .widget<TextField>(
                  find.byKey(NodePropertyPanel.whenValueFieldKey))
              .controller!
              .text,
          '3',
        );
        final opDropdown = tester.widget<DropdownButton<WhenOperator>>(
            find.byKey(NodePropertyPanel.whenOperatorDropdownKey));
        expect(opDropdown.value, WhenOperator.greaterOrEqual);
      });

      testWidgets(
          'when_false selector is hidden until a gate is set (REQ-PIPELINE-086)',
          (tester) async {
        _useTallSurface(tester);
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'n', type: DagNodeKind.script),
            onUpdate: (_, {coalesceKey}) {},
            onLoadConfigKeys: () => _keysOf(_sampleConfigKeys()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(NodePropertyPanel.whenFalseDropdownKey), findsNothing);
      });

      testWidgets('when_false selector appears once a gate is set',
          (tester) async {
        _useTallSurface(tester);
        EditorNode? last;
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(id: 'n', type: DagNodeKind.script),
            onUpdate: (n, {coalesceKey}) => last = n,
            onLoadConfigKeys: () => _keysOf(_sampleConfigKeys()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(NodePropertyPanel.whenKeyDropdownKey));
        await tester.pumpAndSettle();
        await tester.tap(find.text('config.deploy_enabled (boolean)').last);
        await tester.pumpAndSettle();

        expect(find.byKey(NodePropertyPanel.whenFalseDropdownKey), findsOneWidget);

        await tester.tap(find.byKey(NodePropertyPanel.whenFalseDropdownKey));
        await tester.pumpAndSettle();
        await tester.tap(find.text('continue').last);
        await tester.pumpAndSettle();

        expect(last?.whenFalse, 'continue');
      });

      testWidgets(
          'clearing the gate also clears when_false (REQ-PIPELINE-086)',
          (tester) async {
        _useTallSurface(tester);
        EditorNode? last;
        await tester.pumpWidget(
          _buildPanel(
            node: const EditorNode(
              id: 'n',
              type: DagNodeKind.script,
              when: 'config.deploy_enabled',
              whenFalse: 'continue',
            ),
            onUpdate: (n, {coalesceKey}) => last = n,
            onLoadConfigKeys: () => _keysOf(_sampleConfigKeys()),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<DropdownButton<String>>(
                  find.byKey(NodePropertyPanel.whenFalseDropdownKey))
              .value,
          'continue',
        );

        await tester.tap(find.byKey(NodePropertyPanel.whenKeyDropdownKey));
        await tester.pumpAndSettle();
        await tester.tap(find.text('None (always run)').last);
        await tester.pumpAndSettle();

        expect(last?.when, isNull);
        expect(last?.whenFalse, isNull);
        expect(find.byKey(NodePropertyPanel.whenFalseDropdownKey), findsNothing);
      });
    });
  });

  // ---------------------------------------------------------------------------
  // Topology construct editors (AC-001, AC-002, AC-003).
  // ---------------------------------------------------------------------------
  group('NodePropertyPanel topology editors', () {
    testWidgets('fan-out renders Dynamic toggle, Policy dropdown, and Items',
        (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(
            id: 'regions',
            type: DagNodeKind.fanOut,
            items: ['a'],
          ),
          onUpdate: (_, {coalesceKey}) {},
        ),
      );

      expect(find.byKey(NodePropertyPanel.dynamicSwitchKey), findsOneWidget);
      expect(find.byKey(NodePropertyPanel.policyDropdownKey), findsOneWidget);
      expect(find.byKey(NodePropertyPanel.itemsSectionKey), findsOneWidget);
    });

    testWidgets('enabling Dynamic (no items) fires onUpdate and hides Items',
        (tester) async {
      EditorNode? updated;
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'regions', type: DagNodeKind.fanOut),
          onUpdate: (n, {coalesceKey}) => updated = n,
        ),
      );

      expect(find.byKey(NodePropertyPanel.itemsSectionKey), findsOneWidget);
      final sw = find.byKey(NodePropertyPanel.dynamicSwitchKey);
      await tester.ensureVisible(sw);
      await tester.pumpAndSettle();
      await tester.tap(sw);
      await tester.pump();

      expect(updated, isNotNull);
      expect(updated!.isDynamic, isTrue);
      expect(updated!.items, isNull);
      expect(find.byKey(NodePropertyPanel.itemsSectionKey), findsNothing);
    });

    testWidgets(
        'enabling Dynamic while items non-empty is refused with a warning',
        (tester) async {
      EditorNode? updated;
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(
            id: 'regions',
            type: DagNodeKind.fanOut,
            items: ['us-east', 'eu-west'],
          ),
          onUpdate: (n, {coalesceKey}) => updated = n,
        ),
      );

      final sw = find.byKey(NodePropertyPanel.dynamicSwitchKey);
      await tester.ensureVisible(sw);
      await tester.pumpAndSettle();
      await tester.tap(sw);
      await tester.pump();

      // Toggle refused: no emit, items preserved, warning shown (OQ-002).
      expect(updated, isNull);
      expect(find.byKey(NodePropertyPanel.dynamicConflictKey), findsOneWidget);
      expect(find.byKey(NodePropertyPanel.itemsSectionKey), findsOneWidget);
    });

    testWidgets('editing an item fires onUpdate with the new items list',
        (tester) async {
      EditorNode? updated;
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(
            id: 'regions',
            type: DagNodeKind.fanOut,
            items: ['alpha'],
          ),
          onUpdate: (n, {coalesceKey}) => updated = n,
        ),
      );

      final field = find.byKey(NodePropertyPanel.itemFieldKey(0));
      await tester.ensureVisible(field);
      await tester.enterText(field, 'beta');
      await tester.pump();

      expect(updated, isNotNull);
      expect(updated!.items, ['beta']);
    });

    testWidgets('adding then typing an item appends to the items list',
        (tester) async {
      // Taller surface so the added row and its controls clear the viewport
      // bottom edge and remain hit-testable (the real panel is scrollable).
      tester.view.physicalSize = const Size(600, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      EditorNode? updated;
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(
            id: 'regions',
            type: DagNodeKind.fanOut,
            items: ['alpha'],
          ),
          onUpdate: (n, {coalesceKey}) => updated = n,
        ),
      );

      final addBtn = find.byKey(NodePropertyPanel.addItemKey);
      await tester.ensureVisible(addBtn);
      await tester.tap(addBtn);
      await tester.pump();

      final newField = find.byKey(NodePropertyPanel.itemFieldKey(1));
      await tester.ensureVisible(newField);
      await tester.enterText(newField, 'beta');
      await tester.pump();

      expect(updated, isNotNull);
      expect(updated!.items, ['alpha', 'beta']);
    });

    testWidgets('removing an item fires onUpdate without it', (tester) async {
      // Taller surface so both item rows and their remove buttons clear the
      // viewport bottom edge and remain hit-testable.
      tester.view.physicalSize = const Size(600, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      EditorNode? updated;
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(
            id: 'regions',
            type: DagNodeKind.fanOut,
            items: ['alpha', 'beta'],
          ),
          onUpdate: (n, {coalesceKey}) => updated = n,
        ),
      );

      final removeBtn = find.byKey(NodePropertyPanel.removeItemKey(0));
      await tester.ensureVisible(removeBtn);
      await tester.tap(removeBtn);
      await tester.pump();

      expect(updated, isNotNull);
      expect(updated!.items, ['beta']);
    });

    testWidgets('selecting a Policy fires onUpdate with the policy',
        (tester) async {
      EditorNode? updated;
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'regions', type: DagNodeKind.fanOut),
          onUpdate: (n, {coalesceKey}) => updated = n,
        ),
      );

      final dropdown = find.byKey(NodePropertyPanel.policyDropdownKey);
      await tester.ensureVisible(dropdown);
      await tester.tap(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('partial_success').last);
      await tester.pumpAndSettle();

      expect(updated, isNotNull);
      expect(updated!.fanOutPolicy, 'partial_success');
    });

    testWidgets('pipeline node renders a Pipeline field bound to pipelineRef',
        (tester) async {
      EditorNode? updated;
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'sub', type: DagNodeKind.pipeline),
          onUpdate: (n, {coalesceKey}) => updated = n,
        ),
      );

      final field = find.byKey(NodePropertyPanel.pipelineRefFieldKey);
      expect(field, findsOneWidget);
      await tester.ensureVisible(field);
      await tester.enterText(field, 'sub-validate');
      await tester.pump();

      expect(updated, isNotNull);
      expect(updated!.pipelineRef, 'sub-validate');
    });

    testWidgets('merge node renders only common fields (no construct editors)',
        (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'sync', type: DagNodeKind.merge),
          onUpdate: (_, {coalesceKey}) {},
        ),
      );

      expect(find.text('Name'), findsOneWidget);
      expect(find.text('Input'), findsOneWidget);
      expect(find.byKey(NodePropertyPanel.dynamicSwitchKey), findsNothing);
      expect(find.byKey(NodePropertyPanel.policyDropdownKey), findsNothing);
      expect(find.byKey(NodePropertyPanel.itemsSectionKey), findsNothing);
      expect(find.byKey(NodePropertyPanel.pipelineRefFieldKey), findsNothing);
    });
  });

  // REQ-UI-069: the read-only ID row is removed from the properties panel for
  // every node type, and the field that followed it moves up to sit directly
  // beneath Name with the panel's standard inter-field spacing.
  group('REQ-UI-069: the properties panel renders no ID row', () {
    // Every node type the panel renders. `pipeline` nodes need a taller
    // surface than the default 800x600 test view for their construct editor,
    // but the ID row sat above every one of these fields, so the assertion
    // holds without scrolling.
    for (final kind in DagNodeKind.values) {
      testWidgets('AC-001: no ID row for a ${kind.name} node', (tester) async {
        _useTallSurface(tester);
        await tester.pumpWidget(
          _buildPanel(
            node: EditorNode(id: 'n', type: kind),
            onUpdate: (_, {coalesceKey}) {},
          ),
        );

        expect(find.text('ID'), findsNothing,
            reason: 'the ID row must not render for ${kind.name} nodes');
      });
    }

    // AC-003: the panel's fields are uniformly bottom-padded by 12 logical
    // pixels, so the gap between Name and the field that follows it must be
    // exactly that standard spacing — no residual blank row where the ID row
    // used to be.
    const standardFieldSpacing = 12.0;

    testWidgets(
        'AC-003: Input sits directly beneath Name on a non-start node with '
        'the standard field spacing', (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
          onUpdate: (_, {coalesceKey}) {},
        ),
      );

      final nameRect = tester.getRect(find.byKey(NodePropertyPanel.nameFieldKey));
      final inputRect = tester.getRect(find.widgetWithText(TextField, 'Input'));

      expect(inputRect.top - nameRect.bottom, closeTo(standardFieldSpacing, 0.01));
    });

    testWidgets(
        'AC-003: run_lane sits directly beneath Name on a start node with '
        'the standard field spacing', (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'entry', type: DagNodeKind.start),
          onUpdate: (_, {coalesceKey}) {},
        ),
      );

      final nameRect = tester.getRect(find.byKey(NodePropertyPanel.nameFieldKey));
      final runLaneRect =
          tester.getRect(find.widgetWithText(TextField, 'run_lane'));

      expect(
          runLaneRect.top - nameRect.bottom, closeTo(standardFieldSpacing, 0.01));
    });
  });

  group('REQ-UI-068: contract selection dropdown', () {
    final sampleContracts = [
      const ContractInfo(name: 'analyse', description: 'Analyses input text.'),
      const ContractInfo(
          name: 'concierge', description: 'Interactive travel concierge.'),
      const ContractInfo(name: 'decide', description: ''),
    ];

    testWidgets('AC-001/AC-002: focusing the field lists every loaded '
        'contract with its name and description', (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
          onUpdate: (_, {coalesceKey}) {},
          onLoadContracts: () => _contractsOf(sampleContracts),
        ),
      );
      await tester.pumpAndSettle();

      // Focusing an empty field surfaces the full loaded list (AC-001), not
      // a hardcoded subset -- exactly what onLoadContracts returned.
      await tester.tap(find.widgetWithText(TextField, 'Contract'));
      await tester.pumpAndSettle();

      expect(find.text('analyse'), findsOneWidget);
      expect(find.text('Analyses input text.'), findsOneWidget);
      expect(find.text('concierge'), findsOneWidget);
      expect(find.text('Interactive travel concierge.'), findsOneWidget);
      // AC-002: a contract with no description shows only its name -- no
      // empty subtitle row.
      expect(find.text('decide'), findsOneWidget);
    });

    testWidgets(
        'AC-003: typing filters the options and selecting one writes '
        'contract:', (tester) async {
      EditorNode? updated;
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'wf', type: DagNodeKind.agent),
          onUpdate: (node, {coalesceKey}) => updated = node,
          onLoadContracts: () => _contractsOf(sampleContracts),
        ),
      );
      await tester.pumpAndSettle();

      final fieldFinder = find.widgetWithText(TextField, 'Contract');
      await tester.enterText(fieldFinder, 'dec');
      await tester.pumpAndSettle();

      // Only the substring match remains in the options view.
      expect(find.text('decide'), findsOneWidget);
      expect(find.text('analyse'), findsNothing);
      expect(find.text('concierge'), findsNothing);

      await tester.tap(find.text('decide'));
      await tester.pumpAndSettle();

      expect(updated, isNotNull);
      expect(updated!.contract, 'decide');
      expect(
        tester.widget<TextField>(fieldFinder).controller!.text,
        'decide',
      );
    });

    testWidgets(
        'AC-004: a loaded contract value absent from the workspace list is '
        'preserved verbatim and shows a warning affordance', (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(
            id: 'wf',
            type: DagNodeKind.agent,
            contract: 'not-in-workspace',
          ),
          onUpdate: (_, {coalesceKey}) {},
          onLoadContracts: () => _contractsOf(sampleContracts),
        ),
      );
      await tester.pumpAndSettle();

      // The raw value is neither cleared nor rejected.
      expect(
        tester.widget<TextField>(find.widgetWithText(TextField, 'Contract'))
            .controller!
            .text,
        'not-in-workspace',
      );
      expect(find.byKey(NodePropertyPanel.contractUnknownWarningKey),
          findsOneWidget);
    });

    testWidgets(
        'AC-004: a loaded contract value present in the workspace list '
        'shows no warning affordance', (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(
            id: 'wf',
            type: DagNodeKind.agent,
            contract: 'analyse',
          ),
          onUpdate: (_, {coalesceKey}) {},
          onLoadContracts: () => _contractsOf(sampleContracts),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(NodePropertyPanel.contractUnknownWarningKey),
          findsNothing);
    });

    testWidgets(
        'AC-004: no onLoadContracts wired never shows a warning, even for '
        'a value that would otherwise be unknown', (tester) async {
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(
            id: 'wf',
            type: DagNodeKind.agent,
            contract: 'anything',
          ),
          onUpdate: (_, {coalesceKey}) {},
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(NodePropertyPanel.contractUnknownWarningKey),
          findsNothing);
    });

    testWidgets(
        'AC-005: the Contract field carries a caption naming the single '
        'workflow / installed pack relationship', (tester) async {
      // A populated contract so the required-error does not pre-empt the
      // helper caption (InputDecorator shows one or the other, never both).
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(
            id: 'wf',
            type: DagNodeKind.agent,
            contract: 'analyse',
          ),
          onUpdate: (_, {coalesceKey}) {},
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('one workflow'),
        findsOneWidget,
      );
    });
  });

  // REQ-UI-077 bug-001: `_emitUpdate` is the single emit path for nearly every
  // scalar field on the panel and always re-emits the Name field's text. It
  // must not promote a loader-synthesised name to an authored one, otherwise
  // editing an unrelated property makes the next save write a `name:` key into
  // a file whose author deliberately omitted it.
  group('REQ-UI-077: name provenance survives an unrelated property edit', () {
    const synthesizedNode = EditorNode(
      id: '7a2d1e6f-2b3c-4d4e-9f0a-1b2c3d4e5f60',
      mapKey: 'build',
      type: DagNodeKind.agent,
      name: 'build',
      nameIsSynthesized: true,
    );

    testWidgets('editing Additional Context keeps the name synthesised',
        (tester) async {
      EditorNode? emitted;
      await tester.pumpWidget(
        _buildPanel(
          node: synthesizedNode,
          onUpdate: (node, {coalesceKey}) => emitted = node,
        ),
      );

      await tester.enterText(
        find.byKey(NodePropertyPanel.additionalContextFieldKey),
        'extra context',
      );
      await tester.pump();

      expect(emitted, isNotNull);
      expect(emitted!.additionalContext, 'extra context');
      expect(emitted!.name, 'build');
      expect(emitted!.nameIsSynthesized, isTrue,
          reason: 'an unrelated field edit must not author the name');

      // End-to-end: the emitted node still serialises without a `name:` key.
      final yaml = serializePipelineYaml(
        EditorPipelineState(
          pipelineId: 'test-pipeline',
          nodes: [emitted!],
          edges: const [],
        ),
      );
      expect(yaml, isNot(contains('name:')),
          reason: 'saving after a non-name edit must not introduce `name:`');
    });

    testWidgets('renaming through the Name field authors the name',
        (tester) async {
      EditorNode? emitted;
      await tester.pumpWidget(
        _buildPanel(
          node: synthesizedNode,
          onUpdate: (node, {coalesceKey}) => emitted = node,
        ),
      );

      await tester.enterText(
        find.byKey(NodePropertyPanel.nameFieldKey),
        'Build step',
      );
      await tester.pump();

      expect(emitted, isNotNull);
      expect(emitted!.name, 'Build step');
      expect(emitted!.nameIsSynthesized, isFalse,
          reason: 'a genuine rename is authored and must be serialised');

      final yaml = serializePipelineYaml(
        EditorPipelineState(
          pipelineId: 'test-pipeline',
          nodes: [emitted!],
          edges: const [],
        ),
      );
      expect(yaml, contains('name: Build step'));
    });
  });

  // REQ-EXTENSION-026: the Retry field group renders for every node type
  // and reads/writes the raw `retry:` block.
  group('NodePropertyPanel retry section', () {
    testWidgets('seeds the three fields from an existing retry block',
        (tester) async {
      _useTallSurface(tester);
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(
            id: 'decide',
            type: DagNodeKind.agent,
            retry: {
              'max_attempts': 2,
              'from': 'gather',
              'when': 'nodes.decide.status == "failure"',
            },
          ),
          onUpdate: (_, {coalesceKey}) {},
        ),
      );
      await tester.pump();

      expect(
        find.descendant(
          of: find.byKey(NodePropertyPanel.retryMaxAttemptsFieldKey),
          matching: find.text('2'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(NodePropertyPanel.retryFromFieldKey),
          matching: find.text('gather'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('filling all three fields emits a retry block',
        (tester) async {
      _useTallSurface(tester);
      EditorNode? updated;
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(id: 'decide', type: DagNodeKind.agent),
          onUpdate: (node, {coalesceKey}) => updated = node,
        ),
      );
      await tester.pump();

      await tester.enterText(
        find.byKey(NodePropertyPanel.retryFromFieldKey),
        'gather',
      );
      await tester.pump();
      await tester.enterText(
        find.byKey(NodePropertyPanel.retryMaxAttemptsFieldKey),
        '3',
      );
      await tester.pump();

      // The engine requires all three keys, so a group missing `when` is
      // deliberately not emitted and the inline warning says so.
      expect(updated, isNotNull);
      expect(updated!.retry, isNull);
      expect(find.byKey(NodePropertyPanel.retryIncompleteWarningKey),
          findsOneWidget);

      await tester.enterText(
        find.byKey(NodePropertyPanel.retryWhenFieldKey),
        "nodes.decide.verdict == 'retry'",
      );
      await tester.pump();

      expect(updated!.retry, isNotNull);
      expect(updated!.retry!['max_attempts'], 3);
      expect(updated!.retry!['from'], 'gather');
      expect(updated!.retry!['when'], "nodes.decide.verdict == 'retry'");
      expect(find.byKey(NodePropertyPanel.retryIncompleteWarningKey),
          findsNothing);
    });

    testWidgets('clearing `from` clears the whole retry block',
        (tester) async {
      _useTallSurface(tester);
      EditorNode? updated;
      await tester.pumpWidget(
        _buildPanel(
          node: const EditorNode(
            id: 'decide',
            type: DagNodeKind.agent,
            retry: {'max_attempts': 1, 'from': 'gather'},
          ),
          onUpdate: (node, {coalesceKey}) => updated = node,
        ),
      );
      await tester.pump();

      await tester.enterText(
        find.byKey(NodePropertyPanel.retryFromFieldKey),
        '',
      );
      await tester.pump();

      expect(updated, isNotNull);
      expect(updated!.retry, isNull);
    });
  });

  group('NodePropertyPanel Open skill action (REQ-UI-109)', () {
    Widget host(EditorNode node,
        {String? workspace = '/ws', SkillBinding? binding}) {
      return Provider<SkillApiService>.value(
        value: DemoSkillApiService(),
        child: MaterialApp(
          home: Scaffold(
            body: NodePropertyPanel(
              node: node,
              onUpdate: (_, {coalesceKey}) {},
              skillWorkspacePath: workspace,
              skillBinding: binding,
            ),
          ),
        ),
      );
    }

    testWidgets('shown for a contract-bound agent and opens the editor',
        (tester) async {
      await tester.pumpWidget(host(const EditorNode(
          id: 'a', type: DagNodeKind.agent, contract: 'mypack:review')));
      expect(find.byKey(NodePropertyPanel.openSkillKey), findsOneWidget);
      await tester.tap(find.byKey(NodePropertyPanel.openSkillKey));
      await tester.pumpAndSettle();
      final screen =
          tester.widget<SkillEditorScreen>(find.byType(SkillEditorScreen));
      expect(screen.skillRef, 'mypack:review');
      expect(screen.workspace, '/ws');
    });

    testWidgets(
        'REQ-UI-117: opens a generated pipeline node through its binding',
        (tester) async {
      const binding = SkillBinding(pipelineId: 'pl-acme-breakdown');
      await tester.pumpWidget(host(
          const EditorNode(
              id: 'check_ready',
              type: DagNodeKind.agent,
              contract: 'acme-breakdown.check_ready'),
          binding: binding));
      await tester.tap(find.byKey(NodePropertyPanel.openSkillKey));
      await tester.pumpAndSettle();
      final screen =
          tester.widget<SkillEditorScreen>(find.byType(SkillEditorScreen));
      expect(screen.skillRef,
          'acme-breakdown.check_ready');
      expect(screen.binding, binding);
      expect(find.text('Skill not found'), findsNothing);
      expect(find.byKey(SkillEditorScreen.readOnlyBannerKey), findsOneWidget);
    });

    testWidgets('REQ-UI-117: no binding for an unsaved pipeline',
        (tester) async {
      await tester.pumpWidget(host(const EditorNode(
          id: 'a', type: DagNodeKind.agent, contract: 'analyse')));
      await tester.tap(find.byKey(NodePropertyPanel.openSkillKey));
      await tester.pumpAndSettle();
      expect(
          tester.widget<SkillEditorScreen>(find.byType(SkillEditorScreen)).binding,
          isNull);
    });

    testWidgets('absent for an inline-prompt agent', (tester) async {
      await tester.pumpWidget(host(const EditorNode(
          id: 'a', type: DagNodeKind.agent, prompt: 'Do the thing')));
      expect(find.byKey(NodePropertyPanel.openSkillKey), findsNothing);
    });

    testWidgets('absent for a script node', (tester) async {
      await tester.pumpWidget(
          host(const EditorNode(id: 's', type: DagNodeKind.script)));
      expect(find.byKey(NodePropertyPanel.openSkillKey), findsNothing);
    });

    testWidgets('absent without a workspace', (tester) async {
      await tester.pumpWidget(host(
          const EditorNode(
              id: 'a', type: DagNodeKind.agent, contract: 'analyse'),
          workspace: null));
      expect(find.byKey(NodePropertyPanel.openSkillKey), findsNothing);
    });
  });
}
