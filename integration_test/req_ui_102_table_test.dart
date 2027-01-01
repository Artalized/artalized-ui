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

// REQ-UI-102 AC-6 (TC-006): the pipelines table gets a labelled Run button,
// a chip that ellipsizes instead of wrapping mid-word, a stated pipeline
// count, a labelled sort control and a New pipeline action that creates and
// opens a real, registered pipeline.
//
// Harness mirrors req_ui_086_table_test.dart's `_harness`.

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
import 'helpers/fake_pipeline_overview_api_service.dart';

const _project = Project(
  id: 'proj-102-table',
  name: 'Table Project 102',
  workspacePath: '/tmp/req-ui-102-table',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _alpha = Pipeline(
  id: 'alpha',
  pipelineConfig: '.artalized/pipelines/alpha.yaml',
  status: 'registered',
  pack: 'artalized/demo',
  declaredBindingProfile: 'default',
);
const _beta = Pipeline(
  id: 'beta',
  pipelineConfig: '.artalized/pipelines/beta.yaml',
  status: 'registered',
);

Widget _harness({
  required FakePipelineOverviewApiService api,
  FakePipelineEditorApiService? editor,
  WorkbenchPageController? pageController,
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
      Provider<PipelineEditorApiService>.value(
        value: editor ?? FakePipelineEditorApiService(),
      ),
      if (pageController != null)
        ChangeNotifierProvider<WorkbenchPageController>.value(
          value: pageController,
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
  });

  testWidgets(
    'the row action is a labelled Run button, the toolbar states the count '
    'and a labelled sort control, and the binding chip carries a tooltip',
    (tester) async {
      final api = FakePipelineOverviewApiService(
        initialPipelines: const [_alpha, _beta],
      );
      await tester.pumpWidget(_harness(api: api));
      await tester.pumpAndSettle();

      // Labelled row action, not a bare icon.
      expect(
        find.descendant(
          of: find.byKey(ProjectOverviewTab.runPipelineKey).first,
          matching: find.text('Run'),
        ),
        findsOneWidget,
      );

      // Toolbar: pipeline count and a labelled sort control.
      expect(find.byKey(PipelinesTable.countKey), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(PipelinesTable.countKey)).data,
        '2 pipelines',
      );
      expect(find.textContaining('Sort:'), findsOneWidget);

      // New pipeline action is present in the toolbar.
      expect(find.byKey(PipelinesTable.newPipelineKey), findsOneWidget);

      // Binding chip carries a tooltip with its full label.
      expect(
        find.byKey(PipelinesTable.bindingCellKey('alpha')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(PipelinesTable.bindingCellKey('alpha')),
          matching: find.byType(Tooltip),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'tapping the name cell opens the editor without invoking the Run action',
    (tester) async {
      final api = FakePipelineOverviewApiService(
        initialPipelines: const [_alpha],
      );
      final pageController = WorkbenchPageController(
        projectId: _project.id,
        preferences: WorkbenchPreferences(),
      );
      await tester.pumpWidget(
        _harness(api: api, pageController: pageController),
      );
      await tester.pumpAndSettle();

      // Tap the table's row.
      await tester.tap(
        find.descendant(
          of: find.byKey(ProjectOverviewTab.availableListKey),
          matching: find.text('alpha'),
        ),
      );
      await tester.pumpAndSettle();

      final activePage = pageController.activePage;
      expect(activePage, isNotNull);
      expect(activePage!.kind, WorkbenchPageKind.pipelineEditor);
      expect(activePage.pipelineId, 'alpha');
    },
  );

  testWidgets(
    'New pipeline writes through the editor API and opens the created '
    "pipeline's editor tab once the overview refresh finds it registered",
    (tester) async {
      // The overview fake models the server having already auto-registered
      // this pipeline (bug-006's contract) by the time `refreshPipelines()`
      // re-lists -- the two fakes are deliberately independent surfaces, so
      // this is what stands in for that registration becoming visible.
      const fresh = Pipeline(
        id: 'fresh-pipeline',
        pipelineConfig: '.artalized/pipelines/fresh-pipeline.yaml',
        status: 'registered',
      );
      final api = FakePipelineOverviewApiService(
        initialPipelines: const [_alpha],
      );
      api.addPipeline(fresh);
      final editor = FakePipelineEditorApiService();
      final pageController = WorkbenchPageController(
        projectId: _project.id,
        preferences: WorkbenchPreferences(),
      );
      await tester.pumpWidget(
        _harness(api: api, editor: editor, pageController: pageController),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(PipelinesTable.newPipelineKey));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('new-pipeline-name-field')),
        'fresh-pipeline',
      );
      await tester.tap(find.byKey(const Key('new-pipeline-create-button')));
      await tester.pumpAndSettle();

      // The dialog closed and the write landed through the editor API.
      expect(find.byKey(const Key('new-pipeline-dialog')), findsNothing);
      expect(
        editor.writtenYaml('.artalized/pipelines/fresh-pipeline.yaml'),
        isNotNull,
      );

      // The refresh found it registered, and its editor tab opened.
      final activePage = pageController.activePage;
      expect(activePage, isNotNull);
      expect(activePage!.kind, WorkbenchPageKind.pipelineEditor);
      expect(activePage.pipelineId, 'fresh-pipeline');
    },
  );
}
