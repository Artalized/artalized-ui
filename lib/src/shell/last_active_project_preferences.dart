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

// REQ-UI-094: which project was last active is keyed by user, not by
// project, so it cannot live inside `WorkbenchPreferences`'s
// one-blob-per-project store (see that class's doc comment). Separate
// store, same mechanism (`shared_preferences`, bare value under a prefixed
// key) and the same error-tolerance conventions.
class LastActiveProjectPreferences {
  LastActiveProjectPreferences({Future<SharedPreferences>? prefs})
    : _prefs = prefs ?? SharedPreferences.getInstance();

  final Future<SharedPreferences> _prefs;

  static const String _keyPrefix = 'last-active-project/';

  String _key(String userId) => '$_keyPrefix$userId';

  /// Returns `null` when no project has been recorded for [userId], or when
  /// the stored value is an empty string -- a blank value can never be
  /// mistaken for a real project id downstream.
  Future<String?> load(String userId) async {
    final prefs = await _prefs;
    final raw = prefs.getString(_key(userId));
    if (raw == null || raw.isEmpty) return null;
    return raw;
  }

  Future<void> save(String userId, String projectId) async {
    final prefs = await _prefs;
    await prefs.setString(_key(userId), projectId);
  }

  Future<void> clear(String userId) async {
    final prefs = await _prefs;
    await prefs.remove(_key(userId));
  }
}
