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

// REQ-UI-109 AC-001: the run monitor Source section offers 'Open skill' for a
// contract-bound agent node and not for an inline-prompt agent.

import 'dart:async';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/demo/demo_nested_run.dart';
import 'package:artalized_ui/src/skills/web_socket_skill_api_service.dart';
import 'package:artalized_ui/src/screens/monitor/monitor_detail_sections.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

Widget _host(DagNode node, {SkillBinding? skillBinding}) {
  return Provider<SkillApiService>.value(
    value: DemoSkillApiService(),
    child: MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => MonitorDetailSections.buildSourceSection(
            context,
            node,
            workspacePath: '/ws',
            skillBinding: skillBinding,
          ),
        ),
      ),
    ),
  );
}

void main() {
  inspectorBindingTests();
  calledPipelineNodeTests();

  testWidgets('contract-bound agent shows Open skill and opens the editor',
      (tester) async {
    await tester.pumpWidget(_host(const DagNode(
      id: 'a',
      label: 'analyse',
      kind: DagNodeKind.agent,
      state: DagNodeState.idle,
      config: NodeConfig(contract: 'analyse'),
    )));
    expect(find.byKey(PipelineMonitorScreen.sourceOpenSkillKey), findsOneWidget);
    await tester.tap(find.byKey(PipelineMonitorScreen.sourceOpenSkillKey));
    await tester.pumpAndSettle();
    final screen =
        tester.widget<SkillEditorScreen>(find.byType(SkillEditorScreen));
    expect(screen.skillRef, 'analyse');
    expect(screen.workspace, '/ws');
  });

  testWidgets(
      'REQ-UI-117: a generated pipeline node opens through the run binding',
      (tester) async {
    const binding = SkillBinding(pipelineId: 'pl-1', bindingProfile: 'mock');
    await tester.pumpWidget(_host(
      const DagNode(
        id: 'check_ready',
        label: 'Phase 1',
        kind: DagNodeKind.agent,
        state: DagNodeState.completed,
        config: NodeConfig(
            contract: 'acme-breakdown.check_ready'),
      ),
      skillBinding: binding,
    ));
    await tester.tap(find.byKey(PipelineMonitorScreen.sourceOpenSkillKey));
    await tester.pumpAndSettle();
    final screen =
        tester.widget<SkillEditorScreen>(find.byType(SkillEditorScreen));
    expect(screen.binding, binding);
    expect(find.byKey(SkillEditorScreen.readOnlyBannerKey), findsOneWidget);
  });

  testWidgets('inline-prompt agent shows no Open skill', (tester) async {
    await tester.pumpWidget(_host(const DagNode(
      id: 'a',
      label: 'analyse',
      kind: DagNodeKind.agent,
      state: DagNodeState.idle,
      config: NodeConfig(hasInlinePrompt: true, prompt: 'x'),
    )));
    expect(find.byKey(PipelineMonitorScreen.sourceInlinePromptKey),
        findsOneWidget);
    expect(find.byKey(PipelineMonitorScreen.sourceOpenSkillKey), findsNothing);
  });

  // REQ-UI-139: a file-sourced agent names its prompt file as Source.
  testWidgets('prompt-file agent shows its prompt_file address',
      (tester) async {
    await tester.pumpWidget(_host(const DagNode(
      id: 'a',
      label: 'analyse',
      kind: DagNodeKind.agent,
      state: DagNodeState.idle,
      config: NodeConfig(promptFile: 'reference:prompts/analyse.md'),
    )));
    expect(find.textContaining('reference:prompts/analyse.md'), findsOneWidget);
    expect(find.byKey(PipelineMonitorScreen.sourceInlinePromptKey),
        findsNothing);
    expect(find.byKey(PipelineMonitorScreen.sourceOpenSkillKey), findsNothing);
  });
}

// REQ-UI-117: the inspector hands the node's contract to the skill editor with
// the pipeline and the profile the selected run executed with.
void inspectorBindingTests() {
  const agent = DagNode(
    id: 'check_ready',
    label: 'Phase 1',
    kind: DagNodeKind.agent,
    state: DagNodeState.completed,
    config: NodeConfig(contract: 'acme-breakdown.check_ready'),
  );

  Future<SkillEditorScreen> openFromInspector(
    WidgetTester tester, {
    PipelineRun? run,
  }) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = DemoPipelineMonitorApiService();
    addTearDown(service.dispose);
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl-acme-breakdown',
    );
    addTearDown(controller.dispose);
    controller.selectedRun = run;
    await tester.pumpWidget(
      Provider<SkillApiService>.value(
        value: DemoSkillApiService(),
        child: MaterialApp(
          home: Scaffold(
            body: MonitorInspector(
              controller: controller,
              service: service,
              node: agent,
              runId: run?.id,
              workspacePath: '/ws',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(MonitorInspector.tabKey('Overview')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(PipelineMonitorScreen.sourceOpenSkillKey));
    await tester.pumpAndSettle();
    return tester.widget<SkillEditorScreen>(find.byType(SkillEditorScreen));
  }

  testWidgets('the inspector sends the run recorded binding profile',
      (tester) async {
    final screen = await openFromInspector(
      tester,
      run: const PipelineRun(
        id: 'r1',
        runNumber: 1,
        branch: 'main',
        status: 'completed',
        startedAt: '2026-01-01T00:00:00Z',
        bindingProfile: 'mock',
      ),
    );
    expect(screen.binding,
        const SkillBinding(pipelineId: 'pl-acme-breakdown', bindingProfile: 'mock'));
  });

  testWidgets('a run with no recorded profile leaves it to the server',
      (tester) async {
    final screen = await openFromInspector(tester);
    expect(screen.binding,
        const SkillBinding(pipelineId: 'pl-acme-breakdown'));
  });
}

// REQ-BUG-031: a node of a called pipeline is resolved through its node run,
// and SOURCE shows the file the server resolved to.
class _RecordingSkillService extends DemoSkillApiService {
  _RecordingSkillService({this.path, this.fail = false, this.gate});

  final String? path;
  final bool fail;
  final Completer<void>? gate;
  final List<SkillBinding?> readBindings = [];

  @override
  Future<SkillDocument> readSkill(
    String workspace,
    String skillRef, {
    SkillBinding? binding,
  }) async {
    readBindings.add(binding);
    await gate?.future;
    if (fail) {
      throw const SkillReadException('not_found', 'Skill not found');
    }
    final document = await super.readSkill(workspace, skillRef, binding: binding);
    return SkillDocument(
      skillRef: document.skillRef,
      content: document.content,
      contentHash: document.contentHash,
      path: path ?? document.path,
      readOnly: document.readOnly,
      readOnlyReason: document.readOnlyReason,
    );
  }
}

class _NestedMonitorService extends DemoPipelineMonitorApiService {
  _NestedMonitorService(this.nodeRunIds);

  final Map<String, String> nodeRunIds;

  @override
  Future<Map<String, String>> getScopedNodeRunIds(
          String runId, String scope) async =>
      nodeRunIds;
}

const _calledNode = DagNode(
  id: 'scan',
  label: 'Scan',
  kind: DagNodeKind.agent,
  state: DagNodeState.completed,
  config: NodeConfig(contract: 'acme-breakdown-create.triage'),
);

const _nestedRun = PipelineRun(
  id: demoNestedRunId,
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
  bindingProfile: 'mock',
);

Future<_RecordingSkillService> _pumpCalledPipelineInspector(
  WidgetTester tester, {
  required Map<String, String> nodeRunIds,
  String? path,
  bool fail = false,
  Completer<void>? gate,
  DagNode node = _calledNode,
}) async {
  tester.view.physicalSize = const Size(900, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final service = _NestedMonitorService(nodeRunIds);
  addTearDown(service.dispose);
  final controller = PipelineMonitorController(
    service: service,
    projectId: 'p1',
    pipelineId: demoNestedPipelineId,
  );
  addTearDown(controller.dispose);
  controller
    ..selectedRun = _nestedRun
    ..dag = demoNestedDag(null);
  await controller.openSubPipeline('review', scope: demoNestedBranchOneScope);
  expect(controller.isInSubPipeline, isTrue);
  final skills = _RecordingSkillService(path: path, fail: fail, gate: gate);
  await tester.pumpWidget(
    Provider<SkillApiService>.value(
      value: skills,
      child: MaterialApp(
        home: Scaffold(
          body: MonitorInspector(
            controller: controller,
            service: service,
            node: node,
            runId: _nestedRun.id,
            workspacePath: '/ws',
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(MonitorInspector.tabKey('Overview')));
  await tester.pumpAndSettle();
  return skills;
}

void calledPipelineNodeTests() {
  const resolvedPath =
      '/home/dev/.config/artalized/generated-packs/acme/nodes/'
      'acme-breakdown-create/triage/context.md';

  testWidgets(
      'REQ-BUG-031: Open skill on a called pipeline node sends the node run',
      (tester) async {
    final skills = await _pumpCalledPipelineInspector(
      tester,
      nodeRunIds: const {'scan': 'nr-scan'},
      path: resolvedPath,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(PipelineMonitorScreen.sourceOpenSkillKey));
    await tester.pumpAndSettle();
    final screen =
        tester.widget<SkillEditorScreen>(find.byType(SkillEditorScreen));
    const expected =
        SkillBinding.nodeRun(runId: demoNestedRunId, nodeRunId: 'nr-scan');
    expect(screen.binding, expected);
    expect(skills.readBindings, everyElement(expected));
  });

  testWidgets(
      'REQ-BUG-031: SOURCE is the contract as declared until the reply, then '
      'the resolved path', (tester) async {
    final gate = Completer<void>();
    await _pumpCalledPipelineInspector(
      tester,
      nodeRunIds: const {'scan': 'nr-scan'},
      path: resolvedPath,
      gate: gate,
    );
    expect(find.byKey(PipelineMonitorScreen.sourceDeclaredKey), findsOneWidget);
    expect(find.text('acme-breakdown-create.triage'), findsWidgets);
    expect(find.byKey(PipelineMonitorScreen.sourceLinkKey), findsNothing);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(PipelineMonitorScreen.sourceDeclaredKey), findsNothing);
    expect(find.text(resolvedPath), findsOneWidget);
    expect(find.textContaining('/ws/acme-breakdown-create'), findsNothing);
  });

  testWidgets(
      'REQ-BUG-031: a failed skill.read keeps the contract as declared',
      (tester) async {
    await _pumpCalledPipelineInspector(
      tester,
      nodeRunIds: const {'scan': 'nr-scan'},
      fail: true,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(PipelineMonitorScreen.sourceDeclaredKey), findsOneWidget);
    expect(find.byKey(PipelineMonitorScreen.sourceLinkKey), findsNothing);
    expect(find.textContaining('/ws/'), findsNothing);
  });

  testWidgets(
      'REQ-BUG-031: a called pipeline node without a node run shows its '
      'contract as declared and offers no Open skill', (tester) async {
    final skills = await _pumpCalledPipelineInspector(
      tester,
      nodeRunIds: const {},
    );
    await tester.pumpAndSettle();
    expect(find.byKey(PipelineMonitorScreen.sourceOpenSkillKey), findsNothing);
    expect(find.byKey(PipelineMonitorScreen.sourceDeclaredKey), findsOneWidget);
    expect(find.byKey(PipelineMonitorScreen.sourceLinkKey), findsNothing);
    expect(skills.readBindings, isEmpty);
  });

  test('REQ-BUG-031: the wire carries run_id and node_run_id, never a pipeline',
      () {
    expect(
      WebSocketSkillApiService.bindingFields(
        const SkillBinding.nodeRun(runId: 'r1', nodeRunId: 'nr1'),
      ),
      {'run_id': 'r1', 'node_run_id': 'nr1'},
    );
    expect(
      WebSocketSkillApiService.bindingFields(
        const SkillBinding(pipelineId: 'pl-1', bindingProfile: 'mock'),
      ),
      {'pipeline_id': 'pl-1', 'binding_profile': 'mock'},
    );
  });

  testWidgets(
      'REQ-BUG-031: a top-level node with a node run sends it, not the pipeline',
      (tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = DemoPipelineMonitorApiService();
    addTearDown(service.dispose);
    final controller = PipelineMonitorController(
      service: service,
      projectId: 'p1',
      pipelineId: 'pl-acme-breakdown',
    )..selectedRun = _nestedRun;
    addTearDown(controller.dispose);
    final skills = _RecordingSkillService();
    await tester.pumpWidget(
      Provider<SkillApiService>.value(
        value: skills,
        child: MaterialApp(
          home: Scaffold(
            body: MonitorInspector(
              controller: controller,
              service: service,
              node: const DagNode(
                id: 'triage',
                label: 'Triage',
                kind: DagNodeKind.agent,
                state: DagNodeState.completed,
                nodeRunId: 'nr-top',
                config: NodeConfig(contract: 'acme-breakdown.triage'),
              ),
              runId: _nestedRun.id,
              workspacePath: '/ws',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(MonitorInspector.tabKey('Overview')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(PipelineMonitorScreen.sourceOpenSkillKey));
    await tester.pumpAndSettle();
    expect(
      tester.widget<SkillEditorScreen>(find.byType(SkillEditorScreen)).binding,
      const SkillBinding.nodeRun(runId: demoNestedRunId, nodeRunId: 'nr-top'),
    );
  });

  test('REQ-BUG-031: node run ids are indexed by the scope of their row', () {
    const run = {
      'id': 'r1',
      'node_runs': [
        {'id': 'nr-top', 'node_id': 'triage', 'variable_scope': 'r1'},
        {
          'id': 'nr-called',
          'node_id': 'uuid-1',
          'short_id': 'triage',
          'variable_scope': 'r1/call-1',
        },
      ],
    };
    expect(parseNodeRunIdsForScope(run, 'r1/call-1'),
        {'triage': 'nr-called', 'uuid-1': 'nr-called'});
    expect(parseNodeRunIdsForScope(run, 'r1'), {'triage': 'nr-top'});
  });
}
