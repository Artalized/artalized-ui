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

// REQ-UI-135: the shared project menu switches project and links to the Projects
// page; it adds, renames and removes nothing.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Project _project(
  String id, {
  String? ownerId,
  bool home = false,
  String status = 'idle',
}) => Project(
  id: id,
  name: 'Project $id',
  workspacePath: '/tmp/$id',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: status,
  ownerId: ownerId,
  home: home,
);

Key _itemKey(String projectId) => Key('test-item-$projectId');

void main() {
  late ProjectMenuAction? chosen;

  Future<void> openMenu(WidgetTester tester) async {
    chosen = null;
    final projects = [
      _project('owned', ownerId: 'me'),
      _project('home', ownerId: 'me', home: true),
      _project('foreign', ownerId: 'someone-else'),
      _project('gone', ownerId: 'me', status: 'orphaned'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              key: const Key('open-menu'),
              onPressed: () async {
                chosen = await showMenu<ProjectMenuAction>(
                  context: context,
                  position: const RelativeRect.fromLTRB(0, 0, 0, 0),
                  items: buildProjectMenuEntries(
                    projects: projects,
                    currentProjectId: 'home',
                    itemKey: _itemKey,
                    currentMarkKey: const Key('test-current-mark'),
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open-menu')));
    await tester.pumpAndSettle();
  }

  testWidgets('marks an orphaned project but keeps it selectable', (
    tester,
  ) async {
    await openMenu(tester);

    expect(find.byKey(ProjectMenu.orphanedKey('gone')), findsOneWidget);
    expect(find.byKey(ProjectMenu.orphanedKey('owned')), findsNothing);
    await tester.tap(find.byKey(_itemKey('gone')));
    await tester.pumpAndSettle();
    expect((chosen as ProjectMenuSwitch).project.id, 'gone');
  });

  testWidgets('only switches: marks the current project and ends with Manage '
      'projects, with no Add, Rename or Remove', (tester) async {
    await openMenu(tester);

    expect(find.byKey(const Key('test-current-mark')), findsOneWidget);
    final last = tester
        .widgetList<PopupMenuItem<ProjectMenuAction>>(
          find.byType(PopupMenuItem<ProjectMenuAction>),
        )
        .last;
    expect(last.key, ProjectMenu.manageProjectsKey);
    expect(find.text('Manage projects'), findsOneWidget);
    expect(find.text('Add project'), findsNothing);
    expect(find.byType(IconButton), findsNothing);
  });

  testWidgets('tapping a row switches to that project', (tester) async {
    await openMenu(tester);
    await tester.tap(find.byKey(_itemKey('foreign')));
    await tester.pumpAndSettle();

    expect(chosen, isA<ProjectMenuSwitch>());
    expect((chosen! as ProjectMenuSwitch).project.id, 'foreign');
  });

  testWidgets('tapping Manage projects pops a manage action', (tester) async {
    await openMenu(tester);
    await tester.tap(find.byKey(ProjectMenu.manageProjectsKey));
    await tester.pumpAndSettle();

    expect(chosen, isA<ProjectMenuManage>());
  });
}
