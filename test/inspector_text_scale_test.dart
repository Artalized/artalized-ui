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

// REQ-UI-097 AC-009: the editor inspector follows the ambient text scale
// instead of forcing its own 0.85 scale.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../integration_test/helpers/fake_pipeline_editor_api_service.dart';

const _project = Project(
  id: 'proj-scale',
  name: 'Scale Project',
  workspacePath: '/tmp/scale',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _config = '.artalized/pipelines/scale.yaml';

const _yaml = '''
pipeline:
  id: scale-pipeline
  next_node_index: 1

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
''';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('the inspector inherits the ambient text scale', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.25)),
          child: child!,
        ),
        home: PipelineEditorScreen(
          project: _project,
          pipelineConfig: _config,
          editorService: FakePipelineEditorApiService(
            yamlByPipelineConfig: const {_config: _yaml},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final inspector = find.byType(EditorRightPanel);
    expect(inspector, findsOneWidget);
    expect(
      MediaQuery.textScalerOf(tester.element(inspector)),
      const TextScaler.linear(1.25),
    );
  });
}
