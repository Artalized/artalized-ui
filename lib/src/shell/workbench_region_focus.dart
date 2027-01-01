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

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

/// The workbench regions F6 cycles through, in visiting order
/// (REQ-UI-097 AC-006).
enum WorkbenchRegion { rail, sidebar, main, bottomPanel }

/// Owns one [FocusNode] per [WorkbenchRegion] and moves keyboard focus
/// between them. A region wraps its subtree in [WorkbenchRegionScope]; the
/// node it hands out only marks the subtree, so Tab traversal is unchanged.
///
/// A region is skipped, and the cycle wraps over it, when it is not
/// mounted, is collapsed ([isCollapsed]) or holds nothing focusable (an
/// offstage destination does not count).
class WorkbenchRegionFocus {
  WorkbenchRegionFocus({bool Function(WorkbenchRegion region)? isCollapsed})
    : _isCollapsed = isCollapsed ?? ((_) => false) {
    for (final region in WorkbenchRegion.values) {
      _nodes[region] = FocusNode(
        debugLabel: 'workbench-region-${region.name}',
        canRequestFocus: false,
        skipTraversal: true,
      );
    }
  }

  final Map<WorkbenchRegion, FocusNode> _nodes = <WorkbenchRegion, FocusNode>{};
  final bool Function(WorkbenchRegion region) _isCollapsed;

  FocusNode nodeFor(WorkbenchRegion region) => _nodes[region]!;

  /// The region that currently holds primary focus, if any.
  WorkbenchRegion? get focusedRegion {
    for (final region in WorkbenchRegion.values) {
      if (_nodes[region]!.hasFocus) return region;
    }
    return null;
  }

  bool isAvailable(WorkbenchRegion region) =>
      !_isCollapsed(region) && _firstFocusable(region) != null;

  /// Moves focus to the next (or previous) available region, wrapping.
  /// Returns whether a region took focus.
  bool cycle({required bool forward}) {
    final available = [
      for (final region in WorkbenchRegion.values)
        if (isAvailable(region)) region,
    ];
    if (available.isEmpty) return false;
    final current = focusedRegion;
    final currentIndex = current == null ? -1 : available.indexOf(current);
    final int targetIndex;
    if (currentIndex == -1) {
      targetIndex = forward ? 0 : available.length - 1;
    } else {
      final step = forward ? 1 : -1;
      targetIndex = (currentIndex + step) % available.length;
    }
    _firstFocusable(available[targetIndex])!.requestFocus();
    return true;
  }

  FocusNode? _firstFocusable(WorkbenchRegion region) {
    final regionNode = _nodes[region]!;
    if (regionNode.context == null) return null;
    for (final candidate in regionNode.traversalDescendants) {
      final candidateContext = candidate.context;
      if (candidateContext != null && !_isOffstage(candidateContext)) {
        return candidate;
      }
    }
    return null;
  }

  bool _isOffstage(BuildContext context) {
    var offstage = false;
    context.visitAncestorElements((ancestor) {
      final widget = ancestor.widget;
      if (widget is Offstage && widget.offstage) {
        offstage = true;
        return false;
      }
      return true;
    });
    return offstage;
  }

  void dispose() {
    for (final node in _nodes.values) {
      node.dispose();
    }
  }
}

/// Marks [child] as [region] for the F6 cycle. Without a
/// [WorkbenchRegionFocus] above it (a screen mounted standalone in a test)
/// it is transparent.
class WorkbenchRegionScope extends StatelessWidget {
  const WorkbenchRegionScope({
    super.key,
    required this.region,
    required this.child,
  });

  final WorkbenchRegion region;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final WorkbenchRegionFocus regions;
    try {
      regions = context.read<WorkbenchRegionFocus>();
    } on ProviderNotFoundException {
      return child;
    }
    return Focus(
      focusNode: regions.nodeFor(region),
      skipTraversal: true,
      canRequestFocus: false,
      child: child,
    );
  }
}
