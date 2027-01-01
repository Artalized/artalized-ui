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

import 'package:artalized_ui/src/incidents/incidents_controller.dart';
import 'package:artalized_ui/src/models/incident.dart';
import 'package:artalized_ui/src/models/project.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_controller.dart';
import 'package:artalized_ui/src/running/running_pipelines_controller.dart';
import 'package:artalized_ui/src/screens/incidents_screen.dart';
import 'package:artalized_ui/src/shell/workbench_breadcrumbs.dart';
import 'package:artalized_ui/src/shell/workbench_preferences.dart';
import 'package:artalized_ui/src/shell/workbench_page.dart';
import 'package:artalized_ui/src/shell/workbench_page_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../integration_test/helpers/fake_incidents_api_service.dart';
import '../integration_test/helpers/fake_pipeline_api_service.dart';
import 'support/workbench_run_fakes.dart';

const _project = Project(
  id: 'proj-1',
  name: 'Project One',
  workspacePath: '/tmp/proj-1',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'active',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<WorkbenchPageController> pumpShellParts(
    WidgetTester tester,
    WorkbenchPage? activePage,
    Widget Function(BuildContext) body,
  ) async {
    final seeded = await seedRunControllers(
      _project,
      () => tester.pump(Duration.zero),
    );
    final pageController = WorkbenchPageController(
      projectId: _project.id,
      preferences: WorkbenchPreferences(),
    );
    if (activePage != null) pageController.open(activePage);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<Project>.value(value: _project),
          ChangeNotifierProvider<RunningPipelinesController>.value(
            value: seeded.running,
          ),
          ChangeNotifierProvider<PipelineOverviewController>.value(
            value: seeded.overview,
          ),
          ChangeNotifierProvider<WorkbenchPageController>.value(
            value: pageController,
          ),
        ],
        child: MaterialApp(
          home: Scaffold(body: Builder(builder: body)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return pageController;
  }

  testWidgets('run breadcrumb reads #n, not the raw run id', (tester) async {
    const tab = WorkbenchPage(
      id: 'run-run-plain',
      kind: WorkbenchPageKind.runMonitor,
      title: 'beta',
      pipelineId: 'beta',
      runId: 'run-plain',
    );
    await pumpShellParts(tester, tab, (_) => const WorkbenchBreadcrumbs());

    expect(
      find.descendant(
        of: find.byKey(WorkbenchBreadcrumbs.runCrumbKey),
        matching: find.text('#2'),
      ),
      findsOneWidget,
    );
    expect(find.text('run-plain'), findsNothing);
  });

  testWidgets('incident rows spell out the occurrence count', (tester) async {
    Incident incident(int id, int occurrenceCount) => Incident(
      id: id,
      runId: 'run-1',
      pipelineId: 'alpha',
      nodeId: 'deploy',
      nodeType: 'script',
      failureReason: 'Deploy failed with code $id',
      severity: 'error',
      resolved: false,
      occurrenceCount: occurrenceCount,
      createdAt: '2026-01-01T00:00:00Z',
      lastOccurredAt: '2026-01-01T00:00:00Z',
    );
    final controller = IncidentsController(
      api: FakeIncidentsApiService(
        initialIncidents: [incident(1, 5), incident(2, 1)],
      ),
      pipelineApi: FakePipelineApiService(),
      projectId: _project.id,
    )..initialize();
    await tester.pumpWidget(
      MaterialApp(
        home: IncidentsScreen(project: _project, controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('5 occurrences'), findsOneWidget);
    expect(find.textContaining('1 occurrence'), findsOneWidget);
    expect(find.textContaining('x5'), findsNothing);
  });
}
