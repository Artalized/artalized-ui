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

import '../copy/status_labels.dart';
import '../models/dag_snapshot.dart';
import '../theme/app_tokens.dart';
import '../theme/status_text.dart';
import 'node_card_widget.dart';

// State badge (REQ-UI-090 option I): a labelled pill at a card header's right
// edge -- the status glyph plus the state name, tinted in the status colour.
// Total over every DagNodeState via StatusPalette (REQ-UI-081 AC-003).
class NodeStateBadge extends StatelessWidget {
  const NodeStateBadge({super.key, required this.state, this.iconKey});

  final DagNodeState state;

  /// Key of the glyph, so tests can read its icon and colour.
  final Key? iconKey;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final status = tokens.status;
    final statusColor = status.forState(state);
    return Container(
      height: NodeCardLayout.headerHeight,
      padding: const EdgeInsets.only(left: AppSpacing.xs, right: AppSpacing.sm),
      decoration: BoxDecoration(
        color: statusColor.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(NodeCardLayout.headerHeight / 2),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            status.iconForState(state),
            key: iconKey,
            color: statusColor,
            size: 14,
          ),
          const SizedBox(width: AppSpacing.xs),
          // REQ-UI-098: the state label is now a full word ("Succeeded",
          // "Waiting for you") from `nodeStateLabel`; its width is capped
          // here so a longer label ellipsizes inside the header pill rather
          // than overflowing the card header row.
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 72),
            child: Text(
              nodeStateLabel(state),
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
              // The AA-tuned text tint for the state's label (REQ-UI-095
              // AC-003); status_text_test.dart covers the values.
              style: AppTypeScale.caption.copyWith(
                fontWeight: FontWeight.w600,
                height: 1.2,
                color: tokens.statusTextForState(state),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
