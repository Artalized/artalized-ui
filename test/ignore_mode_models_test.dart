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


import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

// Fixtures mirror the server's `_project_to_dict` and `project_added` shapes.
void main() {
  group('Project.fromJson', () {
    final base = {
      'id': 'p1',
      'name': 'Demo',
      'workspace_path': '/tmp/demo',
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': '2026-01-01T00:00:00Z',
      'status': 'idle',
      'owner_id': 'u1',
    };

    test('reads ignore_mode', () {
      final project = Project.fromJson({...base, 'ignore_mode': 'local-exclude'});
      expect(project.ignoreMode, 'local-exclude');
    });

    test('defaults to tracked when absent', () {
      expect(Project.fromJson(base).ignoreMode, 'tracked');
    });

    test('copyWith keeps ignoreMode', () {
      final project = Project.fromJson({...base, 'ignore_mode': 'local-exclude'});
      expect(project.copyWith(name: 'New').ignoreMode, 'local-exclude');
    });
  });

  group('AddProjectResult.fromJson', () {
    test('reads ignore_mode and warnings', () {
      final result = AddProjectResult.fromJson({
        'type': 'project_added',
        'packs_installed': <String>[],
        'pipelines_registered': 0,
        'pipeline_errors': <dynamic>[],
        'ignore_mode': 'local-exclude',
        'warnings': ['.artalized/ already contains tracked files'],
      });
      expect(result.ignoreMode, 'local-exclude');
      expect(result.warnings, ['.artalized/ already contains tracked files']);
    });

    test('defaults when the server omits the fields', () {
      final result = AddProjectResult.fromJson({'type': 'project_added'});
      expect(result.ignoreMode, 'tracked');
      expect(result.warnings, isEmpty);
      expect(result.projectId, isNull);
    });

    test('reads the new project id', () {
      final result = AddProjectResult.fromJson({
        'type': 'project_added',
        'id': 'new-project-id',
      });
      expect(result.projectId, 'new-project-id');
    });
  });

  group('configRoot', () {
    final base = {
      'id': 'p1',
      'name': 'Demo',
      'workspace_path': '/tmp/demo',
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': '2026-01-01T00:00:00Z',
      'status': 'idle',
    };

    test('Project reads config_root and the external ignore mode', () {
      final project = Project.fromJson({
        ...base,
        'ignore_mode': 'external',
        'config_root': '/home/u/.artalized/projects/p1',
      });
      expect(project.ignoreMode, 'external');
      expect(project.configRoot, '/home/u/.artalized/projects/p1');
      expect(project.copyWith(name: 'New').configRoot, project.configRoot);
    });

    test('Project falls back to the in-repo default when absent', () {
      expect(Project.fromJson(base).configRoot, '/tmp/demo/.artalized');
    });

    test('AddProjectResult reads config_root when present', () {
      expect(
        AddProjectResult.fromJson({'config_root': '/cfg'}).configRoot,
        '/cfg',
      );
      expect(AddProjectResult.fromJson({}).configRoot, isNull);
    });
  });
}
