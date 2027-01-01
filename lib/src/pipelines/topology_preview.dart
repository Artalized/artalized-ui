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
import '../theme/app_tokens.dart';
import '../widgets/dag_renderer.dart' show computeDagLevels;

// REQ-UI-102 AC-7: a read-only, non-interactive summary of a pipeline's
// shape for the launch panel's explain block. `_buildExplainBlock` used to
// render the full-size run-monitor `ListDagRenderer` -- `DagNodeWidget`
// cards with 16px padding, side-by-side `Expanded` parallel branches --
// inside a fixed-height `SizedBox`, which clipped taller cards vertically
// and squeezed parallel branches horizontally at the panel's own compact
// widths (LAUNCH-04). This widget's only job is to show the topology's
// shape, so it never borrows the monitor's interactive node cards: parallel
// nodes flow onto further lines instead of being forced into equal-width
// columns, and the whole thing scrolls rather than clips once it exceeds
// its own height cap.
class TopologyPreview extends StatelessWidget {
  const TopologyPreview({super.key, required this.snapshot});

  final DagSnapshot snapshot;

  // Height cap before the preview scrolls internally rather than growing
  // the panel further -- generous enough for a handful of levels, capped
  // so a very deep pipeline cannot starve the launcher form below it (the
  // same layout hazard `_buildExplainBlock`'s summary text cap documents).
  static const double maxHeight = 220;
  static const double _chipHeight = 28;

  static Key nodeKey(String id) => Key('topology-preview-node-$id');

  @override
  Widget build(BuildContext context) {
    final levels = computeDagLevels(snapshot);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: maxHeight),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < levels.length; i++) ...[
              if (i > 0) _buildConnector(context),
              _buildLevel(context, levels[i]),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildConnector(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
      child: SizedBox(
        height: 8,
        width: 1,
        child: ColoredBox(color: Theme.of(context).dividerColor),
      ),
    );
  }

  Widget _buildLevel(BuildContext context, List<DagNode> level) {
    // A single node needs no wrap/centering machinery; a parallel level
    // wraps onto further lines instead of squeezing into equal columns.
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [for (final node in level) _buildChip(context, node)],
    );
  }

  // Fixed width rather than a `maxWidth` constraint on an intrinsically
  // sized Row: a `Flexible` child's preferred width is ambiguous inside a
  // `mainAxisSize.min` Row whose own parent has no tight width, which
  // rendered a 1-2px `RenderFlex` overflow at narrow panel widths depending
  // on the exact label. A fixed width removes the ambiguity outright --
  // `Expanded` (not `Flexible`) fills exactly that width, so the ellipsis
  // has a determinate box to ellipsize against every time.
  static const double _chipWidth = 140;

  Widget _buildChip(BuildContext context, DagNode node) {
    final theme = Theme.of(context);
    final kindColor = context.tokens.kind.forKind(node.kind);
    return Container(
      key: nodeKey(node.id),
      height: _chipHeight,
      width: _chipWidth,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(_chipHeight / 2),
        border: Border.all(color: kindColor, width: 1.5),
      ),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: kindColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              node.label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall,
            ),
          ),
        ],
      ),
    );
  }
}
