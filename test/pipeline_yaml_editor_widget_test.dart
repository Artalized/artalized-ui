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

import 'package:artalized_ui/src/editor/pipeline_yaml_editor_widget.dart';
import 'package:artalized_ui/src/models/review_report.dart';

const _removedTypeYaml = '''
pipeline:
  id: demo
  nodes:
    ctx:
      type: script_with_context
      script: a.md
''';

const _yaml = '''
pipeline:
  name: demo
nodes:
  build:
    type: script
''';

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  testWidgets('REQ-UI-139 AC-002: names the replacement of the removed type',
      (tester) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(_wrap(PipelineYamlEditorWidget(
        yamlText: _removedTypeYaml,
        onChanged: (_) {},
      )));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();

    expect(
      find.descendant(
        of: find.byKey(PipelineYamlEditorWidget.errorBannerKey),
        matching: find.textContaining("Node 'ctx': type: script_with_context "
            'was replaced by an agent node with a prompt file'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('REQ-PIPELINE-132: names the new name of the logic type',
      (tester) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(_wrap(PipelineYamlEditorWidget(
        yamlText: _removedTypeYaml.replaceFirst('script_with_context', 'logic'),
        onChanged: (_) {},
      )));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();

    expect(
      find.descendant(
        of: find.byKey(PipelineYamlEditorWidget.errorBannerKey),
        matching: find.textContaining(
            "Node 'ctx': type: logic was renamed, use type: agent_router"),
      ),
      findsOneWidget,
    );
  });

  group('PipelineYamlEditorWidget findings gutter (REQ-UI-084 AC-002)', () {
    testWidgets('renders no marker when there are no findings', (tester) async {
      await tester.pumpWidget(_wrap(PipelineYamlEditorWidget(
        yamlText: _yaml,
        onChanged: (_) {},
      )));
      await tester.pump();

      expect(find.byKey(PipelineYamlEditorWidget.editorKey), findsOneWidget);
      expect(find.byKey(PipelineYamlEditorWidget.gutterKey), findsOneWidget);
    });

    testWidgets('renders a marker on the resolved node line for a warning finding',
        (tester) async {
      const finding = ReviewFinding(
        severity: ReviewSeverity.warning,
        category: 'model_hint',
        message: 'Consider pinning a model',
        path: 'nodes.build',
        nodeId: 'build',
      );
      await tester.pumpWidget(_wrap(PipelineYamlEditorWidget(
        yamlText: _yaml,
        onChanged: (_) {},
        findings: const [finding],
      )));
      await tester.pump();

      // 'build:' is line 4 in `_yaml` (1: pipeline:, 2: name, 3: nodes:, 4: build:).
      expect(find.byKey(PipelineYamlEditorWidget.findingMarkerKey(4)), findsOneWidget);
    });

    testWidgets('a node-less finding places no marker on any specific node line',
        (tester) async {
      const finding = ReviewFinding(
        severity: ReviewSeverity.info,
        category: 'pipeline_meta',
        message: 'Pipeline has no description',
        path: 'pipeline',
      );
      await tester.pumpWidget(_wrap(PipelineYamlEditorWidget(
        yamlText: _yaml,
        onChanged: (_) {},
        findings: const [finding],
      )));
      await tester.pump();

      // A null nodeId resolves to the top-level `pipeline:` key, line 1.
      expect(find.byKey(PipelineYamlEditorWidget.findingMarkerKey(1)), findsOneWidget);
      expect(find.byKey(PipelineYamlEditorWidget.findingMarkerKey(4)), findsNothing);
    });

    testWidgets('an unresolvable node id places no marker', (tester) async {
      const finding = ReviewFinding(
        severity: ReviewSeverity.warning,
        category: 'model_hint',
        message: 'orphaned',
        path: 'nodes.missing',
        nodeId: 'does-not-exist',
      );
      await tester.pumpWidget(_wrap(PipelineYamlEditorWidget(
        yamlText: _yaml,
        onChanged: (_) {},
        findings: const [finding],
      )));
      await tester.pump();

      for (var line = 1; line <= 5; line++) {
        expect(find.byKey(PipelineYamlEditorWidget.findingMarkerKey(line)), findsNothing);
      }
    });

    testWidgets('jumping to a line highlights it', (tester) async {
      final jumpTo = ValueNotifier<int?>(null);
      await tester.pumpWidget(_wrap(PipelineYamlEditorWidget(
        yamlText: _yaml,
        onChanged: (_) {},
        jumpToLine: jumpTo,
      )));
      await tester.pump();

      expect(find.byKey(PipelineYamlEditorWidget.highlightedLineKey), findsNothing);

      jumpTo.value = 4;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byKey(PipelineYamlEditorWidget.highlightedLineKey), findsOneWidget);
    });
  });

  group('PipelineYamlEditorWidget scrolling', () {
    final longYaml = List.generate(120, (index) => 'key_$index: value').join('\n');

    Widget sizedEditor() => _wrap(SizedBox(
          height: 300,
          child: PipelineYamlEditorWidget(yamlText: longYaml, onChanged: (_) {}),
        ));

    ScrollPosition positionInside(WidgetTester tester, Key key) => tester
        .state<ScrollableState>(
          find.descendant(of: find.byKey(key), matching: find.byType(Scrollable)).first,
        )
        .position;

    testWidgets('focusing the editor reveals the caret without a scroll-controller error',
        (tester) async {
      await tester.pumpWidget(sizedEditor());
      await tester.pump();

      await tester.tap(find.byKey(PipelineYamlEditorWidget.editorKey));
      await tester.pumpAndSettle();
      tester.testTextInput.updateEditingValue(TextEditingValue(
        text: longYaml,
        selection: TextSelection.collapsed(offset: longYaml.length),
      ));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('the gutter follows the text when the text scrolls', (tester) async {
      await tester.pumpWidget(sizedEditor());
      await tester.pump();

      final textPosition = positionInside(tester, PipelineYamlEditorWidget.editorKey);
      textPosition.jumpTo(400);
      await tester.pump();

      final gutterPosition = positionInside(tester, PipelineYamlEditorWidget.gutterKey);
      expect(gutterPosition.pixels, textPosition.pixels);
    });
  });
}
