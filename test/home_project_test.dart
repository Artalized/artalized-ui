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

// REQ-SERVER-040 AC-004: the first-party client parses the `home` marker and
// the demo fakes refuse to rename or remove the home project. That the Projects
// page does not offer either is covered by projects_page_test.dart.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _projectJson({Object? home}) => {
      'id': 'p-1',
      'name': 'home',
      'workspace_path': '/home/op/.artalized/home/workspace',
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': '2026-01-01T00:00:00Z',
      'status': 'idle',
      'home': ?home,
    };

void main() {
  group('Project.fromJson home marker', () {
    test('reads home: true', () {
      expect(Project.fromJson(_projectJson(home: true)).home, isTrue);
    });

    test('reads home: false', () {
      expect(Project.fromJson(_projectJson(home: false)).home, isFalse);
    });

    test('defaults to false when the key is absent (older server)', () {
      expect(Project.fromJson(_projectJson()).home, isFalse);
    });

    test('copyWith keeps the marker', () {
      final renamed = Project.fromJson(_projectJson(home: true)).copyWith(name: 'x');
      expect(renamed.home, isTrue);
    });
  });

  group('ProjectApiException', () {
    test('recognises the home_project_immutable code', () {
      expect(
        ProjectApiException('no', code: 'home_project_immutable')
            .isHomeProjectImmutable,
        isTrue,
      );
      expect(ProjectApiException('no').isHomeProjectImmutable, isFalse);
    });
  });

  group('Demo home project', () {
    test('is listed with the marker and refuses rename and remove', () async {
      final service = DemoProjectApiService();
      final projects = await service.loadProjects();
      final home = projects.singleWhere((project) => project.home);

      expect(home.name, 'home');
      await expectLater(
        service.renameProject(home.id, 'mine'),
        throwsA(isA<ProjectApiException>()
            .having((e) => e.isHomeProjectImmutable, 'immutable', isTrue)),
      );
      await expectLater(
        service.removeProject(home.id),
        throwsA(isA<ProjectApiException>()
            .having((e) => e.isHomeProjectImmutable, 'immutable', isTrue)),
      );
    });
  });
}
