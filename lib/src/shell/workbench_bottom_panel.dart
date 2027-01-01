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

import '../theme/app_tokens.dart';
import 'resizable_splitter.dart';
import 'workbench_bottom_panel_controller.dart';
import 'workbench_page_controller.dart';

// REQ-UI-082 AC-006 / REQ-UI-083 AC-003: the collapsible bottom region. Owns
// the resizable/collapsible chrome (a header with the collapse/expand
// affordance, and a [ResizableSplitter] on its top edge when expanded) and
// renders whatever the currently active tab has registered through
// [WorkbenchBottomPanelController] -- the run monitor's streamed output is
// this requirement's first occupant.
//
// Collapsed state renders a thin edge bar only when the active tab has
// registered content (REQ-UI-099 AC-006): the bar keeps that content
// discoverable and re-expandable. A tab with nothing registered renders no
// panel at all, collapsed or expanded, rather than a bare 'Bottom panel'
// title with nothing behind it.
class WorkbenchBottomPanel extends StatelessWidget {
  const WorkbenchBottomPanel({
    super.key,
    required this.height,
    required this.collapsed,
    required this.minHeight,
    required this.maxHeight,
    required this.onHeightChanged,
    required this.onHeightCommitted,
    required this.onCollapsedToggle,
  });

  final double height;
  final bool collapsed;
  final double minHeight;
  final double maxHeight;

  /// Live height during a drag -- visual only, not persisted.
  final ValueChanged<double> onHeightChanged;

  /// The drag's final height, once. This is the persistence hook.
  final ValueChanged<double> onHeightCommitted;
  final VoidCallback onCollapsedToggle;

  static const collapseToggleKey = Key('workbench-bottom-panel-toggle');
  static const expandToggleKey = Key('workbench-bottom-panel-expand');
  static const splitterKey = Key('workbench-bottom-panel-splitter');
  static const headerKey = Key('workbench-bottom-panel-header');
  // REQ-UI-083 AC-003.
  static const contentKey = Key('workbench-bottom-panel-content');
  static const emptyKey = Key('workbench-bottom-panel-empty');
  // REQ-UI-099 AC-006: collapsed on a tab with no registered content.
  static const absentKey = Key('workbench-bottom-panel-absent');
  // REQ-UI-091 AC 4: per-pane tab-strip entry and its count badge, keyed by
  // pane id so tests can assert a specific pane's label/count directly.
  static Key paneTabKey(String paneId) =>
      Key('workbench-bottom-panel-tab-$paneId');
  static Key paneCountKey(String paneId) =>
      Key('workbench-bottom-panel-tab-$paneId-count');

  static const _collapsedBarHeight = 28.0;

  @override
  Widget build(BuildContext context) {
    final pageController = context.watch<WorkbenchPageController>();
    final panelController = context.watch<WorkbenchBottomPanelController>();
    final activePageId = pageController.activePage?.id;
    final content = panelController.contentFor(activePageId);
    final selectedPaneId = panelController.selectedPaneFor(activePageId);
    final selectedPane = content?.panes
        .where((pane) => pane.id == selectedPaneId)
        .firstOrNull;
    // bug-006: no content means no panel in either state. The collapsed
    // flag is one shell-wide preference, so a session saved with the panel
    // expanded on a run monitor page restored every content-less tab (Pipelines,
    // Runs) with an expanded, empty 'Bottom panel'. The preference is left
    // untouched; the panel reappears expanded once a tab registers content.
    if (content == null) {
      return const SizedBox.shrink(key: absentKey);
    }
    final title = selectedPane?.displayLabel ?? content.title;
    if (collapsed) {
      return SizedBox(
        height: _collapsedBarHeight,
        child: Material(
          color: context.tokens.colors.surface,
          child: InkWell(
            key: expandToggleKey,
            onTap: onCollapsedToggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
              child: Row(
                children: [
                  const Icon(Icons.keyboard_arrow_up, size: 18),
                  const SizedBox(width: AppSpacing.xs),
                  Text(title),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      // AC-006: without an explicit stretch, this Column gives the
      // splitter below only a LOOSE cross-axis (width) constraint, and
      // its inner ColoredBox -- childless, so it sizes to
      // `constraints.smallest` -- resolves to zero width under a loose
      // constraint, leaving nothing for a pointer to hit-test against
      // (mirrors WorkbenchShell's own Row/sidebar-splitter fix).
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ResizableSplitter(
          key: splitterKey,
          axis: Axis.vertical,
          extent: height,
          minExtent: minHeight,
          maxExtent: maxHeight,
          invert: true,
          onChanged: onHeightChanged,
          onDragEnd: onHeightCommitted,
        ),
        SizedBox(
          height: height,
          child: Material(
            color: context.tokens.colors.surface,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  key: headerKey,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.xs,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: content.panes.length < 2
                            ? Text(title)
                            : _PaneTabStrip(
                                pageId: activePageId!,
                                panes: content.panes,
                                selectedPaneId: selectedPaneId,
                                onSelect: (paneId) => context
                                    .read<WorkbenchBottomPanelController>()
                                    .selectPane(activePageId, paneId),
                              ),
                      ),
                      IconButton(
                        key: collapseToggleKey,
                        iconSize: 18,
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.keyboard_arrow_down),
                        onPressed: onCollapsedToggle,
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: selectedPane == null
                      ? const SizedBox.shrink(key: emptyKey)
                      : KeyedSubtree(
                          key: contentKey,
                          child: Builder(builder: selectedPane.builder),
                        ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// REQ-UI-091 AC 4: the header's pane tab strip, shown only once a tab has
// registered more than one pane. Renders each pane's label with its count
// badge (e.g. "Incidents 2") so a run's finding/thread totals are visible
// without opening the pane.
class _PaneTabStrip extends StatelessWidget {
  const _PaneTabStrip({
    required this.pageId,
    required this.panes,
    required this.selectedPaneId,
    required this.onSelect,
  });

  final String pageId;
  final List<WorkbenchBottomPanelPane> panes;
  final String? selectedPaneId;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final pane in panes)
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.xs),
              child: InkWell(
                key: WorkbenchBottomPanel.paneTabKey(pane.id),
                onTap: () => onSelect(pane.id),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: AppSpacing.xs,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        pane.label,
                        style: pane.id == selectedPaneId
                            ? theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              )
                            : theme.textTheme.bodyMedium,
                      ),
                      if (pane.count != null) ...[
                        const SizedBox(width: AppSpacing.xs),
                        Text(
                          key: WorkbenchBottomPanel.paneCountKey(pane.id),
                          '${pane.count}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
