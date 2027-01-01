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

import 'package:shared_preferences/shared_preferences.dart';

// REQ-PIPELINE-059 AC-003: the per-user "Show reasoning" preference that
// gates an interactive agent node's separate reasoning/tool-call panel.
// Global (not per-run or per-node) and collapsed/OFF the first time a user
// opens the app -- once toggled on, the choice persists across sessions the
// same way [PipelineOverviewPreferences] persists its own state, via
// shared_preferences.
class ShowReasoningPreferences {
  ShowReasoningPreferences({Future<SharedPreferences>? prefs})
    : _prefs = prefs ?? SharedPreferences.getInstance();

  final Future<SharedPreferences> _prefs;

  static const String _key = 'node_thread/show_reasoning';

  Future<bool> load() async {
    final prefs = await _prefs;
    return prefs.getBool(_key) ?? false;
  }

  Future<void> save(bool value) async {
    final prefs = await _prefs;
    await prefs.setBool(_key, value);
  }
}
