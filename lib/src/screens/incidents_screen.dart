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

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../incidents/incident_group.dart';
import '../incidents/incidents_controller.dart';
import '../models/dag_snapshot.dart';
import '../models/project.dart';
import '../shell/workbench_page.dart';
import '../shell/workbench_page_controller.dart';
import '../theme/app_breakpoints.dart';
import '../theme/app_tokens.dart';
import '../theme/status_text.dart';
import '../tooltips/app_tooltips.dart';
import '../widgets/empty_state.dart';
import '../widgets/error_notice.dart';
import '../widgets/relative_time.dart';
import '../widgets/skeleton.dart';
import '../window/window_title.dart';

// REQ-UI-081 AC-003: the one incident-state colour mapping, shared with
// pipeline_monitor_screen.dart's own incident row (REQ-SERVER-028's Failure
// Detail Incidents block) via an import back into this file, so a resolved
// incident and a succeeded run read the same colour, and an open incident
// and a failed run read the same colour, everywhere an incident is rendered.
Color incidentStateColor(AppTokens tokens, {required bool resolved}) =>
    resolved ? tokens.status.succeeded : tokens.status.failed;

// REQ-UI-095 AC-003: the incident state *word* ("Resolved"/"Open") is drawn
// on top of [incidentStateColor]'s 0.12-alpha badge fill, not as an opaque
// badge/dot itself -- it needs the text-tint colour (gated against the
// card/surface contrast ratio), the same as every other status-word call
// site reads via `statusTextForState`. Delegates to that same DagNodeState
// switch (succeeded/failed map to `DagNodeState.completed`/`failed`) so this
// mapping can never drift from the shared one.
Color incidentStateTextColor(AppTokens tokens, {required bool resolved}) =>
    tokens.statusTextForState(
      resolved ? DagNodeState.completed : DagNodeState.failed,
    );

// REQ-UI-070: the dedicated cross-run, cross-pipeline incidents backlog --
// the UI entry point where operators discover open incidents across the
// workspace, then drill into the failing node's context in the run monitor
// (where the existing Failure Detail Incidents block, REQ-SERVER-028, is the
// contextual detail surface this view feeds into).
class IncidentsScreen extends StatelessWidget {
  const IncidentsScreen({
    super.key,
    required this.project,
    required this.controller,
  });

  final Project project;

  // Owned by the caller -- the shell's `incidents` tab is built from
  // `context.watch<IncidentsController>()` in `WorkbenchPageBodyBuilder`, the
  // same instance the overview's nav badge watches -- so the badge and this
  // view always share one connection and one incident set.
  final IncidentsController controller;

  static const loadingKey = Key('incidents-loading');
  static const errorKey = Key('incidents-error');
  static const emptyKey = Key('incidents-empty');
  static const listKey = Key('incidents-list');
  static const includeResolvedToggleKey = Key('incidents-include-resolved');
  static const pipelineFilterKey = Key('incidents-pipeline-filter');
  static Key rowKey(int incidentId) => Key('incidents-row-$incidentId');
  static Key severityKey(int incidentId) =>
      Key('incidents-row-severity-$incidentId');
  static Key stateChipKey(int incidentId) =>
      Key('incidents-row-state-$incidentId');
  static const clearAllKey = Key('incidents-clear-all');
  static const confirmClearAllKey = Key('incidents-confirm-clear-all');
  static Key timestampKey(int incidentId) =>
      Key('incidents-row-timestamp-$incidentId');

  @override
  Widget build(BuildContext context) {
    return ProjectTitleScope(
      controller: readWindowTitleController(context),
      projectName: project.name,
      child: ChangeNotifierProvider<IncidentsController>.value(
        value: controller,
        // REQ-UI-082 AC-005: no AppBar -- this is now only ever a page body,
        // and its title was the only thing the AppBar carried (no actions),
        // now duplicated by the breadcrumb bar and the tab chip.
        child: Scaffold(
          body: Consumer<IncidentsController>(
            builder: (context, controller, _) {
              if (controller.isLoading && controller.groups.isEmpty) {
                return const SkeletonList(key: IncidentsScreen.loadingKey);
              }
              if (controller.error != null) {
                return Center(
                  key: IncidentsScreen.errorKey,
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: ErrorNotice(
                      message: 'Could not load incidents.',
                      onRetry: () => unawaited(controller.refresh()),
                      details: controller.error,
                    ),
                  ),
                );
              }
              final groups = controller.groups;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _FilterBar(controller: controller),
                  const Divider(height: 1, thickness: 1),
                  Expanded(
                    child: groups.isEmpty
                        ? _IncidentsEmptyState(controller: controller)
                        : ListView.builder(
                            key: IncidentsScreen.listKey,
                            itemCount: groups.length,
                            itemBuilder: (context, index) => _IncidentRow(
                              project: project,
                              controller: controller,
                              group: groups[index],
                            ),
                          ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({required this.controller});

  final IncidentsController controller;

  @override
  Widget build(BuildContext context) {
    final pipelineIds = controller.pipelineIdsWithIncidents;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.sm),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 16,
        runSpacing: 8,
        children: [
          Tooltip(
            message: AppTooltips.incidents.includeResolvedToggle,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Show resolved'),
                Switch(
                  key: IncidentsScreen.includeResolvedToggleKey,
                  value: controller.includeResolved,
                  onChanged: controller.setIncludeResolved,
                ),
              ],
            ),
          ),
          Tooltip(
            message: controller.pipelineFilter == null
                ? AppTooltips.incidents.pipelineFilter
                : AppTooltips.incidents.clearPipelineFilter,
            // REQ-UI-087 AC-001: a pipeline name is arbitrary-length text
            // this filter does not own -- bounding the button's width and
            // ellipsizing its items is what keeps a long name from
            // overflowing the row at a narrow width.
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: DropdownButton<String?>(
                key: IncidentsScreen.pipelineFilterKey,
                isExpanded: true,
                value: controller.pipelineFilter,
                hint: const Text('All pipelines'),
                items: [
                  const DropdownMenuItem<String?>(
                    child: Text('All pipelines'),
                  ),
                  for (final id in pipelineIds)
                    DropdownMenuItem<String?>(
                      value: id,
                      child: Text(
                        controller.pipelineName(id),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: controller.setPipelineFilter,
              ),
            ),
          ),
          Tooltip(
            message: AppTooltips.incidents.clearAll,
            child: OutlinedButton(
              key: IncidentsScreen.clearAllKey,
              onPressed: controller.clearableCount == 0
                  ? null
                  : () => unawaited(_clearAll(context)),
              child: const Text('Clear all'),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _clearAll(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final count = controller.clearableCount;
    final incidentIds = controller.clearableIds;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          count == 1 ? 'Clear 1 open incident?' : 'Clear $count open incidents?',
        ),
        content: const Text(
          'This only clears the list. It fixes nothing, and a step that fails '
          'again opens a new incident.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: IncidentsScreen.confirmClearAllKey,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Clear all'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await controller.clear(incidentIds);
    } catch (error) {
      messenger?.showSnackBar(
        SnackBar(content: Text('Could not clear the incidents: $error')),
      );
    }
  }
}

// AC-001: the empty branch is filter-aware -- an empty list here means
// either the workspace genuinely has no incidents, or the current filter
// (pipeline dropdown / include-resolved toggle) is hiding some. Distinguish
// them via `pipelineIdsWithIncidents`, which is derived from the controller's
// unfiltered fetch: if it is empty too, no incident of any kind exists.
class _IncidentsEmptyState extends StatelessWidget {
  const _IncidentsEmptyState({required this.controller});

  final IncidentsController controller;

  @override
  Widget build(BuildContext context) {
    final noIncidentsAtAll = controller.pipelineIdsWithIncidents.isEmpty;
    if (noIncidentsAtAll) {
      return const EmptyState(
        key: IncidentsScreen.emptyKey,
        icon: Icons.check_circle,
        title: 'No incidents',
        message: 'Nothing has gone wrong in this project.',
      );
    }
    return EmptyState(
      key: IncidentsScreen.emptyKey,
      icon: Icons.check_circle,
      title: 'No matching incidents',
      message: 'The current filter is hiding every incident in this '
          'workspace.',
      actionLabel: 'Clear filters',
      onAction: () {
        controller.setPipelineFilter(null);
        controller.setIncludeResolved(true);
      },
    );
  }
}

class _IncidentRow extends StatelessWidget {
  const _IncidentRow({
    required this.project,
    required this.controller,
    required this.group,
  });

  final Project project;
  final IncidentsController controller;
  final IncidentGroup group;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final incident = group.newest;
    final stateColor =
        incidentStateColor(context.tokens, resolved: incident.resolved);
    final pipelineName = controller.pipelineName(
      incident.openPipelineId,
    );
    final subtitleParts = [
      pipelineName,
      if (incident.nodeId != null) incident.nodeId!,
      group.occurrenceCount == 1
          ? '1 occurrence'
          : '${group.occurrenceCount} occurrences',
      if (group.runCount > 1) '${group.runCount} runs',
    ];
    // REQ-UI-100 AC-006: relative timestamp, never the raw ISO value.
    final timestamp = RelativeTimestamp(
      incident.lastOccurredAt,
      key: IncidentsScreen.timestampKey(incident.id),
      style: theme.textTheme.bodySmall,
    );
    if (context.isCompact) {
      return _buildCard(context, subtitleParts, timestamp, stateColor);
    }

    return ListTile(
      key: IncidentsScreen.rowKey(incident.id),
      title: Text(incident.failureReason),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [Text(subtitleParts.join(' · ')), timestamp],
      ),
      leading: Text(
        incident.severity,
        key: IncidentsScreen.severityKey(incident.id),
        style: theme.textTheme.bodySmall?.copyWith(
          color: scheme.error,
          fontWeight: FontWeight.w600,
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            key: IncidentsScreen.stateChipKey(incident.id),
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xxs),
            decoration: BoxDecoration(
              color: stateColor.withValues(alpha: 0.12),
              borderRadius: AppRadius.phoneCardRadius,
            ),
            child: Text(
              incident.resolved ? 'Resolved' : 'Open',
              style: theme.textTheme.labelSmall?.copyWith(
                color: incidentStateTextColor(
                  context.tokens,
                  resolved: incident.resolved,
                ),
              ),
            ),
          ),
        ],
      ),
      // AC-003: navigates to the failing node in the newest run's monitor.
      onTap: () => _openMonitor(context),
    );
  }

  void _openMonitor(BuildContext context) {
    final incident = group.newest;
    context.read<WorkbenchPageController>().open(
      WorkbenchPage(
        id: WorkbenchPage.idFor(
          kind: WorkbenchPageKind.runMonitor,
          runId: incident.rootRunId,
        ),
        kind: WorkbenchPageKind.runMonitor,
        title: controller.pipelineName(incident.openPipelineId),
        pipelineId: incident.openPipelineId,
        runId: incident.rootRunId,
        nodeId: incident.openNodeId,
      ),
    );
  }

  // REQ-UI-100 AC-006: the phone's stacked incident card -- reason, severity
  // and state, context, relative time.
  Widget _buildCard(
    BuildContext context,
    List<String> contextParts,
    Widget timestamp,
    Color stateColor,
  ) {
    final theme = Theme.of(context);
    final incident = group.newest;
    return Card(
      key: IncidentsScreen.rowKey(incident.id),
      margin: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
      ),
      child: InkWell(
        onTap: () => _openMonitor(context),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                incident.failureReason,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  Text(
                    incident.severity,
                    key: IncidentsScreen.severityKey(incident.id),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Container(
                    key: IncidentsScreen.stateChipKey(incident.id),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                      vertical: AppSpacing.xxs,
                    ),
                    decoration: BoxDecoration(
                      color: stateColor.withValues(alpha: 0.12),
                      borderRadius: AppRadius.phoneCardRadius,
                    ),
                    child: Text(
                      incident.resolved ? 'Resolved' : 'Open',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: incidentStateTextColor(
                          context.tokens,
                          resolved: incident.resolved,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                contextParts.join(' · '),
                style: theme.textTheme.bodySmall,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: AppSpacing.xxs),
              Semantics(label: incident.lastOccurredAt, child: timestamp),
            ],
          ),
        ),
      ),
    );
  }
}
