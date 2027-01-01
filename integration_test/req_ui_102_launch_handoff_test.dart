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

// Integration tests for REQ-UI-102 AC-5 (TC-005, TC-005b):
// a successful launch closes the launcher and opens a runMonitor tab seeded
// with the trigger reply's `run_id`, on both a desktop-sized and a
// phone-sized viewport; when the reply omits `run_id`, the panel stays open
// with a visible notice instead of closing onto nothing.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_pipeline_launcher_api_service.dart';

const _project = Project(
  id: 'proj-102-handoff',
  name: 'Handoff Project',
  workspacePath: '/tmp/req-ui-102-handoff',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'pipe-handoff',
  pipelineConfig: '.artalized/pipelines/handoff.yaml',
  status: 'registered',
);

Widget _harness({
  required FakePipelineLauncherApiService launcher,
  required WorkbenchPageController pageController,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<WorkbenchPageController>.value(
        value: pageController,
      ),
      Provider<LaunchedRunsRegistry>.value(value: LaunchedRunsRegistry()),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: PipelineLauncherScreen(
          project: _project,
          pipeline: _pipeline,
          launcherService: launcher,
          embedded: true,
          onLaunched: () {},
        ),
      ),
    ),
  );
}

WorkbenchPageController _newPageController() => WorkbenchPageController(
      projectId: _project.id,
      preferences: WorkbenchPreferences(),
    );

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  for (final viewport in [
    (name: 'desktop', size: const Size(1400, 900)),
    (name: 'phone', size: const Size(390, 844)),
  ]) {
    testWidgets(
      'TC-005 (${viewport.name}): a successful launch opens a runMonitor '
      'page seeded with the reply\'s run id -- AC-5',
      (tester) async {
        tester.view.physicalSize = viewport.size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final launcher = FakePipelineLauncherApiService(
          scan: const [
            InputDescriptor(
              inputId: 'note',
              label: 'Note',
              type: InputType.text,
            ),
          ],
          nextRunId: 'run-102-abc',
        );
        final pageController = _newPageController();
        await tester.pumpWidget(
          _harness(launcher: launcher, pageController: pageController),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        await tester.tap(find.byKey(PipelineLauncherScreen.submitButtonKey));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(launcher.triggerCalls, hasLength(1));
        final page = pageController.activePage;
        expect(page?.kind, WorkbenchPageKind.runMonitor);
        expect(page?.runId, 'run-102-abc');
        expect(page?.pipelineId, _pipeline.id);
      },
    );
  }

  testWidgets(
    'TC-005b: a reply with no run id keeps the panel open with a visible '
    'notice and disables re-submission -- AC-5',
    (tester) async {
      final launcher = FakePipelineLauncherApiService(
        scan: const [
          InputDescriptor(
            inputId: 'note',
            label: 'Note',
            type: InputType.text,
          ),
        ],
        nextRunId: null,
      );
      final pageController = _newPageController();
      await tester.pumpWidget(
        _harness(launcher: launcher, pageController: pageController),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      await tester.tap(find.byKey(PipelineLauncherScreen.submitButtonKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(launcher.triggerCalls, hasLength(1));
      expect(pageController.activePage, isNull);
      expect(find.byKey(PipelineLauncherScreen.runIdMissingKey), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(PipelineLauncherScreen.submitButtonKey),
            )
            .onPressed,
        isNull,
      );
    },
  );
}
