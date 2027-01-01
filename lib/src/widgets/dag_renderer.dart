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

import '../models/dag_snapshot.dart';
import '../models/dag_view.dart';
import '../models/incident.dart';
import '../theme/app_tokens.dart';
import 'dag_group_widget.dart';
import 'dag_node_widget.dart';
import 'node_card_widget.dart';

/// REQ-UI-096 AC2/AC3: asks a renderer to centre [nodeId] in its viewport.
/// A renderer applies each [sequence] once, so a request it has already
/// honoured never fights a later user pan, while a fresh request for the
/// same node centres it again.
@immutable
class DagCenterRequest {
  const DagCenterRequest({required this.nodeId, required this.sequence});

  final String nodeId;
  final int sequence;
}

// Abstraction seam for DAG layout rendering (AC-001).
// v1 ships [ListDagRenderer]; REQ-UI-010 will substitute a canvas-based
// implementation without rewriting [PipelineMonitorScreen].
abstract class DagRenderer {
  Widget render({
    required DagView view,
    required String? selectedNodeId,
    required ValueChanged<String> onNodeTap,
    ValueChanged<String>? onGroupToggle,
    bool showSkipped = false,
    ValueChanged<bool>? onShowSkippedChanged,
    Map<String, bool> nodeUnreadChat = const {},
    // REQ-UI-078: nodeId → true for a completed node whose output was
    // recovered by the Agent Watchdog / a failed node whose incident carries
    // a genuine Agent Watchdog recovery attempt (AC-001 / AC-003).
    Map<String, bool> nodeRecoveredByWatchdog = const {},
    Map<String, bool> nodeWatchdogAttemptedRecovery = const {},
    Map<String, WatchdogNotAttempted> nodeWatchdogNotAttempted = const {},
    // REQ-UI-096: centring is meaningful only for a pannable viewport;
    // [ListDagRenderer] ignores it.
    DagCenterRequest? centerRequest,
  });
}

// Topological level assignment of a graph drawn without groups or folding.
// Each node's level is max(level of all predecessors) + 1 (sources start at 0).
// Returns a list of levels where each level contains the nodes at that depth.
// A retry edge points back at an ancestor, so it takes no part: the levels are
// those of the forward graph alone (REQ-BUG-041).
List<List<DagNode>> computeDagLevels(DagSnapshot snapshot) {
  final nodeMap = {for (final n in snapshot.nodes) n.id: n};
  final incomingEdges = <String, List<String>>{};
  for (final node in snapshot.nodes) {
    incomingEdges[node.id] = [];
  }
  for (final edge in snapshot.edges) {
    if (edge.isRetry) continue;
    incomingEdges[edge.target]?.add(edge.source);
  }

  final levelMap = <String, int>{};
  for (final node in snapshot.nodes) {
    _assignLevel(node.id, incomingEdges, levelMap, <String>{});
  }

  if (levelMap.isEmpty) {
    return [snapshot.nodes.toList()];
  }

  final maxLevel = levelMap.values.reduce((a, b) => a > b ? a : b);
  final levels = List.generate(maxLevel + 1, (_) => <DagNode>[]);
  for (final entry in levelMap.entries) {
    final node = nodeMap[entry.key];
    if (node != null) {
      levels[entry.value].add(node);
    }
  }

  return levels.where((level) => level.isNotEmpty).toList(growable: false);
}

int _assignLevel(
  String nodeId,
  Map<String, List<String>> incomingEdges,
  Map<String, int> levelMap,
  Set<String> visiting,
) {
  if (levelMap.containsKey(nodeId)) {
    return levelMap[nodeId]!;
  }
  // Cycle guard: a malformed edge set (e.g. a back-edge that turns the DAG
  // cyclic) would otherwise recurse forever here and hard-freeze the entire
  // UI thread, since the memo is only written after the recursive descent
  // completes. If we re-enter a node already on the current path, break the
  // cycle by treating it as a level-0 anchor rather than recursing again.
  if (visiting.contains(nodeId)) {
    levelMap[nodeId] = 0;
    return 0;
  }
  final predecessors = incomingEdges[nodeId] ?? [];
  if (predecessors.isEmpty) {
    levelMap[nodeId] = 0;
    return 0;
  }
  visiting.add(nodeId);
  final maxPredLevel = predecessors
      .map((pred) => _assignLevel(pred, incomingEdges, levelMap, visiting))
      .reduce((a, b) => a > b ? a : b);
  visiting.remove(nodeId);
  final level = maxPredLevel + 1;
  levelMap[nodeId] = level;
  return level;
}

// v1 list-based renderer: items top-to-bottom, parallel branches as
// side-by-side columns, wrapping onto further lines when the pane is too
// narrow for all of them. Items at the same level of the view are rendered
// side-by-side to represent parallel branches; an open group is an indented
// section with the levels inside it (REQ-UI-131).
class ListDagRenderer implements DagRenderer {
  const ListDagRenderer();

  @override
  Widget render({
    required DagView view,
    required String? selectedNodeId,
    required ValueChanged<String> onNodeTap,
    ValueChanged<String>? onGroupToggle,
    bool showSkipped = false,
    ValueChanged<bool>? onShowSkippedChanged,
    Map<String, bool> nodeUnreadChat = const {},
    Map<String, bool> nodeRecoveredByWatchdog = const {},
    Map<String, bool> nodeWatchdogAttemptedRecovery = const {},
    Map<String, WatchdogNotAttempted> nodeWatchdogNotAttempted = const {},
    DagCenterRequest? centerRequest,
  }) {
    // The selected node, or the marker or closed group that stands for it.
    final selectedItemId = view.itemByNodeId[selectedNodeId]?.id;

    Widget buildItem(DagViewItem item) => switch (item) {
      DagViewNode(:final node) => DagNodeWidget(
        key: DagNodeWidget.nodeKey(node.id),
        node: node,
        isSelected: item.id == selectedItemId,
        onTap: () => onNodeTap(node.id),
        hasUnreadChat: nodeUnreadChat[node.id] ?? false,
        recoveredByWatchdog: nodeRecoveredByWatchdog[node.id] ?? false,
        watchdogAttemptedRecovery:
            nodeWatchdogAttemptedRecovery[node.id] ?? false,
        watchdogNotAttempted: nodeWatchdogNotAttempted[node.id],
      ),
      DagViewGroup(:final name) => _GroupSection(
        header: DagGroupWidget(
          key: DagGroupWidget.groupKey(name),
          group: item,
          isSelected: item.id == selectedItemId,
          onToggle: onGroupToggle == null ? null : () => onGroupToggle(name),
        ),
        levels: [for (final level in item.levels) _ListLevel(level, buildItem)],
      ),
      DagViewSkippedMarker(:final nodeIds) => DagSkippedMarkerWidget(
        key: DagSkippedMarkerWidget.markerKey(nodeIds.first),
        marker: item,
        isSelected: item.id == selectedItemId,
      ),
    };

    final list = ListView.separated(
      padding: const EdgeInsets.all(AppSpacing.lg),
      itemCount: view.levels.length,
      separatorBuilder: (_, _) => const _LevelConnector(),
      itemBuilder: (context, index) =>
          _ListLevel(view.levels[index], buildItem),
    );
    if (onShowSkippedChanged == null || view.skippedCount == 0) {
      return list;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Padding(
          padding: const EdgeInsets.only(
            top: AppSpacing.sm,
            right: AppSpacing.lg,
          ),
          child: ShowSkippedControl(
            skippedCount: view.skippedCount,
            showSkipped: showSkipped,
            onChanged: onShowSkippedChanged,
          ),
        ),
        Expanded(child: list),
      ],
    );
  }
}

// One level of the list. An open group takes lines of its own, at full width.
class _ListLevel extends StatelessWidget {
  const _ListLevel(this.items, this.buildItem);

  final List<DagViewItem> items;
  final Widget Function(DagViewItem item) buildItem;

  @override
  Widget build(BuildContext context) => items.length == 1
      ? buildItem(items.single)
      : _ParallelLevel(
          tiles: [for (final item in items) buildItem(item)],
          fullWidth: [
            for (final item in items) item is DagViewGroup && item.isOpen,
          ],
        );
}

// A group in the list: its card, or its header above its indented levels.
class _GroupSection extends StatelessWidget {
  const _GroupSection({required this.header, required this.levels});

  final Widget header;
  final List<Widget> levels;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        header,
        if (levels.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(left: AppSpacing.xs),
            padding: const EdgeInsets.only(
              left: AppSpacing.md,
              top: AppSpacing.sm,
              bottom: AppSpacing.sm,
            ),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: context.tokens.colors.lineStrong),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (index, level) in levels.indexed) ...[
                  if (index > 0) const _LevelConnector(),
                  level,
                ],
              ],
            ),
          ),
      ],
    );
  }
}

// The items of one level, sharing each line's width equally but for the ones in
// [fullWidth]. A line holds only as many items as fit at the canvas card width:
// squeezed any narrower, a card's header and markers overflow it.
class _ParallelLevel extends StatelessWidget {
  const _ParallelLevel({required this.tiles, required this.fullWidth});

  final List<Widget> tiles;
  final List<bool> fullWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final fitting =
            (constraints.maxWidth + AppSpacing.sm) ~/
            (NodeCardLayout.defaultWidth + AppSpacing.sm);
        final perLine = fitting.clamp(1, tiles.length);
        final gaps = AppSpacing.sm * (perLine - 1);
        // Rounded down so the sum of a line never exceeds its width.
        final tileWidth = ((constraints.maxWidth - gaps) / perLine)
            .floorToDouble();
        return Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.lg,
          children: [
            for (final (index, tile) in tiles.indexed)
              SizedBox(
                width: fullWidth[index] ? constraints.maxWidth : tileWidth,
                child: tile,
              ),
          ],
        );
      },
    );
  }
}

class _LevelConnector extends StatelessWidget {
  const _LevelConnector();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 2,
        height: 20,
        color: Theme.of(context).colorScheme.outlineVariant,
      ),
    );
  }
}
