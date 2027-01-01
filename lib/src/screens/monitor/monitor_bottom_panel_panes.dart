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

import '../../chat/chat_indicator_controller.dart';
import '../../chat/thread_list_drawer.dart';
import '../../copy/status_labels.dart';
import '../../models/dag_snapshot.dart';
import '../../models/pipeline_run.dart';
import '../../models/project.dart';
import '../../monitor/pipeline_monitor_api_service.dart';
import '../../monitor/pipeline_monitor_controller.dart';
import '../../threads/node_thread_controller.dart';
import '../../threads/node_thread_view.dart';
import 'monitor_detail_sections.dart';
import '../../theme/app_tokens.dart';

// REQ-UI-091 AC 4: the run monitor's bottom-panel "Run log" pane -- a
// run-level (not node-level) view of every DAG node's terminal/interim
// state, sourced from the same `DagSnapshot` the DAG/inspector panes already
// hold. No new fetch: the snapshot is already kept live by
// `PipelineMonitorController`'s existing subscription.
class RunLogPane extends StatelessWidget {
  const RunLogPane({super.key, required this.controller});

  final PipelineMonitorController controller;

  static const listKey = Key('monitor-run-log-list');
  static const emptyKey = Key('monitor-run-log-empty');

  @override
  Widget build(BuildContext context) {
    final nodes = controller.dag?.nodes ?? const <DagNode>[];
    if (nodes.isEmpty) {
      return const Center(
        key: emptyKey,
        child: Text('No run log entries yet.'),
      );
    }
    return ListView.builder(
      key: listKey,
      itemCount: nodes.length,
      itemBuilder: (context, index) {
        final node = nodes[index];
        return ListTile(
          dense: true,
          leading: Icon(_iconFor(node.state)),
          title: Text(node.label),
          subtitle: Text(nodeStateLabel(node.state)),
        );
      },
    );
  }

  static IconData _iconFor(DagNodeState state) => switch (state) {
        DagNodeState.completed => Icons.check_circle,
        DagNodeState.failed => Icons.error_outline,
        DagNodeState.running => Icons.play_circle_outline,
        DagNodeState.hitlNeeded => Icons.pan_tool_outlined,
        DagNodeState.paused => Icons.pause_circle_outline,
        DagNodeState.cancelled => Icons.cancel,
        // REQ-UI-114: the same icon the status palette gives a recovering badge.
        DagNodeState.recovering => Icons.healing,
        _ => Icons.circle_outlined,
      };
}

// REQ-UI-091 AC 4: the run monitor's bottom-panel "Incidents" pane -- unlike
// `InspectorIncidentsTab` (node-scoped, via `incidentsForNode`), this lists
// every incident recorded for the SELECTED RUN, reusing
// `MonitorDetailSections.buildIncidentRow` for each row. Ensures the run's
// incidents are loaded regardless of whether a failed node happens to be
// selected (see `PipelineMonitorController.ensureIncidentsLoadedForSelectedRun`).
class RunIncidentsPane extends StatefulWidget {
  const RunIncidentsPane({super.key, required this.controller});

  final PipelineMonitorController controller;

  static const listKey = Key('monitor-run-incidents-list');
  static const emptyKey = Key('monitor-run-incidents-empty');

  @override
  State<RunIncidentsPane> createState() => _RunIncidentsPaneState();
}

class _RunIncidentsPaneState extends State<RunIncidentsPane> {
  final Set<int> _resolvingIncidentIds = {};

  @override
  void initState() {
    super.initState();
    widget.controller.ensureIncidentsLoadedForSelectedRun();
  }

  @override
  Widget build(BuildContext context) {
    final incidents = widget.controller.incidents;
    if (incidents.isEmpty) {
      return const Center(
        key: RunIncidentsPane.emptyKey,
        child: Text('No incidents recorded for this run.'),
      );
    }
    return SingleChildScrollView(
      key: RunIncidentsPane.listKey,
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final incident in incidents)
            MonitorDetailSections.buildIncidentRow(
              context,
              incident,
              isResolving: _resolvingIncidentIds.contains(incident.id),
              onResolve: () => _resolveIncident(incident.id),
            ),
        ],
      ),
    );
  }

  Future<void> _resolveIncident(int incidentId) async {
    setState(() => _resolvingIncidentIds.add(incidentId));
    await widget.controller.resolveIncident(incidentId);
    if (mounted) {
      setState(() => _resolvingIncidentIds.remove(incidentId));
    }
  }
}

// REQ-UI-091 AC 4 / REQ-UI-129: the run monitor's bottom-panel "All threads"
// pane, the run's thread list -- the one place the monitor lists a run's
// threads (the right-hand thread dock it replaced is gone). Shows the list
// and, once a node thread row is selected, that node's inline thread view in
// its place; a back arrow returns to the list. REQ-UI-096 AC1: the thread is
// read-only; a waiting node links to the inspector's composer. The global
// "Pipeline run notes" thread still opens through the full-screen
// `GlobalChatScreen` dialog (see `ThreadListDrawer`).
//
// Also the body of the full-screen page the chat icon pushes at compact
// width, where the shell has no bottom panel (`RunThreadsPage`).
class RunThreadsPane extends StatefulWidget {
  const RunThreadsPane({
    super.key,
    required this.run,
    required this.project,
    required this.monitorService,
    required this.indicatorController,
    required this.currentUserId,
    this.dag,
    this.onAnswer,
    this.variableScope,
  });

  // REQ-UI-113 AC-002: the sub-pipeline scope the monitor is drilled into;
  // the pane then lists and opens only that scope's node threads. Null at
  // the top level.
  final String? variableScope;

  final PipelineRun run;
  final Project project;
  final PipelineMonitorApiService monitorService;
  final ChatIndicatorController indicatorController;
  final String? currentUserId;
  final DagSnapshot? dag;

  // REQ-UI-096 AC1: the monitor's answer request, linked from a waiting
  // node's read-only thread so the reply happens in the inspector's
  // composer.
  final ValueChanged<String>? onAnswer;

  /// The bottom-panel pane id the run monitor registers this pane under.
  static const paneId = 'threads';

  static const backToListKey = Key('run-threads-pane-back');

  @override
  State<RunThreadsPane> createState() => _RunThreadsPaneState();
}

class _RunThreadsPaneState extends State<RunThreadsPane> {
  String? _selectedNodeId;
  String? _selectedNodeLabel;

  void _selectNode(String nodeId, String label) {
    setState(() {
      _selectedNodeId = nodeId;
      _selectedNodeLabel = label;
    });
  }

  void _backToList() {
    setState(() {
      _selectedNodeId = null;
      _selectedNodeLabel = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // REQ-BUG-027: the list itself has no heading; the bottom panel's
          // tab (or the full-screen page's title) already names it.
          if (_selectedNodeId != null) ...[
            _ThreadHeader(
              title: _selectedNodeLabel ?? '',
              onBack: _backToList,
            ),
            const Divider(height: 1),
          ],
          Expanded(child: _buildBody(context)),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final nodeId = _selectedNodeId;
    if (nodeId == null) {
      return ThreadListDrawer(
        run: widget.run,
        project: widget.project,
        monitorService: widget.monitorService,
        indicatorController: widget.indicatorController,
        currentUserId: widget.currentUserId,
        dag: widget.dag,
        scopedToDag: widget.variableScope != null,
        onSelectNode: _selectNode,
      );
    }

    final node = widget.dag?.nodes.where((n) => n.id == nodeId).firstOrNull;
    return NodeThreadView(
      // Keyed by run+node so re-selecting a different node tears down the
      // previous `NodeThreadController` and starts a fresh one, matching
      // `InspectorThreadTab`'s identical keying of the same widget.
      key: ValueKey(
        'run-threads-${widget.run.id}-${widget.variableScope}-$nodeId',
      ),
      runId: widget.run.id,
      variableScope: widget.variableScope,
      nodeId: nodeId,
      monitorService: widget.monitorService,
      initialStatus: _statusFor(node?.state),
      showTranscript: node?.showsTranscript ?? false,
      separateReasoning: node?.separatesReasoning ?? false,
      // The pane lives inside the monitor, which already owns the run
      // subscription (`PipelineMonitorController`). Without this, disposing
      // the thread view (back arrow, node re-selection, panel collapse)
      // sends `runs.unsubscribe` on the monitor's own socket and freezes
      // every push (DAG state, Waiting-for-you, bottom-panel stream) for the
      // whole cockpit -- matching `InspectorThreadTab`'s identical keying.
      manageSubscription: false,
      showComposer: false,
      onAnswerElsewhere:
          widget.onAnswer == null ? null : () => widget.onAnswer!(nodeId),
    );
  }

  static NodeRunStatus _statusFor(DagNodeState? state) => switch (state) {
    DagNodeState.hitlNeeded => NodeRunStatus.hitlNeeded,
    DagNodeState.completed => NodeRunStatus.succeeded,
    DagNodeState.failed => NodeRunStatus.failed,
    _ => NodeRunStatus.running,
  };
}

class _ThreadHeader extends StatelessWidget {
  const _ThreadHeader({required this.title, required this.onBack});

  final String title;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      child: Row(
        children: [
          IconButton(
            key: RunThreadsPane.backToListKey,
            icon: const Icon(Icons.arrow_back, size: 18),
            visualDensity: VisualDensity.compact,
            onPressed: onBack,
          ),
          Expanded(
            child: Text(
              title,
              style: Theme.of(context).textTheme.titleSmall,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
