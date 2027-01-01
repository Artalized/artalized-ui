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

import '../../models/dag_snapshot.dart';
import '../../monitor/pipeline_monitor_controller.dart';
import '../../theme/app_tokens.dart';

// REQ-UI-113: the drill-down bar between the run header and the canvas. It
// shows the breadcrumb of opened sub-pipelines (each ancestor segment returns
// the canvas to that level) and, when the selected node is a started pipeline
// node, the Open sub-pipeline action -- a branch picker when the node ran more
// than once (a fan-out). The action is absent for a node that has not started.
class MonitorScopeBar extends StatelessWidget {
  const MonitorScopeBar({super.key, required this.controller});

  final PipelineMonitorController controller;

  static const barKey = Key('monitor-scope-bar');
  static const openButtonKey = Key('monitor-open-sub-pipeline');
  static Key breadcrumbSegmentKey(int depth) =>
      Key('monitor-breadcrumb-segment-$depth');
  static Key branchItemKey(int index) => Key('monitor-branch-picker-$index');
  // REQ-UI-116: the action that opens an Agent Watchdog repair run of the
  // selected failed node, and its attempt picker entries.
  static const openRepairButtonKey = Key('monitor-open-repair-run');
  static Key repairItemKey(int index) => Key('monitor-repair-picker-$index');

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final nodeId = controller.selectedNodeId;
        final scopes = nodeId == null
            ? const <String>[]
            : controller.subRunScopesOf(nodeId);
        final canOpen = scopes.isNotEmpty &&
            controller.supportsSubPipelineDrillDown;
        final repairs = nodeId == null
            ? const <DagRepairRun>[]
            : controller.repairRunsOf(nodeId);
        final canOpenRepair =
            repairs.isNotEmpty && controller.supportsSubPipelineDrillDown;
        if (!controller.isInSubPipeline && !canOpen && !canOpenRepair) {
          return const SizedBox.shrink();
        }
        return Container(
          key: barKey,
          width: double.infinity,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.xs,
          ),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppSpacing.xs,
            children: [
              ..._breadcrumb(context),
              if (canOpen) _openAction(nodeId!, scopes),
              if (canOpenRepair) _openRepairAction(nodeId!, repairs),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _breadcrumb(BuildContext context) {
    final labels = controller.breadcrumbLabels;
    final widgets = <Widget>[];
    for (var depth = 0; depth < labels.length; depth++) {
      final isCurrent = depth == labels.length - 1;
      if (depth > 0) {
        widgets.add(const Icon(Icons.chevron_right, size: 16));
      }
      widgets.add(
        isCurrent
            ? Text(
                labels[depth],
                key: breadcrumbSegmentKey(depth),
                style: const TextStyle(fontWeight: FontWeight.w600),
              )
            : TextButton(
                key: breadcrumbSegmentKey(depth),
                onPressed: () => controller.navigateToScopeLevel(depth),
                child: Text(labels[depth]),
              ),
      );
    }
    return widgets;
  }

  Widget _openAction(String nodeId, List<String> scopes) {
    if (scopes.length == 1) {
      return TextButton.icon(
        key: openButtonKey,
        onPressed: () => controller.openSubPipeline(nodeId),
        icon: const Icon(Icons.subdirectory_arrow_right, size: 16),
        label: const Text('Open sub-pipeline'),
      );
    }
    return PopupMenuButton<String>(
      key: openButtonKey,
      tooltip: 'Choose a branch to open',
      onSelected: (scope) => controller.openSubPipeline(nodeId, scope: scope),
      itemBuilder: (context) => [
        for (var index = 0; index < scopes.length; index++)
          PopupMenuItem<String>(
            key: branchItemKey(index),
            value: scopes[index],
            child: Text('Branch ${index + 1}'),
          ),
      ],
      child: const Padding(
        padding: EdgeInsets.symmetric(horizontal: AppSpacing.sm),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.subdirectory_arrow_right, size: 16),
            SizedBox(width: AppSpacing.xs),
            Text('Open sub-pipeline'),
          ],
        ),
      ),
    );
  }

  // REQ-UI-116: opens the repair run the Agent Watchdog started for the
  // selected failed node -- directly for one attempt, through an attempt
  // picker when the watchdog ran more than once.
  Widget _openRepairAction(String nodeId, List<DagRepairRun> repairs) {
    if (repairs.length == 1) {
      return TextButton.icon(
        key: openRepairButtonKey,
        onPressed: () =>
            controller.openRepairRun(nodeId, scope: repairs.first.scope),
        icon: const Icon(Icons.handyman, size: 16),
        label: const Text('Open Agent Watchdog repair run'),
      );
    }
    return PopupMenuButton<String>(
      key: openRepairButtonKey,
      tooltip: 'Choose a repair attempt to open',
      onSelected: (scope) => controller.openRepairRun(nodeId, scope: scope),
      itemBuilder: (context) => [
        for (var index = 0; index < repairs.length; index++)
          PopupMenuItem<String>(
            key: repairItemKey(index),
            value: repairs[index].scope,
            child: Text(repairs[index].label),
          ),
      ],
      child: const Padding(
        padding: EdgeInsets.symmetric(horizontal: AppSpacing.sm),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.handyman, size: 16),
            SizedBox(width: AppSpacing.xs),
            Text('Open Agent Watchdog repair run'),
          ],
        ),
      ),
    );
  }
}
