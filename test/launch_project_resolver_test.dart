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

Project _project(String id, {bool home = false, String status = 'idle'}) =>
    Project(
      id: id,
      name: id,
      workspacePath: '/tmp/$id',
      createdAt: '2026-01-01T00:00:00Z',
      updatedAt: '2026-01-01T00:00:00Z',
      status: status,
      home: home,
    );

void main() {
  final home = _project('home', home: true);
  final other = _project('other');

  group('resolveLaunchProject', () {
    test('returns the recorded project when it is listed', () {
      expect(
        resolveLaunchProject([home, other], recordedProjectId: 'other'),
        same(other),
      );
    });

    test('falls back to home when the recorded project is gone', () {
      expect(
        resolveLaunchProject([other, home], recordedProjectId: 'gone'),
        same(home),
      );
    });

    test('opens home when nothing is recorded', () {
      expect(resolveLaunchProject([other, home]), same(home));
    });

    test('opens the first listed project when none is flagged home', () {
      expect(resolveLaunchProject([other, _project('x')]), same(other));
    });

    test('returns null for an empty list', () {
      expect(resolveLaunchProject(const []), isNull);
    });

    test('does not restore an orphaned recorded project', () {
      final orphaned = _project('orphaned', status: 'orphaned');
      expect(
        resolveLaunchProject([orphaned, home], recordedProjectId: 'orphaned'),
        same(home),
      );
    });

    test('still restores a usable recorded project with no live runs', () {
      final running = _project('running', status: 'pipeline running');
      expect(
        resolveLaunchProject([
          running,
          home,
          other,
        ], recordedProjectId: 'other'),
        same(other),
      );
    });

    test('falls back to a project with live runs over home', () {
      final orphaned = _project('orphaned', status: 'orphaned');
      final running = _project('running', status: 'pipeline running');
      expect(
        resolveLaunchProject([
          orphaned,
          home,
          running,
        ], recordedProjectId: 'orphaned'),
        same(running),
      );
    });

    test('opens an orphaned project only when every project is orphaned', () {
      final first = _project('first', status: 'orphaned');
      final second = _project('second', status: 'orphaned');
      expect(resolveLaunchProject([first, second]), same(first));
    });
  });

  group('fallbackProjectAfterRemoval', () {
    test('prefers home', () {
      expect(fallbackProjectAfterRemoval([other, home]), same(home));
    });

    test('uses the first remaining project without a home flag', () {
      expect(fallbackProjectAfterRemoval([other]), same(other));
    });

    test('returns null when nothing remains', () {
      expect(fallbackProjectAfterRemoval(const []), isNull);
    });
  });
}
