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

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

import 'package:artalized_ui/src/editor/node_property_panel.dart';
import 'package:artalized_ui/src/editor/pipeline_yaml_parser.dart';
import 'package:artalized_ui/src/models/dag_snapshot.dart';
import 'package:artalized_ui/src/models/editor_pipeline.dart';

const String _pipelineYaml = '''
pipeline:
  id: grouped
  groups:
    Unit tests:
      parent: Build
    Build: {}
    Review & verify:
    '- odd: name':
      parent: '2024'
  nodes:
    begin:
      uuid: begin
      type: start
      group: Unit tests
    compile:
      uuid: compile
      type: script
      script: scripts/compile.sh
      group: '- odd: name'
      input:
        upstream_output: \${nodes.begin.output}
    report:
      uuid: report
      type: script
      script: scripts/report.sh
''';

Map _pipelineOf(String yaml) => (loadYaml(yaml) as Map)['pipeline'] as Map;

Map _nodeOf(String yaml, String nodeId) =>
    (_pipelineOf(yaml)['nodes'] as Map)[nodeId] as Map;

EditorPipelineState _parse(String yaml) {
  final result = parsePipelineYaml(yaml);
  expect(result.error, isNull);
  return result.state!;
}

String _saveWithNode(EditorPipelineState state, EditorNode updated) =>
    serializePipelineYaml(
      state.copyWith(
        nodes: [
          for (final node in state.nodes)
            node.id == updated.id ? updated : node,
        ],
      ),
    );

// Enlarges the test surface so the panel's lazy list builds the Group field,
// which follows the type-specific fields, without scrolling.
void _useTallSurface(WidgetTester tester) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(500, 2400);
  addTearDown(tester.view.reset);
}

// Shows the property panel of [nodeId] and returns a reader of the YAML a save
// would write after the edits made so far.
Future<String Function()> _pumpPanel(
  WidgetTester tester,
  EditorPipelineState state,
  String nodeId,
) async {
  _useTallSurface(tester);
  var node = state.nodes.firstWhere((candidate) => candidate.id == nodeId);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => NodePropertyPanel(
            node: node,
            onUpdate: (updated, {coalesceKey}) =>
                setState(() => node = updated),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return () => _saveWithNode(state, node);
}

final Finder _groupField = find.widgetWithText(TextField, 'Group');

void _expectGroupsUnchanged(String savedYaml) {
  expect(
    _pipelineOf(savedYaml)['groups'],
    _pipelineOf(_pipelineYaml)['groups'],
  );
  for (final nodeId in ['begin', 'compile', 'report']) {
    expect(
      _nodeOf(savedYaml, nodeId)['group'],
      _nodeOf(_pipelineYaml, nodeId)['group'],
      reason: nodeId,
    );
  }
}

void main() {
  group('REQ-UI-131 AC-008: groups survive a save', () {
    test('an unedited pipeline keeps every group and the groups block', () {
      final saved = serializePipelineYaml(_parse(_pipelineYaml));

      _expectGroupsUnchanged(saved);
      expect(_nodeOf(saved, 'report').containsKey('group'), isFalse);
    });

    test('an empty groups block stays declared', () {
      final saved = serializePipelineYaml(
        _parse('''
pipeline:
  id: grouped
  groups: {}
  nodes:
    begin:
      uuid: begin
      type: start
'''),
      );

      expect(_pipelineOf(saved)['groups'], isEmpty);
    });

    test('a pipeline without groups gains none', () {
      final saved = serializePipelineYaml(
        _parse('''
pipeline:
  id: flat
  nodes:
    begin:
      uuid: begin
      type: start
'''),
      );

      expect(_pipelineOf(saved).containsKey('groups'), isFalse);
      expect(_nodeOf(saved, 'begin').containsKey('group'), isFalse);
    });

    testWidgets('editing an unrelated field keeps them', (tester) async {
      final save = await _pumpPanel(tester, _parse(_pipelineYaml), 'compile');

      await tester.enterText(
        find.byKey(NodePropertyPanel.nameFieldKey),
        'Compile all',
      );
      final saved = save();

      expect(_nodeOf(saved, 'compile')['name'], 'Compile all');
      _expectGroupsUnchanged(saved);
    });

    testWidgets('a group that is not a string is kept until it is edited', (
      tester,
    ) async {
      final state = _parse(
        _pipelineYaml.replaceAll('group: Unit tests', 'group: [a, 2]'),
      );
      expect(_nodeOf(serializePipelineYaml(state), 'begin')['group'], ['a', 2]);
      final save = await _pumpPanel(tester, state, 'begin');

      await tester.enterText(
        find.byKey(NodePropertyPanel.nameFieldKey),
        'Begin here',
      );
      expect(_nodeOf(save(), 'begin')['group'], ['a', 2]);

      await tester.enterText(_groupField, 'Setup');
      expect(_nodeOf(save(), 'begin')['group'], 'Setup');
    });
  });

  group('REQ-UI-131 AC-008: the Group field', () {
    testWidgets('writes the new name and removes the key when cleared', (
      tester,
    ) async {
      final save = await _pumpPanel(tester, _parse(_pipelineYaml), 'begin');
      expect(
        tester.widget<TextField>(_groupField).controller!.text,
        'Unit tests',
      );

      await tester.enterText(_groupField, 'Setup');
      expect(_nodeOf(save(), 'begin')['group'], 'Setup');

      await tester.enterText(_groupField, '');
      expect(_nodeOf(save(), 'begin').containsKey('group'), isFalse);
    });

    testWidgets('shows the group of a newly selected node', (tester) async {
      final state = _parse(_pipelineYaml);
      await _pumpPanel(tester, state, 'begin');
      await _pumpPanel(tester, state, 'report');

      expect(tester.widget<TextField>(_groupField).controller!.text, isEmpty);
    });

    for (final type in DagNodeKind.values) {
      testWidgets('is offered for a ${type.name} node', (tester) async {
        _useTallSurface(tester);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: NodePropertyPanel(
                node: EditorNode(id: 'node', type: type),
                onUpdate: (updated, {coalesceKey}) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(_groupField, findsOneWidget);
      });
    }
  });
}
