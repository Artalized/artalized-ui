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

// REQ-UI-097 AC-002: every icon-only control under ui/lib/src has a tooltip
// and a semantic label. The sweep walks the shell, the run monitor, the
// pipeline editor and the compact shell and fails on any icon-only control
// missing either.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../integration_test/helpers/fake_pipeline_editor_api_service.dart';
import '../integration_test/helpers/fake_pipeline_monitor_api_service.dart';
import 'support/icon_only_controls.dart';
import 'support/shell_keyboard_harness.dart';

const _nodes = [
  DagNode(
    id: 'start',
    label: 'Start here',
    kind: DagNodeKind.start,
    state: DagNodeState.completed,
  ),
  DagNode(
    id: 'work',
    label: 'Do the work',
    kind: DagNodeKind.agent,
    state: DagNodeState.running,
  ),
];

const _editorConfig = '.artalized/pipelines/sweep.yaml';
const _editorYaml = '''
pipeline:
  id: sweep-pipeline
  next_node_index: 2

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
    work:
      uuid: node-work
      name: Work
      type: agent
      contract: some-contract
      input: start.output
    tidy:
      uuid: node-tidy
      name: Tidy
      type: script
      script: scripts/tidy.sh
      input: work.output
''';

void expectNoViolations(WidgetTester tester) {
  final violations = iconOnlyViolations(tester);
  expect(
    violations,
    isEmpty,
    reason:
        'icon-only controls missing a tooltip or semantic label:\n'
        '${violations.join('\n')}',
  );
}

WorkbenchPageController _tabs(WidgetTester tester) =>
    Provider.of<WorkbenchPageController>(
      tester.element(find.byType(Scaffold).first),
      listen: false,
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  Future<SemanticsHandle> pumpShell(
    WidgetTester tester, {
    Size size = const Size(1440, 900),
    PipelineMonitorApiService Function()? monitorService,
  }) async {
    final handle = tester.ensureSemantics();
    addTearDown(tester.view.reset);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(shellHarness(monitorService: monitorService));
    await tester.pumpAndSettle();
    return handle;
  }

  testWidgets('the shell chrome: rail, sidebar, tab strip, status bar', (
    tester,
  ) async {
    final handle = await pumpShell(tester);

    expectNoViolations(tester);
    handle.dispose();
  });

  testWidgets('the run monitor with its canvas, run header and inspector', (
    tester,
  ) async {
    final handle = await pumpShell(
      tester,
      monitorService: () => FakePipelineMonitorApiService(
        runs: const [keyboardRunningRun],
        dagNodes: _nodes,
      ),
    );
    _tabs(tester).open(
      WorkbenchPage(
        id: WorkbenchPage.idFor(
          kind: WorkbenchPageKind.runMonitor,
          runId: keyboardRunningRun.id,
        ),
        kind: WorkbenchPageKind.runMonitor,
        title: keyboardPipeline.name,
        pipelineId: keyboardPipeline.id,
        runId: keyboardRunningRun.id,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(DagNodeWidget.nodeKey('work')));
    await tester.pumpAndSettle();

    expect(find.byKey(DagNodeWidget.nodeKey('work')), findsOneWidget);
    expectNoViolations(tester);

    // Every inspector tab carries its own controls.
    for (final name in MonitorInspector.tabNames) {
      final tab = find.byKey(MonitorInspector.tabKey(name));
      if (tab.evaluate().isEmpty) continue;
      // The inspector opens at a third of the body, so a tab can sit
      // scrolled out of the tab bar's view; bring it in before tapping it.
      await tester.ensureVisible(tab);
      await tester.tap(tab);
      await tester.pumpAndSettle();
      expectNoViolations(tester);
    }
    handle.dispose();
  });

  testWidgets('the pipeline editor with its canvas and inspector', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(
      MaterialApp(
        home: PipelineEditorScreen(
          project: keyboardProject,
          pipelineConfig: _editorConfig,
          editorService: FakePipelineEditorApiService(
            yamlByPipelineConfig: const {_editorConfig: _editorYaml},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The inspector for each node kind carries its own controls.
    for (final nodeId in ['start', 'node-work', 'node-tidy']) {
      final node = find.byKey(EditorDagCanvas.nodeKey(nodeId));
      expect(node, findsOneWidget, reason: nodeId);
      await tester.tap(node);
      await tester.pumpAndSettle();
      expect(find.byType(EditorRightPanel), findsOneWidget);
      expectNoViolations(tester);
    }
    handle.dispose();
  });

  testWidgets('the compact shell', (tester) async {
    final handle = await pumpShell(tester, size: const Size(400, 800));

    expect(find.byType(CompactShell), findsOneWidget);
    expectNoViolations(tester);
    handle.dispose();
  });

  testWidgets('the sweep itself flags an unlabelled icon-only control', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              IconButton(onPressed: () {}, icon: const Icon(Icons.add)),
              InkWell(onTap: () {}, child: const Icon(Icons.close)),
              IconButton(
                onPressed: () {},
                tooltip: 'Labelled',
                icon: const Icon(Icons.check),
              ),
            ],
          ),
        ),
      ),
    );

    expect(iconOnlyViolations(tester), hasLength(2));
    handle.dispose();
  });
}
