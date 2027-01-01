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

import '../copy/status_labels.dart';
import '../models/pipeline.dart';
import '../models/pipeline_run.dart';
import '../models/project.dart';
import '../running/running_pipelines_controller.dart';
import '../shell/open_run_monitor.dart';
import '../shell/workbench_destination.dart';
import '../shell/workbench_destinations.dart';
import '../shell/workbench_page.dart';
import '../shell/workbench_page_controller.dart';
import '../theme/app_breakpoints.dart';
import '../theme/app_tokens.dart';
import '../theme/status_palette.dart';
import '../tooltips/app_tooltips.dart';
import '../widgets/empty_state.dart';
import '../widgets/relative_time.dart';
import '../widgets/status_dot.dart';
import 'new_pipeline_dialog.dart';
import 'pipeline_overview_controller.dart';
import 'pipeline_overview_keys.dart';
import 'pipeline_overview_preferences.dart';

// REQ-UI-086: the single filterable pipelines table replacing the three
// stacked lists (Available/Running/Recent) the retired pipeline overview
// screen used to render; since REQ-UI-111 it lives on `ProjectOverviewTab`.
// Running runs stay reachable through `WorkbenchSidebar`'s "Runs" section;
// the most recent terminal run per pipeline now feeds this table's last-run
// cell instead of its own section.
class PipelinesTable extends StatelessWidget {
  const PipelinesTable({
    super.key,
    required this.project,
    required this.onLaunch,
  });

  final Project project;

  /// Invoked with the pipeline to launch when the row's Run action is
  /// pressed. Screen-level state (which pipeline the launch panel shows),
  /// not controller state -- see the rationale in
  /// `project_overview_tab.dart`.
  final ValueChanged<Pipeline> onLaunch;

  // REQ-UI-091 AC 5: the Pack column's cell key, so a row's pack provenance
  // can be asserted independently of the (now removed) inline Name-cell chip.
  static Key packCellKey(String pipelineId) =>
      Key('pipelines-table-pack-cell-$pipelineId');

  // The badge shown beside a pipeline that comes from the operator's personal
  // pack source.
  static Key personalBadgeKey(String pipelineId) =>
      Key('pipelines-table-personal-badge-$pipelineId');

  // REQ-UI-102 AC-6: the Binding profile column's cell key, mirroring
  // [packCellKey].
  static Key bindingCellKey(String pipelineId) =>
      Key('pipelines-table-binding-cell-$pipelineId');

  // REQ-UI-102 AC-6: the toolbar row's pipeline-count text and New pipeline
  // action, above the filter field and column headers.
  static const countKey = Key('pipelines-table-count');
  static const newPipelineKey = Key('pipelines-table-new-pipeline');
  // Row action shared width, so `_TableHeaderRow`'s trailing spacer stays
  // aligned with the labelled Run button that replaced the bare icon.
  static const double _rowActionWidth = 96;

  // Below this toolbar width the labelled sort and New pipeline controls
  // no longer fit beside the count text, so both drop to icon buttons.
  static const double _narrowToolbarWidth = 360;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<PipelineOverviewController>();
    final available = controller.displayedAvailable;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.lg,
            AppSpacing.lg,
            AppSpacing.sm,
          ),
          child: _TableToolbar(project: project),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(
            AppSpacing.lg,
            0,
            AppSpacing.lg,
            AppSpacing.sm,
          ),
          child: _FilterField(),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: _TableHeaderRow(),
        ),
        const Divider(height: 1, thickness: 1),
        Expanded(
          child: available.isEmpty
              ? _buildEmptyState(context, controller)
              : (controller.sortMode == PipelineSortMode.manual
                    ? ReorderableListView.builder(
                        key: PipelineOverviewKeys.availableList,
                        // Pre-existing defect fix (unrelated to REQ-UI-089):
                        // on desktop, the framework's own automatic drag
                        // handle (`buildDefaultDragHandles: true`) is
                        // appended at the row's trailing edge -- exactly
                        // where this row already places its own Run
                        // IconButton -- and silently swallows every tap
                        // aimed at it (confirmed: the Run button becomes
                        // untappable in the default, manual sort mode).
                        // Supplying an explicit drag handle on the row's
                        // otherwise-inert leading badge instead keeps
                        // reordering available without contesting the
                        // trailing button's hit-test region.
                        buildDefaultDragHandles: false,
                        itemCount: available.length,
                        onReorder: controller.reorderManual,
                        itemBuilder: (context, index) {
                          final pipeline = available[index];
                          return _PipelineRow(
                            key: ValueKey('available-${pipeline.id}'),
                            index: index,
                            pipeline: pipeline,
                            onLaunch: onLaunch,
                          );
                        },
                      )
                    : ListView.builder(
                        key: PipelineOverviewKeys.availableList,
                        itemCount: available.length,
                        itemBuilder: (context, index) {
                          final pipeline = available[index];
                          return _PipelineRow(
                            key: ValueKey('available-${pipeline.id}'),
                            pipeline: pipeline,
                            onLaunch: onLaunch,
                          );
                        },
                      )),
        ),
      ],
    );
  }

  // REQ-UI-089 AC-001: a filtered-to-nothing result (the user typed a query
  // that matches no pipeline) is a search no-result, not the true "no
  // pipelines at all" state -- it keeps a plain, actionless notice so the
  // filter box stays the obvious next step, rather than offering "Install a
  // pack" while pipelines the user already has are simply hidden by their
  // own query.
  Widget _buildEmptyState(
    BuildContext context,
    PipelineOverviewController controller,
  ) {
    if (controller.filterQuery.trim().isNotEmpty) {
      return const Center(
        key: PipelineOverviewKeys.emptyAvailable,
        child: Text('No pipelines match your filter.'),
      );
    }
    return EmptyState(
      key: PipelineOverviewKeys.emptyAvailable,
      icon: Icons.account_tree_outlined,
      title: 'No pipelines yet',
      message: 'Pipelines come from installed packs, or you can build one '
          'in the pipeline editor.',
      actionLabel: 'Install a pack',
      onAction: () {
        WorkbenchDestinations.select(
          context.read<WorkbenchPageController>(),
          WorkbenchDestination.packs,
        );
      },
    );
  }
}

// Column headings above the table body. Flex ratios mirror `_PipelineRow`'s
// own so headings line up with their cells.
class _TableHeaderRow extends StatelessWidget {
  const _TableHeaderRow();

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall;
    Widget header(String label) =>
        Text(label, style: style, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        children: [
          const SizedBox(width: 32),
          Expanded(flex: 3, child: header('Name')),
          Expanded(flex: 1, child: header('Pack')),
          Expanded(flex: 1, child: header('Binding profile')),
          Expanded(flex: 2, child: header('Last run')),
          const SizedBox(width: PipelinesTable._rowActionWidth),
        ],
      ),
    );
  }
}

// REQ-UI-102 AC-6: pipeline count, sort control and New pipeline action,
// above the filter field and column headers. Replaces the sort toggle's old
// home in `pipeline_overview_screen.dart`'s header row -- unlabelled and
// with no visible count anywhere -- with a labelled control and a stated
// count (SHELL-13).
class _TableToolbar extends StatelessWidget {
  const _TableToolbar({required this.project});

  final Project project;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<PipelineOverviewController>();
    final count = controller.displayedAvailable.length;
    final style = Theme.of(context).textTheme.labelMedium;
    // REQ-UI-102 AC-6 / REQ-UI-087 AC-001: a labelled "New pipeline" button
    // plus the sort control and count text overflow a 360px compact width.
    // The count text ellipsizes instead of forcing its full width, and the
    // narrowest (compact) width drops the button's label -- an icon button
    // with the same tooltip and key, so the row always fits.
    //
    // REQ-UI-111: the table also gets narrow on a wide window, when the
    // overview page docks the launch panel beside it inside the workbench --
    // so the toolbar measures its own width rather than the window's.
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = context.isCompact ||
            constraints.maxWidth < PipelinesTable._narrowToolbarWidth;
        return _buildRow(context, count: count, style: style, narrow: narrow);
      },
    );
  }

  Widget _buildRow(
    BuildContext context, {
    required int count,
    required TextStyle? style,
    required bool narrow,
  }) {
    final newPipelineButton = narrow
        ? IconButton(
            key: PipelinesTable.newPipelineKey,
            icon: const Icon(Icons.add, size: 18),
            tooltip: 'New pipeline',
            onPressed: () => _createNewPipeline(context),
          )
        : FilledButton.icon(
            key: PipelinesTable.newPipelineKey,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('New pipeline'),
            onPressed: () => _createNewPipeline(context),
          );
    return Row(
      children: [
        Expanded(
          child: Text(
            count == 1 ? '1 pipeline' : '$count pipelines',
            key: PipelinesTable.countKey,
            style: style,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        _SortModeToggle(narrow: narrow),
        const SizedBox(width: AppSpacing.sm),
        newPipelineButton,
      ],
    );
  }

  Future<void> _createNewPipeline(BuildContext context) async {
    final overview = context.read<PipelineOverviewController>();
    final pageController = context.read<WorkbenchPageController>();
    final relativePath = await showNewPipelineDialog(context, project: project);
    if (relativePath == null) return;

    await overview.refreshPipelines();
    final created = overview.allPipelines
        .where((p) => p.pipelineConfig == relativePath)
        .firstOrNull;
    if (created == null) return;

    pageController.open(
      WorkbenchPage(
        id: WorkbenchPage.idFor(
          kind: WorkbenchPageKind.pipelineEditor,
          pipelineId: created.id,
        ),
        kind: WorkbenchPageKind.pipelineEditor,
        title: created.name,
        pipelineId: created.id,
      ),
    );
  }
}

// REQ-UI-102 AC-6: a labelled control replacing the bare sort icon --
// `pipeline_overview_screen.dart`'s former `_SortModeToggle`, moved into
// this toolbar. Keeps `PipelineOverviewKeys.sortToggle`.
class _SortModeToggle extends StatelessWidget {
  const _SortModeToggle({required this.narrow});

  /// Whether the toolbar is too narrow for the labelled variant.
  final bool narrow;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<PipelineOverviewController>();
    final isManual = controller.sortMode == PipelineSortMode.manual;
    final tooltipMessage = isManual
        ? AppTooltips.overview.sortAlphabetically
        : AppTooltips.overview.sortManually;
    final icon = Icon(isManual ? Icons.drag_handle : Icons.sort_by_alpha);
    void onPressed() => controller.setSortMode(
      isManual ? PipelineSortMode.alphabetical : PipelineSortMode.manual,
    );
    // REQ-UI-087 AC-001: the labelled variant ("Sort: Manual"/"Sort: A-Z")
    // is one of several toolbar controls that overflow a 360px compact
    // width -- drop to an icon-only button there, keeping the same key and
    // tooltip.
    if (narrow) {
      return IconButton(
        key: PipelineOverviewKeys.sortToggle,
        icon: icon,
        tooltip: tooltipMessage,
        onPressed: onPressed,
      );
    }
    return Tooltip(
      message: tooltipMessage,
      child: TextButton.icon(
        key: PipelineOverviewKeys.sortToggle,
        icon: icon,
        label: Text(isManual ? 'Sort: Manual' : 'Sort: A-Z'),
        onPressed: onPressed,
      ),
    );
  }
}

class _FilterField extends StatefulWidget {
  const _FilterField();

  @override
  State<_FilterField> createState() => _FilterFieldState();
}

class _FilterFieldState extends State<_FilterField> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: context.read<PipelineOverviewController>().filterQuery,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      key: PipelineOverviewKeys.filterField,
      controller: _controller,
      decoration: const InputDecoration(
        prefixIcon: Icon(Icons.search),
        hintText: 'Filter by name or pack',
        border: OutlineInputBorder(),
        isDense: true,
      ),
      onChanged: (value) =>
          context.read<PipelineOverviewController>().setFilterQuery(value),
    );
  }
}

class _PipelineRow extends StatelessWidget {
  const _PipelineRow({
    super.key,
    this.index,
    required this.pipeline,
    required this.onLaunch,
  });

  /// The row's position in the manual-sort `ReorderableListView`, or `null`
  /// under alphabetical sort (a plain `ListView` with no drag affordance).
  /// Required by `ReorderableDragStartListener` to report drag-and-drop.
  final int? index;

  final Pipeline pipeline;
  final ValueChanged<Pipeline> onLaunch;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<PipelineOverviewController>();
    final invocable = pipeline.userInvocable;
    final lastRun = controller.lastRunFor(pipeline.id);
    final packLabel = pipeline.packLabel;
    final bindingLabel = bindingProfileBadgeLabel(
      pipeline.declaredBindingProfile,
    );

    Widget leadingBadge = SizedBox(
      width: 32,
      child: invocable
          ? Tooltip(
              message: AppTooltips.overview.lastRunStatus(pipeline.status),
              // REQ-UI-097 AC-008: the status dot carries its icon, so the
              // last-run state never reads by colour alone.
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  const Icon(Icons.account_tree_outlined, size: 20),
                  Positioned(
                    right: -4,
                    top: -4,
                    child: StatusDot(
                      state: runStatusToState(pipeline.status),
                      size: 14,
                    ),
                  ),
                ],
              ),
            )
          : const Icon(Icons.visibility_off_outlined, size: 20),
    );
    // Manual sort mode's own drag handle (see the REQ-UI-089-unrelated
    // defect note at this row's `ReorderableListView.builder` call site) --
    // placed on the leading badge, well clear of the trailing Run button.
    final dragIndex = index;
    if (dragIndex != null) {
      leadingBadge = ReorderableDragStartListener(
        index: dragIndex,
        child: leadingBadge,
      );
    }

    return InkWell(
      key: PipelineOverviewKeys.availableTile,
      onTap: () => _openEditor(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.sm,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            leadingBadge,
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    pipeline.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (!invocable)
                    Text(
                      'Not user-invocable',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
              ),
            ),
            Expanded(
              flex: 1,
              child: Align(
                key: PipelinesTable.packCellKey(pipeline.id),
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xxs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (packLabel == null && !pipeline.isPersonal)
                      const Text('—'),
                    if (packLabel != null)
                      Tooltip(
                        message:
                            '${AppTooltips.overview.packBadge} (${pipeline.pack})',
                        child: _Chip(label: packLabel),
                      ),
                    // Where the pipeline comes from, when that is the
                    // operator's own pack source rather than a project or
                    // the platform.
                    if (pipeline.isPersonal)
                      Tooltip(
                        message: AppTooltips.overview.personalBadge,
                        child: _Chip(
                          key: PipelinesTable.personalBadgeKey(pipeline.id),
                          label: 'personal',
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Expanded(
              flex: 1,
              child: Align(
                key: PipelinesTable.bindingCellKey(pipeline.id),
                alignment: Alignment.centerLeft,
                child: bindingLabel == null
                    ? const SizedBox.shrink()
                    // REQ-UI-102 AC-6: a tooltip on the binding chip too,
                    // mirroring the pack chip -- the full label may
                    // ellipsize at narrow widths.
                    : Tooltip(
                        message: bindingLabel,
                        child: _Chip(label: bindingLabel),
                      ),
              ),
            ),
            Expanded(
              flex: 2,
              child: _LastRunCell(pipeline: pipeline, lastRun: lastRun),
            ),
            // REQ-UI-102 AC-6: a labelled action, not a bare play icon --
            // LAUNCH-01 found the unlabelled icon undiscoverable.
            SizedBox(
              width: PipelinesTable._rowActionWidth,
              child: Align(
                alignment: Alignment.centerRight,
                child: Tooltip(
                  message: invocable
                      ? AppTooltips.overview.runPipeline
                      : AppTooltips.overview.runPipelineDisabled,
                  child: OutlinedButton.icon(
                    key: PipelineOverviewKeys.runPipeline,
                    icon: const Icon(Icons.play_arrow, size: 16),
                    label: const Text('Run'),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: invocable ? () => onLaunch(pipeline) : null,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // REQ-UI-041 AC-001/AC-004: tapping the row opens the editor -- no run is
  // triggered and the launch panel is not opened.
  void _openEditor(BuildContext context) {
    context.read<WorkbenchPageController>().open(
      WorkbenchPage(
        id: WorkbenchPage.idFor(
          kind: WorkbenchPageKind.pipelineEditor,
          pipelineId: pipeline.id,
        ),
        kind: WorkbenchPageKind.pipelineEditor,
        title: pipeline.name,
        pipelineId: pipeline.id,
      ),
    );
  }
}

// REQ-UI-086: the last-run cell -- `#<runNumber> · <status> · <relative
// age>`, or a neutral "never run" notice when the pipeline has no known run.
// A "never run" cell is not tappable; a populated one opens that run's
// monitor page, constructed exactly as the deleted `_RecentRunTile` did so a
// pipeline with several runs lands on the right one.
class _LastRunCell extends StatelessWidget {
  const _LastRunCell({required this.pipeline, required this.lastRun});

  final Pipeline pipeline;
  final PipelineRun? lastRun;

  @override
  Widget build(BuildContext context) {
    final run = lastRun;
    final style = Theme.of(context).textTheme.bodySmall;
    if (run == null) {
      return Text(
        'never run',
        key: PipelineOverviewKeys.lastRunCell(pipeline.id),
        style: style,
      );
    }

    // REQ-UI-099 bug-005: the engine keeps a run paused on a human gate
    // `running`, so rendering `run.status` here said "Running" where the
    // sidebar, Needs you and the Runs page said "Waiting for you" for the same
    // run. The live controller owns that rule; it is absent only where this
    // table is mounted outside the workbench shell (e.g. isolated widget
    // tests), which has no live run state to consult.
    final status =
        context.watch<RunningPipelinesController?>()?.displayStatusFor(run) ??
        run.status;
    final statusColor = context.tokens.status.forRunStatus(status);
    // REQ-UI-089 AC-004: the age renders via the shared [RelativeTimestamp]
    // (relative text + absolute-ISO tooltip) instead of this cell's own
    // duplicate formatter -- split into two `Text` siblings (rather than one
    // interpolated string) so the tooltip attaches to the age alone, the
    // same pattern the run-event tiles this table replaced already used.
    return InkWell(
      key: PipelineOverviewKeys.lastRunCell(pipeline.id),
      onTap: () {
        openRunMonitorPage(
          context.read<WorkbenchPageController>(),
          pipeline: pipeline,
          runId: run.id,
        );
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.history, size: 14, color: statusColor),
          const SizedBox(width: 4),
          Flexible(
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '#${run.runNumber} · ${runStatusLabel(status)} · ',
                  style: style,
                ),
                RelativeTimestamp(run.startedAt, style: style),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// Small labelled badge shared by the pack-provenance and binding-profile
// columns (moved from `pipeline_overview_screen.dart`'s `_PackChip`, which
// this table now owns).
class _Chip extends StatelessWidget {
  const _Chip({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: AppSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: context.tokens.colors.surface,
        borderRadius: AppRadius.badgeRadius,
      ),
      child: Text(
        label,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
