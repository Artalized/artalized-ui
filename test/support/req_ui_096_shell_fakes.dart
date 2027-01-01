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

import 'package:artalized_ui/src/auth/auth_controller.dart';
import 'package:artalized_ui/src/incidents/incidents_api_service.dart';
import 'package:artalized_ui/src/incidents/incidents_controller.dart';
import 'package:artalized_ui/src/models/incident.dart';
import 'package:artalized_ui/src/models/pipeline.dart';
import 'package:artalized_ui/src/models/project.dart';
import 'package:artalized_ui/src/pipelines/pipeline_api_service.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_controller.dart';
import 'package:artalized_ui/src/projects/project_list_controller.dart';
import 'package:artalized_ui/src/running/running_pipelines_controller.dart';
import 'package:artalized_ui/src/shell/workbench_activity_controller.dart';
import 'package:artalized_ui/src/shell/workbench_preferences.dart';
import 'package:artalized_ui/src/shell/workbench_project_actions.dart';
import 'package:artalized_ui/src/shell/workbench_shell.dart';
import 'package:artalized_ui/src/shell/workbench_page_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../integration_test/helpers/fake_auth_client.dart';
import 'workbench_run_fakes.dart';

// REQ-UI-096: the shell controllers the Needs-you surfaces read, seeded from
// `seedRunControllers` -- run-hitl (pipeline alpha) waits on node `node-1`
// ("Approval"); run-plain (beta) is running with nothing waiting.

const shellProject = Project(
  id: 'proj-1',
  name: 'Current project',
  workspacePath: '/tmp/current',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const seededWaitingRunId = 'run-hitl';
const seededWaitingNodeId = 'node-1';
const seededWaitingNodeName = 'Approval';
const seededPlainRunId = 'run-plain';

class FakeProjectList extends ChangeNotifier implements ProjectListController {
  @override
  List<Project> get projects => const [shellProject];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeIncidentsApi implements IncidentsApiService {
  @override
  Future<void> initialize() async {}

  @override
  Future<List<Incident>> listIncidents({
    bool? resolved,
    String? pipelineId,
    String? projectId,
  }) async => const [];

  @override
  Future<List<int>> resolveIncidents(
    List<int> incidentIds, {
    required String projectId,
  }) => throw UnimplementedError();

  @override
  Stream<List<int>> get incidentsClosed => const Stream.empty();

  @override
  Stream<Incident> get incidentCreated => const Stream.empty();

  @override
  void dispose() {}
}

class FakePipelineApi implements PipelineApiService {
  @override
  Future<List<Pipeline>> listPipelines(String projectId) async => const [];
}

class FakeThreadUnreadSource extends ChangeNotifier
    implements WorkbenchThreadUnreadSource {
  @override
  int get unreadThreadCount => 0;

  @override
  List<WorkbenchRunThread> get threads => const [];

  @override
  bool get isLoaded => true;

  @override
  Future<void> refresh() async {}

  @override
  void markThreadRead(String runId, String threadKey) {}

  @override
  void trackRuns(Iterable<WorkbenchTrackedRun> runs) {}
}

class SeededShell {
  SeededShell(this.seeded, this.incidents, this.activity, this.tabs);

  final SeededRunControllers seeded;
  final IncidentsController incidents;
  final WorkbenchActivityController activity;
  final WorkbenchPageController tabs;

  RunningPipelinesController get running => seeded.running;
  PipelineOverviewController get overview => seeded.overview;

  /// Wraps [child] in every provider a shell surface reads.
  Widget wrap(Widget child) {
    final projectList = FakeProjectList();
    return MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthController>.value(
            value: AuthController(FakeAuthClient()),
          ),
          Provider<WorkbenchProjectActions>.value(
            value: WorkbenchProjectActions(
              projectList: projectList,
              currentProjectId: () => shellProject.id,
              switchProject: (_) async {},
            ),
          ),
          ChangeNotifierProvider<WorkbenchPageController>.value(value: tabs),
          ChangeNotifierProvider<WorkbenchActivityController>.value(
            value: activity,
          ),
          ChangeNotifierProvider<RunningPipelinesController>.value(
            value: running,
          ),
          ChangeNotifierProvider<PipelineOverviewController>.value(
            value: overview,
          ),
          ChangeNotifierProvider<IncidentsController>.value(value: incidents),
          Provider<Project>.value(value: shellProject),
          ChangeNotifierProvider<ProjectListController>.value(
            value: projectList,
          ),
          Provider<WorkbenchProjectSwitcher>.value(value: (_) async {}),
        ],
        child: MaterialApp(home: Scaffold(body: child)),
      );
  }
}

Future<SeededShell> seedShell(WidgetTester tester) async {
  final seeded = await seedRunControllers(
    shellProject,
    () => tester.pump(Duration.zero),
  );
  final incidents = IncidentsController(
    api: FakeIncidentsApi(),
    pipelineApi: FakePipelineApi(),
    projectId: shellProject.id,
  );
  await incidents.initialize();
  final activity = WorkbenchActivityController(
    runningPipelines: seeded.running,
    incidents: incidents,
    threadUnread: FakeThreadUnreadSource(),
  );
  final tabs = WorkbenchPageController(
    projectId: shellProject.id,
    preferences: WorkbenchPreferences(),
  );
  addTearDown(tabs.dispose);
  return SeededShell(seeded, incidents, activity, tabs);
}
