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

import 'package:artalized_ui/src/threads/show_reasoning_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// REQ-PIPELINE-059 AC-003: the per-user "Show reasoning" preference defaults
// to OFF (collapsed) and persists across load/save round trips.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('defaults to false when nothing has been saved yet', () async {
    final prefs = ShowReasoningPreferences();
    expect(await prefs.load(), isFalse);
  });

  test('round-trips a saved true value', () async {
    final prefs = ShowReasoningPreferences();
    await prefs.save(true);
    expect(await prefs.load(), isTrue);
  });

  test('round-trips a saved false value after having been true', () async {
    final prefs = ShowReasoningPreferences();
    await prefs.save(true);
    await prefs.save(false);
    expect(await prefs.load(), isFalse);
  });

  test('a fresh instance observes a value saved by another instance', () async {
    await ShowReasoningPreferences().save(true);
    expect(await ShowReasoningPreferences().load(), isTrue);
  });
}
