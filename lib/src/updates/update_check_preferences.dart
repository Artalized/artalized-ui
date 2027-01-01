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

/// Whether this client may ask artalized.com for a newer client. On until the
/// user switches it off. It does not govern what the server asks for.
class UpdateCheckPreferences {
  UpdateCheckPreferences({Future<SharedPreferences>? prefs})
    : _prefs = prefs ?? SharedPreferences.getInstance();

  final Future<SharedPreferences> _prefs;

  static const String _key = 'updates/client_check_enabled';

  Future<bool> load() async {
    final prefs = await _prefs;
    return prefs.getBool(_key) ?? true;
  }

  Future<void> save(bool value) async {
    final prefs = await _prefs;
    await prefs.setBool(_key, value);
  }
}
