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

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

// Persists last-supplied launcher input values per project+pipeline (AC-006).
// Key format: `pipeline_launcher/<projectId>/<pipelineId>`.
class PipelineLauncherPreferences {
  PipelineLauncherPreferences({Future<SharedPreferences>? prefs})
      : _prefs = prefs ?? SharedPreferences.getInstance();

  final Future<SharedPreferences> _prefs;

  static const _keyPrefix = 'pipeline_launcher/';

  String _key(String projectId, String pipelineId) =>
      '$_keyPrefix$projectId/$pipelineId';

  Future<Map<String, String>> load(
      String projectId, String pipelineId) async {
    final prefs = await _prefs;
    final raw = prefs.getString(_key(projectId, pipelineId));
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      final result = <String, String>{};
      for (final entry in decoded.entries) {
        if (entry.key is String && entry.value is String) {
          result[entry.key as String] = entry.value as String;
        }
      }
      return Map.unmodifiable(result);
    } catch (_) {
      return const {};
    }
  }

  Future<void> save(
      String projectId, String pipelineId, Map<String, String> values) async {
    final prefs = await _prefs;
    await prefs.setString(
        _key(projectId, pipelineId), jsonEncode(values));
  }
}
