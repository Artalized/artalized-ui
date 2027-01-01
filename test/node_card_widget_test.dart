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
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

// Helper: wraps [widget] in a MaterialApp at the default card width, with
// free height so the card sizes itself to its content.
Widget _wrap(Widget widget) {
  return MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: NodeCardLayout.defaultWidth, child: widget),
      ),
    ),
  );
}

// Helper: builds a NodeCardWidget with the given lines and a neutral colour.
Widget _buildCard({
  required String nodeId,
  required String line1,
  required String line2,
  String line3 = '',
  bool isSelected = false,
}) {
  return _wrap(
    NodeCardWidget(
      key: Key('card-$nodeId'),
      nodeId: nodeId,
      line1: line1,
      line2: line2,
      line3: line3,
      accentColor: Colors.blue,
      isSelected: isSelected,
    ),
  );
}

void main() {
  group('NodeCardWidget rendering', () {
    testWidgets('renders card with author name on Line 1 (AC-001)', (
      tester,
    ) async {
      await tester.pumpWidget(
        _buildCard(
          nodeId: 'n1',
          line1: 'Research',
          line2: 'acme:research',
        ),
      );

      expect(find.text('Research'), findsOneWidget);
    });

    testWidgets('renders card with Type # index fallback on Line 1 (AC-002)', (
      tester,
    ) async {
      await tester.pumpWidget(
        _buildCard(nodeId: 'n2', line1: 'Script #1', line2: 'build.py'),
      );

      expect(find.text('Script #1'), findsOneWidget);
    });

    testWidgets('renders Line 2 text', (tester) async {
      await tester.pumpWidget(
        _buildCard(nodeId: 'n3', line1: 'Build', line2: 'build.py'),
      );

      expect(find.text('build.py'), findsOneWidget);
    });

    testWidgets('Line 3 is visible when non-empty', (tester) async {
      await tester.pumpWidget(
        _buildCard(
          nodeId: 'n4',
          line1: 'Build',
          line2: 'build.py',
          line3: 'interactive: true',
        ),
      );

      expect(find.text('interactive: true'), findsOneWidget);
    });

    testWidgets('Line 3 is absent when empty', (tester) async {
      await tester.pumpWidget(
        _buildCard(nodeId: 'n5', line1: 'Merge', line2: 'merge'),
      );

      // Only line1 and line2 Texts are present; no empty Text widget added.
      expect(find.text(''), findsNothing);
    });

    testWidgets('Line 2 is absent when empty (arch-002)', (tester) async {
      await tester.pumpWidget(
        _buildCard(nodeId: 'n6', line1: 'Merge', line2: ''),
      );

      // No detail-line Text is rendered when the node has no resource.
      expect(find.byKey(NodeCardWidget.line2Key('n6')), findsNothing);
    });
  });

  // ---------------------------------------------------------------------------
  // editorNodeLine2 per-type derivation (Amendment 2: resource alone, the
  // kind label is already shown in the header and is not repeated here).
  // ---------------------------------------------------------------------------
  group('editorNodeLine2 per node type', () {
    test('script node uses script path', () {
      const node = EditorNode(
        id: 'n',
        type: DagNodeKind.script,
        script: 'pipelines/scripts/build.py',
      );
      expect(editorNodeLine2(node), 'pipelines/scripts/build.py');
    });

    test('agent node uses contract name', () {
      const node = EditorNode(
        id: 'n',
        type: DagNodeKind.agent,
        contract: 'acme:research',
      );
      expect(editorNodeLine2(node), 'acme:research');
    });

    // REQ-UI-037 AC-003: inline-prompt agents show a prompt excerpt.
    test('inline-prompt agent node shows prompt excerpt', () {
      const node = EditorNode(
        id: 'n',
        type: DagNodeKind.agent,
        prompt: 'Ask the user which README section needs a rewrite.',
      );
      expect(
        editorNodeLine2(node),
        'prompt: "Ask the user which README section needs a rewrite."',
      );
    });

    test('multi-line prompt flattens to a single-line excerpt', () {
      const node = EditorNode(
        id: 'n',
        type: DagNodeKind.agent,
        prompt: 'First paragraph.\n\nSecond   paragraph with\nwrapped lines.',
      );
      expect(
        editorNodeLine2(node),
        'prompt: "First paragraph. Second paragraph with wrapped lines."',
      );
    });

    test('agent with contract keeps contract on Line 2 over prompt', () {
      const node = EditorNode(
        id: 'n',
        type: DagNodeKind.agent,
        contract: 'acme:research',
        prompt: 'ignored',
      );
      expect(editorNodeLine2(node), 'acme:research');
    });

    // REQ-UI-139: a file-sourced agent shows its prompt file.
    test('prompt-file agent node shows its prompt_file address', () {
      const node = EditorNode(
        id: 'n',
        type: DagNodeKind.agent,
        promptFile: 'reference:prompts/summarise.md',
      );
      expect(editorNodeLine2(node), 'prompt_file: reference:prompts/summarise.md');
    });

    // REQ-UI-139 AC-002: the canvas says so without opening the node.
    test('a node of the removed type names its file and its replacement', () {
      const node = EditorNode(
        id: 'n',
        type: DagNodeKind.agent,
        removedType: removedScriptWithContextType,
        script: 'reference:pipelines/old.prompt.txt',
        model: 'fast',
      );
      expect(editorNodeLine2(node), 'reference:pipelines/old.prompt.txt');
      expect(editorNodeLine3(node),
          'Replaced type: use an agent node with a prompt file');
    });

    test('agent with neither contract nor prompt has no Line 2', () {
      const node = EditorNode(id: 'n', type: DagNodeKind.agent);
      expect(editorNodeLine2(node), '');
    });

    test('agent router node uses contract name', () {
      const node = EditorNode(
        id: 'n',
        type: DagNodeKind.agentRouter,
        contract: 'acme:decide',
      );
      expect(editorNodeLine2(node), 'acme:decide');
    });

    test('watch node uses condition type', () {
      const node = EditorNode(
        id: 'n',
        type: DagNodeKind.watch,
        condition: {'type': 'git_push', 'branch': 'main'},
      );
      expect(editorNodeLine2(node), 'git_push');
    });

    test('pipeline node uses pipelineRef', () {
      const node = EditorNode(
        id: 'n',
        type: DagNodeKind.pipeline,
        pipelineRef: 'sub-pipeline',
      );
      expect(editorNodeLine2(node), 'sub-pipeline');
    });

    test('start node uses run_lane value', () {
      const node = EditorNode(
        id: 'n',
        type: DagNodeKind.start,
        runLane: 'main',
      );
      expect(editorNodeLine2(node), 'main');
    });

    test('fan_out node uses over expression', () {
      const node = EditorNode(
        id: 'n',
        type: DagNodeKind.fanOut,
        items: ['a', 'b', 'c'],
      );
      expect(editorNodeLine2(node), 'over: a, b, c');
    });

    test('dynamic fan_out node uses over: dynamic', () {
      const node = EditorNode(
        id: 'n',
        type: DagNodeKind.fanOut,
        isDynamic: true,
      );
      expect(editorNodeLine2(node), 'over: dynamic');
    });

    test('merge node has no resource — Line 2 is empty', () {
      const node = EditorNode(id: 'n', type: DagNodeKind.merge);
      expect(editorNodeLine2(node), '');
    });

    test('hitl node with no resource has no Line 2', () {
      const node = EditorNode(id: 'n', type: DagNodeKind.hitl);
      expect(editorNodeLine2(node), '');
    });
  });

  // ---------------------------------------------------------------------------
  // editorNodeLine3 config hints (AC-004, editor surface)
  // ---------------------------------------------------------------------------
  group('editorNodeLine3 config hints', () {
    test('agent with model returns model hint', () {
      const node = EditorNode(
        id: 'n',
        type: DagNodeKind.agent,
        model: 'claude-sonnet-4-5',
      );
      expect(editorNodeLine3(node), 'Model: claude-sonnet-4-5');
    });

    test('agent without model returns empty', () {
      const node = EditorNode(id: 'n', type: DagNodeKind.agent);
      expect(editorNodeLine3(node), '');
    });

    test('script with interactive flag returns hint', () {
      const node = EditorNode(
        id: 'n',
        type: DagNodeKind.script,
        interactive: true,
      );
      expect(editorNodeLine3(node), 'Interactive: Yes');
    });

    test('script with stdout outputs returns routes-by hint', () {
      const node = EditorNode(
        id: 'n',
        type: DagNodeKind.script,
        outputs: ScriptOutputs(mode: 'stdout', map: {'pattern': 'pass'}),
      );
      expect(editorNodeLine3(node), 'Routes by: stdout');
    });

    test('fan_out with policy returns policy hint', () {
      const node = EditorNode(
        id: 'n',
        type: DagNodeKind.fanOut,
        fanOutPolicy: 'fail_fast',
      );
      expect(editorNodeLine3(node), 'Policy: fail_fast');
    });

    test('start, watch, merge return empty', () {
      for (final kind in [
        DagNodeKind.start,
        DagNodeKind.watch,
        DagNodeKind.merge,
      ]) {
        final node = EditorNode(id: 'n', type: kind);
        expect(editorNodeLine3(node), '', reason: 'kind: ${kind.name}');
      }
    });
  });

  // ---------------------------------------------------------------------------
  // monitorNodeLine2 / monitorNodeLine3 runtime strings (AC-004, monitor surface)
  // ---------------------------------------------------------------------------
  group('monitor line derivation', () {
    test('monitorNodeLine2 with resource', () {
      const node = DagNode(
        id: 'n',
        label: 'Build',
        kind: DagNodeKind.script,
        state: DagNodeState.running,
        resource: 'build.py',
      );
      expect(monitorNodeLine2(node), 'build.py');
    });

    test('monitorNodeLine2 without resource returns empty', () {
      const node = DagNode(
        id: 'n',
        label: 'Merge',
        kind: DagNodeKind.merge,
        state: DagNodeState.idle,
      );
      expect(monitorNodeLine2(node), '');
    });

    // bug-014: the card subtitle must reflect the node's TRUE kind so it agrees
    // with the interaction panel header, and must suppress the raw script body
    // for interactive (human-gate) nodes.
    test('monitorNodeLine2 interactive script node suppresses resource', () {
      const node = DagNode(
        id: 'n',
        label: 'Approval Gate',
        kind: DagNodeKind.script,
        state: DagNodeState.hitlNeeded,
        interactive: true,
        resource: "printf '{\"prompt\":\"Approve?\"}'",
      );
      // Interactive gate: raw script body suppressed, Line 2 is empty.
      expect(monitorNodeLine2(node), '');
    });

    test('monitorNodeLine2 real hitl node with no resource returns empty', () {
      const node = DagNode(
        id: 'n',
        label: 'Review',
        kind: DagNodeKind.hitl,
        state: DagNodeState.hitlNeeded,
        interactive: true,
      );
      expect(monitorNodeLine2(node), '');
    });

    test('monitorNodeLine2 plain non-interactive script keeps resource', () {
      const node = DagNode(
        id: 'n',
        label: 'Build',
        kind: DagNodeKind.script,
        state: DagNodeState.running,
        resource: 'build.py',
      );
      expect(monitorNodeLine2(node), 'build.py');
    });

    test('monitorNodeLine3 idle returns pending', () {
      const node = DagNode(
        id: 'n',
        label: 'Start',
        kind: DagNodeKind.start,
        state: DagNodeState.idle,
      );
      expect(monitorNodeLine3(node), 'pending');
    });

    test('monitorNodeLine3 running with elapsed', () {
      const node = DagNode(
        id: 'n',
        label: 'Build',
        kind: DagNodeKind.script,
        state: DagNodeState.running,
        elapsedSeconds: 3.1,
      );
      expect(monitorNodeLine3(node), 'running · 3.1s');
    });

    test('monitorNodeLine3 completed with elapsed', () {
      const node = DagNode(
        id: 'n',
        label: 'Research',
        kind: DagNodeKind.agent,
        state: DagNodeState.completed,
        elapsedSeconds: 0.8,
      );
      expect(monitorNodeLine3(node), 'succeeded · 0.8s');
    });

    test('monitorNodeLine3 failed with exit code and elapsed', () {
      const node = DagNode(
        id: 'n',
        label: 'Build',
        kind: DagNodeKind.script,
        state: DagNodeState.failed,
        exitCode: 2,
        elapsedSeconds: 1.4,
      );
      expect(monitorNodeLine3(node), 'failed · exit 2 · 1.4s');
    });

    test(
      'monitorNodeLine3 hitlNeeded matches the shared status word (AC-001)',
      () {
        const node = DagNode(
          id: 'n',
          label: 'Review',
          kind: DagNodeKind.hitl,
          state: DagNodeState.hitlNeeded,
        );
        expect(monitorNodeLine3(node), 'waiting for you');
      },
    );

    // REQ-EXTENSION-026 AC-001: a retried node's monitor card shows its
    // current attempt out of the declared ceiling, rather than collapsing to
    // the latest attempt with no indication a retry ever happened.
    test('monitorNodeLine3 appends attempt suffix for a retried node', () {
      const node = DagNode(
        id: 'n',
        label: 'Decide',
        kind: DagNodeKind.agent,
        state: DagNodeState.running,
        attempt: 2,
        maxRetries: 2,
      );
      expect(monitorNodeLine3(node), 'running · attempt 2 of 3');
    });

    test('monitorAttemptSuffix is empty for a node with no retry', () {
      const node = DagNode(
        id: 'n',
        label: 'Decide',
        kind: DagNodeKind.agent,
        state: DagNodeState.running,
      );
      expect(monitorAttemptSuffix(node), '');
    });

    test('monitorWatchLine3 idle watch returns armed', () {
      const node = DagNode(
        id: 'n',
        label: 'Watch',
        kind: DagNodeKind.watch,
        state: DagNodeState.idle,
      );
      expect(monitorWatchLine3(node), 'armed');
    });

    test('monitorWatchLine3 running watch returns firing', () {
      const node = DagNode(
        id: 'n',
        label: 'Watch',
        kind: DagNodeKind.watch,
        state: DagNodeState.running,
      );
      expect(monitorWatchLine3(node), 'firing');
    });

    test('monitorWatchLine3 non-watch node returns null', () {
      const node = DagNode(
        id: 'n',
        label: 'Script',
        kind: DagNodeKind.script,
        state: DagNodeState.running,
      );
      expect(monitorWatchLine3(node), isNull);
    });

    test('Line 3 differs between editor and monitor for same script node', () {
      const editorNode = EditorNode(
        id: 'n',
        type: DagNodeKind.script,
        script: 'build.py',
        outputs: ScriptOutputs(mode: 'stdout', map: {'pattern': 'pass'}),
      );
      const monitorNode = DagNode(
        id: 'n',
        label: 'Build',
        kind: DagNodeKind.script,
        state: DagNodeState.running,
        resource: 'build.py',
        elapsedSeconds: 5.0,
      );

      final editorLine3 = editorNodeLine3(editorNode);
      final monitorLine3 = monitorNodeLine3(monitorNode);

      expect(editorLine3, 'Routes by: stdout');
      expect(monitorLine3, 'running · 5.0s');
      expect(editorLine3, isNot(equals(monitorLine3)));
    });
  });

  // ---------------------------------------------------------------------------
  // Fan-out branch per-instance label (AC-007)
  // ---------------------------------------------------------------------------
  group('fan-out branch label', () {
    testWidgets('fan-out card with branch context on Line 1', (tester) async {
      const label = 'Review One [file=a.py]';
      await tester.pumpWidget(
        _buildCard(
          nodeId: 'fanout-1',
          line1: label,
          line2: 'fan_out · over: a.py, b.py',
        ),
      );

      expect(find.text(label), findsOneWidget);
    });
  });

  // ---------------------------------------------------------------------------
  // Kind outline, chip and selection ring (REQ-UI-090 option I)
  // ---------------------------------------------------------------------------
  group('kind outline, chip and accent selection ring', () {
    BoxDecoration cardOutline(WidgetTester tester) {
      final container = tester.widget<Container>(
        find.byWidgetPredicate(
          (widget) =>
              widget is Container &&
              widget.foregroundDecoration is BoxDecoration &&
              (widget.foregroundDecoration as BoxDecoration).border != null,
        ),
      );
      return container.foregroundDecoration as BoxDecoration;
    }

    Widget card({required Color kind, required bool selected}) => _wrap(
      Theme(
        data: ThemeData.dark().copyWith(extensions: [AppTokens.dark]),
        child: NodeCardWidget(
          nodeId: 'n',
          line1: 'Build',
          line2: 'script',
          line3: '',
          accentColor: kind,
          isSelected: selected,
          leadingIcon: Icons.code,
        ),
      ),
    );

    testWidgets('outline is a solid 2px stroke in the kind colour', (
      tester,
    ) async {
      await tester.pumpWidget(card(kind: Colors.green, selected: false));
      final side = cardOutline(tester).border!.top;
      expect(side.color, Colors.green);
      expect(side.width, NodeCardWidget.kindOutlineWidth);
      expect(side.width, 2.0);
    });

    testWidgets('selection keeps the kind outline and adds an accent ring '
        'outside it, identical for every kind', (tester) async {
      final accent = AppTokens.dark.colors.accent;
      Color ringColor() =>
          ((tester
                              .widget<Container>(
                                find.byKey(
                                  NodeCardWidget.selectionRingKey('n'),
                                ),
                              )
                              .decoration
                          as BoxDecoration)
                      .border
                  as Border)
              .top
              .color;

      await tester.pumpWidget(card(kind: Colors.green, selected: true));
      expect(cardOutline(tester).border!.top.color, Colors.green);
      final greenRing = ringColor();

      await tester.pumpWidget(card(kind: Colors.purple, selected: true));
      expect(cardOutline(tester).border!.top.color, Colors.purple);
      expect(ringColor(), accent);
      expect(greenRing, accent);
    });

    testWidgets('no selection ring when unselected', (tester) async {
      await tester.pumpWidget(card(kind: Colors.green, selected: false));
      expect(find.byKey(NodeCardWidget.selectionRingKey('n')), findsNothing);
    });

    testWidgets('card background is neutral card, with no stripe or fill', (
      tester,
    ) async {
      await tester.pumpWidget(card(kind: Colors.green, selected: false));
      final outline = cardOutline(tester);
      expect(
        tester
            .widgetList<Container>(find.byType(Container))
            .where((c) => c.color == Colors.green),
        isEmpty,
        reason: 'the kind colour must not fill any part of the card',
      );
      final body = tester.widget<Container>(
        find.byWidgetPredicate(
          (w) => w is Container && w.foregroundDecoration == outline,
        ),
      );
      expect(
        (body.decoration as BoxDecoration).color,
        AppTokens.dark.colors.card,
      );
    });

    testWidgets('kind chip is solid kind colour with a card-coloured glyph', (
      tester,
    ) async {
      await tester.pumpWidget(card(kind: Colors.green, selected: false));
      final chip = tester.widget<Container>(
        find.byKey(NodeCardWidget.kindChipKey('n')),
      );
      expect((chip.decoration as BoxDecoration).color, Colors.green);
      expect(
        tester.widget<Icon>(find.byIcon(Icons.code)).color,
        AppTokens.dark.colors.card,
      );
    });
  });

  // ---------------------------------------------------------------------------
  // Wrapping details and content-driven height (REQ-UI-090 card layout)
  // ---------------------------------------------------------------------------
  group('wrapping details and content-driven height', () {
    // Fits the three-line detail cap even in the test font, whose glyphs
    // are a full em wide, while still needing more than one line.
    const longScript = 'script · ./build.sh --target linux';

    testWidgets('a long script resource wraps onto multiple lines instead of '
        'being ellipsized', (tester) async {
      await tester.pumpWidget(
        _buildCard(nodeId: 'wrap', line1: 'Build', line2: longScript),
      );

      final line2 = find.byKey(NodeCardWidget.line2Key('wrap'));
      final paragraph = tester.renderObject<RenderParagraph>(line2);
      final lineHeight = tester
          .renderObject<RenderParagraph>(
            find.byKey(NodeCardWidget.line1Key('wrap')),
          )
          .size
          .height;
      expect(
        paragraph.size.height,
        greaterThan(lineHeight * 1.5),
        reason: 'the resource must wrap onto a second line',
      );
      expect(
        paragraph.didExceedMaxLines,
        isFalse,
        reason: 'text within the detail cap is shown in full, not ellipsized',
      );
      expect(
        find.ancestor(of: line2, matching: find.byType(Tooltip)),
        findsNothing,
        reason: 'no tooltip is needed when nothing is hidden',
      );
    });

    testWidgets('details beyond the line cap ellipsize and gain a tooltip', (
      tester,
    ) async {
      final hugeCommand = 'script · ${List.filled(40, 'arg').join(' ')}';
      await tester.pumpWidget(
        _buildCard(nodeId: 'cap', line1: 'Build', line2: hugeCommand),
      );

      final line2 = find.byKey(NodeCardWidget.line2Key('cap'));
      expect(
        tester.widget<Text>(line2).maxLines,
        NodeCardLayout.detailMaxLines,
      );
      expect(
        tester.renderObject<RenderParagraph>(line2).didExceedMaxLines,
        isTrue,
      );
      expect(
        find.ancestor(of: line2, matching: find.byType(Tooltip)),
        findsOneWidget,
      );
    });

    testWidgets('the title wraps to two lines', (tester) async {
      await tester.pumpWidget(
        _buildCard(
          nodeId: 'title',
          line1: 'Summarize changed files',
          line2: 'agent',
        ),
      );
      final title = find.byKey(NodeCardWidget.line1Key('title'));
      expect(tester.widget<Text>(title).maxLines, NodeCardLayout.titleMaxLines);
      expect(
        tester.renderObject<RenderParagraph>(title).didExceedMaxLines,
        isFalse,
      );
    });

    testWidgets('measureHeight predicts the rendered card height, and a '
        'wrapped card is taller than a short one', (tester) async {
      Future<(double, double)> measure(String line2, String line3) async {
        late BuildContext captured;
        await tester.pumpWidget(
          _wrap(
            Builder(
              builder: (context) {
                captured = context;
                return NodeCardWidget(
                  key: const Key('measured'),
                  line1: 'Build',
                  line2: line2,
                  line3: line3,
                  accentColor: Colors.blue,
                  kindLabel: 'script',
                  leadingIcon: Icons.code,
                );
              },
            ),
          ),
        );
        final predicted = NodeCardLayout.measureHeight(
          captured,
          width: NodeCardLayout.defaultWidth,
          line1: 'Build',
          line2: line2,
          line3: line3,
        );
        final rendered = tester.getSize(find.byKey(const Key('measured')));
        return (predicted, rendered.height);
      }

      final (shortPredicted, shortRendered) = await measure('script', '');
      expect(shortPredicted, moreOrLessEquals(shortRendered, epsilon: 1.0));

      final (longPredicted, longRendered) = await measure(
        longScript,
        'failed · exit 2 · 12.5s',
      );
      expect(longPredicted, moreOrLessEquals(longRendered, epsilon: 1.0));
      expect(longRendered, greaterThan(shortRendered));

      // arch-002: a resource-less node has no Line 2 at all. The prediction
      // must omit the detail line's height too, or every resource-less node
      // renders shorter than predicted.
      final (noLine2Predicted, noLine2Rendered) = await measure('', '');
      expect(
        noLine2Predicted,
        moreOrLessEquals(noLine2Rendered, epsilon: 1.0),
      );
      expect(noLine2Rendered, lessThan(shortRendered));
    });
  });
}
