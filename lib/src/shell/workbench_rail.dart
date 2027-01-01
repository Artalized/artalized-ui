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
import 'package:provider/provider.dart';

import '../people/account_requests_controller.dart';
import '../endpoints/endpoint_chip.dart';
import '../running/project_attention_controller.dart';
import '../theme/app_breakpoints.dart';
import '../theme/app_tokens.dart';
import 'workbench_activity_controller.dart';
import 'workbench_destinations.dart';
import 'workbench_destination.dart';
import 'workbench_page_controller.dart';

// REQ-UI-082 AC-001: the shell's left rail. Renders once a project is
// selected -- the rail only ever mounts inside `WorkbenchShell`, which is
// itself only reachable once a project is active; the no-project state is
// rendered by `WorkbenchNoProjectShell`, not by this rail.
//
// REQ-UI-128 AC-001: every destination replaces the main view through
// `WorkbenchDestinations`; the rail marks the shown
// destination active, and none while a run or editor page is shown. The rail
// never swaps the sidebar.
//
// REQ-UI-130: a slim strip of `AppSpacing.railWidth`. The label styles are set
// here, not on the shared theme, so the no-project shell's rail keeps its own.
class WorkbenchRail extends StatelessWidget {
  const WorkbenchRail({super.key});

  static const projectsKey = Key('workbench-rail-projects');

  /// REQ-UI-122: the dot on the Projects icon, visible only while a
  /// non-active project has a run waiting for input or an unseen failure.
  static const projectsAttentionKey = Key('workbench-rail-projects-attention');
  static const overviewKey = Key('workbench-rail-overview');
  static const runsKey = Key('workbench-rail-runs');
  static const incidentsKey = Key('workbench-rail-incidents');
  static const incidentsBadgeKey = Key('workbench-rail-incidents-badge');
  static const packsKey = Key('workbench-rail-packs');
  static const threadsKey = Key('workbench-rail-threads');
  static const threadsBadgeKey = Key('workbench-rail-threads-badge');
  static const settingsKey = Key('workbench-rail-settings');
  static const settingsBadgeKey = Key('workbench-rail-settings-badge');

  /// Counts above this render as `99+`, so a badge never leaves the strip.
  static const maxBadgeCount = 99;

  @override
  Widget build(BuildContext context) {
    final pageController = context.watch<WorkbenchPageController>();
    final activity = context.watch<WorkbenchActivityController>();
    final activeDestination = pageController.activeDestination;
    final otherProjectsNeedAttention =
        ProjectAttentionScope.maybeOf(context)?.otherProjectsNeedAttention ??
        false;

    final destinations = <_RailDestination>[
      _RailDestination(
        key: projectsKey,
        icon: Icons.folder_outlined,
        label: 'Projects',
        attentionDot: otherProjectsNeedAttention,
        onSelected: () => WorkbenchDestinations.select(
          pageController,
          WorkbenchDestination.projects,
        ),
        selected: activeDestination == WorkbenchDestination.projects,
      ),
      _RailDestination(
        key: overviewKey,
        icon: Icons.dashboard_outlined,
        label: 'Overview',
        onSelected: () => WorkbenchDestinations.select(
          pageController,
          WorkbenchDestination.overview,
        ),
        selected: activeDestination == WorkbenchDestination.overview,
      ),
      _RailDestination(
        key: runsKey,
        icon: Icons.play_circle_outline,
        label: 'Runs',
        onSelected: () => WorkbenchDestinations.select(
          pageController,
          WorkbenchDestination.runs,
        ),
        selected: activeDestination == WorkbenchDestination.runs,
      ),
      _RailDestination(
        key: incidentsKey,
        icon: Icons.report_gmailerrorred_outlined,
        label: 'Incidents',
        badgeCount: activity.openIncidentCount,
        badgeKey: incidentsBadgeKey,
        onSelected: () => WorkbenchDestinations.select(
          pageController,
          WorkbenchDestination.incidents,
        ),
        selected: activeDestination == WorkbenchDestination.incidents,
      ),
      _RailDestination(
        key: packsKey,
        icon: Icons.inventory_2_outlined,
        label: 'Packs',
        onSelected: () => WorkbenchDestinations.select(
          pageController,
          WorkbenchDestination.packs,
        ),
        selected: activeDestination == WorkbenchDestination.packs,
      ),
      _RailDestination(
        key: threadsKey,
        icon: Icons.forum_outlined,
        label: 'Threads',
        badgeCount: activity.unreadThreadCount,
        badgeKey: threadsBadgeKey,
        onSelected: () => WorkbenchDestinations.select(
          pageController,
          WorkbenchDestination.threads,
        ),
        selected: activeDestination == WorkbenchDestination.threads,
      ),
      _RailDestination(
        key: settingsKey,
        icon: Icons.settings_outlined,
        label: 'Settings',
        badgeCount:
            context.watch<AccountRequestsController?>()?.waiting.length ?? 0,
        badgeKey: settingsBadgeKey,
        onSelected: () => WorkbenchDestinations.select(
          pageController,
          WorkbenchDestination.settings,
        ),
        selected: activeDestination == WorkbenchDestination.settings,
      ),
    ];

    final selectedIndex = destinations.indexWhere((d) => d.selected);

    // REQ-UI-100 AC-001: below the expanded breakpoint the rail is icon-only;
    // a tooltip and semantics label keep each destination discoverable.
    final iconOnly = context.widthClass != AppWidthClass.expanded;
    final width = context.chromeWidth(
      AppSpacing.railWidth,
      fontSize: AppTypeScale.caption.fontSize!,
    );
    final colors = context.tokens.colors;
    final rail = NavigationRail(
      minWidth: width,
      leading: const EndpointChip(iconOnly: true),
      selectedLabelTextStyle: AppTypeScale.caption.copyWith(
        color: colors.accentText, // accent: the active destination
      ),
      unselectedLabelTextStyle: AppTypeScale.caption.copyWith(
        color: colors.textMuted,
      ),
      selectedIndex: selectedIndex < 0 ? null : selectedIndex,
      onDestinationSelected: (index) => destinations[index].onSelected(),
      labelType: iconOnly
          ? NavigationRailLabelType.none
          : NavigationRailLabelType.all,
      destinations: [
        for (final destination in destinations)
          NavigationRailDestination(
            icon: KeyedSubtree(
              key: destination.key,
              child: _withIconOnlyLabel(
                destination.label,
                iconOnly,
                destination.attentionDot
                    ? Badge(
                        key: projectsAttentionKey,
                        smallSize: 8,
                        child: Icon(destination.icon),
                      )
                    : destination.badgeKey == null
                    ? Icon(destination.icon)
                    : Badge(
                        key: destination.badgeKey,
                        isLabelVisible: destination.badgeCount > 0,
                        label: Text(_badgeText(destination.badgeCount)),
                        child: Icon(destination.icon),
                      ),
              ),
            ),
            label: iconOnly
                ? const SizedBox.shrink()
                : Text(destination.label, maxLines: 1, softWrap: false),
          ),
      ],
    );
    // `NavigationRail` has a minimum width only. The maximum comes from the
    // same value, plus the leading safe-area inset the rail pads itself by.
    final insets = MediaQuery.paddingOf(context);
    final leadingInset = Directionality.of(context) == TextDirection.ltr
        ? insets.left
        : insets.right;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width + leadingInset),
      child: rail,
    );
  }

  String _badgeText(int count) =>
      count > maxBadgeCount ? '$maxBadgeCount+' : '$count';

  Widget _withIconOnlyLabel(String label, bool iconOnly, Widget icon) {
    if (!iconOnly) return icon;
    return Tooltip(
      message: label,
      child: Semantics(label: label, child: icon),
    );
  }
}

class _RailDestination {
  _RailDestination({
    required this.key,
    required this.icon,
    required this.label,
    required this.onSelected,
    this.selected = false,
    this.badgeCount = 0,
    this.badgeKey,
    this.attentionDot = false,
  });

  final Key key;
  final IconData icon;
  final String label;
  final VoidCallback onSelected;
  final bool selected;
  final int badgeCount;
  final Key? badgeKey;
  final bool attentionDot;
}
