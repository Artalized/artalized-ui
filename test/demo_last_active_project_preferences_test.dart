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
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a fresh launch with nothing saved resumes into the demo project',
      () async {
    final preferences = DemoLastActiveProjectPreferences();

    expect(await preferences.load('demo-owner'), 'demo-project');
  });

  test('a saved project is resumed over the demo fallback', () async {
    final preferences = DemoLastActiveProjectPreferences();

    await preferences.save('demo-owner', 'demo-project-sandbox');

    expect(await preferences.load('demo-owner'), 'demo-project-sandbox');
  });

  test('after sign-out clears the record, the next load resolves to none',
      () async {
    final preferences = DemoLastActiveProjectPreferences();
    await preferences.save('demo-owner', 'demo-project');

    await preferences.clear('demo-owner');

    expect(await preferences.load('demo-owner'), isNull);
  });

  test('a clear that has not finished yet already suppresses the fallback',
      () async {
    final preferences = DemoLastActiveProjectPreferences();

    final pendingClear = preferences.clear('demo-owner');
    final loaded = await preferences.load('demo-owner');
    await pendingClear;

    expect(loaded, isNull);
  });

  test('a new instance after a clear resumes into the demo project again',
      () async {
    await DemoLastActiveProjectPreferences().clear('demo-owner');

    expect(
      await DemoLastActiveProjectPreferences().load('demo-owner'),
      'demo-project',
    );
  });
}
