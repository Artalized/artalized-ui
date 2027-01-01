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

// REQ-UI-111 AC-001 (TC-001-01): signing in resumes into the recorded
// project with the pinned project overview tab focused. The widget-test
// counterpart of req_ui_094_test.dart's sign-in case, which asserts the
// same through the integration binding.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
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

const _project = Project(
  id: 'project-sign-in',
  name: 'Sign-in Project',
  workspacePath: '/tmp/project-sign-in',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('sign-in lands on the project overview tab', (tester) async {
    SharedPreferences.setMockInitialValues({
      'last-active-project/$_userId': _project.id,
    });
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ArtalizedApp(
        authClient: FakeAuthClient(userId: _userId),
        sessionStore: FakeSecureSessionStore(),
        projectApiService: FakeProjectApiService(
          initialProjects: const [_project],
        ),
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
    expect(find.byType(LoginScreen), findsOneWidget);

    await tester.tap(find.byKey(LoginScreen.loginButtonKey));
    await tester.pumpAndSettle();

    final pageController = Provider.of<WorkbenchPageController>(
      tester.element(find.byType(WorkbenchPageHost)),
      listen: false,
    );
    expect(pageController.activePage, isNull);
    expect(pageController.activeDestination, WorkbenchDestination.overview);
    expect(find.byKey(ProjectOverviewTab.rootKey), findsOneWidget);
  });
}
