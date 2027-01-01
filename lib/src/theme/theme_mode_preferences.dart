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

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

// REQ-UI-081 AC-002: the persisted Dark/Light/Follow-system setting. Modeled
// exactly on `ui/lib/src/threads/show_reasoning_preferences.dart`, the
// sanctioned precedent for a shared_preferences-backed setting in this
// codebase (constructor takes an optional `Future<SharedPreferences>` so
// tests can inject `SharedPreferences.setMockInitialValues`).
class ThemeModePreferences {
  ThemeModePreferences({Future<SharedPreferences>? prefs})
      : _prefs = prefs ?? SharedPreferences.getInstance();

  final Future<SharedPreferences> _prefs;

  static const String _key = 'appearance/theme_mode';

  /// Loads the persisted [ThemeMode], defaulting to [ThemeMode.dark] when
  /// the key is absent (dark is the shipped default) or holds a value that
  /// no longer maps to a known [ThemeMode] name.
  Future<ThemeMode> load() async {
    final prefs = await _prefs;
    final stored = prefs.getString(_key);
    return ThemeMode.values
        .firstWhere((mode) => mode.name == stored, orElse: () => ThemeMode.dark);
  }

  /// Persists [value] by enum name (`'dark' | 'light' | 'system'`) rather
  /// than by index — index is fragile across Flutter SDK changes.
  Future<void> save(ThemeMode value) async {
    final prefs = await _prefs;
    await prefs.setString(_key, value.name);
  }
}
