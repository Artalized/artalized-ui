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

import 'theme_mode_preferences.dart';

// REQ-UI-081 AC-002: holds the live `ThemeMode` and drives `MaterialApp`'s
// `themeMode:` slot. Changing `themeMode` on a live `MaterialApp` re-themes
// every route in the Navigator with no restart — that is the mechanism this
// controller exists to trigger via `notifyListeners()`.
class ThemeModeController extends ChangeNotifier {
  ThemeModeController({ThemeModePreferences? preferences})
      : _preferences = preferences ?? ThemeModePreferences();

  final ThemeModePreferences _preferences;

  // Dark is the shipped default (AC-002) until `bootstrap()` resolves any
  // persisted choice.
  ThemeMode _mode = ThemeMode.dark;
  bool _disposed = false;

  ThemeMode get mode => _mode;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Loads the persisted theme mode. Call once during app initialization,
  /// mirroring the other controllers created in
  /// `_ArtalizedAppState.initState` (e.g. `AuthController.bootstrap`).
  Future<void> bootstrap() async {
    final loaded = await _preferences.load();
    if (_disposed || loaded == _mode) {
      return;
    }
    _mode = loaded;
    notifyListeners();
  }

  /// Sets the active theme mode, persists it, then notifies listeners so the
  /// `MaterialApp` re-themes immediately.
  Future<void> setMode(ThemeMode mode) async {
    if (_mode == mode) {
      return;
    }
    await _preferences.save(mode);
    _mode = mode;
    if (!_disposed) {
      notifyListeners();
    }
  }
}
