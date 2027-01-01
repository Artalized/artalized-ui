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

// REQ-UI-128: a rail destination. Selecting one replaces the main area's
// content, like opening a run monitor or a pipeline editor (`WorkbenchPage`)
// does; the shown surface is always exactly one of the two
// (`WorkbenchLocation`).
enum WorkbenchDestination {
  projects('Projects'),
  overview('Overview'),
  runs('Runs'),
  incidents('Incidents'),
  packs('Packs'),
  threads('Threads'),
  settings('Settings');

  const WorkbenchDestination(this.label);

  /// Human-readable name shown by the breadcrumbs and the compact shell's
  /// desktop-only placeholder.
  final String label;

  /// REQ-UI-087 AC-004: true for the destinations no compact surface offers
  /// an entry point to (`packs`, `settings`) -- the single predicate
  /// `WorkbenchPageBodyBuilder` and `CompactShell` both read.
  bool get isDesktopOnly => switch (this) {
    WorkbenchDestination.packs || WorkbenchDestination.settings => true,
    WorkbenchDestination.projects ||
    WorkbenchDestination.overview ||
    WorkbenchDestination.runs ||
    WorkbenchDestination.incidents ||
    WorkbenchDestination.threads => false,
  };

  /// The destination persisted under [name], or null for an absent or
  /// unknown value (an older session, or one written by a future version).
  static WorkbenchDestination? fromName(Object? name) {
    if (name is! String) return null;
    for (final destination in WorkbenchDestination.values) {
      if (destination.name == name) return destination;
    }
    return null;
  }
}
