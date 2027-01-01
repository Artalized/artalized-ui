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

// REQ-UI-102 AC-4 (TC-004): the launcher form always shows the declared
// binding-profile situation, the submit button reads "Launch run", a
// disabled launch states why (as visible text, not only a tooltip), and the
// embedded (docked panel) form never auto-triggers merely because it opened.
//
// Harness mirrors req_ui_086_inputs_test.dart's `_harness`/`_PanelHost`.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_pipeline_editor_api_service.dart';
import 'helpers/fake_pipeline_launcher_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';

const _project = Project(
  id: 'proj-102-launcher',
  name: 'Launcher Form Project',
  workspacePath: '/tmp/req-ui-102-launcher',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'pipe-102-launcher',
  pipelineConfig: '.artalized/pipelines/launcher-102.yaml',
  status: 'registered',
);

const _requiredDescriptor = InputDescriptor(
  inputId: 'topic',
  label: 'Topic',
  type: InputType.text,
  isRequired: true,
);

Future<PipelineOverviewController> _controllerFor(
  FakePipelineOverviewApiService api,
) async {
  final controller = PipelineOverviewController(
    projectId: _project.id,
    api: api,
  );
  await controller.initialize();
  return controller;
}

Widget _harness({
  required PipelineOverviewController controller,
  required FakePipelineEditorApiService editor,
  required FakePipelineLauncherApiService launcher,
}) {
  return MultiProvider(
    providers: [
      Provider<PipelineEditorApiService>.value(value: editor),
      Provider<PipelineLauncherApiService>.value(value: launcher),
    ],
    child: ChangeNotifierProvider<PipelineOverviewController>.value(
      value: controller,
      child: MaterialApp(
        home: Scaffold(
          body: LaunchPanel(
            project: _project,
            pipeline: _pipeline,
            onClose: () {},
          ),
        ),
      ),
    ),
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
  });

  testWidgets(
    'a single resolved binding profile shows a read-only display, not the '
    'dropdown',
    (tester) async {
      final overviewApi = FakePipelineOverviewApiService(
        initialPipelines: [_pipeline],
      );
      final controller = await _controllerFor(overviewApi);
      final editor = FakePipelineEditorApiService();
      final launcher = FakePipelineLauncherApiService(
        scan: const [_requiredDescriptor],
        bindingProfiles: const ['mock'],
      );

      await tester.pumpWidget(_harness(
        controller: controller,
        editor: editor,
        launcher: launcher,
      ));
      await tester.pumpAndSettle();

      expect(
        find.byKey(PipelineLauncherScreen.bindingProfileDisplayKey),
        findsOneWidget,
      );
      expect(
        find.byKey(PipelineLauncherScreen.bindingProfileSelectorKey),
        findsNothing,
      );
      expect(find.text('Mock (scripted)'), findsOneWidget);
    },
  );

  testWidgets(
    'the submit button reads "Launch run" and a missing required field '
    'shows a visible disabled reason naming it',
    (tester) async {
      final overviewApi = FakePipelineOverviewApiService(
        initialPipelines: [_pipeline],
      );
      final controller = await _controllerFor(overviewApi);
      final editor = FakePipelineEditorApiService();
      final launcher = FakePipelineLauncherApiService(
        scan: const [_requiredDescriptor],
      );

      await tester.pumpWidget(_harness(
        controller: controller,
        editor: editor,
        launcher: launcher,
      ));
      await tester.pumpAndSettle();

      expect(find.text('Launch run'), findsOneWidget);

      final button = tester.widget<FilledButton>(
        find.byKey(PipelineLauncherScreen.submitButtonKey),
      );
      expect(button.onPressed, isNull);

      expect(
        find.byKey(PipelineLauncherScreen.launchDisabledReasonKey),
        findsOneWidget,
      );
      expect(find.text('Fill in Topic to launch'), findsOneWidget);
    },
  );

  testWidgets(
    'filling the required field clears the disabled reason and enables '
    'Launch run',
    (tester) async {
      final overviewApi = FakePipelineOverviewApiService(
        initialPipelines: [_pipeline],
      );
      final controller = await _controllerFor(overviewApi);
      final editor = FakePipelineEditorApiService();
      final launcher = FakePipelineLauncherApiService(
        scan: const [_requiredDescriptor],
      );

      await tester.pumpWidget(_harness(
        controller: controller,
        editor: editor,
        launcher: launcher,
      ));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(PipelineLauncherScreen.fieldKey('topic')),
        'anything',
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(PipelineLauncherScreen.launchDisabledReasonKey),
        findsNothing,
      );
      final button = tester.widget<FilledButton>(
        find.byKey(PipelineLauncherScreen.submitButtonKey),
      );
      expect(button.onPressed, isNotNull);
    },
  );

  testWidgets(
    'REQ-UI-102 AC-4: a no-input pipeline docked in the panel does not '
    'auto-launch merely because it opened',
    (tester) async {
      final overviewApi = FakePipelineOverviewApiService(
        initialPipelines: [_pipeline],
      );
      final controller = await _controllerFor(overviewApi);
      final editor = FakePipelineEditorApiService();
      final launcher = FakePipelineLauncherApiService(scan: const []);

      await tester.pumpWidget(_harness(
        controller: controller,
        editor: editor,
        launcher: launcher,
      ));
      await tester.pumpAndSettle();

      expect(launcher.triggerCalls, isEmpty);
      expect(
        find.textContaining('This pipeline declares no pre-launch inputs.'),
        findsOneWidget,
      );
    },
  );
}
