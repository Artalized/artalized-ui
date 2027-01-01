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

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../shell/workbench_page_controller.dart';

/// Runtime dispatch table for the shell-level keyboard shortcuts declared
/// in `AppShortcuts` (REQ-UI-085 AC-003). Deliberately NOT a
/// [ChangeNotifier] -- nothing needs to rebuild when a registration
/// changes, only `WorkbenchShortcutsHost`'s key-event dispatch needs to
/// read the current callback at the moment a shortcut fires.
///
/// The pipeline editor and the run monitor own their entries through
/// [sync]/[deactivate], with their `State` object as the [owner] token: one
/// page replaces another, and the new one may register before the old one is
/// disposed, so removing by owner never takes away the new page's entries.
/// Only the page `WorkbenchPageController` reports as shown syncs non-null
/// callbacks, which leaves exactly one owner per action id.
class ShortcutActionRegistry {
  final Map<String, _Entry> _entries = <String, _Entry>{};

  /// Replaces every entry owned by [owner]: an id in [actions] mapped to a
  /// non-null callback is (re)registered; an id owned by [owner] but absent
  /// from [actions], or mapped to null, is removed. Ids owned by a
  /// DIFFERENT owner are never touched.
  void sync(Object owner, Map<String, VoidCallback?> actions) {
    _entries.removeWhere(
      (id, entry) =>
          entry.owner == owner &&
          (!actions.containsKey(id) || actions[id] == null),
    );
    for (final entry in actions.entries) {
      final callback = entry.value;
      if (callback == null) continue;
      _entries[entry.key] = _Entry(owner, callback);
    }
  }

  /// Removes every entry owned by [owner] -- called when its page is
  /// left.
  void deactivate(Object owner) {
    _entries.removeWhere((_, entry) => entry.owner == owner);
  }

  /// Invokes the currently-registered callback for [actionId], if any.
  /// Returns whether an entry was found and invoked.
  bool invoke(String actionId) {
    final entry = _entries[actionId];
    if (entry == null) return false;
    entry.callback();
    return true;
  }

  /// Whether [actionId] currently has a registered handler -- e.g. so a
  /// caller can tell a stale binding from a live one before invoking it.
  bool isRegistered(String actionId) => _entries.containsKey(actionId);

  /// Registers a single [handler] for [actionId], owned by the id itself --
  /// the shape a shell-level singleton action uses (`global.openPalette`,
  /// `global.showShortcuts` and the like), which has exactly one owner for
  /// the lifetime of the app, unlike the per-page [sync]/[deactivate] pair
  /// above. Registering the same id again simply replaces the previous
  /// handler.
  ///
  /// Deliberately NOT aliased to a `ShortcutRegistrar` type name: Flutter's
  /// own `widgets.dart` already exports a class called `ShortcutRegistrar`
  /// (a different, unrelated widget), and any file importing both that and
  /// this one would hit an unresolvable `ambiguous_import` -- every call
  /// site names this class `ShortcutActionRegistry` instead.
  void register(String actionId, VoidCallback handler) =>
      sync(actionId, <String, VoidCallback?>{actionId: handler});

  /// Removes [actionId]'s registration, if any. A no-op when nothing is
  /// registered under that id.
  void unregister(String actionId) => deactivate(actionId);
}

class _Entry {
  const _Entry(this.owner, this.callback);

  final Object owner;
  final VoidCallback callback;
}

/// Wires [owner]'s current action map into the shell's shared
/// [ShortcutActionRegistry], active only while [pageId] is the workbench's
/// current page. No-op (never throws) when either provider is absent --
/// standalone construction outside `WorkbenchShell` (most integration
/// tests mount a screen directly with no shell above it) simply gets no
/// shell-level shortcuts, matching how these screens already degrade for
/// other optional shell services (see e.g.
/// `PipelineMonitorScreen._registerBottomPanelContent`).
///
/// Call from `build()`, every rebuild -- cheap (a handful of map writes),
/// and the only way a disabled-vs-enabled action (e.g. `canUndo` flipping)
/// is ever reflected in the registry, since callbacks are captured fresh
/// each time.
///
/// Returns the registry it synced against (or null when absent, per the
/// no-op contract above), so the caller can cache it and call
/// [ShortcutActionRegistry.deactivate] from its own `dispose()` -- reading
/// `context` there is unsafe (the widgets library forbids an ancestor
/// lookup on a `BuildContext` mid-teardown; see
/// `WorkbenchPageBodyBuilder._buildPipelineEditor`'s own doc comment for the
/// same constraint on `onSaveHandlerChanged`).
ShortcutActionRegistry? syncSurfaceShortcuts({
  required BuildContext context,
  required Object owner,
  required String pageId,
  required Map<String, VoidCallback?> Function() buildActions,
}) {
  final WorkbenchPageController pageController;
  final ShortcutActionRegistry registry;
  try {
    pageController = context.watch<WorkbenchPageController>();
    registry = context.read<ShortcutActionRegistry>();
  } on ProviderNotFoundException {
    return null;
  }
  final isActive = pageController.activePage?.id == pageId;
  if (isActive) {
    registry.sync(owner, buildActions());
  } else {
    registry.deactivate(owner);
  }
  return registry;
}
