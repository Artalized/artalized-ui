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

/// Input the user typed for a waiting node but has not sent, kept while its run
/// monitor is not on screen.
///
/// REQ-UI-136: the workbench shows one page at a time, so leaving a run closes
/// its monitor. The reply box and the review form read their text back from
/// here when the run is opened again; sending or deciding clears it. In memory,
/// for as long as the workbench is open.
class UnsentInputStore {
  final Map<String, Object> _byKey = <String, Object>{};

  static String keyFor(String runId, String? scope, String nodeId) =>
      '$runId/${scope ?? ''}/$nodeId';

  T? read<T extends Object>(String key) {
    final value = _byKey[key];
    return value is T ? value : null;
  }

  /// Stores [value] under [key]; null forgets it.
  void write(String key, Object? value) {
    if (value == null) {
      _byKey.remove(key);
    } else {
      _byKey[key] = value;
    }
  }
}
