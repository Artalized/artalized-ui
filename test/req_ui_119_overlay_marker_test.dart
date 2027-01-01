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

// REQ-UI-119 AC-001: the project-overlay marker in the run monitor's node
// detail and the editor's node property panel. The wire payload parsed here is
// the server's own reply (ui/integration_test/fixtures/overlay_wire.json,
// checked against the real handlers by
// server/tests/test_overlay_markers.py::test_ui_overlay_fixture_matches_real_wire).

import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/widgets/overlay_marker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _overlayFile = '.artalized/overlays/reference/example-project-overlay.yaml';

Map<String, dynamic> _fixture() =>
    jsonDecode(
          File('integration_test/fixtures/overlay_wire.json').readAsStringSync(),
        )
        as Map<String, dynamic>;

Map<String, DagNode> _wireNodes() {
  final snapshot = DagSnapshot.fromJson(
    _fixture()['runs_dag']['dag'] as Map<String, dynamic>,
  );
  return {for (final node in snapshot.nodes) node.id: node};
}

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child)));

String _text(WidgetTester tester, Key key) =>
    tester.widget<Text>(find.byKey(key)).data!;

void main() {
  group('the overlay payload of the real wire', () {
    test('marks the overlay-changed nodes of a runs.dag reply and no other', () {
      final nodes = _wireNodes();

      expect(nodes['begin']!.overlay, isNull);
      final step = nodes['step']!.overlay!;
      expect(step.file, _overlayFile);
      expect(step.changes.map((c) => c.field), ['mcp_servers', 'tools']);
      final stepTools = step.changes.last;
      expect(stepTools.entry, 'tools');
      expect(stepTools.isNodeLevel, isFalse);
      expect(stepTools.base, isNull);
      expect(stepTools.effective, ['Read', 'Grep']);
      final overrideTools = nodes['override']!.overlay!.changes.last;
      expect(overrideTools.entry, 'nodes.override.tools');
      expect(overrideTools.isNodeLevel, isTrue);
      expect(overrideTools.effective, ['Read']);
    });

    test('parses the node_overlays map of a pipeline.read_ok reply', () {
      final byNode = NodeOverlay.parseByNode(
        _fixture()['pipeline_read_ok']['node_overlays'],
      );

      expect(byNode.keys, containsAll(['step', 'override']));
      expect(byNode.containsKey('begin'), isFalse);
      expect(byNode['step']!.changes.first.effective, ['reference-tools']);
    });

    test('a payload without the field, or with a malformed one, marks nothing', () {
      expect(NodeOverlay.parseByNode(null), isEmpty);
      expect(NodeOverlay.parseByNode('nope'), isEmpty);
      expect(NodeOverlay.tryParse({'file': 'x', 'changes': <Object>[]}), isNull);
      expect(NodeOverlay.tryParse('nope'), isNull);
    });

    test('a state transition keeps the marker on the node', () {
      final step = _wireNodes()['step']!;

      expect(step.copyWith(state: DagNodeState.running).overlay, step.overlay);
    });
  });

  group('the marker in the run monitor node detail', () {
    testWidgets('names the file, the setting entry and the base beside the effective value',
        (tester) async {
      final node = _wireNodes()['override']!;

      await tester.pumpWidget(_host(Builder(
        builder: (context) =>
            MonitorDetailSections.buildConfigurationSection(context, node),
      )));

      expect(find.byKey(OverlayMarker.markerKey), findsOneWidget);
      expect(_text(tester, OverlayMarker.fileKey), 'Overlay file: $_overlayFile');
      expect(
        _text(tester, OverlayMarker.entryKey('tools')),
        'Set by nodes.override.tools (node level)',
      );
      expect(_text(tester, OverlayMarker.baseKey('tools')), 'Base: none');
      expect(_text(tester, OverlayMarker.effectiveKey('tools')), 'Effective: [Read]');
      expect(
        _text(tester, OverlayMarker.entryKey('mcp_servers')),
        'Set by mcp_servers (pipeline level)',
      );
      expect(
        _text(tester, OverlayMarker.effectiveKey('mcp_servers')),
        'Effective: [reference-tools]',
      );
    });

    testWidgets('a node the overlay did not change carries no marker', (tester) async {
      final node = _wireNodes()['begin']!;

      await tester.pumpWidget(_host(Builder(
        builder: (context) =>
            MonitorDetailSections.buildConfigurationSection(context, node),
      )));

      expect(find.byKey(OverlayMarker.markerKey), findsNothing);
    });

    testWidgets('shows a base value the pack declared and an explicitly empty effective list',
        (tester) async {
      const node = DagNode(
        id: 'step',
        label: 'step',
        kind: DagNodeKind.agent,
        state: DagNodeState.completed,
        overlay: NodeOverlay(file: _overlayFile, changes: [
          OverlayFieldChange(
            field: 'tools',
            entry: 'nodes.step.tools',
            isNodeLevel: true,
            base: ['Read', 'Bash'],
            effective: [],
          ),
        ]),
      );

      await tester.pumpWidget(_host(Builder(
        builder: (context) =>
            MonitorDetailSections.buildConfigurationSection(context, node),
      )));

      expect(_text(tester, OverlayMarker.baseKey('tools')), 'Base: [Read, Bash]');
      expect(
        _text(tester, OverlayMarker.effectiveKey('tools')),
        'Effective: [] (empty list)',
      );
    });
  });

  group('the marker in the editor node property panel', () {
    const stepNode = EditorNode(
      id: 'step',
      type: DagNodeKind.agent,
      name: 'step',
      contract: 'example-analyse',
    );

    Widget panel({NodeOverlay? overlay}) => _host(SizedBox(
          height: 900,
          child: NodePropertyPanel(
            node: stepNode,
            width: 400,
            onUpdate: (_, {coalesceKey}) {},
            overlay: overlay,
          ),
        ));

    testWidgets('marks a node the overlay changed, naming file, entry, base and effective value',
        (tester) async {
      final overlay =
          NodeOverlay.parseByNode(_fixture()['pipeline_read_ok']['node_overlays'])['step'];

      await tester.pumpWidget(panel(overlay: overlay));

      expect(find.byKey(OverlayMarker.markerKey), findsOneWidget);
      expect(_text(tester, OverlayMarker.fileKey), 'Overlay file: $_overlayFile');
      expect(_text(tester, OverlayMarker.entryKey('tools')), 'Set by tools (pipeline level)');
      expect(_text(tester, OverlayMarker.baseKey('tools')), 'Base: none');
      expect(_text(tester, OverlayMarker.effectiveKey('tools')), 'Effective: [Read, Grep]');
    });

    testWidgets('a node the overlay did not change carries no marker', (tester) async {
      await tester.pumpWidget(panel());

      expect(find.byKey(OverlayMarker.markerKey), findsNothing);
    });

    testWidgets('the Contract tab slice carries no marker', (tester) async {
      final overlay =
          NodeOverlay.parseByNode(_fixture()['pipeline_read_ok']['node_overlays'])['step'];

      await tester.pumpWidget(_host(SizedBox(
        height: 900,
        child: NodePropertyPanel(
          node: stepNode,
          width: 400,
          onUpdate: (_, {coalesceKey}) {},
          overlay: overlay,
          section: NodePropertySection.contract,
        ),
      )));

      expect(find.byKey(OverlayMarker.markerKey), findsNothing);
    });
  });
}
