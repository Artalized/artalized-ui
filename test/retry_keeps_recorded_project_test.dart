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

// A launch whose project list failed to load must, once Retry succeeds, open
// the project recorded for this server rather than fall back to the home one
// and overwrite the record with it.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../integration_test/helpers/fake_auth_client.dart';
import '../integration_test/helpers/fake_incidents_api_service.dart';
import '../integration_test/helpers/fake_packs_api_service.dart';
import '../integration_test/helpers/fake_pipeline_api_service.dart';
import '../integration_test/helpers/fake_pipeline_editor_api_service.dart';
import '../integration_test/helpers/fake_pipeline_launcher_api_service.dart';
import '../integration_test/helpers/fake_pipeline_monitor_api_service.dart';
import '../integration_test/helpers/fake_pipeline_overview_api_service.dart';
import '../integration_test/helpers/fake_project_api_service.dart';
import '../integration_test/helpers/fake_running_pipelines_api_service.dart';
import '../integration_test/helpers/fake_secure_session_store.dart';

const _userId = 'test-user';
const _recordKey = 'last-active-project/$_userId';

Project _project(String id, {bool home = false}) => Project(
  id: id,
  name: id,
  workspacePath: '/tmp/$id',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
  home: home,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Retry after a failed load reopens the recorded project', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({_recordKey: 'recorded'});
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final projects = FakeProjectApiService(
      initialProjects: [_project('home', home: true), _project('recorded')],
      shouldFail: true,
    );

    await tester.pumpWidget(
      ArtalizedApp(
        authClient: FakeAuthClient(userId: _userId),
        sessionStore: FakeSecureSessionStore(),
        projectApiService: projects,
        pipelineApiService: FakePipelineApiService(),
        pipelineLauncherApiService: FakePipelineLauncherApiService(),
        editorApiService: FakePipelineEditorApiService(),
        monitorServiceFactory: (_, _) => FakePipelineMonitorApiService(),
        pipelineOverviewApiServiceFactory: () =>
            FakePipelineOverviewApiService(),
        runningPipelinesApiServiceFactory: () =>
            FakeRunningPipelinesApiService(),
        packsApiServiceFactory: () => FakePacksApiService(),
        incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(LoginScreen.loginButtonKey));
    await tester.pumpAndSettle();
    expect(find.byType(WorkbenchNoProjectShell), findsOneWidget);

    projects.shouldFail = false;
    await tester.tap(find.byKey(WorkbenchNoProjectShell.retryKey));
    await tester.pumpAndSettle();

    final shell = tester.widget<WorkbenchShell>(find.byType(WorkbenchShell));
    expect(shell.project.id, 'recorded');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(_recordKey), 'recorded');
  });
}
