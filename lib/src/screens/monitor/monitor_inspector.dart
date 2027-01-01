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

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../models/dag_snapshot.dart';
import '../../models/pipeline_run.dart';
import '../../monitor/pipeline_monitor_api_service.dart';
import '../../monitor/pipeline_monitor_controller.dart';
import '../../skills/skill_api_service.dart';
import 'inspector_history_tab.dart';
import 'inspector_incidents_tab.dart';
import 'inspector_interactions_tab.dart';
import 'inspector_inputs_tab.dart';
import 'inspector_output_tab.dart';
import 'inspector_overview_tab.dart';
import 'inspector_thread_tab.dart';
import 'monitor_detail_sections.dart';

// REQ-UI-083 task-05: replaces the former `_NodeDetailPane` -- the null-check
// and skipped-node early returns are unchanged (in the same order: skipped
// ahead of the HITL branch), the standard-node branch now builds the tabbed
// [MonitorInspector] instead of a stacked column of sub-sections.
class MonitorNodeDetailPane extends StatelessWidget {
  const MonitorNodeDetailPane({
    super.key,
    required this.controller,
    required this.service,
    this.workspacePath,
  });

  final PipelineMonitorController controller;
  final PipelineMonitorApiService? service;
  final String? workspacePath;

  @override
  Widget build(BuildContext context) {
    final nodeId = controller.selectedNodeId;
    if (nodeId == null) {
      return const Center(
        child: Text('Select a node in the pipeline to see its details.'),
      );
    }

    final node =
        controller.dag?.nodes.where((n) => n.id == nodeId).firstOrNull;

    // REQ-UI-058 bug-008/bug-009: a node whose branch was not taken (derived
    // `skipped` on a finished run) never executed -- render a read-only
    // skipped card BEFORE the tabbed inspector so a bypassed HITL/approval
    // gate never mounts the live thread view.
    if (node != null && node.state == DagNodeState.skipped) {
      return MonitorDetailSections.buildSkippedCard(context, node);
    }

    if (node == null) {
      return const Center(
        child: Text('No output recorded for this node.'),
      );
    }

    final run = controller.selectedRun;
    return MonitorInspector(
      controller: controller,
      service: service,
      node: node,
      runId: run?.id,
      workspacePath: workspacePath,
    );
  }
}

// REQ-UI-083 AC-002: the tabbed inspector -- Overview, Inputs, Output,
// Incidents, Thread, History. This widget is constructed fresh on every rebuild (it
// carries no key tying it to the selected node), so its [State] -- and with
// it the [TabController] -- persists across node re-selection within the
// screen's lifetime, which is what keeps the selected tab stable as the
// subtask requires.
class MonitorInspector extends StatefulWidget {
  const MonitorInspector({
    super.key,
    required this.controller,
    required this.service,
    required this.node,
    required this.runId,
    this.workspacePath,
  });

  final PipelineMonitorController controller;
  final PipelineMonitorApiService? service;
  final DagNode node;
  final String? runId;
  final String? workspacePath;

  static const tabNames = [
    'Overview',
    'Inputs',
    'Output',
    'Incidents',
    'Thread',
    // REQ-UI-127: the node's cross-run history, directly after Thread so every
    // common tab keeps its index across node re-selection (REQ-UI-083).
    'History',
  ];

  // REQ-PIPELINE-090 AC-006: agent nodes gain an Interactions tab after
  // Thread; every other node keeps [tabNames] unchanged.
  static const interactionsTabName = 'Interactions';

  static List<String> tabNamesFor(DagNode node) => [
        ...tabNames,
        if (node.kind == DagNodeKind.agent) interactionsTabName,
      ];

  static Key tabKey(String name) => Key('monitor-inspector-tab-$name');
  static Key tabViewKey(String name) => Key('monitor-inspector-tabview-$name');

  @override
  State<MonitorInspector> createState() => _MonitorInspectorState();
}

class _MonitorInspectorState extends State<MonitorInspector>
    // A plain (multi) TickerProviderStateMixin: the controller is recreated
    // whenever the node's tab set changes, so this State vends more than one
    // ticker over its lifetime.
    with TickerProviderStateMixin {
  late TabController _tabController;
  late List<String> _tabNames;

  // REQ-UI-117, REQ-BUG-031: a node's contract resolves through the node run
  // the node ran as, so the server finds the pipeline, binding profile and
  // generated pack from what the run recorded, at any call depth. A node with
  // no node run yet resolves through the run's top-level pipeline and the
  // profile the run executed with (the server falls back to the pipeline's
  // declared one); a node of a drilled-in called pipeline with no node run has
  // no context to offer.
  SkillBinding? _skillBinding() {
    final controller = widget.controller;
    final runId = widget.runId ?? controller.selectedRun?.id;
    final nodeRunId = controller.nodeRunIdFor(widget.node);
    if (runId != null && nodeRunId != null) {
      return SkillBinding.nodeRun(runId: runId, nodeRunId: nodeRunId);
    }
    if (controller.isInSubPipeline) return null;
    return SkillBinding(
      pipelineId: controller.pipelineId,
      bindingProfile: controller.selectedRun?.bindingProfile,
    );
  }

  // REQ-UI-096 AC2/AC3: the last answer request this inspector moved to its
  // Thread tab for. A request is applied once, so the user can still leave
  // Thread afterwards; a new request (new sequence) brings it back.
  int? _appliedAnswerSequence;

  bool get _hasUnappliedAnswerRequest {
    final request = widget.controller.answerRequest;
    return request != null &&
        request.nodeId == widget.node.id &&
        request.sequence != _appliedAnswerSequence;
  }

  // Marks the pending request applied and returns the Thread tab's index.
  int _consumeAnswerRequest() {
    _appliedAnswerSequence = widget.controller.answerRequest!.sequence;
    return _tabNames.indexOf('Thread');
  }

  @override
  void initState() {
    super.initState();
    // The default active tab is chosen once, from whichever node is selected
    // first: a HITL-capable node opens on Thread (mirroring the pre-tab
    // behaviour where such a node rendered nothing BUT the thread), any other
    // node opens on Output (mirroring the pre-tab behaviour where a node's
    // captured/live output was the headline content shown the instant it was
    // selected, with no extra click). Every later node re-selection leaves
    // the tab wherever the user (or this default) left it.
    _tabNames = MonitorInspector.tabNamesFor(widget.node);
    final defaultIndex = InspectorThreadTab.isHitlCapable(widget.node)
        ? MonitorInspector.tabNames.indexOf('Thread')
        : MonitorInspector.tabNames.indexOf('Output');
    _tabController = TabController(
      length: _tabNames.length,
      vsync: this,
      initialIndex: _hasUnappliedAnswerRequest
          ? _consumeAnswerRequest()
          : defaultIndex,
    );
  }

  // The inspector's State outlives node re-selection, but the tab set depends
  // on the node (agent nodes carry Interactions), so the controller is rebuilt
  // when the set changes, keeping the user's tab when it still exists.
  @override
  void didUpdateWidget(MonitorInspector oldWidget) {
    super.didUpdateWidget(oldWidget);
    final names = MonitorInspector.tabNamesFor(widget.node);
    if (listEquals(names, _tabNames)) {
      if (_hasUnappliedAnswerRequest) {
        _tabController.index = _consumeAnswerRequest();
      }
      return;
    }
    final currentName = _tabNames[_tabController.index];
    final keptIndex = names.indexOf(currentName);
    final previous = _tabController;
    _tabNames = names;
    final fallbackIndex = keptIndex < 0 ? names.indexOf('Output') : keptIndex;
    _tabController = TabController(
      length: names.length,
      vsync: this,
      initialIndex: _hasUnappliedAnswerRequest
          ? _consumeAnswerRequest()
          : fallbackIndex,
    );
    // Disposed only after the replacement exists, so the State never holds a
    // disposed controller even if construction throws.
    previous.dispose();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  // REQ-UI-127: an execution's run is shown by its run number from the loaded
  // run list; a run outside that list falls back to the run id's tail.
  String _runLabelFor(String runId) {
    final run = widget.controller.runs.where((r) => r.id == runId).firstOrNull;
    return runIdentityLabel(runNumber: run?.runNumber ?? 0, runId: runId);
  }

  @override
  Widget build(BuildContext context) {
    final identity =
        widget.controller.nodeRunDetails[widget.node.id]?.nodeIdentity;
    final skillBinding = _skillBinding();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TabBar(
          controller: _tabController,
          isScrollable: true,
          tabs: [
            for (final name in _tabNames)
              Tab(key: MonitorInspector.tabKey(name), text: name),
          ],
        ),
        const Divider(height: 1),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              KeyedSubtree(
                key: MonitorInspector.tabViewKey('Overview'),
                child: InspectorOverviewTab(
                  node: widget.node,
                  detail: widget.controller.nodeRunDetails[widget.node.id],
                  selectedRun: widget.controller.selectedRun,
                  workspacePath: widget.workspacePath,
                  skillBinding: skillBinding,
                  offerOpenSkill: skillBinding != null,
                  itemDetails: widget.controller.nodeRunDetails,
                  itemOutputs: widget.controller.nodeOutputs,
                  onOpenRepairRun: widget.controller.supportsSubPipelineDrillDown
                      ? (scope) => widget.controller
                          .openRepairRun(widget.node.id, scope: scope)
                      : null,
                ),
              ),
              KeyedSubtree(
                key: MonitorInspector.tabViewKey('Inputs'),
                child: InspectorInputsTab(
                  detail: widget.controller.nodeRunDetails[widget.node.id],
                ),
              ),
              KeyedSubtree(
                key: MonitorInspector.tabViewKey('Output'),
                child: InspectorOutputTab(
                  node: widget.node,
                  detail: widget.controller.nodeRunDetails[widget.node.id],
                  output: widget.controller.nodeOutputs[widget.node.id],
                  liveOutput: widget.controller.liveOutputFor(widget.node.id),
                ),
              ),
              KeyedSubtree(
                key: MonitorInspector.tabViewKey('Incidents'),
                child: InspectorIncidentsTab(
                  controller: widget.controller,
                  nodeId: widget.node.id,
                ),
              ),
              KeyedSubtree(
                key: MonitorInspector.tabViewKey('Thread'),
                child: widget.runId == null
                    ? const Center(
                        child: Text('This node has no interactive thread.'),
                      )
                    : InspectorThreadTab(
                        controller: widget.controller,
                        service: widget.service,
                        node: widget.node,
                        runId: widget.runId!,
                      ),
              ),
              KeyedSubtree(
                key: MonitorInspector.tabViewKey('History'),
                child: InspectorHistoryTab(
                  service: widget.service,
                  identity: identity,
                  runId: widget.runId,
                  runLabelFor: _runLabelFor,
                ),
              ),
              if (_tabNames.contains(MonitorInspector.interactionsTabName))
                KeyedSubtree(
                  key: MonitorInspector.tabViewKey(
                    MonitorInspector.interactionsTabName,
                  ),
                  child: InspectorInteractionsTab(
                    service: widget.service,
                    runId: widget.runId,
                    nodeId: widget.node.id,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
