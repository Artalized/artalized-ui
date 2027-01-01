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

// Integration tests for REQ-UI-102 AC-1 (TC-001, TC-001b, TC-001c):
// a first-party pack pipeline the server marks `read_only` opens with the
// whole editing surface disabled and a "Copy to workspace" offer; an
// authored/workspace pipeline (no `read_only`) stays fully editable; and a
// successful copy makes the document editable in place, with no reload.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/fake_pipeline_editor_api_service.dart';

const _project = Project(
  id: 'proj-102-readonly',
  name: 'Read-only Project',
  workspacePath: '/tmp/req-ui-102-readonly',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _packConfig = 'reference:pipelines/example.yaml';
const _workspaceConfig = '.artalized/pipelines/authored.yaml';

const _sampleYaml = '''
pipeline:
  id: example

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
''';

Widget _harness({
  required String pipelineConfig,
  required FakePipelineEditorApiService editor,
}) {
  return MaterialApp(
    home: PipelineEditorScreen(
      project: _project,
      pipelineConfig: pipelineConfig,
      editorService: editor,
    ),
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'TC-001: a first-party pack pipeline opens read-only with a banner and '
    'a disabled editing surface -- AC-1',
    (tester) async {
      final editor = FakePipelineEditorApiService(
        yamlByPipelineConfig: {_packConfig: _sampleYaml},
        readOnlyConfigs: {_packConfig},
      );
      await tester.pumpWidget(
        _harness(pipelineConfig: _packConfig, editor: editor),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(PipelineEditorScreen.readOnlyBannerKey), findsOneWidget);
      expect(
        find.byKey(PipelineEditorScreen.copyIntoWorkspaceButtonKey),
        findsOneWidget,
      );

      // Mutating toolbar affordances are disabled.
      expect(
        tester
            .widget<IconButton>(
              find.byKey(PipelineEditorScreen.addNodeButtonKey),
            )
            .onPressed,
        isNull,
      );
      // Read-only means the pipeline is never dirty, so Save renders as its
      // secondary (OutlinedButton) form; assert via the shared ButtonStyleButton
      // ancestor rather than a concrete button type.
      expect(
        tester
            .widget<ButtonStyleButton>(
              find.byKey(PipelineEditorScreen.saveButtonKey),
            )
            .onPressed,
        isNull,
      );
    },
  );

  testWidgets(
    'TC-001b: an authored (non-first-party) pipeline stays fully editable '
    '-- AC-1',
    (tester) async {
      final editor = FakePipelineEditorApiService(
        yamlByPipelineConfig: {_workspaceConfig: _sampleYaml},
      );
      await tester.pumpWidget(
        _harness(pipelineConfig: _workspaceConfig, editor: editor),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(PipelineEditorScreen.readOnlyBannerKey), findsNothing);
      expect(
        tester
            .widget<IconButton>(
              find.byKey(PipelineEditorScreen.addNodeButtonKey),
            )
            .onPressed,
        isNotNull,
      );
    },
  );

  testWidgets(
    'TC-001c: Copy to workspace makes the document editable in place, with '
    'no reload -- AC-1',
    (tester) async {
      final editor = FakePipelineEditorApiService(
        yamlByPipelineConfig: {_packConfig: _sampleYaml},
        readOnlyConfigs: {_packConfig},
      );
      await tester.pumpWidget(
        _harness(pipelineConfig: _packConfig, editor: editor),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(PipelineEditorScreen.readOnlyBannerKey), findsOneWidget);

      await tester.tap(
        find.byKey(PipelineEditorScreen.copyIntoWorkspaceButtonKey),
      );
      await tester.pumpAndSettle();

      // The document is now the editable copy, in place -- no navigation,
      // no reload, and the read-only banner is gone.
      expect(find.byKey(PipelineEditorScreen.readOnlyBannerKey), findsNothing);
      expect(
        editor.writtenYaml('.artalized/pipelines/example.yaml'),
        isNotNull,
      );
      expect(
        tester
            .widget<IconButton>(
              find.byKey(PipelineEditorScreen.addNodeButtonKey),
            )
            .onPressed,
        isNotNull,
      );
    },
  );
}
