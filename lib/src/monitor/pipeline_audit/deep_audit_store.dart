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

// REQ-UI-138: the ids of the deep audits this client planned or opened, per
// pipeline, newest first. A server that lists a pipeline's deep audits makes
// them unneeded; for an older one this is how a person finds an audit back and
// how the graph knows which verdicts to look up. Reads and writes never throw: a
// broken preferences store costs the list, not the audit.
class DeepAuditStore {
  const DeepAuditStore({Future<SharedPreferences>? prefs}) : _prefs = prefs;

  final Future<SharedPreferences>? _prefs;

  /// Older ids are forgotten; the audits themselves stay on the server.
  static const int maxIds = 20;

  static String _key(String pipelineId) =>
      'audit/deep_audits/$pipelineId';

  Future<SharedPreferences> get _store =>
      _prefs ?? SharedPreferences.getInstance();

  Future<List<String>> load(String pipelineId) async {
    try {
      final prefs = await _store;
      return prefs.getStringList(_key(pipelineId)) ?? const [];
    } catch (_) {
      return const [];
    }
  }

  Future<void> remember(String pipelineId, String deepAuditId) async {
    try {
      final prefs = await _store;
      final key = _key(pipelineId);
      final known = prefs.getStringList(key) ?? const <String>[];
      if (known.contains(deepAuditId)) return;
      await prefs.setStringList(
        key,
        [deepAuditId, ...known].take(maxIds).toList(),
      );
    } catch (_) {
      // The audit can still be opened by its id.
    }
  }

  Future<void> forget(String pipelineId, String deepAuditId) async {
    try {
      final prefs = await _store;
      final key = _key(pipelineId);
      final known = prefs.getStringList(key) ?? const <String>[];
      await prefs.setStringList(key, [
        for (final id in known)
          if (id != deepAuditId) id,
      ]);
    } catch (_) {
      // Kept until the next successful write.
    }
  }
}
