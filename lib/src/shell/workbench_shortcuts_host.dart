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

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../connection/connection_controller.dart';
import '../connection/connection_failure_simulator.dart';
import '../incidents/incidents_controller.dart';
import '../pipelines/pipeline_overview_controller.dart';
import '../projects/project_list_controller.dart';
import '../running/running_pipelines_controller.dart';
import '../shortcuts/app_shortcuts.dart';
import '../shortcuts/command_palette.dart';
import '../shortcuts/command_palette_entries.dart';
import '../shortcuts/shortcut_action_registry.dart';
import '../shortcuts/shortcut_scope.dart';
import '../shortcuts/shortcuts_sheet.dart';
import '../theme/theme_mode_controller.dart';
import 'workbench_destination.dart';
import 'workbench_destinations.dart';
import 'workbench_region_focus.dart';
import 'workbench_shell.dart';
import 'workbench_page_controller.dart';

/// REQ-UI-085: hosts the shell-level keyboard-shortcut dispatch. Wraps
/// [child] in a [WorkbenchShortcutScope] (the generic `Shortcuts`/`Actions`
/// plumbing, AC-004's text-field suppression, and the
/// [ShortcutActionRegistry] the pipeline editor and run monitor pages
/// register their own toolbar actions into via `syncSurfaceShortcuts`), then
/// registers this widget's own global singleton actions -- the palette opener,
/// the shortcuts sheet, toggle theme, open settings and open incidents -- into that SAME registry via
/// [ShortcutActionRegistry.register], rather than special-casing them in a
/// second dispatch mechanism. Every catalogued shortcut therefore resolves
/// through exactly one path: `WorkbenchShortcutScope` finds the activator,
/// looks up the action id, and (unless AC-004 suppresses it) invokes
/// whatever is registered for that id -- a page's own action, or one of
/// these.
///
/// Must be mounted INSIDE [WorkbenchShell]'s own `MultiProvider` (see
/// `WorkbenchShell.build`) -- opening the palette needs `context.read` on
/// every project-scoped controller that provider declares
/// (`ProjectListController`, `RunningPipelinesController`,
/// `IncidentsController`, `PipelineOverviewController`,
/// `WorkbenchPageController`), captured HERE
/// and handed to `CommandPalette` as plain constructor arguments, because
/// `showDialog` pushes the palette as a sibling ROUTE on the Navigator --
/// its own element tree branches from the Navigator, not from this
/// widget's subtree, so the palette's own `BuildContext` cannot look those
/// providers up via `Provider.of` once shown (the same reason
/// `MonitorRunControls._openLauncher` passes `project`/`pipeline` as
/// explicit constructor arguments rather than letting the dialog look them
/// up itself).
///
/// The pipeline launcher (also a dialog, opened deeper in the tree) is for
/// the same reason NOT reachable from this widget's `Shortcuts` ancestor --
/// see `AppShortcuts`'s doc comment for why it binds its own two shortcuts
/// locally instead.
///
/// REQ-UI-097 AC-006/AC-007: also registers back and forward (REQ-UI-136), the F6
/// region cycle (when a [WorkbenchRegionFocus] is provided above) and, when
/// the shell hands them in, the sidebar and bottom-panel toggles. The
/// compact shell mounts this host too, without the two toggles, so its
/// shortcuts dispatch with a hardware keyboard attached.
class WorkbenchShortcutsHost extends StatefulWidget {
  const WorkbenchShortcutsHost({
    super.key,
    required this.child,
    this.onToggleSidebar,
    this.onToggleBottomPanel,
  });

  final Widget child;

  /// Toggles the sidebar; null where the layout has no sidebar region.
  final VoidCallback? onToggleSidebar;

  /// Toggles the bottom panel; null where the layout has none.
  final VoidCallback? onToggleBottomPanel;

  @override
  State<WorkbenchShortcutsHost> createState() => _WorkbenchShortcutsHostState();
}

class _WorkbenchShortcutsHostState extends State<WorkbenchShortcutsHost> {
  void _openPalette() {
    final projects = context.read<ProjectListController>().projects;
    final pageController = context.read<WorkbenchPageController>();
    final overview = context.read<PipelineOverviewController>();
    final runningPipelines = context.read<RunningPipelinesController>();
    final incidents = context.read<IncidentsController>();
    final themeMode = context.read<ThemeModeController>();
    final connectionController = context.read<ConnectionController>();
    final connectionFailureSimulator = context
        .read<ConnectionFailureSimulator?>();
    final entries = buildPaletteEntries(
      projects: projects,
      pageController: pageController,
      overview: overview,
      runningPipelines: runningPipelines,
      incidents: incidents,
      themeMode: themeMode,
      connectionController: connectionController,
      connectionFailureSimulator: connectionFailureSimulator,
    );
    // No explicit `barrierColor` -- `showDialog`'s own default (a
    // brightness-appropriate scrim) is used rather than a hand-picked
    // literal, keeping this file clear of `design_token_scan_test.dart`'s
    // colour-literal scan.
    showDialog<void>(
      context: context,
      builder: (_) => CommandPalette(entries: entries),
    );
  }

  void _openShortcutsSheet() {
    showDialog<void>(context: context, builder: (_) => const ShortcutsSheet());
  }

  // REQ-UI-085: cycles light -> dark -> system -> light, the same
  // three-way rotation `SettingsScreen`'s own theme picker exposes as three
  // separate options -- shared with `CommandPalette`'s "Toggle theme"
  // action via `command_palette_entries.dart`'s own copy of this rotation.
  void _toggleTheme() {
    final themeMode = context.read<ThemeModeController>();
    final next = switch (themeMode.mode) {
      ThemeMode.light => ThemeMode.dark,
      ThemeMode.dark => ThemeMode.system,
      ThemeMode.system => ThemeMode.light,
    };
    unawaited(themeMode.setMode(next));
  }

  void _openSettings() {
    WorkbenchDestinations.select(
      context.read<WorkbenchPageController>(),
      WorkbenchDestination.settings,
    );
  }

  void _openIncidents() {
    WorkbenchDestinations.select(
      context.read<WorkbenchPageController>(),
      WorkbenchDestination.incidents,
    );
  }

  // -- REQ-UI-136: history ---------------------------------------------------

  final FocusNode _scopeFocus = FocusNode(debugLabel: 'workbench-shortcuts');
  WorkbenchPageController? _pages;
  String? _lastLocationId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = context.read<WorkbenchPageController>();
    if (identical(next, _pages)) return;
    _pages?.removeListener(_keepFocusInScope);
    _pages = next..addListener(_keepFocusInScope);
    _lastLocationId = next.location.id;
  }

  @override
  void dispose() {
    _pages?.removeListener(_keepFocusInScope);
    _scopeFocus.dispose();
    super.dispose();
  }

  // A page closes when it is left, and the focus it held goes with it. Without
  // this it would fall outside the scope and no shortcut, the way back
  // included, would work until the next click.
  void _keepFocusInScope() {
    final locationId = _pages?.location.id;
    if (locationId == _lastLocationId) return;
    _lastLocationId = locationId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _scopeFocus.hasFocus) return;
      if (ModalRoute.of(context)?.isCurrent ?? true) _scopeFocus.requestFocus();
    });
  }

  void _onPointerDown(PointerDownEvent event) {
    if (event.buttons & kBackMouseButton != 0) {
      unawaited(context.read<WorkbenchPageController>().goBack());
    } else if (event.buttons & kForwardMouseButton != 0) {
      unawaited(context.read<WorkbenchPageController>().goForward());
    }
  }

  void _focusRegion({required bool forward}) {
    final WorkbenchRegionFocus regions;
    try {
      regions = context.read<WorkbenchRegionFocus>();
    } on ProviderNotFoundException {
      return;
    }
    regions.cycle(forward: forward);
  }

  /// Registers this widget's global singleton actions into [registry],
  /// called once per build so a stale closure (capturing an old `context`)
  /// is never left registered.
  void _registerGlobalActions(ShortcutActionRegistry registry) {
    final pageController = context.read<WorkbenchPageController>();
    registry
      ..register(
        AppShortcuts.global.goBack.id,
        () => unawaited(pageController.goBack()),
      )
      ..register(
        AppShortcuts.global.goForward.id,
        () => unawaited(pageController.goForward()),
      )
      ..register(
        AppShortcuts.global.focusNextRegion.id,
        () => _focusRegion(forward: true),
      )
      ..register(
        AppShortcuts.global.focusPreviousRegion.id,
        () => _focusRegion(forward: false),
      );
    _syncOptionalAction(
      registry,
      AppShortcuts.global.toggleSidebar.id,
      widget.onToggleSidebar,
    );
    _syncOptionalAction(
      registry,
      AppShortcuts.global.toggleBottomPanel.id,
      widget.onToggleBottomPanel,
    );
    registry
      ..register(AppShortcuts.global.openPalette.id, _openPalette)
      ..register(AppShortcuts.global.showShortcuts.id, _openShortcutsSheet)
      ..register(AppShortcuts.global.toggleTheme.id, _toggleTheme)
      ..register(AppShortcuts.global.openSettings.id, _openSettings)
      ..register(AppShortcuts.global.openIncidents.id, _openIncidents);
  }

  void _syncOptionalAction(
    ShortcutActionRegistry registry,
    String actionId,
    VoidCallback? handler,
  ) {
    if (handler == null) {
      registry.unregister(actionId);
    } else {
      registry.register(actionId, handler);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      child: WorkbenchShortcutScope(
        focusNode: _scopeFocus,
        child: Builder(
          builder: (context) {
            _registerGlobalActions(context.read<ShortcutActionRegistry>());
            return widget.child;
          },
        ),
      ),
    );
  }
}
