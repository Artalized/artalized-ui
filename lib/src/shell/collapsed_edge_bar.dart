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

import '../theme/app_tokens.dart';

/// A thin, always-visible edge affordance for a collapsed region (REQ-UI-082
/// AC-006): re-expandable, never a zero-size widget. Shared by the workbench
/// sidebar and the run monitor's node inspector (REQ-UI-125 AC-004) so a
/// collapsed region looks and behaves the same everywhere.
///
/// [expandIcon] points toward the side the region re-opens on: a chevron
/// pointing right for a left-hand region, left for a right-hand one.
class CollapsedEdgeBar extends StatelessWidget {
  const CollapsedEdgeBar({
    super.key,
    required this.label,
    required this.onTap,
    this.expandIcon = Icons.chevron_right,
    this.tooltip,
  });

  final String label;
  final VoidCallback onTap;
  final IconData expandIcon;

  /// Hover text for the whole bar; omitted, the bar carries none.
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final bar = SizedBox(
      width: 28,
      child: Material(
        color: context.tokens.colors.surface,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(expandIcon, size: 16),
                RotatedBox(
                  quarterTurns: 3,
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final hint = tooltip;
    return hint == null ? bar : Tooltip(message: hint, child: bar);
  }
}
