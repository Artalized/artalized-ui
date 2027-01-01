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

import 'package:artalized_ui/src/shell/last_active_project_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LastActiveProjectPreferences', () {
    test('round-trips save/load for a user', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = LastActiveProjectPreferences();

      await prefs.save('user-1', 'project-42');

      expect(await prefs.load('user-1'), 'project-42');
    });

    test('load returns null for an unset key', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = LastActiveProjectPreferences();

      expect(await prefs.load('user-1'), isNull);
    });

    test('load returns null for an empty stored string', () async {
      SharedPreferences.setMockInitialValues({
        'last-active-project/user-1': '',
      });
      final prefs = LastActiveProjectPreferences();

      expect(await prefs.load('user-1'), isNull);
    });

    test('clear removes the recorded value', () async {
      SharedPreferences.setMockInitialValues({
        'last-active-project/user-1': 'project-42',
      });
      final prefs = LastActiveProjectPreferences();

      await prefs.clear('user-1');

      expect(await prefs.load('user-1'), isNull);
    });

    test('two users do not read each other\'s value', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = LastActiveProjectPreferences();

      await prefs.save('user-1', 'project-1');
      await prefs.save('user-2', 'project-2');

      expect(await prefs.load('user-1'), 'project-1');
      expect(await prefs.load('user-2'), 'project-2');
    });
  });
}
