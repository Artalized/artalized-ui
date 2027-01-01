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

// REQ-UI-131: what the run monitor draws of a run. Every rule about groups and
// folded skipped nodes lives here, so the renderers and the controller only
// read the result.

import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'dag_snapshot.dart';

/// One thing the monitor draws: a node, a group or a marker for skipped nodes.
@immutable
sealed class DagViewItem {
  const DagViewItem();

  /// Unique in the view. A node's item has the node's own id; the other kinds
  /// carry a prefix with a colon, which no node id contains.
  String get id;
}

final class DagViewNode extends DagViewItem {
  const DagViewNode(this.node);

  final DagNode node;

  @override
  String get id => node.id;
}

final class DagViewGroup extends DagViewItem {
  const DagViewGroup({
    required this.name,
    required this.isOpen,
    required this.status,
    required this.counts,
    this.levels = const [],
  });

  final String name;
  final bool isOpen;
  final DagNodeState status;

  /// The number of nodes per state, the nodes of nested groups included.
  /// Holds only the states that occur.
  final Map<DagNodeState, int> counts;

  /// The items inside the group by level; empty for a closed group.
  final List<List<DagViewItem>> levels;

  Iterable<DagViewItem> get children => levels.expand((level) => level);

  /// True for an open group with nothing left to draw: all its nodes were
  /// skipped and are part of a marker outside it.
  bool get isFoldedOutside => isOpen && levels.isEmpty;

  @override
  String get id => idOf(name);

  static String idOf(String name) => 'group:$name';
}

/// A set of skipped nodes connected by edges, folded into a count.
final class DagViewSkippedMarker extends DagViewItem {
  const DagViewSkippedMarker(this.nodeIds);

  /// In topological order, never empty.
  final List<String> nodeIds;

  int get count => nodeIds.length;

  @override
  String get id => 'skipped:${nodeIds.first}';
}

@immutable
class DagView {
  const DagView({
    required this.levels,
    required this.edges,
    required this.itemByNodeId,
    required this.skippedCount,
  });

  /// The top-level items by level.
  final List<List<DagViewItem>> levels;

  /// Every drawn item level by level, an open group before what is inside it.
  Iterable<DagViewItem> get itemsInOrder => _inOrder(levels);

  static Iterable<DagViewItem> _inOrder(List<List<DagViewItem>> levels) sync* {
    for (final item in levels.expand((level) => level)) {
      yield item;
      if (item is DagViewGroup) yield* _inOrder(item.levels);
    }
  }

  /// The edges between drawn items; source and target are item ids.
  final List<DagEdge> edges;

  /// The item that draws each node of the snapshot: its own card, the marker it
  /// is folded into or the closed group that holds it.
  final Map<String, DagViewItem> itemByNodeId;

  /// How many nodes of the snapshot are skipped, whether or not they fold.
  final int skippedCount;
}

/// Builds the view of [snapshot] with the groups named in [openGroups] open.
/// Skipped nodes fold into markers unless [showSkipped] is true.
DagView buildDagView(
  DagSnapshot snapshot, {
  required Set<String> openGroups,
  required bool showSkipped,
}) => _DagViewBuilder(snapshot, openGroups, showSkipped).build();

/// The groups that hold [nodeId], innermost first.
List<String> groupsHolding(DagSnapshot snapshot, String nodeId) {
  final node = snapshot.nodes.where((node) => node.id == nodeId).firstOrNull;
  return _chainOf(node?.group, _usableParents(snapshot));
}

/// The groups to open when a run is loaded: every group, at any depth, that
/// holds a node that is active or failed.
Set<String> groupsToOpenAtLoad(DagSnapshot snapshot) {
  final parents = _usableParents(snapshot);
  return {
    for (final node in snapshot.nodes)
      if (_groupStatus([_countedState(node)])
          case DagNodeState.running || DagNodeState.failed)
        ..._chainOf(node.group, parents),
  };
}

// The parent of each declared group. A parent that leads back to a group
// already on the walk is absent, so a cycle cannot hide a node.
Map<String, String?> _usableParents(DagSnapshot snapshot) {
  final parents = Map.of(snapshot.groups);
  for (final start in snapshot.groups.keys) {
    final walked = {start};
    var current = start;
    while (parents[current] != null) {
      final parent = parents[current]!;
      if (!walked.add(parent)) {
        parents[current] = null;
        break;
      }
      current = parent;
    }
  }
  return parents;
}

// [group] and the groups around it, innermost first.
List<String> _chainOf(String? group, Map<String, String?> parents) => [
  for (var current = group; current != null; current = parents[current])
    current,
];

// The state a node counts as in its groups. Work or a wait inside the sub-run
// of a pipeline node is activity of that node, unless the node itself failed.
DagNodeState _countedState(DagNode node) {
  final subRunActive =
      node.subRunUrgency == 'waiting_for_input' ||
      node.subRunUrgency == 'waiting_for_batch' ||
      node.subRunUrgency == 'running';
  return subRunActive && node.state != DagNodeState.failed
      ? DagNodeState.running
      : node.state;
}

// The one status of a group that holds nodes in [states], which is not empty.
DagNodeState _groupStatus(Iterable<DagNodeState> states) {
  final present = states.toSet();
  const active = {
    DagNodeState.running,
    DagNodeState.hitlNeeded,
    DagNodeState.recovering,
    DagNodeState.paused,
  };
  final DagNodeState status;
  if (present.contains(DagNodeState.failed)) {
    status = DagNodeState.failed;
  } else if (present.any(active.contains)) {
    status = DagNodeState.running;
  } else if (present.contains(DagNodeState.cancelled)) {
    status = DagNodeState.cancelled;
  } else if (present.contains(DagNodeState.completed)) {
    status = DagNodeState.completed;
  } else if (present.every((state) => state == DagNodeState.skipped)) {
    status = DagNodeState.skipped;
  } else {
    status = DagNodeState.idle;
  }
  return status;
}

// Every node id in topological order without retry edges. Ties are in snapshot
// order, and so are the nodes of a cycle, which come after what leads to them.
List<String> _topologicalOrder(DagSnapshot snapshot) {
  final ids = [for (final node in snapshot.nodes) node.id];
  final indexOf = {for (final (index, id) in ids.indexed) id: index};
  final sources = [for (final _ in ids) <int>{}];
  final targets = [for (final _ in ids) <int>{}];
  for (final edge in snapshot.edges) {
    final source = indexOf[edge.source];
    final target = indexOf[edge.target];
    if (edge.isRetry || source == null || target == null || source == target) {
      continue;
    }
    sources[target].add(source);
    targets[source].add(target);
  }

  final order = <String>[];
  final remaining = SplayTreeSet<int>.of(indexOf.values);
  final ready = SplayTreeSet<int>.of(
    remaining.where((index) => sources[index].isEmpty),
  );
  void take(int index) {
    order.add(ids[index]);
    remaining.remove(index);
    ready.remove(index);
    for (final target in targets[index]) {
      sources[target].remove(index);
      if (sources[target].isEmpty && remaining.contains(target)) {
        ready.add(target);
      }
    }
  }

  while (remaining.isNotEmpty) {
    if (ready.isNotEmpty) {
      take(ready.first);
    } else {
      _firstCycle(remaining, sources).forEach(take);
    }
  }
  return order;
}

// The nodes of a cycle that no other cycle leads to, in snapshot order. Every
// node of [remaining] has a source left, so the smallest set of a node and all
// that leads to it is such a cycle.
List<int> _firstCycle(Set<int> remaining, List<Set<int>> sources) {
  Set<int> withAncestors(int index) {
    final found = {index};
    final pending = [index];
    while (pending.isNotEmpty) {
      pending.addAll(sources[pending.removeLast()].where(found.add));
    }
    return found;
  }

  final smallest = remaining
      .map(withAncestors)
      .reduce((best, next) => next.length < best.length ? next : best);
  return smallest.toList()..sort();
}

class _DagViewBuilder {
  _DagViewBuilder(this._snapshot, this._openGroups, this._showSkipped);

  final DagSnapshot _snapshot;
  final Set<String> _openGroups;
  final bool _showSkipped;

  // Node ids in topological order, and the position of each.
  late final List<String> _order = _topologicalOrder(_snapshot);
  late final Map<String, int> _rankByNodeId = {
    for (final (rank, id) in _order.indexed) id: rank,
  };
  late final Map<String, DagNode> _nodesById = {
    for (final node in _snapshot.nodes) node.id: node,
  };
  late final Map<String, String?> _parents = _usableParents(_snapshot);

  // The nodes below each group in topological order, nested groups included.
  final _nodesByGroup = <String, List<DagNode>>{};

  // The items without items inside: nodes, markers and closed groups. The
  // container of each is the open group it is drawn in, or null at the top.
  final _itemByNodeId = <String, DagViewItem>{};
  final _itemsByContainer = <String?, List<DagViewItem>>{};
  final _containerByItemId = <String, String?>{};

  // The position of the earliest node each item draws. The sets of nodes are
  // disjoint, so two items joined by an edge never share a rank.
  final _rankByItemId = <String, int>{};

  // Forward edges between two items of the same container.
  final _siblingEdges = <String?, Set<(String, String)>>{};

  DagView build() {
    for (final id in _order) {
      final node = _nodesById[id]!;
      for (final group in _chainOf(node.group, _parents)) {
        _nodesByGroup.putIfAbsent(group, () => []).add(node);
      }
    }
    _placeItems();
    final edges = _liftEdges();
    return DagView(
      levels: _levelsOf(null),
      edges: edges,
      itemByNodeId: _itemByNodeId,
      skippedCount: _snapshot.nodes
          .where((node) => node.state == DagNodeState.skipped)
          .length,
    );
  }

  void _placeItems() {
    final foldable = <String>[];
    for (final id in _order) {
      final node = _nodesById[id]!;
      final chain = _chainOf(node.group, _parents);
      final closed = chain
          .where((group) => !_openGroups.contains(group))
          .lastOrNull;
      if (closed != null) {
        // The outermost closed group draws every node below it, once.
        if (!_itemByNodeId.containsKey(id)) {
          final below = _nodesByGroup[closed]!;
          _place(_groupItem(closed, isOpen: false), _parents[closed], [
            for (final node in below) node.id,
          ]);
        }
      } else if (node.state == DagNodeState.skipped && !_showSkipped) {
        foldable.add(id);
      } else {
        _place(DagViewNode(node), node.group, [id]);
      }
    }
    for (final connected in _connectedSets(foldable)) {
      _place(
        DagViewSkippedMarker(connected),
        _innermostCommonGroup(connected),
        connected,
      );
    }
  }

  // Draws [nodeIds], which are in topological order, as [item].
  void _place(DagViewItem item, String? container, List<String> nodeIds) {
    for (final id in nodeIds) {
      _itemByNodeId[id] = item;
    }
    _itemsByContainer.putIfAbsent(container, () => []).add(item);
    _containerByItemId[item.id] = container;
    final rank = _rankByNodeId[nodeIds.first]!;
    _rankByItemId[item.id] = rank;
    for (final group in _chainOf(container, _parents)) {
      _rankByItemId.update(
        DagViewGroup.idOf(group),
        (earliest) => math.min(earliest, rank),
        ifAbsent: () => rank,
      );
    }
  }

  DagViewGroup _groupItem(
    String name, {
    required bool isOpen,
    List<List<DagViewItem>> levels = const [],
  }) {
    final counts = <DagNodeState, int>{};
    for (final node in _nodesByGroup[name]!) {
      counts.update(_countedState(node), (n) => n + 1, ifAbsent: () => 1);
    }
    return DagViewGroup(
      name: name,
      isOpen: isOpen,
      status: _groupStatus(counts.keys),
      counts: counts,
      levels: levels,
    );
  }

  // Splits [nodeIds] into the sets joined by edges of any kind.
  List<List<String>> _connectedSets(List<String> nodeIds) {
    final neighbors = {for (final id in nodeIds) id: <String>[]};
    for (final edge in _snapshot.edges) {
      if (neighbors.containsKey(edge.source) &&
          neighbors.containsKey(edge.target)) {
        neighbors[edge.source]!.add(edge.target);
        neighbors[edge.target]!.add(edge.source);
      }
    }
    final visited = <String>{};
    final sets = <List<String>>[];
    for (final start in nodeIds.where(visited.add)) {
      final connected = [start];
      for (var next = 0; next < connected.length; next++) {
        connected.addAll(neighbors[connected[next]]!.where(visited.add));
      }
      connected.sort((a, b) => _rankByNodeId[a]!.compareTo(_rankByNodeId[b]!));
      sets.add(connected);
    }
    return sets;
  }

  String? _innermostCommonGroup(List<String> nodeIds) {
    final chains = [
      for (final id in nodeIds) _chainOf(_nodesById[id]!.group, _parents),
    ];
    return chains.first
        .where((group) => chains.every((chain) => chain.contains(group)))
        .firstOrNull;
  }

  // The edges between drawn items, one per pair and direction of flow, and
  // records the forward ones between siblings for the levels.
  List<DagEdge> _liftEdges() {
    final merged = <(String, String, bool), List<DagEdge>>{};
    for (final edge in _snapshot.edges) {
      final source = _itemByNodeId[edge.source]?.id;
      final target = _itemByNodeId[edge.target]?.id;
      if (source == null || target == null || source == target) continue;
      merged.putIfAbsent((source, target, edge.isRetry), () => []).add(edge);
      if (!edge.isRetry) _recordSiblingEdge(source, target);
    }
    return [
      for (final MapEntry(key: (source, target, _), value: edges)
          in merged.entries)
        _liftedEdge(source, target, edges),
    ];
  }

  // A condition or a retry budget describes one edge, so an edge that stands
  // for several carries neither.
  DagEdge _liftedEdge(String source, String target, List<DagEdge> edges) {
    final only = edges.length == 1 ? edges.single : null;
    final kinds = {for (final edge in edges) edge.kind};
    return DagEdge(
      source: source,
      target: target,
      kind: kinds.length == 1 ? kinds.single : DagEdgeKind.data,
      when: only?.when,
      maxAttempts: only?.maxAttempts,
      maxAttemptsSetting: only?.maxAttemptsSetting,
    );
  }

  // Lifts an edge to the two items in the innermost container that holds both
  // of its ends.
  void _recordSiblingEdge(String source, String target) {
    final sourcePath = _pathTo(source);
    final targetPath = _pathTo(target);
    var depth = 0;
    while (sourcePath[depth].$2 == targetPath[depth].$2) {
      depth++;
    }
    final (container, sourceSibling) = sourcePath[depth];
    _siblingEdges.putIfAbsent(container, () => {}).add((
      sourceSibling,
      targetPath[depth].$2,
    ));
  }

  // The item and the open groups around it, outermost first, each with its own
  // container.
  List<(String?, String)> _pathTo(String itemId) {
    final container = _containerByItemId[itemId];
    return [
      for (final group in _chainOf(container, _parents).reversed)
        (_parents[group], DagViewGroup.idOf(group)),
      (container, itemId),
    ];
  }

  // The items of [container] by level. Only an edge from a lower to a higher
  // rank sets a level: folding can close a cycle between items, and its return
  // edge is drawn but moves nothing.
  List<List<DagViewItem>> _levelsOf(String? container) {
    final items = [
      ...?_itemsByContainer[container],
      for (final group in _nodesByGroup.keys)
        if (_parents[group] == container && _openGroups.contains(group))
          _groupItem(group, isOpen: true, levels: _levelsOf(group)),
    ];
    int rankOf(DagViewItem item) =>
        _rankByItemId[item.id] ??
        // An open group that draws no node ranks by the nodes it holds.
        _rankByNodeId[_nodesByGroup[(item as DagViewGroup).name]!.first.id]!;
    items.sort((a, b) => rankOf(a).compareTo(rankOf(b)));

    final position = {
      for (final (index, item) in items.indexed) item.id: index,
    };
    final targets = <String, List<String>>{};
    for (final (source, target)
        in _siblingEdges[container] ?? const <(String, String)>{}) {
      if (position[source]! < position[target]!) {
        targets.putIfAbsent(source, () => []).add(target);
      }
    }
    final levelById = <String, int>{};
    final levels = <List<DagViewItem>>[];
    for (final item in items) {
      final level = levelById[item.id] ?? 0;
      for (final target in targets[item.id] ?? const <String>[]) {
        levelById[target] = math.max(levelById[target] ?? 0, level + 1);
      }
      while (levels.length <= level) {
        levels.add([]);
      }
      levels[level].add(item);
    }
    return levels;
  }
}
