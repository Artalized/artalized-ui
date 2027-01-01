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

// REQ-BUG-013 AC-007: tracks the runs THIS client session launched, so
// `RunningPipelinesController` can scope its `finished` toast to a run the
// operator actually started here -- not every run that happens to complete,
// including ones started elsewhere or by another client. Per the resolved
// default this is in-memory, per client session, and deliberately not
// persisted across app restarts: a launch this session no longer knows about
// after a restart is not "launched from this client" in any useful sense.
class LaunchedRunsRegistry {
  final Set<String> _runIds = {};

  /// Records [runId] as launched from this client session.
  void record(String runId) => _runIds.add(runId);

  /// Whether [runId] was launched from this client session.
  bool contains(String runId) => _runIds.contains(runId);

  /// Forgets [runId] -- called once its `finished` toast has been emitted,
  /// so a later unrelated run reusing an id (should not happen, but is not
  /// this registry's business to assume) starts from a clean slate.
  void forget(String runId) => _runIds.remove(runId);

  /// Forgets every run -- called when the active server endpoint changes, as
  /// run ids belong to the server that issued them.
  void clear() => _runIds.clear();
}
