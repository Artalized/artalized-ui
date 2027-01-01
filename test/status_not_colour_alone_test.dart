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

// REQ-UI-097 AC-008: run status, node runtime state and finding severity are
// never conveyed by colour alone -- each dot carries an icon or a visible
// word.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_keys.dart';
import 'package:artalized_ui/src/widgets/status_dot.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../integration_test/helpers/fake_editor_launch_service.dart';
import '../integration_test/helpers/fake_pipeline_overview_api_service.dart';

const _project = Project(
  id: 'proj-status',
  name: 'Status Project',
  workspacePath: '/tmp/status',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('StatusDot', () {
    for (final state in DagNodeState.values) {
      testWidgets('${state.name} carries its icon and state word', (
        tester,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: StatusDot(state: state)),
          ),
        );

        final icon = tester.widget<Icon>(find.byType(Icon));
        final tokens = tester.element(find.byType(Icon)).tokens;
        expect(icon.icon, tokens.status.iconForState(state));
        expect(find.byTooltip(nodeStateLabel(state)), findsOneWidget);
      });
    }
  });

  testWidgets('the editor runtime state dot carries the state icon', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EditorDagCanvas(
            nodes: const [
              EditorNode(id: 'a', type: DagNodeKind.agent, name: 'Alpha'),
            ],
            edges: const [],
            nodeStates: const {'a': DagNodeState.failed},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final dot = find.byKey(EditorDagCanvas.runtimeStateDotKey('a'));
    expect(dot, findsOneWidget);
    expect(
      find.descendant(of: dot, matching: find.byType(Icon)),
      findsOneWidget,
    );
  });

  testWidgets('the pipelines table last-run dot carries an icon', (
    tester,
  ) async {
    final controller = PipelineOverviewController(
      projectId: _project.id,
      api: FakePipelineOverviewApiService(
        initialPipelines: const [
          Pipeline(id: 'p1', pipelineConfig: 'p1.yaml', status: 'failed'),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    await tester.pumpWidget(
      MaterialApp(
        home: Provider<EditorLaunchServiceFactory>.value(
          value: () => FakeEditorLaunchService(available: false),
          child: ChangeNotifierProvider<PipelineOverviewController>.value(
            value: controller,
            child: ProjectOverviewTab(project: _project),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final tile = find.byKey(PipelineOverviewKeys.availableTile);
    expect(
      find.descendant(of: tile, matching: find.byType(StatusDot)),
      findsOneWidget,
    );
  });

  testWidgets('a YAML gutter finding marker is the severity glyph', (
    tester,
  ) async {
    const finding = ReviewFinding(
      severity: ReviewSeverity.warning,
      category: 'model_hint',
      message: 'Consider pinning a model',
      path: 'nodes.build',
      nodeId: 'build',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PipelineYamlEditorWidget(
            yamlText:
                'pipeline:\n  name: demo\nnodes:\n  build:\n    type: script\n',
            onChanged: (_) {},
            findings: const [finding],
          ),
        ),
      ),
    );
    await tester.pump();

    final marker = tester.widget(
      find.byKey(PipelineYamlEditorWidget.findingMarkerKey(4)),
    );
    expect(marker, isA<Icon>());
    expect((marker as Icon).icon, severityIcon(ReviewSeverity.warning));
  });

  test('every review severity has its own glyph', () {
    final icons = {
      for (final severity in ReviewSeverity.values) severityIcon(severity),
    };
    expect(icons, hasLength(ReviewSeverity.values.length));
  });
}
