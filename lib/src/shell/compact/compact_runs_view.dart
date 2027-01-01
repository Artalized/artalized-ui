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

import '../../copy/status_labels.dart';
import '../../models/pipeline.dart';
import '../../models/project.dart';
import '../../pipelines/pipeline_overview_controller.dart';
import '../../running/running_pipelines_api_service.dart' show RunningPipelineRow;
import '../../running/running_pipelines_controller.dart';
import '../../screens/pipeline_launcher_screen.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/section_header.dart';
import '../../widgets/truncated_name.dart';
import '../open_run_monitor.dart';
import '../workbench_activity_controller.dart';
import '../workbench_page.dart';
import '../workbench_page_controller.dart';
import 'compact_content_host.dart';
import 'compact_run_card.dart';

// REQ-UI-093 AC-001 (task-05): the entry point of the Launch destination
// (`_CompactLaunchView` in `compact_shell.dart`), its only phone call site.
// Looking up the ancestor `CompactContentHostState` from [context] reaches the
// nested detail host, so the launcher renders in-shell with the navigation bar
// still visible.
//
// [onLaunched], when given, fires only after a *successful* trigger --
// `PipelineLauncherScreen` pops `true` in that case (`false`/`null` on
// cancel) and `CompactContentHost.openDetail`'s `onClosed` hands that value
// back here. The Launch destination uses it to switch to Runs so a successful
// trigger doesn't just return the user to the picker list they came from.
void openCompactPipelineLauncher(
  BuildContext context, {
  required Project project,
  required Pipeline pipeline,
  VoidCallback? onLaunched,
}) {
  final host = context.findAncestorStateOfType<CompactContentHostState>();
  host?.openDetail(
    id: 'launcher-${pipeline.id}',
    title: 'Launch ${pipeline.name}',
    builder: (_) => PipelineLauncherScreen(project: project, pipeline: pipeline),
    onClosed: (result) {
      if (result == true) onLaunched?.call();
    },
  );
}

// REQ-UI-087 AC-002/AC-003: the compact Runs destination -- the single
// column a phone-width `CompactShell` composes into its Runs page. Renders
// Needs you, Active runs and Recent runs, in that order, reusing
// the same three controllers `WorkbenchShell` already composes per project
// (`WorkbenchActivityController`, `RunningPipelinesController`,
// `PipelineOverviewController`) rather than opening a parallel subscription
// -- see task-02's Rationale.
class CompactRunsView extends StatelessWidget {
  const CompactRunsView({super.key});

  static const sectionNeedsYouKey = Key('compact-runs-section-needs-you');
  static const sectionActiveKey = Key('compact-runs-section-active');
  static const sectionRecentKey = Key('compact-runs-section-recent');
  static const emptyKey = Key('compact-runs-empty');

  static Key needsYouRowKey(String runId, String nodeId) =>
      Key('compact-runs-needs-you-row-$runId-$nodeId');
  static Key activeRowKey(String runId) => Key('compact-runs-active-row-$runId');
  static Key replyKey(String runId, String nodeId) =>
      Key('compact-runs-reply-$runId-$nodeId');
  static Key pauseKey(String runId) => Key('compact-runs-pause-$runId');
  // REQ-SERVER-037: the Resume counterpart, shown in place of [pauseKey] on
  // a `paused` run.
  static Key resumeKey(String runId) => Key('compact-runs-resume-$runId');
  static Key stopKey(String runId) => Key('compact-runs-stop-$runId');
  static Key openKey(String runId) => Key('compact-runs-open-$runId');
  // REQ-UI-096 AC6: a Needs-you card's `Waiting on <node>` line.
  static Key waitingNodeKey(String runId) =>
      Key('compact-runs-waiting-node-$runId');
  static Key progressKey(String runId) => Key('compact-runs-progress-$runId');
  static Key recentRowKey(String runId) => Key('compact-runs-recent-row-$runId');

  void _openRun(
    BuildContext context, {
    required String runId,
    String? pipelineId,
    String? title,
    String? nodeId,
  }) {
    final pages = context.read<WorkbenchPageController>();
    // REQ-UI-096 AC3: a Needs-you card (the only caller passing [nodeId])
    // lands answer-focused on the waiting node.
    if (nodeId != null) {
      openRunToAnswer(
        pages,
        runId: runId,
        pipelineId: pipelineId,
        title: title ?? runId,
        nodeId: nodeId,
      );
      return;
    }
    pages.open(
      WorkbenchPage(
        id: WorkbenchPage.idFor(kind: WorkbenchPageKind.runMonitor, runId: runId),
        kind: WorkbenchPageKind.runMonitor,
        title: title ?? runId,
        pipelineId: pipelineId,
        runId: runId,
      ),
    );
  }

  /// Wraps a row in the shared phone card shape/min height, rather than
  /// hard-coding a new radius or row height literal at the call site.
  Widget _phoneRow(Widget child) => Card(
    margin: const EdgeInsets.symmetric(
      horizontal: AppSpacing.sm,
      vertical: AppSpacing.xxs,
    ),
    shape: const RoundedRectangleBorder(borderRadius: AppRadius.phoneCardRadius),
    child: ConstrainedBox(
      constraints: const BoxConstraints(
        minHeight: AppSpacing.listRowHeightPhone,
      ),
      child: child,
    ),
  );

  /// Resolves the [RunningPipelineRow] backing a `waitingForYouItems` entry,
  /// so the Needs-you section renders the same [CompactRunCard] the Active
  /// runs section does rather than a distinct, simpler row (task-04 hangs
  /// its Reply composer off this shared card).
  RunningPipelineRow? _findRow(RunningPipelinesController controller, String runId) {
    for (final row in controller.runningRuns) {
      if (row.runId == runId) return row;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final project = context.watch<Project>();
    final activity = context.watch<WorkbenchActivityController>();
    final runningPipelines = context.watch<RunningPipelinesController>();
    final overview = context.watch<PipelineOverviewController>();

    // Only once both sources have loaded, so the message never stands in for
    // runs that are still on their way or could not be fetched.
    final hasNoRuns =
        runningPipelines.hasLoadedRuns(project.id) &&
        !overview.isLoading &&
        overview.error == null &&
        runningPipelines.runningRuns.isEmpty &&
        overview.recentTerminalRuns.isEmpty;
    if (hasNoRuns) {
      // Without a forced size the message is only as wide as its text and
      // sits against the left edge.
      return const SizedBox.expand(
        child: EmptyState(
          key: emptyKey,
          icon: Icons.play_circle_outline,
          title: 'No runs yet',
          message: 'Start a pipeline from the Launch tab.',
        ),
      );
    }

    return ListView(
      children: [
        _SectionHeader(key: sectionNeedsYouKey, title: 'Needs you'),
        for (final item in activity.waitingForYouItems)
          if (_findRow(runningPipelines, item.runId) case final row?)
            KeyedSubtree(
              key: needsYouRowKey(item.runId, item.nodeId),
              child: CompactRunCard(
                row: row,
                // REQ-UI-093 AC-003: the Needs-you row's own waiting node --
                // a Needs-you entry always names the node this item is for.
                waitingNodeId: item.nodeId,
                waitingNodeName: item.nodeName,
                onOpen: () => _openRun(
                  context,
                  runId: item.runId,
                  pipelineId: row.pipelineId,
                  title: item.pipelineName,
                  // The DAG short id, never the display name -- the monitor
                  // keys its selection by id (REQ-UI-082 bug-001).
                  nodeId: item.nodeId,
                ),
              ),
            ),
        const Divider(height: 1),
        _SectionHeader(key: sectionActiveKey, title: 'Active runs'),
        // REQ-UI-096 AC6: a waiting run already has its Needs-you card above
        // (`waitingForYouItems` derives from the same `hitlNeededNodes`), so
        // it is not repeated here; every card left has nothing waiting.
        for (final row in runningPipelines.runningRuns)
          if (row.hitlNeededNodes.isEmpty)
            CompactRunCard(
              row: row,
              onOpen: () => _openRun(
                context,
                runId: row.runId,
                pipelineId: row.pipelineId,
                title: row.pipelineName,
              ),
            ),
        const Divider(height: 1),
        _SectionHeader(key: sectionRecentKey, title: 'Recent runs'),
        for (final view in overview.recentTerminalRuns)
          _phoneRow(
            ListTile(
              key: recentRowKey(view.run.id),
              leading: const Icon(Icons.history),
              title: TruncatedName(view.pipelineName),
              subtitle: Text(
                '${view.shortRunId} · ${runStatusLabel(view.run.status)}',
              ),
              onTap: () => _openRun(
                context,
                runId: view.run.id,
                pipelineId: view.pipelineId,
                title: view.pipelineName,
              ),
            ),
          ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    // REQ-UI-098 AC-003: `SectionHeader` is the only allowed
    // `.toUpperCase()` site.
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.xs,
      ),
      child: SectionHeader(title: title),
    );
  }
}
