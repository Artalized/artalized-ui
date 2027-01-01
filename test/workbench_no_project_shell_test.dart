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

// REQ-UI-120 AC-4: the no-project workbench offers Retry (and no Add project)
// while the server is unreachable, Add project once connected with an empty
// list, and hands over to the workbench as soon as a project is listed.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../integration_test/helpers/fake_auth_client.dart';
import '../integration_test/helpers/fake_project_api_service.dart';

class _FakeConnection extends ChangeNotifier implements ConnectionController {
  ConnectionStatus current = ConnectionStatus.connected;

  @override
  ConnectionStatus get status => current;

  @override
  String? get unreachableUrl => null;

  void setStatus(ConnectionStatus next) {
    current = next;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _FakeConnection connection;
  late FakeProjectApiService projectApi;
  late ProjectListController projectList;
  late List<Project> opened;

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(1440, 900),
  }) async {
    addTearDown(tester.view.reset);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    final auth = AuthController(FakeAuthClient());
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthController>.value(value: auth),
          ChangeNotifierProvider<ServerConfig>.value(
            value: ServerConfig(initialUrl: 'http://localhost:8765'),
          ),
          ChangeNotifierProvider<ConnectionController>.value(value: connection),
          ChangeNotifierProvider<ProjectListController>.value(
            value: projectList,
          ),
        ],
        child: MaterialApp(
          home: WorkbenchNoProjectShell(onProjectAvailable: opened.add),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }

  setUp(() {
    connection = _FakeConnection();
    projectApi = FakeProjectApiService();
    projectList = ProjectListController(projectApi);
    opened = [];
  });

  testWidgets('connected with an empty list offers Add project', (
    tester,
  ) async {
    await projectList.loadProjects();
    await pump(tester);

    expect(find.byKey(WorkbenchNoProjectShell.emptyKey), findsOneWidget);
    expect(find.byKey(WorkbenchNoProjectShell.addProjectKey), findsOneWidget);
    expect(find.byKey(WorkbenchNoProjectShell.settingsKey), findsOneWidget);
    expect(find.byKey(WorkbenchNoProjectShell.signOutKey), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('an unreachable server offers Retry and no Add project', (
    tester,
  ) async {
    connection.current = ConnectionStatus.unreachable;
    await projectList.loadProjects();
    await pump(tester);

    expect(find.byKey(WorkbenchNoProjectShell.disconnectedKey), findsOneWidget);
    expect(find.byKey(WorkbenchNoProjectShell.retryKey), findsOneWidget);
    expect(find.byKey(WorkbenchNoProjectShell.addProjectKey), findsNothing);
  });

  testWidgets('Retry hands over when a project has become available', (
    tester,
  ) async {
    connection.current = ConnectionStatus.unreachable;
    await projectList.loadProjects();
    await pump(tester);

    await projectApi.addProject('Alpha', '/tmp/alpha');
    await tester.tap(find.byKey(WorkbenchNoProjectShell.retryKey));
    await tester.pump(const Duration(milliseconds: 300));

    expect(opened.map((project) => project.name), ['Alpha']);
  });

  testWidgets('reconnecting reloads the list and hands over once', (
    tester,
  ) async {
    connection.current = ConnectionStatus.unreachable;
    await projectList.loadProjects();
    await pump(tester);

    await projectApi.addProject('Alpha', '/tmp/alpha');
    connection.setStatus(ConnectionStatus.connected);
    await tester.pump(const Duration(milliseconds: 300));

    expect(opened.length, 1);
    expect(opened.single.id, startsWith('fake-'));
  });

  testWidgets('a list load error shows the error notice with Retry', (
    tester,
  ) async {
    projectApi = FakeProjectApiService(shouldFail: true);
    projectList = ProjectListController(projectApi);
    await projectList.loadProjects();
    await pump(tester);

    expect(find.byKey(ErrorNotice.retryKey), findsOneWidget);
    expect(find.byKey(WorkbenchNoProjectShell.addProjectKey), findsNothing);
  });

  testWidgets('compact width shows an app bar with Settings and Sign out', (
    tester,
  ) async {
    await projectList.loadProjects();
    await pump(tester, size: const Size(360, 800));

    expect(find.byType(NavigationRail), findsNothing);
    await tester.tap(find.byKey(WorkbenchNoProjectShell.menuKey));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(WorkbenchNoProjectShell.settingsKey), findsOneWidget);
    expect(find.byKey(WorkbenchNoProjectShell.signOutKey), findsOneWidget);
    expect(find.byKey(WorkbenchNoProjectShell.addProjectKey), findsOneWidget);
  });
}
