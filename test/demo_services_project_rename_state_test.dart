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

// Guards REQ-UI-075's offline demo surface (bug-001 / bug-002): the fake
// project service must carry real in-memory state so a rename persists and a
// second registered project survives the post-add reload -- otherwise the
// rename dialog's inline collision error (AC-003) can never be exercised
// against the offline demo (`flutter run -d linux -t lib/main_demo.dart`).

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a rename persists across a subsequent loadProjects call', () async {
    final service = DemoProjectApiService();

    final renamed = await service.renameProject('demo-project', 'Renamed');
    expect(renamed.name, 'Renamed');

    final reloaded = await service.loadProjects();
    // REQ-UI-082 AC-008: the offline demo seeds a second project (the
    // shell's sidebar switcher needs one to switch to) and the home project
    // (REQ-SERVER-040), so the baseline is three projects, not one.
    expect(reloaded, hasLength(3));
    expect(
      reloaded.firstWhere((p) => p.id == 'demo-project').name,
      'Renamed',
    );
  });

  test('addProject appends a project that survives the post-add reload',
      () async {
    final service = DemoProjectApiService();

    await service.addProject('Second Demo Project', '/tmp/second-demo');
    final projects = await service.loadProjects();

    // REQ-UI-082 AC-008: two seeded projects (Demo Project, Demo Sandbox) and
    // the home project (REQ-SERVER-040) plus this one added project.
    expect(projects, hasLength(4));
    expect(
      projects.map((p) => p.name),
      containsAll(<String>[
        'Demo Project',
        'Demo Sandbox',
        'Second Demo Project',
      ]),
    );
  });

  test('addProject records ignoreMode and warns for an already-tracked path',
      () async {
    final service = DemoProjectApiService();

    final result = await service.addProject(
      'Tracked',
      '/tmp/already-tracked',
      ignoreMode: 'local-exclude',
    );
    final projects = await service.loadProjects();

    expect(result.ignoreMode, 'local-exclude');
    expect(result.warnings, isNotEmpty);
    expect(
      projects.firstWhere((p) => p.name == 'Tracked').ignoreMode,
      'local-exclude',
    );
    expect(projects.map((p) => p.ignoreMode).toSet(),
        containsAll(<String>['tracked', 'local-exclude']));
  });

  test('a rename and an added project both survive a reload together',
      () async {
    final service = DemoProjectApiService();

    await service.renameProject('demo-project', 'Renamed Demo');
    await service.addProject('Second Demo Project', '/tmp/second-demo');
    final projects = await service.loadProjects();

    expect(
      projects.map((p) => p.name),
      containsAll(<String>['Renamed Demo', 'Second Demo Project']),
    );
  });

  test(
      'renaming to a name already held by another project throws a field-level '
      'collision error (AC-003)', () async {
    final service = DemoProjectApiService();
    await service.addProject('Second Demo Project', '/tmp/second-demo');

    await expectLater(
      service.renameProject('demo-project', 'Second Demo Project'),
      throwsA(
        isA<ProjectApiException>()
            .having((e) => e.field, 'field', 'name')
            .having(
              (e) => e.message,
              'message',
              "Project name already exists: 'Second Demo Project'",
            ),
      ),
    );

    // The rejected rename left the original project's name untouched.
    final projects = await service.loadProjects();
    expect(
      projects.map((p) => p.name),
      containsAll(<String>['Demo Project', 'Second Demo Project']),
    );
  });

  test('renaming a project to its own current name is not a collision',
      () async {
    final service = DemoProjectApiService();

    final renamed = await service.renameProject('demo-project', 'Demo Project');

    expect(renamed.name, 'Demo Project');
  });

  // REQ-UI-076: the offline demo mirrors the live `remove_project` contract —
  // the project leaves the list and the call reports what it cleared.
  test('removeProject drops the project and reports what it cleared', () async {
    final service = DemoProjectApiService();

    final result = await service.removeProject('demo-project');
    expect(result.projectId, 'demo-project');
    expect(result.name, 'Demo Project');
    expect(result.pipelinesRemoved, greaterThan(0));
    expect(result.summary, contains('not deleted'));

    // REQ-UI-082 AC-008: the second seeded project (Demo Sandbox) is
    // unaffected by removing the first.
    final reloaded = await service.loadProjects();
    expect(reloaded.map((p) => p.id), isNot(contains('demo-project')));
    expect(reloaded.map((p) => p.id), contains('demo-project-sandbox'));
  });

  test('removeProject on an unknown id throws a field-level exception',
      () async {
    final service = DemoProjectApiService();

    expect(
      () => service.removeProject('no-such-project'),
      throwsA(
        isA<ProjectApiException>().having((e) => e.field, 'field', 'project_id'),
      ),
    );
  });
}
