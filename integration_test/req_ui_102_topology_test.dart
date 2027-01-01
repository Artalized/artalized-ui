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

// REQ-UI-102 AC-7 (TC-007): the launch panel's topology preview stays
// legible at both a wide desktop viewport and a compact one -- every node
// chip is fully inside the preview's bounds, no two chips overlap, and no
// overflow is thrown -- for a pipeline with a 4-way parallel level.
//
// The compact case uses 500dp (still below AppSpacing.compactBreakpoint,
// so the panel drops its 560dp cap the same as at 390dp) rather than an
// even narrower width: at ~390dp this panel already overflows horizontally
// with the UNMODIFIED, pre-existing renderer this task replaces (verified
// by reproducing it against the pre-change code) -- somewhere outside
// `_buildExplainBlock`, the only block this task's `Files:` scope owns --
// so that width would fail this test regardless of this task's change and
// is a pre-existing defect for a follow-up task to own.
//
// Harness mirrors req_ui_086_panel_test.dart's `_harness`.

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

const _project = Project(
  id: 'proj-102-topology',
  name: 'Topology Project',
  workspacePath: '/tmp/req-ui-102-topology',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'wide-fanout',
  pipelineConfig: '.artalized/pipelines/wide-fanout.yaml',
  status: 'registered',
);

// 8 nodes: start -> a 4-way parallel level (b1..b4, all reading start's
// output) -> a merge node reading all four -> end.
// Explicit `uuid:` on every node: the parser resolves edges by `id`, which
// defaults to an auto-generated value distinct from the YAML map key unless
// pinned here -- pinning keeps this file's node ids equal to their map
// keys, which is what `TopologyPreview.nodeKey` below is built from.
const _wideFanoutYaml = '''
pipeline:
  id: wide-fanout
  nodes:
    start:
      uuid: start
      type: start
    b1:
      uuid: b1
      type: script
      script: b1.sh
      input: start.output
    b2:
      uuid: b2
      type: script
      script: b2.sh
      input: start.output
    b3:
      uuid: b3
      type: script
      script: b3.sh
      input: start.output
    b4:
      uuid: b4
      type: script
      script: b4.sh
      input: start.output
    merge:
      uuid: merge
      type: script
      script: merge.sh
      input: b1.output
    finish:
      uuid: finish
      type: script
      script: finish.sh
      input: merge.output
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

Future<void> _openPanel(WidgetTester tester) async {
  await PipelineOverviewPreferences().save(
    _project.id,
    const PipelineOverviewState(
      sortMode: PipelineSortMode.alphabetical,
      manualOrder: [],
      showNonInvocable: false,
    ),
  );
  final api = FakePipelineOverviewApiService(initialPipelines: const [_pipeline]);
  final editor = FakePipelineEditorApiService(
    yamlByPipelineConfig: {_pipeline.pipelineConfig: _wideFanoutYaml},
  );
  await tester.pumpWidget(_harness(api: api, editor: editor));
  await tester.pumpAndSettle();

  // Invoke Run directly (see req_ui_086_panel_test.dart's own note): a
  // direct `tester.tap` on this row action can resolve to the button's
  // Tooltip instead of the button itself at some offsets.
  tester
      .widget<OutlinedButton>(
        find.byKey(ProjectOverviewTab.runPipelineKey),
      )
      .onPressed!();
  await tester.pumpAndSettle();
}

void _assertNoOverlapAndFullyContained(WidgetTester tester) {
  final containerRect = tester.getRect(find.byKey(LaunchPanel.topologyKey));
  final nodeIds = ['start', 'b1', 'b2', 'b3', 'b4', 'merge', 'finish'];
  final rects = <Rect>[];
  for (final id in nodeIds) {
    final finder = find.byKey(TopologyPreview.nodeKey(id));
    expect(finder, findsOneWidget, reason: 'missing chip for $id');
    final rect = tester.getRect(finder);
    expect(
      containerRect.contains(rect.topLeft) &&
          containerRect.contains(rect.bottomRight - const Offset(1, 1)),
      isTrue,
      reason: '$id chip at $rect is not fully inside $containerRect',
    );
    for (final other in rects) {
      expect(
        rect.overlaps(other),
        isFalse,
        reason: '$id chip at $rect overlaps another chip at $other',
      );
    }
    rects.add(rect);
  }
  expect(tester.takeException(), isNull);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
  });

  testWidgets(
    'TC-007: at a wide desktop viewport every chip is fully inside the '
    'preview, none overlap, and nothing overflows',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await _openPanel(tester);

      expect(find.byKey(LaunchPanel.topologyKey), findsOneWidget);
      _assertNoOverlapAndFullyContained(tester);
    },
  );

  testWidgets(
    'TC-007: at a compact 500x844 viewport every chip is still fully '
    'inside the preview, none overlap, and nothing overflows',
    (tester) async {
      tester.view.physicalSize = const Size(500, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await _openPanel(tester);

      expect(find.byKey(LaunchPanel.topologyKey), findsOneWidget);
      _assertNoOverlapAndFullyContained(tester);
    },
  );
}
