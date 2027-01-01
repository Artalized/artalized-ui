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

// REQ-UI-104 AC-005: the persisted "AI fix helper" setting. Default on; every
// read and write degrades to the default rather than throwing, so a broken
// preferences store never takes an editor flow down with it.
class FixHelperPreferences {
  FixHelperPreferences({Future<SharedPreferences>? prefs}) : _prefs = prefs;

  final Future<SharedPreferences>? _prefs;

  static const String _key = 'editor/fix_helper_enabled';

  Future<SharedPreferences> get _store =>
      _prefs ?? SharedPreferences.getInstance();

  Future<bool> load() async {
    try {
      final prefs = await _store;
      return prefs.getBool(_key) ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<void> save(bool enabled) async {
    try {
      final prefs = await _store;
      await prefs.setBool(_key, enabled);
    } catch (_) {
      // A failed write leaves the previous value in force.
    }
  }
}
