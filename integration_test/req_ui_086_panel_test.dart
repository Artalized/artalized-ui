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

// Integration tests for REQ-UI-086 TC-002:
// The docked launch panel opens beside the pipelines table (never a
// `Dialog`), is capped at 560 dp on a wide viewport, renders an explain
// block derived from the pipeline's YAML, and drops the cap for a full-width
// sheet below the compact breakpoint.

import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_editor_launch_service.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_editor_api_service.dart';
import 'helpers/fake_pipeline_launcher_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import '../test/support/platform_corpus.dart';

const _project = Project(
  id: 'proj-086-panel',
  name: 'Panel Project',
  workspacePath: '/tmp/req-ui-086-panel',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _agentDialogue = Pipeline(
  id: 'agent-dialogue',
  pipelineConfig: '.artalized/pipelines/agent-dialogue.yaml',
  status: 'registered',
);

// A second fixture whose only node besides `start` is a plain script -- no
// `interactive: true`, `hitl` or `review` node -- so the interactivity
// marker's absence is actually exercised rather than assumed.
const _plain = Pipeline(
  id: 'plain',
  pipelineConfig: '.artalized/pipelines/plain.yaml',
  status: 'registered',
);
const _plainYaml = '''
pipeline:
  id: plain
  nodes:
    begin:
      type: start
    step:
      type: script
      script: run.sh
      input: begin.output
''';

Widget _harness({
  required FakePipelineOverviewApiService api,
  required FakePipelineEditorApiService editor,
}) {
  return MultiProvider(
    providers: [
      Provider<PipelineOverviewApiServiceFactory>.value(value: () => api),
      // REQ-UI-111: ProjectOverviewTab reads the shell's controller.
      ChangeNotifierProvider<PipelineOverviewController>(
        create: (_) =>
            PipelineOverviewController(projectId: _project.id, api: api)
              ..initialize(),
      ),
      Provider<EditorLaunchServiceFactory>.value(
        value: () => FakeEditorLaunchService(available: false),
      ),
      Provider<IncidentsApiServiceFactory>.value(
        value: () => FakeIncidentsApiService(),
      ),
      Provider<PipelineApiService>.value(value: FakePipelineApiService()),
      Provider<PipelineEditorApiService>.value(value: editor),
      // A single non-required descriptor keeps the launcher from taking the
      // AC-005 empty-descriptor "trigger immediately" shortcut, which would
      // close the panel before this file's assertions ever run.
      Provider<PipelineLauncherApiService>.value(
        value: FakePipelineLauncherApiService(
          scan: const [
            InputDescriptor(inputId: 'note', label: 'Note', type: InputType.text),
          ],
        ),
      ),
    ],
    child: MaterialApp(home: ProjectOverviewTab(project: _project)),
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    // Alphabetical sort keeps the table on a plain `ListView`; the default
    // manual mode renders via `ReorderableListView`, whose drag-handle
    // gesture wiring is irrelevant to this file and not worth fighting in a
    // test that only needs to tap a row's Run action.
    await PipelineOverviewPreferences().save(
      _project.id,
      const PipelineOverviewState(
        sortMode: PipelineSortMode.alphabetical,
        manualOrder: [],
        showNonInvocable: false,
      ),
    );
  });

  testWidgets(
    'TC-002: docked panel stays beside the table, is capped at 560 dp wide, '
    'renders the explain block, and drops the cap below the compact '
    'breakpoint -- AC-002',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final agentYaml =
          File(platformCorpusPath('demo/pipelines/agent-dialogue.yaml')).readAsStringSync();
      final api = FakePipelineOverviewApiService(
        initialPipelines: const [_agentDialogue],
      );
      final editor = FakePipelineEditorApiService(
        yamlByPipelineConfig: {_agentDialogue.pipelineConfig: agentYaml},
      );
      await tester.pumpWidget(_harness(api: api, editor: editor));
      await tester.pumpAndSettle();

      // Only one pipeline is seeded, so the (otherwise row-shared) Run key
      // resolves to exactly one widget.
      // Invoke Run directly rather than `tester.tap`: the button's own
      // Tooltip reliably wins the geometric hit test at this offset -- a
      // pre-existing widget-testing artifact (unrelated to this task)
      // affecting every direct tap on this row's Run button, also fixed
      // this way in req_ui_034_demo_test.dart and req_ui_064_test.dart.
      tester
          .widget<OutlinedButton>(
            find.byKey(ProjectOverviewTab.runPipelineKey),
          )
          .onPressed!();
      await tester.pumpAndSettle();

      // Docked, not a dialog: the table is still on stage beside the panel.
      expect(
        find.byKey(ProjectOverviewTab.availableListKey),
        findsOneWidget,
      );
      expect(find.byKey(LaunchPanel.panelKey), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);

      // At most 560 dp wide on a wide viewport.
      expect(
        tester.getSize(find.byKey(LaunchPanel.panelKey)).width,
        lessThanOrEqualTo(560),
      );

      // Explain block: summary, node count, interactivity marker, topology.
      final summaryText = tester
          .widget<Text>(find.byKey(LaunchPanel.summaryKey))
          .data;
      expect(summaryText, isNotNull);
      expect(summaryText, isNotEmpty);
      expect(
        tester.widget<Text>(find.byKey(LaunchPanel.nodeCountKey)).data,
        '2 nodes',
      );
      expect(find.byKey(LaunchPanel.interactiveMarkerKey), findsOneWidget);
      expect(find.byKey(LaunchPanel.topologyKey), findsOneWidget);

      // Below the compact breakpoint the same panel drops the 560 cap and
      // renders full-width instead -- the panel stays mounted (its state is
      // keyed on the pipeline, not the viewport), only the constraint
      // around it changes.
      tester.view.physicalSize = const Size(600, 900);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byKey(LaunchPanel.panelKey)).width,
        greaterThan(560),
      );
    },
  );

  testWidgets(
    'TC-002b: the interactivity marker is absent for a pipeline with no '
    'interactive/hitl/review node -- AC-002',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = FakePipelineOverviewApiService(
        initialPipelines: const [_plain],
      );
      final editor = FakePipelineEditorApiService(
        yamlByPipelineConfig: {_plain.pipelineConfig: _plainYaml},
      );
      await tester.pumpWidget(_harness(api: api, editor: editor));
      await tester.pumpAndSettle();

      // Invoke Run directly rather than `tester.tap`: the button's own
      // Tooltip reliably wins the geometric hit test at this offset -- a
      // pre-existing widget-testing artifact (unrelated to this task)
      // affecting every direct tap on this row's Run button, also fixed
      // this way in req_ui_034_demo_test.dart and req_ui_064_test.dart.
      tester
          .widget<OutlinedButton>(
            find.byKey(ProjectOverviewTab.runPipelineKey),
          )
          .onPressed!();
      await tester.pumpAndSettle();

      expect(find.byKey(LaunchPanel.panelKey), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(LaunchPanel.nodeCountKey)).data,
        '2 nodes',
      );
      expect(find.byKey(LaunchPanel.interactiveMarkerKey), findsNothing);
    },
  );
}
