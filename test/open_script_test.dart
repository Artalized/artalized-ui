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

// REQ-UI-118 AC-001 / AC-004: an Open script button on a script node, and an
// Open prompt file button on an agent node with a `prompt_file:`
// (REQ-UI-139), in the editor's property panel and the run monitor's node
// detail, open a read-only viewer; an inline script body, a missing workspace or
// a missing service offers nothing to open.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

Widget _panelHost(
  EditorNode node, {
  String? workspace = '/ws',
  bool withService = true,
  bool readOnly = false,
}) {
  final panel = MaterialApp(
    home: Scaffold(
      body: NodePropertyPanel(
        node: node,
        onUpdate: (_, {coalesceKey}) {},
        skillWorkspacePath: workspace,
        readOnly: readOnly,
      ),
    ),
  );
  return withService
      ? Provider<ScriptApiService>.value(
          value: DemoScriptApiService(),
          child: panel,
        )
      : panel;
}

Widget _sourceHost(DagNode node, {bool withService = true}) {
  final app = MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: Builder(
          builder: (context) => MonitorDetailSections.buildSourceSection(
            context,
            node,
            workspacePath: '/ws',
          ),
        ),
      ),
    ),
  );
  return withService
      ? Provider<ScriptApiService>.value(
          value: DemoScriptApiService(),
          child: app,
        )
      : app;
}

DagNode _monitorScriptNode(String script, {DagNodeKind? kind}) => DagNode(
  id: 'deploy',
  label: 'Deploy',
  kind: kind ?? DagNodeKind.script,
  state: DagNodeState.completed,
  config: NodeConfig(script: script),
);

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  Future<void> sizeView(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1400, 1400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  group('node property panel', () {
    testWidgets('a script node with a file reference opens the viewer', (
      tester,
    ) async {
      await sizeView(tester);
      await tester.pumpWidget(
        _panelHost(
          const EditorNode(
            id: 's',
            type: DagNodeKind.script,
            script: 'reference:scripts/flaky-deploy.sh',
          ),
        ),
      );

      expect(find.byKey(NodePropertyPanel.openScriptKey), findsOneWidget);
      await tester.tap(find.byKey(NodePropertyPanel.openScriptKey));
      await tester.pumpAndSettle();

      final screen = tester.widget<ScriptViewerScreen>(
        find.byType(ScriptViewerScreen),
      );
      expect(screen.scriptRef, 'reference:scripts/flaky-deploy.sh');
      expect(screen.workspace, '/ws');
      expect(find.byKey(ScriptViewerScreen.contentKey), findsOneWidget);
    });

    testWidgets('an agent node with a prompt file opens the same viewer', (
      tester,
    ) async {
      await sizeView(tester);
      await tester.pumpWidget(
        _panelHost(
          const EditorNode(
            id: 'c',
            type: DagNodeKind.agent,
            promptFile:
                'reference:pipelines/example-agent-prompt-file.prompt.md',
          ),
        ),
      );

      expect(find.text('Open prompt file'), findsOneWidget);
      await tester.tap(find.byKey(NodePropertyPanel.openScriptKey));
      await tester.pumpAndSettle();

      final screen = tester.widget<ScriptViewerScreen>(
        find.byType(ScriptViewerScreen),
      );
      expect(
        screen.scriptRef,
        'reference:pipelines/example-agent-prompt-file.prompt.md',
      );
      expect(screen.isPromptFile, isTrue);
      expect(find.textContaining('This prompt file belongs to'), findsOneWidget);
    });

    testWidgets('an inline script body offers nothing to open', (tester) async {
      await sizeView(tester);
      await tester.pumpWidget(
        _panelHost(
          const EditorNode(
            id: 's',
            type: DagNodeKind.script,
            script: 'echo "hello"',
          ),
        ),
      );

      expect(find.byKey(NodePropertyPanel.openScriptKey), findsNothing);
      expect(find.text('echo "hello"'), findsOneWidget);
    });

    testWidgets('typing a file reference reveals the button', (tester) async {
      await sizeView(tester);
      await tester.pumpWidget(
        _panelHost(
          const EditorNode(
            id: 's',
            type: DagNodeKind.script,
            script: 'echo hi',
          ),
        ),
      );
      expect(find.byKey(NodePropertyPanel.openScriptKey), findsNothing);

      await tester.enterText(
        find.widgetWithText(TextField, 'echo hi'),
        'scripts/run.sh',
      );
      await tester.pump();

      expect(find.byKey(NodePropertyPanel.openScriptKey), findsOneWidget);
    });

    testWidgets('no workspace, no service and no script show no button', (
      tester,
    ) async {
      await sizeView(tester);
      const node = EditorNode(
        id: 's',
        type: DagNodeKind.script,
        script: 'scripts/run.sh',
      );
      await tester.pumpWidget(_panelHost(node, workspace: null));
      expect(find.byKey(NodePropertyPanel.openScriptKey), findsNothing);

      await tester.pumpWidget(_panelHost(node, withService: false));
      expect(find.byKey(NodePropertyPanel.openScriptKey), findsNothing);

      await tester.pumpWidget(
        _panelHost(const EditorNode(id: 's', type: DagNodeKind.script)),
      );
      expect(find.byKey(NodePropertyPanel.openScriptKey), findsNothing);
    });

    testWidgets('a read-only panel still opens the viewer but edits nothing', (
      tester,
    ) async {
      await sizeView(tester);
      await tester.pumpWidget(
        _panelHost(
          const EditorNode(
            id: 's',
            type: DagNodeKind.script,
            script: 'reference:scripts/flaky-deploy.sh',
          ),
          readOnly: true,
        ),
      );

      await tester.tap(find.byKey(NodePropertyPanel.openScriptKey));
      await tester.pumpAndSettle();
      expect(find.byType(ScriptViewerScreen), findsOneWidget);

      Navigator.of(tester.element(find.byType(ScriptViewerScreen))).pop();
      await tester.pumpAndSettle();
      final absorbing = find.byWidgetPredicate(
        (widget) => widget is AbsorbPointer && widget.absorbing,
      );
      final scriptField = find.widgetWithText(
        TextField,
        'reference:scripts/flaky-deploy.sh',
      );
      expect(find.ancestor(of: scriptField, matching: absorbing), findsWidgets);
      expect(
        find.ancestor(
          of: find.byKey(NodePropertyPanel.openScriptKey),
          matching: absorbing,
        ),
        findsNothing,
      );
    });

    testWidgets('a node with no script has no Open script button', (
      tester,
    ) async {
      await sizeView(tester);
      await tester.pumpWidget(
        _panelHost(
          const EditorNode(
            id: 'a',
            type: DagNodeKind.agent,
            contract: 'analyse',
          ),
        ),
      );

      expect(find.byKey(NodePropertyPanel.openScriptKey), findsNothing);
    });
  });

  group('run monitor node detail', () {
    testWidgets('a script node with a file reference opens the viewer', (
      tester,
    ) async {
      await tester.pumpWidget(
        _sourceHost(_monitorScriptNode('demo/scripts/flat_check.py')),
      );

      expect(
        find.byKey(PipelineMonitorScreen.sourceOpenScriptKey),
        findsOneWidget,
      );
      await tester.tap(find.byKey(PipelineMonitorScreen.sourceOpenScriptKey));
      await tester.pumpAndSettle();

      final screen = tester.widget<ScriptViewerScreen>(
        find.byType(ScriptViewerScreen),
      );
      expect(screen.scriptRef, 'demo/scripts/flat_check.py');
      expect(screen.workspace, '/ws');
    });

    testWidgets('an agent node with a prompt file opens it', (tester) async {
      await tester.pumpWidget(
        _sourceHost(
          const DagNode(
            id: 'a',
            label: 'Summarise',
            kind: DagNodeKind.agent,
            state: DagNodeState.completed,
            config: NodeConfig(
              contract: 'summarise',
              promptFile: 'reference:pipelines/summarise.prompt.md',
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open prompt file'));
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<ScriptViewerScreen>(find.byType(ScriptViewerScreen))
            .scriptRef,
        'reference:pipelines/summarise.prompt.md',
      );
    });

    testWidgets('a run recorded as script_with_context still opens its file', (
      tester,
    ) async {
      final node = DagNode.fromJson(const {
        'id': 'contextual',
        'kind': 'script_with_context',
        'state': 'completed',
        'resource': 'reference:pipelines/old.prompt.txt',
        'config': {'script': 'reference:pipelines/old.prompt.txt'},
      });

      expect(node.kind, DagNodeKind.agent);
      await tester.pumpWidget(_sourceHost(node));

      expect(find.text('Open prompt file'), findsOneWidget);
      // REQ-UI-139 AC-003: the address reads as declared, not joined to the
      // workspace, and opens the viewer itself.
      await tester.tap(find.text('reference:pipelines/old.prompt.txt'));
      await tester.pumpAndSettle();
      final screen = tester.widget<ScriptViewerScreen>(
        find.byType(ScriptViewerScreen),
      );
      expect(screen.scriptRef, 'reference:pipelines/old.prompt.txt');
      expect(screen.isPromptFile, isTrue);
    });

    testWidgets('a file-sourced agent shows its address as its prompt file', (
      tester,
    ) async {
      const address = 'reference:pipelines/summarise.prompt.md';
      const node = DagNode(
        id: 'a',
        label: 'Summarise',
        kind: DagNodeKind.agent,
        state: DagNodeState.completed,
        resource: address,
        config: NodeConfig(promptFile: address),
      );
      await tester.pumpWidget(_sourceHost(node));

      await tester.tap(find.text(address));
      await tester.pumpAndSettle();
      expect(find.byType(ScriptViewerScreen), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: Scaffold(
            body: Builder(
              builder: (context) =>
                  MonitorDetailSections.buildConfigurationSection(
                    context,
                    node,
                  ),
            ),
          ),
        ),
      );
      expect(find.text('Prompt file: $address'), findsOneWidget);
      expect(find.textContaining('Skill:'), findsNothing);
    });

    testWidgets('an inline script body shows no Open script', (tester) async {
      await tester.pumpWidget(
        _sourceHost(_monitorScriptNode('echo "[demo] deploy"')),
      );

      expect(
        find.byKey(PipelineMonitorScreen.sourceOpenScriptKey),
        findsNothing,
      );
    });

    testWidgets('no script service shows no Open script', (tester) async {
      await tester.pumpWidget(
        _sourceHost(
          _monitorScriptNode('scripts/deploy.py'),
          withService: false,
        ),
      );

      expect(
        find.byKey(PipelineMonitorScreen.sourceOpenScriptKey),
        findsNothing,
      );
    });

    testWidgets('an agent node shows no Open script', (tester) async {
      await tester.pumpWidget(
        _sourceHost(
          const DagNode(
            id: 'a',
            label: 'analyse',
            kind: DagNodeKind.agent,
            state: DagNodeState.idle,
            config: NodeConfig(contract: 'analyse'),
          ),
        ),
      );

      expect(
        find.byKey(PipelineMonitorScreen.sourceOpenScriptKey),
        findsNothing,
      );
    });
  });
}
